--!strict
-- Makes a police car with an officer at the wheel, on a road out of your sight.
--
--   load -> car -> find_car -> fit -> crew -> find_crew -> seat -> road -> land -> ready
--
-- The other services (services/ride, air, roadwork) are made here too: with more people, without any, with their own parts,
-- and not all of them are put on a road. One is made at a time: they are told apart by what is new around you.
--
-- The game does not say what it made: a car and a person can only be found in its lists of what is around you, which end at
-- about 50 m. So both are made in the air over you, as the patrol car is (duty/car), and put on the road once they are complete.
-- In a chase you are out of that reach before they come (seen in game, 2026-12-28). So they are made ahead of you then, a
-- they are also looked for where they were made, as VISE does it itself, and the game is asked up to three times.
local Types = require("lfr/core/types")
local Log = require("lfr/core/log")
local Driving = require("lfr/stop/driving")
local Fitting = require("lfr/duty/fitting")
local RealCars = require("lfr/duty/real_cars")
local Roads = require("lfr/backup/roads")
local Parts = require("lfr/world/car_parts")
local State = require("lfr/core/state")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")

local Maker = {}

local OVER_M, ASIDE_M = 25, 14 -- aside: your own new patrol car is made straight over you
local FOUND_M, HEIGHT_M = 10, 50
local LOAD_S, MAKE_S, FIND_S, FIT_MAX_S = 10, 6, 4, 25
local MAX_ASKED = 3 -- for the car, and again for the officer
local AHEAD_S, AHEAD_M, CLIMB = 1.5, 30, 0.2 -- so far ahead of you, by your speed, and higher by this much of it
local ANY_CAR = 71 -- as VISE asks for a car it just made
local BELOW_M, AROUND_M = 10, 20 -- where they are looked for, as they fall
local CLEAR_M = 60 -- ordinary starts, outside the special screened recovery
local MAX_SEARCHES = 3
local SEAT_AGAIN_S, SEAT_S = 0.5, 4
local PRESET_S, PARTS_S = 0.4, 1.2 -- as in duty/fitting
local LAND_S = 5 -- for the ground to be there
local MAX_LANDINGS = 3
local ABOVE_M = 3

type Point = { x: number, y: number, z: number }

-- preset, parts: of a car that is no police car, instead of the patrol car's. where: "air" stays over you, for the caller to
-- place, once the crew sits in it. more: who else comes, next to the driver and behind.
export type Extra = { more: { string }?, plain: { preset: number?, parts: { number } }?, where: string?,
    scene: (() -> Point?)?, -- where it is wanted, if that is not where you are
}

export type Maker = {
    step: string,
    time: number, -- in this step
    choice: Types.Choice,
    officer: string?, -- the model of the one it makes now, nil: nobody
    extra: Extra,
    models: { string },
    crew: { string }, -- who sits in it, the driver first
    car: string?,
    ped: string?,
    fit: Fitting.Fit?,
    known: { [string]: boolean },
    asked: number, -- how often the game was asked for the one it makes now
    spots: { Point }, -- where the ones it was asked for should be
    last: Point?, -- where you were a tick ago
    vx: number, vy: number, -- how fast you are
    searches: number,
    wide: boolean, -- there was nothing in the usual reach
    passed: boolean, -- you came close to a place it could start from
    at: Point,
    again: number,
    search: Roads.Search?,
    landing: number, -- in search.found
    tried_near: boolean?,
    why: string?, -- it failed
}

local ground, normal, closest = buffer.create(16), buffer.create(32), buffer.create(16)

local function plain(model: string): string
    return "0x" .. string.upper(string.sub(model, 3))
end

-- Which one is being made, and when it was last looked after.
local current: Maker? = nil
local current_at = 0.0
local LOST_S = 3

function Maker.new(choice: Types.Choice, officer: string?, extra: Extra?): Maker
    local all = { choice.model }
    if officer ~= nil and table.find(all, officer) == nil then
        table.insert(all, officer)
    end
    local others: { string } = if extra ~= nil and extra.more ~= nil then extra.more else {}
    for _, model in others do
        if table.find(all, model) == nil then
            table.insert(all, model)
        end
    end
    local m: Maker = { models = all, step = "load", time = 0, choice = choice, officer = officer, extra = extra or {}, crew = {}, car = nil, ped = nil, fit = nil, known = {},
        asked = 0, spots = {}, last = nil, vx = 0, vy = 0, searches = 0, wide = false, passed = false,
        at = { x = 0, y = 0, z = 0 }, again = 0, search = nil, landing = 1, why = nil }
    for _, model in m.models do
        Native.call("STREAMING::REQUEST_MODEL", "u64->", model)
    end
    return m
end

