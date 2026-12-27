--!strict
-- What belongs to a callout besides its people: the alligator, the beach bags, the two cars that bumped. Made one after the
-- other once the people stand there. A thing that cannot be made is only missed: the call goes on without it.
--
-- As with people, the game does not say what it made: it is found again by its model, close to where it was asked for.
-- Afterwards everything stays where it is until you are far away, so nothing vanishes before your eyes.
local Log = require("lfr/core/log")
local Ground = require("lfr/calls/ground")
local People = require("lfr/calls/people")
local List = require("lfr/data/callout_things")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")

local Things = {}

local WAYS, A_TICK = 12, 6
local RINGS = { animal = { 7, 10, 14, 19 }, crash = { 9, 13, 18, 24 } } -- from the people
local FROM_ME_M, SEEN_M, REACH_M = 10, 28, 45 -- as in calls/people
local SPOT_S, AGAIN_S = 25, 1
local LOAD_S, FIND_S = 10, 6
local FOUND_M = 8
local FLAT_M = 0.5
local BAG_M = 0.7 -- from the feet
local BAG_FOUND_M = 0.3 -- it is made on the very spot
local FEET_M = 0.8 -- as in calls/people
-- The crash: both cars stand in one line, and the one behind gets a push into the other. So the dents are the game's own.
local AHEAD_M, BEHIND_M = 3.4, 3.9 -- from the middle of the spot to the middle of each car
local LINE = { 5.8, 2, -2, -6.4 } -- has to be free, along that line
local CAR_FREE_M, PERSON_FREE_M = 2.2, 4
local PUSH_MS, PUSH_S, BRAKE_S, CRASH_S = 8, 0.3, 0.7, 3
local GONE_M, OLD_EVERY_S = 80, 1

type Spot = { x: number, y: number, z: number, heading: number }
type Job = { model: string, spot: Spot }
type Made = { model: string, entity: string }
export type Set = {
    group: People.Group,
    list: { List.Thing },
    at: number, -- in list
    jobs: { Job }, -- what this thing is made of
    job: number,
    step: string, -- spot, load, find, crash, done
    time: number,
    pass: number,
    try: number,
    pause: number,
    made: { Made },
    known: { [string]: boolean },
}

local old: { Set } = {} -- of calls that are over
local old_check = 0.0

local low, high = buffer.create(16), buffer.create(16)

local function go(s: Set, step: string)
    s.step, s.time = step, 0
end

