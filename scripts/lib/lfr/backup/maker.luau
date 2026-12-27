--!strict
-- Makes a police car with an officer at the wheel, on a road out of your sight.
--
--   load -> car -> find_car -> fit -> crew -> find_crew -> seat -> road -> land -> ready
--
-- The game does not say what it made: a car and a person can only be found in its lists of what is around you, which end at
-- about 50 m. So both are made in the air over you, as the patrol car is (duty/car), and put on the road once they are complete.
local Types = require("lfr/core/types")
local Log = require("lfr/core/log")
local Driving = require("lfr/stop/driving")
local Fitting = require("lfr/duty/fitting")
local RealCars = require("lfr/duty/real_cars")
local Roads = require("lfr/backup/roads")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")

local Maker = {}

local OVER_M, ASIDE_M = 25, 14 -- aside: your own new patrol car is made straight over you
local FOUND_M, HEIGHT_M = 10, 50
local LOAD_S, MAKE_S, FIND_S, FIT_MAX_S = 10, 6, 6, 25
local SEAT_AGAIN_S, SEAT_S = 0.5, 4
local LAND_S = 5 -- for the ground to be there
local MAX_LANDINGS = 3
local ABOVE_M = 3

export type Maker = {
    step: string,
    time: number, -- in this step
    choice: Types.Choice,
    officer: string, -- the model
    car: string?,
    ped: string?,
    fit: Fitting.Fit?,
    known: { [string]: boolean },
    at: { x: number, y: number, z: number },
    again: number,
    search: Roads.Search?,
    landing: number, -- in search.found
    why: string?, -- it failed
}

local ground, normal = buffer.create(16), buffer.create(32)

local function plain(model: string): string
    return "0x" .. string.upper(string.sub(model, 3))
end

function Maker.new(choice: Types.Choice, officer: string): Maker
    Native.call("STREAMING::REQUEST_MODEL", "u64->", choice.model)
    Native.call("STREAMING::REQUEST_MODEL", "u64->", officer)
    return { step = "load", time = 0, choice = choice, officer = officer, car = nil, ped = nil, fit = nil, known = {},
        at = { x = 0, y = 0, z = 0 }, again = 0, search = nil, landing = 1, why = nil }
end

local function go(m: Maker, step: string)
    m.step, m.time, m.again = step, 0, 0
end

local function unload(m: Maker)
    for _, model in { m.choice.model, m.officer } do
        Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", model)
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
    if m.car ~= nil then
        Native.delete(m.car)
    end
    m.ped, m.car = nil, nil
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
    m.at = { x = x + ASIDE_M, y = y, z = z + OVER_M }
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
    return taken == 1 -- 0: it is busy, once more
end

local function find(m: Maker, model: string, list: { string }): string?
    for _, h in list do
        if not m.known[h] and Native.model(h) == plain(model) then
            local x, y, z = Native.position(h)
            if x ~= nil and y ~= nil and z ~= nil and (x - m.at.x) ^ 2 + (y - m.at.y) ^ 2 <= FOUND_M ^ 2
                and math.abs(z - m.at.z) <= HEIGHT_M then
                Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", h, true, true)
                return h
            end
        end
    end
    if m.time > FIND_S then
        fail(m, model .. " was asked for and did not come")
    end
    return nil
end

local function sit(car: string, ped: string)
    Native.call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, car, -1)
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

local function land(m: Maker, car: string, ped: string): Driving.Taken?
    local s = m.search
    local place = if s ~= nil then s.found[m.landing] else nil
    if place == nil or m.landing > MAX_LANDINGS then
        fail(m, "no road for it")
        return nil
    end
    local spot = place.spot
    if m.again == 0 then
        m.again = 1
        Native.place(car, spot.x, spot.y, spot.z + 0.5)
        Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", car, spot.heading)
        return nil -- the game moves it in the next tick
    elseif not solid(car, spot) then
        if m.time > LAND_S then
            Log.info(string.format("backup: no ground at %.0f, %.0f", spot.x, spot.y))
            m.landing += 1
            go(m, "land")
        end
        return nil
    end
    Native.freeze(car, false)
    local taken = Driving.claim(car, ped, "backup")
    if taken == nil then
        fail(m, "it cannot be told apart")
        return nil
    end
    unload(m)
    go(m, "ready")
    Log.info(string.format("backup: starts at %.0f, %.0f, cost %.0f, %d places", spot.x, spot.y, place.cost, if s ~= nil then #s.found else 0))
    return taken
end

-- Every tick until it gives the car with its driver. m.step is "failed" when there will be none.
function Maker.tick(m: Maker, me: string, dt: number): Driving.Taken?
    if m.step == "failed" or m.step == "ready" then
        return nil
    end
    m.time += dt
    local car, ped = m.car, m.ped
    if (car ~= nil and not Native.exists(car)) or (ped ~= nil and (not Native.exists(ped) or Native.is_dead(ped))) then
        fail(m, "it is gone again")
        return nil
    end
    if m.step == "load" then
        if loaded(m.choice.model) and loaded(m.officer) then
            go(m, "car")
        elseif m.time > LOAD_S then
            fail(m, "the models did not load")
        end
    elseif m.step == "car" then
        if over(m, me) and ask(m, me, "VISE::_CREATE_VEHICLE", m.choice.model, Nearby.vehicles(me)) then
            go(m, "find_car")
        end
    elseif m.step == "find_car" then
        local found = find(m, m.choice.model, Nearby.vehicles(me))
        if found ~= nil then
            m.car = found
            Native.freeze(found, true)
            RealCars.mine(found)
            m.fit = Fitting.new(found, m.choice)
            go(m, "fit")
        end
    elseif car == nil then
        fail(m, "it has no car")
    elseif m.step == "fit" then
        if m.fit ~= nil and Fitting.tick(m.fit, dt) or m.time > FIT_MAX_S then
            go(m, "crew")
        end
    elseif m.step == "crew" then
        if over(m, me) then
            Native.place(car, m.at.x, m.at.y, m.at.z) -- you may have driven on
            if ask(m, me, "VISE::_CREATE_PED", m.officer, Nearby.people(me)) then
                go(m, "find_crew")
            end
        end
    elseif m.step == "find_crew" then
        local found = find(m, m.officer, Nearby.people(me))
        if found ~= nil then
            m.ped = found
            Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", found, true) -- they can come unseen, see calls/people
            Native.call("ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", found, 255, false)
            sit(car, found) -- in this very tick, before they fall
            go(m, "seat")
        end
    elseif ped == nil then
        fail(m, "it has no officer")
    elseif m.step == "seat" then
        if Native.driver(car) == ped then
            go(m, "road")
        elseif m.time > SEAT_S then
            fail(m, "the officer does not sit in it")
        else
            m.again += dt
            if m.again >= SEAT_AGAIN_S then
                m.again = 0
                sit(car, ped)
            end
        end
    elseif m.step == "road" then
        local s = m.search
        if s == nil then
            local x, y, z = Native.position(me)
            if x ~= nil and y ~= nil and z ~= nil then
                m.search = Roads.search(x, y, z)
            end
        elseif Roads.step(s, me) then
            go(m, "land")
        end
    elseif m.step == "land" then
        return land(m, car, ped)
    end
    return nil
end

return Maker