local function go(m: Maker, step: string)
    m.step, m.time, m.again = step, 0, 0
end

local function unload(m: Maker)
    for _, model in m.models do
        Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", model)
    end
    if current == m then
        current = nil
    end
end

-- Takes back whatever there is of it. For a unit that is not handed over yet.
function Maker.cancel(m: Maker)
    if m.step == "failed" or m.step == "ready" then
        return
    end
    go(m, "failed")
    unload(m)
    if m.ped ~= nil then
        Native.delete(m.ped)
    end
    for _, ped in m.crew do
        Native.delete(ped)
    end
    if m.car ~= nil then
        Native.delete(m.car)
    end
    m.ped, m.car = nil, nil
    table.clear(m.crew)
end

local function fail(m: Maker, why: string)
    Maker.cancel(m)
    m.why = why
    Log.info("backup: no unit, " .. why)
end

local function loaded(model: string): boolean
    local ok, there = Native.call("STREAMING::HAS_MODEL_LOADED", "u64->b", model)
    return ok and there == true
end

local function over(m: Maker, me: string): boolean
    local x, y, z = Native.position(me)
    if x == nil or y == nil or z == nil then
        return false
    end
    local ahead = math.sqrt(m.vx * m.vx + m.vy * m.vy) * AHEAD_S
    local s = if ahead > AHEAD_M then AHEAD_S * AHEAD_M / ahead else AHEAD_S
    m.at = { x = x + ASIDE_M + m.vx * s, y = y + m.vy * s, z = z + OVER_M + math.min(ahead, AHEAD_M) * CLIMB }
    return true
end

-- Asks the game to make one of them. True once it took the request.
local function ask(m: Maker, me: string, native: string, model: string, list: { string }): boolean
    if m.time > MAKE_S then
        fail(m, "the game does not make " .. model)
        return false
    end
    table.clear(m.known)
    for _, h in list do
        m.known[h] = true
    end
    local ok, taken = Native.call(native, "u64,v3,f32->i32", model, m.at.x, m.at.y, m.at.z, 0)
    if not ok or (taken ~= 0 and taken ~= 1) then
        fail(m, "the game refused to make " .. model)
        return false
    end
    if taken == 1 then
        m.asked += 1
        table.insert(m.spots, m.at)
    end
    return taken == 1 -- 0: it is busy, once more
end

-- The person closest to where one was made, however far away you are by now.
local function person_at(p: Point): string?
    buffer.fill(closest, 0, 0)
    local ok, found = Native.call("PED::GET_CLOSEST_PED", "v3,f32,b,b,buf,b,b,b,b->b", p.x, p.y, p.z - BELOW_M, AROUND_M, true, true,
        closest, false, false, false, false)
    local h = buffer.readstring(closest, 0, 16)
    return if ok and found == true and vise.native.handle_valid(h) and Native.exists(h) then h else nil
end

local function car_at(p: Point, model: string): string?
    local ok, h = Native.call("VEHICLE::GET_CLOSEST_VEHICLE", "v3,f32,u64,i32->h", p.x, p.y, p.z - BELOW_M, AROUND_M, model, ANY_CAR)
    return if ok and vise.native.handle_valid(h) and Native.exists(h) then h else nil
end

-- What is around you, and what is where they were made.
local function there(m: Maker, me: string, people: boolean): { string }
    local list = if people then Nearby.people(me) else Nearby.vehicles(me)
    for _, p in m.spots do
        local one = if people then person_at(p) else car_at(p, m.choice.model)
        if one ~= nil and one ~= me and table.find(list, one) == nil then
            table.insert(list, one)
        end
    end
    return list
end

-- Of the ones it was asked for the first that is there. again: the step that asks once more.
local function find(m: Maker, me: string, model: string, list: { string }, again: string): string?
    for _, h in list do
        -- the driver has the model of the one next to them, and must not be taken for the new one (seen in game, 2026-12-30)
        if not m.known[h] and table.find(m.crew, h) == nil and Native.model(h) == plain(model) then
            local x, y, z = Native.position(h)
            for _, p in m.spots do
                if x ~= nil and y ~= nil and z ~= nil and (x - p.x) ^ 2 + (y - p.y) ^ 2 <= FOUND_M ^ 2 and math.abs(z - p.z) <= HEIGHT_M then
                    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", h, true, true)
                    m.asked, m.spots = 0, {}
                    return h
                end
            end
        end
    end
    if m.time > FIND_S then
        local x, y = Native.position(me)
        local far = if x ~= nil and y ~= nil then math.sqrt((x - m.at.x) ^ 2 + (y - m.at.y) ^ 2) else 0
        Log.info(string.format("backup: %s was loaded and asked for, but not found in %.0f s, try %d, you are %.0f m from there at %.0f m/s",
            model, m.time, m.asked, far, math.sqrt(m.vx * m.vx + m.vy * m.vy)))
        if m.asked >= MAX_ASKED then
            fail(m, model .. " was asked for and did not come")
        else
            go(m, again)
        end
    end
    return nil
