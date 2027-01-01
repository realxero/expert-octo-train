--!strict
-- What belongs to a callout besides its people: the alligator, the two cars that bumped, a bag or another object. Made one after the
-- other once the people stand there. Field checks the result before letting the officer close the call.
--
-- As with people, the game does not say what it made: it is found again by its model, close to where it was asked for.
-- Afterwards everything stays where it is until you are far away, so nothing vanishes before your eyes.
local Log = require("lfr/core/log")
local Roads = require("lfr/backup/roads")
local Ground = require("lfr/calls/ground")
local People = require("lfr/calls/people")
local List = require("lfr/data/callout_things")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")

local Things = {}

local WAYS, A_TICK = 12, 6
local RINGS = { animal = { 6, 9, 13, 18 }, crash = { 9, 13, 18, 24, 30 } } -- from the people
local FROM_ME_M, SEEN_M, REACH_M = 10, 28, 45 -- as in calls/people
local SPOT_S, AGAIN_S = 90, 1 -- people walk by and cars drive off: it can be free a moment later
local LOAD_S, FIND_S = 10, 6
local FOUND_M = 8
local FLAT_M = 0.8 -- higher or lower than the feet of the people
local BAG_M = 0.7 -- from the feet
local BAG_FOUND_M = 0.3 -- it is made on the very spot
local RETRY_S = 0.25 -- only a zero status means the request was not queued
local FEET_M = 0.8 -- as in calls/people
-- The crash: both cars stand in one line, and the one behind gets a push into the other. So the dents are the game's own.
-- Far from you the game has no ground under a car and moves none: there one sank in halfway, and the push did nothing (Nate's
-- game, 2026-12-27). So both are held above the ground, unseen, until you are near and the ground is there. Afterwards their
-- height is checked, and what the game got wrong is put right by hand.
local AHEAD_M, BEHIND_M = 3.4, 3.9 -- from the middle of the spot to the middle of each car
local GAP_M = 2 -- between them before the push
local CRASH_NEAR_M, HOLD_S = 35, 4
local TOUCH_M = 0.6 -- closer than this they have met
local SUNK_M = 0.25 -- so far from where its wheels belong
local LONG_M, LOW_M = 2.45, 0.6 -- half a car, and from its wheels to its middle, when the game does not say
local BONNET, BOOT = 4, 5
local LINE = { 5.8, 2, -2, -6.4 } -- has to be free, along that line
local ONE = { 3.4, -0.6 } -- the same for the car in front alone
local ONE_S = 15 -- so long two are looked for before one has to do
local EVEN_M, WHEEL_M = 0.35, 0.8 -- along that line and to its sides: no bank, no slope
local CAR_FREE_M, PERSON_FREE_M = 2.2, 4
local PUSH_MS, PUSH_S, BRAKE_S, CRASH_S = 8, 0.3, 0.7, 3
local ALONE_S = 1
local GONE_M, OLD_EVERY_S = 80, 1

type Spot = { x: number, y: number, z: number, heading: number }
type Job = { model: string, spot: Spot, ground: number, low: number, front: number, back: number,
    retry: number?, busy: number?, listed: boolean?, direct: boolean?, ambiguous: boolean?, poll: number? }
type Made = { model: string, entity: string, vehicle: boolean?, staging: boolean? }
export type Set = {
    group: People.Group,
    list: { List.Thing },
    at: number, -- in list
    jobs: { Job }, -- what this thing is made of
    job: number,
    step: string, -- spot, load, find, hold, crash, done
    time: number,
    waiting: boolean?, -- a verified vehicle is outside the collision streaming radius
    pass: number,
    sweep: number?,
    try: number,
    pause: number,
    made: { Made },
    known: { [string]: boolean },
    why: { [string]: number }, -- what was wrong with the places looked at
}

local old: { Set } = {} -- of calls that are over
local old_check = 0.0

local low, high = buffer.create(16), buffer.create(16)