local function next_thing(s: Set)
    s.at += 1
    s.jobs, s.job, s.pass, s.try, s.pause = {}, 1, 1, 0, 0
    go(s, if s.at > #s.list then "done" else "spot")
end

-- truth: the outcome that is the true one. nil: nothing belongs to this call.
function Things.new(id: string, truth: string, group: People.Group): Set?
    local list: { List.Thing } = {}
    local all = List[id]
    if all == nil then
        return nil
    end
    for _, thing in all do
        if thing.only == nil or thing.only == truth then
            table.insert(list, thing)
        end
    end
    if #list == 0 then
        return nil
    end
    return { group = group, list = list, at = 1, jobs = {}, job = 1, step = "spot", time = 0, pass = 1, try = 0, pause = 0, made = {}, known = {} }
end

local function flat(x: number, y: number, ox: number, oy: number): number
    return math.sqrt((x - ox) ^ 2 + (y - oy) ^ 2)
end

-- Free, level ground that somebody at the scene can see: nothing goes behind a wall.
local function free(s: Set, me: string, x: number, y: number, street: number, m: number, road: boolean): number?
    local px, py = Native.position(me)
    if px == nil or py == nil then
        return nil
    end
    local far = flat(x, y, px, py)
    if far < FROM_ME_M or far > REACH_M then
        return nil
    end
    local z = Ground.at(x, y, street)
    if z == nil or math.abs(z - street) > FLAT_M or (not road and Ground.on_road(x, y, z)) then
        return nil
    end
    for _, somebody in s.group.list do
        local spot = somebody.spot
        if spot ~= nil and flat(x, y, spot.x, spot.y) < PERSON_FREE_M then
            return nil
        end
    end
    if Ground.taken(x, y, z + 0.5, m, me) then
        return nil
    end
    -- the first passes keep out of your sight
    if s.pass <= 2 and far < SEEN_M and Ground.in_view(x, y, z + 0.5) then
        return nil
    end
    local ped = s.group.list[1].ped
    return if ped == nil or Ground.clear(ped, x, y, z + 1) then z else nil
end

-- One try at a place for the animal or the cars.
local function try_spot(s: Set, me: string, thing: List.Thing): boolean
    local first, last = s.group.list[1].spot, s.group.list[#s.group.list].spot
    if first == nil or last == nil then
        return false
    end
    local x0, y0, street = (first.x + last.x) / 2, (first.y + last.y) / 2, first.z - FEET_M
    local rings = if thing.kind == "crash" then RINGS.crash else RINGS.animal
    local n = s.try
    local ring, way = rings[n // WAYS + 1], n % WAYS
    -- from the side of the counter, to the left and right in turn
    local a = math.atan2(s.group.y - y0, s.group.x - x0) + (if way % 2 == 0 then 1 else -1) * ((way + 1) // 2) * 2 * math.pi / WAYS
    local x, y = x0 + math.cos(a) * ring, y0 + math.sin(a) * ring
    if thing.kind == "animal" then
        local z = free(s, me, x, y, street, 1.5, true)
        if z == nil then
            return false
        end
        s.jobs = { { model = thing.models[1], spot = { x = x, y = y, z = z + 0.4, heading = math.atan2(x - x0, y0 - y) } } }
        return true
    end
    for turn = 0, 1 do -- across the view of the people, or along it
        local h = a + turn * math.pi / 2
        local fx, fy = -math.sin(h), math.cos(h)
        local z: number? = nil
        for _, m in LINE do
            z = free(s, me, x + fx * m, y + fy * m, street, CAR_FREE_M, s.pass % 2 == 0)
            if z == nil then
                break
            end
        end
        if z ~= nil then
            local i = math.random(#thing.models)
            local other = (i + math.random(#thing.models - 1) - 1) % #thing.models + 1
            s.jobs = {
                { model = thing.models[i], spot = { x = x + fx * AHEAD_M, y = y + fy * AHEAD_M, z = z + 0.6, heading = h } },
                { model = thing.models[other], spot = { x = x - fx * BEHIND_M, y = y - fy * BEHIND_M, z = z + 0.6, heading = h } },
            }
            return true
        end
    end
    return false
end

-- At somebody's feet, on the side away from the other one.
local function beside(s: Set, thing: List.Thing): boolean
    for i, somebody in s.group.list do
        local spot = somebody.spot
        local other = s.group.list[if i == 1 then #s.group.list else 1].spot
        if somebody.slot == thing.beside and spot ~= nil and other ~= nil then
            local dx, dy = spot.x - other.x, spot.y - other.y
            local m = math.max(0.01, math.sqrt(dx * dx + dy * dy))
            local x, y = spot.x + dx / m * BAG_M, spot.y + dy / m * BAG_M
            local street = spot.z - FEET_M
            s.jobs = { { model = thing.models[1], spot = { x = x, y = y, z = Ground.at(x, y, street) or street, heading = 0 } } }
            return true
        end
    end
    return false
end

local function forget(model: string)
    Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", model)
end

local function miss(s: Set, why: string)
    Log.info(string.format("calls: no %s here, %s", s.list[s.at].kind, why))
    next_thing(s)
end

local function look_for_spot(s: Set, me: string, thing: List.Thing, dt: number)
    if thing.kind == "object" then
        if beside(s, thing) then
            go(s, "load")
        else
            miss(s, "nobody to put it next to")
        end
        return
    end
    s.pause -= dt
    if s.pause > 0 then
        return
    end
    local tries = WAYS * 4
    for _ = 1, A_TICK do
        if try_spot(s, me, thing) then
            go(s, "load")
            return
        end
        s.try += 1
        if s.try >= tries then
            s.try = 0
            s.pass += 1
            if s.pass > 4 then -- off the road and unseen, unseen, off the road, anywhere
                s.pass, s.pause = 1, AGAIN_S
                if s.time > SPOT_S then
                    miss(s, "no free ground")
                end
                return
            end
        end
    end
end

local function same_kind(me: string, kind: string): { string }
    return if kind == "crash" then Nearby.vehicles(me) else Nearby.people(me)
end

-- The closest object of that model within a hand's breadth of the spot.
local function object_at(job: Job): string?
    for _, mission in { true, false } do
        local ok, h = Native.call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", job.spot.x, job.spot.y, job.spot.z,
            BAG_FOUND_M, job.model, 0, mission)
        if ok and type(h) == "string" and vise.native.handle_valid(h) and Native.exists(h) and Native.model(h) == job.model then
            return h
        end
    end
    return nil
end

-- Its lowest point stands on the ground, wherever its middle is.
local function stand(job: Job)
    buffer.fill(low, 0, 0)
    if Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", job.model, low, high) then
        local bottom = buffer.readf32(low, 8)
        if bottom == bottom and bottom > -1 and bottom < 1 then
            job.spot.z -= bottom
        end
    end
end

local function load(s: Set, me: string, thing: List.Thing, dt: number)
    local job = s.jobs[s.job]
    if s.time <= dt then
        Native.call("STREAMING::REQUEST_MODEL", "u64->", job.model)
    end
    local ok, loaded = Native.call("STREAMING::HAS_MODEL_LOADED", "u64->b", job.model)
    if ok and loaded == true then
        table.clear(s.known)
        local asked, taken
        local spot = job.spot
        if thing.kind == "object" then
            stand(job)
            local there = object_at(job)
            if there ~= nil then -- the game's own
                s.known[there] = true
            end
            asked, taken = Native.call("VISE::_CREATE_OBJECT", "u64,v3,b->i32", job.model, spot.x, spot.y, spot.z, false)
        else
            for _, h in same_kind(me, thing.kind) do
                s.known[h] = true
            end
            asked, taken = Native.call(if thing.kind == "crash" then "VISE::_CREATE_VEHICLE" else "VISE::_CREATE_PED",
                "u64,v3,f32->i32", job.model, spot.x, spot.y, spot.z, spot.heading)
        end
        if asked and taken == 1 then
            go(s, "find")
            return
        elseif not asked or thing.kind == "object" or taken ~= 0 then
            forget(job.model)
            miss(s, "the game does not make it: " .. tostring(taken))
            return
        end -- 0: it is busy, once more
    end
    if s.time > LOAD_S then
        forget(job.model)
        miss(s, "the model " .. job.model .. " did not come")
    end
end

local function found(s: Set, me: string, kind: string): string?
    local job = s.jobs[s.job]
    if kind == "object" then
        local h = object_at(job)
        return if h ~= nil and not s.known[h] then h else nil
    end
    for _, h in same_kind(me, kind) do
        if not s.known[h] and Native.model(h) == job.model then
            local x, y = Native.position(h)
            if x ~= nil and y ~= nil and flat(x, y, job.spot.x, job.spot.y) <= FOUND_M then
                return h
            end
        end
    end
    return nil
end

local function settle(h: string, kind: string, spot: Spot)
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", h, true, true)
    if kind == "object" then
        return
    end
    Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", h, true) -- as with people, it can come unseen
    Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", h, spot.heading)
    if kind == "animal" then -- it lies there and bites nobody
        Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", h, true)
        Native.call("PED::SET_PED_KEEP_TASK", "h,b->", h, true)
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", h, -1)
    else
        Native.call("VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", h, true, 0, true)
        Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", h, false, true, true)
    end
end

local function find(s: Set, me: string, thing: List.Thing)
    local job = s.jobs[s.job]
    local h = found(s, me, thing.kind)
    if h ~= nil then
        table.insert(s.made, { model = job.model, entity = h })
        settle(h, thing.kind, job.spot)
        forget(job.model)
        if s.job < #s.jobs then
            s.job += 1
            go(s, "load")
        elseif thing.kind == "crash" then
            go(s, "crash")
        else
            Log.info(string.format("calls: %s at %.0f, %.0f, %.1f", thing.kind, job.spot.x, job.spot.y, job.spot.z))
            next_thing(s)
        end
    elseif s.time > FIND_S then
        forget(job.model)
        miss(s, "it was asked for and did not come")
    end
end

local function is_there(m: Made): boolean
    return Native.exists(m.entity) and Native.model(m.entity) == m.model
end

local function crash(s: Set)
    local front, back = s.made[#s.made - 1], s.made[#s.made]
    if not is_there(front) or not is_there(back) then
        miss(s, "a car is gone")
    elseif s.time <= PUSH_S then
        Native.call("VEHICLE::SET_VEHICLE_HANDBRAKE", "h,b->", front.entity, true)
        Native.call("VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", back.entity, PUSH_MS, false)
    elseif s.time >= BRAKE_S then
        Native.call("VEHICLE::SET_VEHICLE_HANDBRAKE", "h,b->", back.entity, true)
        if s.time >= CRASH_S then
            local x, y = Native.position(front.entity)
            local bx, by = Native.position(back.entity)
            Log.info(string.format("calls: crash at %.0f, %.0f, the cars are %.1f m apart", x or 0, y or 0,
                flat(x or 0, y or 0, bx or 0, by or 0)))
            next_thing(s)
        end
    end
end

-- Every tick while the call is on.
function Things.tick(s: Set, me: string, dt: number)
    if s.step == "done" then
        return
    end
    s.time += dt
    local thing = s.list[s.at]
    if s.step == "spot" then
        look_for_spot(s, me, thing, dt)
    elseif s.step == "load" then
        load(s, me, thing, dt)
    elseif s.step == "find" then
        find(s, me, thing)
    elseif s.step == "crash" then
        crash(s)
    end
end

-- The call is over. What was asked for and is not there yet is still waited for, so that nothing stays behind.
function Things.release(s: Set)
    if s.step == "load" then
        forget(s.jobs[s.job].model)
    end
    if s.step ~= "find" then
        go(s, "done")
    end
    table.insert(old, s)
end

local function remove(m: Made, me: string?)
    if not is_there(m) then
        return
    elseif me ~= nil and Native.vehicle(me) == m.entity then
        Native.let_go(m.entity) -- you drive it
    else
        Native.delete(m.entity)
    end
end

-- Every tick, on duty or not: what is left of earlier calls goes once you are far away.
function Things.tick_old(me: string?, dt: number)
    if #old == 0 or me == nil then
        return
    end
    old_check -= dt
    local clean = old_check <= 0
    if clean then
        old_check = OLD_EVERY_S
    end
    for i = #old, 1, -1 do
        local s = old[i]
        if s.step == "find" then
            s.time += dt
            local job = s.jobs[s.job]
            local h = found(s, me, s.list[s.at].kind)
            if h ~= nil then
                table.insert(s.made, { model = job.model, entity = h })
                settle(h, s.list[s.at].kind, job.spot)
            end
            if h ~= nil or s.time > FIND_S then
                forget(job.model)
                go(s, "done")
            end
        elseif clean then
            local px, py = Native.position(me)
            for j = #s.made, 1, -1 do
                local m = s.made[j]
                local x, y = nil :: number?, nil :: number?
                if is_there(m) then
                    x, y = Native.position(m.entity)
                end
                if x == nil or y == nil then
                    table.remove(s.made, j)
                elseif px ~= nil and py ~= nil and flat(x, y, px, py) > GONE_M then
                    remove(m, me)
                    table.remove(s.made, j)
                end
            end
            if #s.made == 0 then
                table.remove(old, i)
            end
        end
    end
end

-- The mod goes away: at once.
function Things.remove_all(me: string?)
    for _, s in old do
        for _, m in s.made do
            remove(m, me)
        end
    end
    table.clear(old)
end

return Things