end

local function sit(m: Maker, car: string, ped: string)
    Native.call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, car, #m.crew - 1)
end

local function fit(m: Maker, dt: number): boolean
    local plain = m.extra.plain
    if plain == nil then
        return m.fit ~= nil and Fitting.tick(m.fit, dt)
    end
    local car = m.car :: string
    if m.again == 0 and m.time > PRESET_S then
        m.again = 1
        if plain.preset ~= nil then
            Native.call("VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH", "h,u32->", car, plain.preset)
        end
    elseif m.again == 1 and m.time > PRESET_S * 2 then
        m.again = 2
        local livery = Parts.livery(car)
        if livery ~= nil and #plain.parts > 0 and table.find(plain.parts, livery) == nil then
            Parts.remove(car, livery) -- there is room for one
        end
        for _, part in plain.parts do
            Parts.add(car, part)
        end
    end
    return m.time > PRESET_S * 2 + PARTS_S
end

-- It is complete: the caller has it from here.
local function hand_over(m: Maker, car: string): Driving.Taken?
    local driver = m.crew[1]
    local taken = if driver ~= nil then Driving.claim(car, driver, "backup") else nil
    if driver ~= nil and taken == nil then
        fail(m, "it cannot be told apart")
        return nil
    end
    unload(m)
    go(m, "ready")
    return taken
end

local function solid(car: string, spot: Roads.Spot): boolean
    Native.call("STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", spot.x, spot.y, spot.z)
    local ok, there = Native.call("ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY", "h->b", car)
    if ok and there == true then
        return true
    end
    buffer.fill(ground, 0, 0)
    local ok_g, hit = Native.call("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", spot.x, spot.y, spot.z + ABOVE_M, ground, normal)
    return ok_g and hit == true and math.abs(buffer.readf32(ground, 0) - spot.z) <= ABOVE_M
end

-- You may have driven on since the places were looked for.
local function too_close(me: string, spot: Roads.Spot): boolean
    local x, y = Native.position(me)
    return x ~= nil and y ~= nil and (x - spot.x) ^ 2 + (y - spot.y) ^ 2 < CLEAR_M ^ 2
end