local function go(s: Set, step: string)
    s.step, s.time, s.waiting = step, 0, nil
end

local function next_thing(s: Set)
    s.at += 1
    s.jobs, s.job, s.pass, s.try, s.pause, s.sweep = {}, 1, 1, 0, 0, 0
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
    return { group = group, list = list, at = 1, jobs = {}, job = 1, step = "spot", time = 0, pass = 1, try = 0, pause = 0, made = {}, known = {}, why = {} }
end

local function job(model: string, x: number, y: number, ground: number, up: number, heading: number): Job
    return { model = model, spot = { x = x, y = y, z = ground + up, heading = heading }, ground = ground, low = -LOW_M, front = LONG_M, back = LONG_M }
end

local function flat(x: number, y: number, ox: number, oy: number): number
    return math.sqrt((x - ox) ^ 2 + (y - oy) ^ 2)
end

local function no(s: Set, why: string): nil
    s.why[why] = (s.why[why] or 0) + 1
    return nil
end

-- Free, level ground that somebody at the scene can see: nothing goes behind a wall.
local function free(s: Set, me: string, x: number, y: number, street: number, m: number, road: boolean): number?
    local px, py = Native.position(me)
    if px == nil or py == nil then
        return nil
    end
    local far = flat(x, y, px, py)
    if far < FROM_ME_M or far > REACH_M then
        return no(s, "you")
    end
    local z = Ground.at(x, y, street)
    if z == nil or math.abs(z - street) > FLAT_M then
        return no(s, "height")
    elseif not road and Ground.on_road(x, y, z) then
        return no(s, "road")
    elseif Ground.indoors(x, y, z + 1) then
        return no(s, "room")
    end
    for _, somebody in s.group.list do
        local spot = somebody.spot
        if spot ~= nil and flat(x, y, spot.x, spot.y) < PERSON_FREE_M then
            return no(s, "people")
        end
    end
    if Ground.taken(x, y, z + 0.5, m, me) then
        return no(s, "taken")
    end
    -- every other pass keeps out of your sight
    if s.pass % 2 == 1 and far < SEEN_M and Ground.in_view(x, y, z + 0.5) then
        return no(s, "in sight")
    end
    for _, somebody in s.group.list do
        if somebody.ped == nil or Ground.clear(somebody.ped, x, y, z + 1) then
            return z
        end
    end
    return no(s, "wall")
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
    -- Preserve the original four passes. On the next sweep try between
    -- those bearings, retaining the per-tick budget and clearance checks.
    if s.sweep == 1 then a += math.pi / WAYS end
    local x, y = x0 + math.cos(a) * ring, y0 + math.sin(a) * ring
    if thing.kind == "animal" then
        local z = free(s, me, x, y, street, 1.5, true)
        if z == nil then
            return false
        end
        s.jobs = {}
        for _, model in thing.models do -- one after the other, until one comes
            table.insert(s.jobs, job(model, x, y, z, 0.4, math.atan2(x - x0, y0 - y)))
        end
        return true
    end
    if thing.roadway then
        local road = Roads.closest(x, y, street)
        if road == nil or math.abs(road.z - street) > 3 or flat(x0, y0, road.x, road.y) > 24
            or not (math.abs(road.heading) <= 7) then return false end
        local fx, fy = -math.sin(road.heading), math.cos(road.heading)
        local z = free(s, me, road.x, road.y, street, CAR_FREE_M, true)
        if z == nil or not Ground.on_road(road.x, road.y, z) then return false end
        for _, off in { -2.4, 2.4, 5 } do
            local level = free(s, me, road.x + off * fx, road.y + off * fy, street, CAR_FREE_M, true)
            if level == nil or math.abs(z - level) > 0.55 then return false end
        end
        s.jobs = { job(thing.models[math.random(#thing.models)], road.x, road.y, z, 0.6, road.heading) }
        return true
    end
    local alone = thing.parked == true or s.time > ONE_S
    local line: { number } = if alone then ONE else LINE
    for turn = 0, 1 do -- across the view of the people, or along it
        local h = a + turn * math.pi / 2
        local fx, fy = -math.sin(h), math.cos(h)
        local z: number?, least, most = nil, math.huge, -math.huge
        for _, m in line do
            local cx, cy = x + fx * m, y + fy * m
            z = free(s, me, cx, cy, street, CAR_FREE_M, s.pass > 2)
            if z == nil then
                break
            end
            local left = Ground.at(cx + fy * WHEEL_M, cy - fx * WHEEL_M, street) or math.huge
            local right = Ground.at(cx - fy * WHEEL_M, cy + fx * WHEEL_M, street) or math.huge
            least, most = math.min(least, z, left, right), math.max(most, z, left, right)
            if most - least > EVEN_M then
                z = no(s, "slope")
                break
            end
        end
        if z ~= nil then
            local i = math.random(#thing.models)
            local other = (i + math.random(#thing.models - 1) - 1) % #thing.models + 1
            s.jobs = { job(thing.models[i], x + fx * AHEAD_M, y + fy * AHEAD_M, z, 0.6, h) }
            if not alone then
                table.insert(s.jobs, job(thing.models[other], x - fx * BEHIND_M, y - fy * BEHIND_M, z, 0.6, h))
            end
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
            local off = thing.m or BAG_M
            local x, y = spot.x + dx / m * off, spot.y + dy / m * off
            local street = spot.z - FEET_M
            s.jobs = { job(thing.models[1], x, y, Ground.at(x, y, street) or street, 0, 0) }
            return true
        end
    end
    return false
end

local function forget(model: string)
    Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", model)
end

local show: (Set) -> ()

local function miss(s: Set, why: string)
    show(s)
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
    local tries = WAYS * #(if thing.kind == "crash" then RINGS.crash else RINGS.animal)
    for _ = 1, A_TICK do
        if try_spot(s, me, thing) then
            go(s, "load")
            return
        end
        s.try += 1
        if s.try >= tries then
            s.try = 0
            s.pass += 1
            if s.pass > 4 then -- off the road and unseen, off the road, unseen, anywhere
                s.pass, s.pause, s.sweep = 1, AGAIN_S, 1 - (s.sweep or 0)
                if s.time > SPOT_S then
                    local why = {}
                    for name, n in s.why do
                        table.insert(why, name .. " " .. n)
                    end
                    miss(s, "no free ground: " .. table.concat(why, ", "))
                end
                return
            end
        end
    end
end

local function same_kind(me: string, kind: string): { string }
    return if kind == "crash" then Nearby.vehicles(me) else Nearby.people(me)
end

-- As in world/signs, use the item set sequence credited to Florinida FR
-- (GPL-3.0). Only use this fallback if the complete list was readable
-- BEFORE creation as well. Never adopt a previously present world prop.
local function listed(j: Job): { string }?
    local ok, set = Native.call("ITEMSETS::CREATE_ITEMSET", "b->i32", true)
    if not ok or type(set) ~= "number" then return nil end
    local checked, valid = Native.call("ITEMSETS::IS_ITEMSET_VALID", "i32->b", set)
    if not checked or valid ~= true then return nil end
    local p = j.spot
    local read = Native.call("ENTITY::_GET_ENTITIES_NEAR_POINT", "v3,f32,i32,i32->i32", p.x, p.y, p.z, 1.25, set, 3)
    local got, size = Native.call("ITEMSETS::GET_ITEMSET_SIZE", "i32->i32", set)
    local complete = read and got and type(size) == "number" and size >= 0 and size <= 24 and size == math.floor(size)
    local list: { string } = {}
    if complete then
        for i = 0, size - 1 do
            local indexed, item = Native.call("ITEMSETS::GET_INDEXED_ITEM_IN_ITEMSET", "i32,i32->i32", i, set)
            if not indexed or type(item) ~= "number" then complete = false; break end
            local found, h = Native.call("MISC::_GET_ENTITY_FROM_ITEM", "i32->h", item)
            if not found or type(h) ~= "string" or not vise.native.handle_valid(h) then complete = false; break end
            table.insert(list, h)
        end
    end
    Native.call("ITEMSETS::DESTROY_ITEMSET", "i32->", set)
    return if complete then list else nil
end

local function closest(j: Job, handles: { [string]: boolean }): boolean
    local ok_both = true
    for _, mission in { true, false } do
        local ok, h = Native.call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", j.spot.x, j.spot.y, j.spot.z,
            BAG_FOUND_M, j.model, 0, mission)
        if not ok then ok_both = false
        elseif type(h) == "string" and vise.native.handle_valid(h) then handles[h] = true end
    end
    return ok_both
end

local function baseline(s: Set, j: Job): boolean
    local direct = closest(j, s.known)
    local list = listed(j)
    j.listed, j.direct = list ~= nil, direct
    if list ~= nil then
        for _, h in list do s.known[h] = true end
    end
    for _, own in s.made do s.known[own.entity] = true end
    return direct or list ~= nil
end

-- A secondary lookup changes how we find it, never what qualifies. Match
-- the exact model and placement in 3D and reject a prop held by somebody.
local function object_at(s: Set, j: Job): string?
    if j.ambiguous or s.time < (j.poll or 0) then return nil end
    j.poll = s.time + 0.1
    local candidates: { [string]: boolean } = {}
    if j.direct then closest(j, candidates) end
    local list = if j.listed then listed(j) else nil
    if list ~= nil then
        for _, h in list do if not candidates[h] then candidates[h] = false end end
    end
    local match: string? = nil
    local p = j.spot
    for h in candidates do
        if s.known[h] or not Native.same_model(h, j.model) then continue end
        local x, y, z = Native.position(h)
        if x == nil or y == nil or z == nil or not ((x-p.x)^2 + (y-p.y)^2 + (z-p.z)^2 <= BAG_FOUND_M^2) then continue end
        local ok, owner = Native.call("ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", h)
        if not ok then continue end
        if type(owner) == "string" and vise.native.handle_valid(owner) then
            s.known[h] = true
            continue
        end
        if match ~= nil then
            -- Neither initially ambiguous handle becomes ours just because
            -- the other one vanished on a later poll.
            j.ambiguous = true
            return nil
        end
        match = h
    end
    if match ~= nil and not candidates[match] then Log.info("calls: object recovered by local list") end
    return match
end

local function sane(v: number, least: number, most: number): boolean
    return v == v and v >= least and v <= most
end

-- How big it is, from its middle: the lowest point, and to the front and the back. Only once the model is loaded.
local function measure(j: Job)
    buffer.fill(low, 0, 0)
    buffer.fill(high, 0, 0)
    if not Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", j.model, low, high) then
        return
    end
    local bottom, back, front = buffer.readf32(low, 8), -buffer.readf32(low, 4), buffer.readf32(high, 4)
    if sane(bottom, -1.5, 1) then
        j.low = bottom
    end
    if sane(back, 1.2, 4) and sane(front, 1.2, 4) then
        j.back, j.front = back, front
    end
end

local function load(s: Set, me: string, thing: List.Thing, dt: number)
    local j = s.jobs[s.job]
    if s.time <= dt then
        table.clear(s.known)
        Native.call("STREAMING::REQUEST_MODEL", "u64->", j.model)
    end
    local ok, loaded = Native.call("STREAMING::HAS_MODEL_LOADED", "u64->b", j.model)
    if ok and loaded == true and s.time >= (j.retry or 0) and s.time <= LOAD_S then
        local asked, taken
        local spot = j.spot
        if thing.kind == "object" then
            j.low = 0
            measure(j)
            spot.z = j.ground - j.low -- its lowest point stands on the ground, wherever its middle is
            if not baseline(s, j) then
                j.retry = s.time + RETRY_S
                return
            end
            asked, taken = Native.call("VISE::_CREATE_OBJECT", "u64,v3,b->i32", j.model, spot.x, spot.y, spot.z, false)
        else
            for _, h in same_kind(me, thing.kind) do
                s.known[h] = true
            end
            asked, taken = Native.call(if thing.kind == "crash" then "VISE::_CREATE_VEHICLE" else "VISE::_CREATE_PED",
                "u64,v3,f32->i32", j.model, spot.x, spot.y, spot.z, spot.heading)
        end
        if asked and taken == 1 then
            if j.busy ~= nil then
                Log.info(string.format("calls: %s queued after %d busy replies in %.2f s", thing.kind, j.busy, s.time))
            end
            go(s, "find")
            return
        elseif not asked or taken ~= 0 then
            forget(j.model)
            miss(s, "the game does not make it: " .. tostring(taken))
            return
        end
        -- VISE 1.2.2 body_prop (MIT): zero means all spawn slots were
        -- busy. Never repeat a queued, rejected or unreadable request.
        j.retry, j.busy = s.time + RETRY_S, (j.busy or 0) + 1
    end
    if s.time > LOAD_S then
        forget(j.model)
        if thing.kind == "animal" and s.job < #s.jobs then
            Log.info("calls: the model " .. j.model .. " did not come, trying the next")
            s.job += 1
            go(s, "load")
            return
        end
        miss(s, if j.busy ~= nil then "spawn queue stayed busy" elseif j.retry ~= nil then "no baseline"
            else "the model " .. j.model .. " did not come")
    end
end

local function found(s: Set, me: string, kind: string): string?
    local j = s.jobs[s.job]
    if kind == "object" then
        return object_at(s, j)
    end
    for _, h in same_kind(me, kind) do
        if not s.known[h] and Native.model(h) == j.model then
            local x, y = Native.position(h)
            if x ~= nil and y ~= nil and flat(x, y, j.spot.x, j.spot.y) <= FOUND_M then
                return h
            end
        end
    end
    return nil
end

local function visible(h: string, on: boolean)
    Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", h, on)
end

-- Upright, whatever it did before.
local function put(h: string, spot: Spot)
    Native.call("ENTITY::SET_ENTITY_ROTATION", "h,v3,i32,b->", h, 0, 0, spot.heading, 2, true)
    Native.place(h, spot.x, spot.y, spot.z)
    Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", h, spot.heading)
end

local function settle(s: Set, h: string, kind: string)
    local j = s.jobs[s.job]
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", h, true, true)
    if kind == "animal" then -- it lies there and bites nobody
        visible(h, true) -- as with people, it can come unseen
        Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", h, j.spot.heading)
        Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", h, true)
        Native.call("PED::SET_PED_KEEP_TASK", "h,b->", h, true)
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", h, -1)
    elseif kind == "crash" then
        Native.freeze(h, true)
        s.made[#s.made].staging = true
        visible(h, false)
        measure(j)
        j.spot.z = j.ground - j.low
        local front = s.jobs[1]
        if s.job == 2 then
            local m = front.back + j.front + GAP_M
            j.spot.x = front.spot.x + math.sin(j.spot.heading) * m
            j.spot.y = front.spot.y - math.cos(j.spot.heading) * m
        end
        put(h, j.spot)
        Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", h, false, true, true)
    end
end

local function find(s: Set, me: string, thing: List.Thing)
    local j = s.jobs[s.job]
    local h = found(s, me, thing.kind)
    if h ~= nil then
        table.insert(s.made, { model = j.model, entity = h, vehicle = thing.kind == "crash" })
        settle(s, h, thing.kind)
        forget(j.model)
        if thing.kind == "crash" then
            if s.job < #s.jobs then
                s.job += 1
                go(s, "load")
            else
                go(s, "hold")
            end
        else
            Log.info(string.format("calls: %s at %.0f, %.0f, %.1f", thing.kind, j.spot.x, j.spot.y, j.spot.z))
            next_thing(s)
        end
    elseif s.time > FIND_S then
        forget(j.model)
        miss(s, if j.ambiguous then "multiple matching objects" else "it was asked for and did not come")
    end
end

local function is_there(m: Made): boolean
    return Native.same_model(m.entity, m.model)
end

-- The held cars: nothing moves until the ground under them is there.
local function hold(s: Set, me: string)
    local px, py = Native.position(me)
    local spot = s.jobs[#s.jobs].spot
    local first = #s.made - #s.jobs + 1
    s.waiting = px ~= nil and py ~= nil and flat(px, py, spot.x, spot.y) > CRASH_NEAR_M
    if px == nil or py == nil or s.waiting then
        s.time = 0
        return
    end
    Native.call("STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", spot.x, spot.y, spot.z)
    local ready = true
    for i = first, #s.made do
        local ok, loaded = Native.call("ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY", "h->b", s.made[i].entity)
        ready = ready and ok and loaded == true
    end
    if ready or s.time > HOLD_S then
        if not ready then
            Log.info("calls: the game does not say that the ground is there")
        end
        for i = first, #s.made do
            Native.freeze(s.made[i].entity, false)
            s.made[i].staging = nil
            Native.call("PHYSICS::ACTIVATE_PHYSICS", "h->", s.made[i].entity)
        end
        go(s, "crash")
    end
end

-- Puts a car back on its wheels and keeps it there. false: it stood right.
local function lift(m: Made, j: Job): boolean
    local x, y, z = Native.position(m.entity)
    if x == nil or y == nil or z == nil then
        return false
    end
    local want = (Ground.at(x, y, j.ground) or j.ground) - j.low
    local ok, stands = Native.call("VEHICLE::IS_VEHICLE_ON_ALL_WHEELS", "h->b", m.entity)
    if math.abs(z - want) <= SUNK_M and (not ok or stands ~= false) then
        return false
    end
    Log.info(string.format("calls: a car stood %.2f m off the ground, on its wheels: %s, put right", z - want, tostring(stands)))
    put(m.entity, { x = x, y = y, z = want, heading = j.spot.heading })
    Native.call("VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", m.entity, false, 0, false)
    Native.freeze(m.entity, true)
    return true
end

-- The push did not bring them together: the one behind is put against the other, and both show it.
local function press(front: Made, back: Made, a: Job, b: Job)
    local x, y = Native.position(front.entity)
    if x == nil or y == nil then
        return
    end
    local m, h = a.back + b.front - 0.15, a.spot.heading
    local bx, by = x + math.sin(h) * m, y - math.cos(h) * m
    Native.freeze(back.entity, true)
    put(back.entity, { x = bx, y = by, z = (Ground.at(bx, by, b.ground) or b.ground) - b.low, heading = h })
    Native.call("VEHICLE::SET_VEHICLE_DOOR_BROKEN", "h,i32,b->", front.entity, BOOT, true)
    Native.call("VEHICLE::SET_VEHICLE_DOOR_BROKEN", "h,i32,b->", back.entity, BONNET, true)
end

local function apart(front: Made, back: Made, a: Job, b: Job): number
    local x, y = Native.position(front.entity)
    local bx, by = Native.position(back.entity)
    if x == nil or y == nil or bx == nil or by == nil then
        return 0
    end
    return flat(x, y, bx, by) - a.back - b.front
end

-- No room for two: the car that was hit stands there alone, with its boot off.
local function alone(s: Set)
    if s.list[s.at].parked then
        local car = s.made[#s.made]
        local fixed = lift(car, s.jobs[1])
        Native.call("VEHICLE::SET_VEHICLE_HANDBRAKE", "h,b->", car.entity, true)
        if fixed and s.list[s.at].roadway then
            -- Collision props stay posed after lift. A driver in Lane Trouble
            -- or the drive-by has to be able to take this vehicle away.
            Native.freeze(car.entity, false)
            Native.call("PHYSICS::ACTIVATE_PHYSICS", "h->", car.entity)
        end
        visible(car.entity, true)
        next_thing(s)
        return
    end
    if s.time >= ALONE_S then
        local car = s.made[#s.made]
        lift(car, s.jobs[1])
        Native.call("VEHICLE::SET_VEHICLE_DOOR_BROKEN", "h,i32,b->", car.entity, BOOT, true)
        visible(car.entity, true)
        Log.info(string.format("calls: crash at %.0f, %.0f, room for one car only", s.jobs[1].spot.x, s.jobs[1].spot.y))
        next_thing(s)
    end
end

local function crash(s: Set)
    local front, back = s.made[#s.made - 1], s.made[#s.made]
    local a, b = s.jobs[1], s.jobs[2]
    if s.time <= PUSH_S then
        Native.call("VEHICLE::SET_VEHICLE_HANDBRAKE", "h,b->", front.entity, true)
        Native.call("VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", back.entity, PUSH_MS, false)
    elseif s.time >= BRAKE_S then
        Native.call("VEHICLE::SET_VEHICLE_HANDBRAKE", "h,b->", back.entity, true)
        if s.time >= CRASH_S then
            local gap = apart(front, back, a, b)
            local pushed = gap <= TOUCH_M
            lift(front, a)
            if pushed then
                lift(back, b)
            else
                press(front, back, a, b)
            end
            visible(front.entity, true)
            visible(back.entity, true)
            Log.info(string.format("calls: crash at %.0f, %.0f, %.1f m between the cars, %s", a.spot.x, a.spot.y, gap,
                if pushed then "by the push" else "put together by hand"))
            next_thing(s)
        end
    end
end

-- Cars that nobody has seen yet are shown, whatever became of the crash.
function show(s: Set)
    local thing = s.list[s.at]
    if thing ~= nil and thing.kind == "crash" then
        for _, m in s.made do
            if m.vehicle and is_there(m) then
                -- Aborted before the collision started, or delivered only
                -- after cancellation. Undo our staging freeze, never launch
                -- a crash or disturb a vehicle already in normal service.
                if m.staging then
                    Native.call("VEHICLE::SET_VEHICLE_HANDBRAKE", "h,b->", m.entity, true)
                    Native.freeze(m.entity, false)
                    m.staging = nil
                end
                visible(m.entity, true)
            end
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
    elseif s.step == "hold" or s.step == "crash" then
        if not is_there(s.made[#s.made - #s.jobs + 1]) or not is_there(s.made[#s.made]) then
            miss(s, "a car is gone")
        elseif s.step == "hold" then
            hold(s, me)
        elseif #s.jobs == 1 then
            alone(s)
        else
            crash(s)
        end
    end
end

-- The call is over. What was asked for and is not there yet is still waited for, so that nothing stays behind.
function Things.release(s: Set)
    if s.step == "load" then
        forget(s.jobs[s.job].model)
    end
    show(s)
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
        if m.vehicle then
            for seat = -1, 3 do
                if Native.in_seat(m.entity, seat) ~= nil then
                    Native.let_go(m.entity)
                    return
                end
            end
        end
        if not m.vehicle then
            local ok, parent = Native.call("ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", m.entity)
            if ok and type(parent) == "string" and vise.native.handle_valid(parent) then
                Native.let_go(m.entity)
                return
            end
        end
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
            local j = s.jobs[s.job]
            local h = found(s, me, s.list[s.at].kind)
            if h ~= nil then
                table.insert(s.made, { model = j.model, entity = h, vehicle = s.list[s.at].kind == "crash" })
                settle(s, h, s.list[s.at].kind)
                show(s)
            end
            if h ~= nil or s.time > FIND_S then
                forget(j.model)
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