local function land(m: Maker, me: string, car: string): Driving.Taken?
    local s = m.search
    local scene = m.extra.scene
    -- An unseen ring candidate may be on a parallel road even when there
    -- are traced starts farther down the list. Prefer the screened approach.
    if s ~= nil and scene ~= nil and not m.tried_near and m.again == 0
        and (m.landing > 1 or #s.found == 0 or s.found[1].seen or not s.found[1].traced) then
        m.tried_near = true
        local target = scene()
        if target ~= nil then
            local nearby = Roads.recovery(target, me)
            if #nearby > 0 then
                Log.info("backup: trying a screened start on the final street")
                for i = #nearby, 1, -1 do table.insert(s.found, m.landing, nearby[i]) end
            end
        end
    end
    local place = if s ~= nil then s.found[m.landing] else nil
    if place == nil or m.landing > MAX_LANDINGS then
        if m.passed and m.searches < MAX_SEARCHES then
            m.search, m.landing, m.passed = nil, 1, false
            go(m, "road")
        elseif not m.wide then
            Log.info("backup: no start close by, looking further: " .. if s ~= nil then Roads.why(s) else "")
            m.search, m.landing, m.passed, m.wide = nil, 1, false, true
            go(m, "road")
        else
            fail(m, "no road for it: " .. if s ~= nil then Roads.why(s) else "")
        end
        return nil
    end
    local spot = place.spot
    if (not place.near and too_close(me, spot)) or (place.near and m.again == 0 and not Roads.hidden(spot, me)) then
        m.passed = true
        m.landing += 1
        go(m, "land")
        return nil
    elseif m.again == 0 then
        m.again = 1
        Native.place(car, spot.x, spot.y, spot.z + 0.5)
        Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", car, spot.heading)
        return nil -- the game moves it in the next tick
    end
    local ax, ay, az = Native.position(car)
    local parked = ax ~= nil and ay ~= nil and az ~= nil and math.abs(az - spot.z) <= 4
        and (ax - spot.x)^2 + (ay - spot.y)^2 <= 7^2
    if not parked or not solid(car, spot) then
        if m.time > LAND_S then
            Log.info(string.format("backup: %s at %.0f, %.0f", if parked then "no ground" else "move not confirmed", spot.x, spot.y))
            m.landing += 1
            go(m, "land")
        end
        return nil
    end
    Native.freeze(car, false)
    local taken = hand_over(m, car)
    Log.info(string.format("backup: starts at %.0f, %.0f, cost %.0f, %d places, %d of them on the way there", spot.x, spot.y, place.cost,
        if s ~= nil then #s.found else 0, if s ~= nil then s.traced else 0))
    return taken
end

-- Every tick until it gives the car with its driver. m.step is "failed" when there will be none.
function Maker.tick(m: Maker, me: string, dt: number): Driving.Taken?
    if m.step == "failed" or m.step == "ready" then
        return nil
    end
    local other = current
    if other ~= nil and other ~= m and State.now.clock - current_at < LOST_S then
        return nil
    end
    current, current_at = m, State.now.clock
    m.time += dt
    local px, py, pz = Native.position(me)
    if px ~= nil and py ~= nil and pz ~= nil then
        local l = m.last
        if l ~= nil and dt > 0 then
            m.vx, m.vy = (px - l.x) / dt, (py - l.y) / dt
        end
        m.last = { x = px, y = py, z = pz }
    end
    local car, ped = m.car, m.ped
    if (car ~= nil and not Native.exists(car)) or (ped ~= nil and (not Native.exists(ped) or Native.is_dead(ped))) then
        fail(m, "it is gone again")
        return nil
    end
    for _, one in m.crew do
        if not Native.exists(one) or Native.is_dead(one) then
            fail(m, "one of them is gone again")
            return nil
        end
    end
    if m.step == "load" then
        local missing: { string } = {}
        for _, model in m.models do
            if not loaded(model) then
                table.insert(missing, model)
            end
        end
        if #missing == 0 then
            go(m, "car")
        elseif m.time > LOAD_S then
            fail(m, "not loaded: " .. table.concat(missing, " "))
        end
    elseif m.step == "car" then
        if over(m, me) and ask(m, me, "VISE::_CREATE_VEHICLE", m.choice.model, Nearby.vehicles(me)) then
            go(m, "find_car")
        end
    elseif m.step == "find_car" then
        local found = find(m, me, m.choice.model, there(m, me, false), "car")
        if found ~= nil then
            m.car = found
            Native.freeze(found, true)
            RealCars.mine(found)
            m.fit = if m.extra.plain == nil then Fitting.new(found, m.choice) else nil
            go(m, "fit")
        end
    elseif car == nil then
        fail(m, "it has no car")
    elseif m.step == "fit" then
        if fit(m, dt) or m.time > FIT_MAX_S then
            if m.officer == nil then
                return hand_over(m, car)
            end
            go(m, "crew")
        end
    elseif m.officer == nil then
        return nil
    elseif m.step == "crew" then
        if over(m, me) then
            Native.place(car, m.at.x, m.at.y, m.at.z) -- you may have driven on
            if ask(m, me, "VISE::_CREATE_PED", m.officer, Nearby.people(me)) then
                go(m, "find_crew")
            end
        end
    elseif m.step == "find_crew" then
        local found = find(m, me, m.officer, there(m, me, true), "crew")
        if found ~= nil then
            m.ped = found
            Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", found, true) -- they can come unseen, see calls/people
            Native.call("ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", found, 255, false)
            sit(m, car, found) -- in this very tick, before they fall
            go(m, "seat")
        end
    elseif m.step == "seat" then
        if ped == nil then
            fail(m, "it has no officer")
        elseif (if #m.crew == 0 then Native.driver(car) else Native.in_seat(car, #m.crew - 1)) == ped then
            table.insert(m.crew, ped)
            m.ped = nil
            local next_one = if m.extra.more ~= nil then m.extra.more[#m.crew] else nil
            if next_one ~= nil then
                m.officer = next_one
                go(m, "crew")
            elseif m.extra.where == "air" then
                return hand_over(m, car)
            else
                go(m, "road")
            end
        elseif m.time > SEAT_S then
            fail(m, "the officer does not sit in it")
        else
            m.again += dt
            if m.again >= SEAT_AGAIN_S then
                m.again = 0
                sit(m, car, ped)
            end
        end
    elseif m.step == "road" then
        local s = m.search
        if s == nil then
            local x, y, z = Native.position(me)
            if x ~= nil and y ~= nil and z ~= nil then
                local scene = m.extra.scene
                m.search = Roads.search(x, y, z, m.wide, (if scene ~= nil then scene() else nil) or { x = x, y = y, z = z })
                m.searches += 1
            end
        elseif Roads.step(s, me) then
            go(m, "land")
        end
    elseif m.step == "land" then
        return land(m, me, car)
    end
    return nil
end

return Maker
