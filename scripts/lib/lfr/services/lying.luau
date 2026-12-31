--!strict
-- The nearby list may miss casualties. Refusals were seen in game, the reason is unconfirmed.
-- The two-way ground sweep is adapted from
-- Florinida FR by ItsMK1 (GPL-3.0, patrol/casualty-query.hpp): the ground is swept in strips, once from each side.
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local Nearby = require("lfr/world/nearby")

local Lying = {}

local STRIPS, STRIP_M, WIDE_M, REACH_M = 9, 2.15, 1.18, 10
-- Keep the short passes for bodies hidden behind other people. Then cover the
-- full radius in batches, sharing the same origin even if the officer walks.
local RADIUS, HALF, BATCH = 40, 19, 10
local PASSES = 2 + 2 * math.ceil((2 * HALF + 1) / BATCH)
local cars: { string } = {}
local cx, cy, cz = 0, 0, 0
local started, refused, expired, seated = 0, 0, 0, 0
local LOW_M = 0.55 -- so far below the middle of your body
local PEOPLE, OPTIONS = 12, 7 -- people who stand and who fell
local WAITS, HIT = 1, 2
local MAX_TICKS = 6 -- for an answer
local KEEP_S = 180

local seen: { [string]: number } = {} -- handle -> when
local pending: { number } = {}
local round, ticks = 0, 0 -- round 0: nothing goes on
local hit, point, normal, entity = buffer.create(16), buffer.create(32), buffer.create(32), buffer.create(16)

local function launch(me: string)
    table.clear(pending)
    ticks = 0
    local x, y, z = cx, cy, cz
    local way = if round % 2 == 1 then 1 else -1
    local inner = round <= 2
    local reach = if inner then REACH_M else RADIUS
    local first = if inner then -4 else -HALF + math.floor((round - 3) / 2) * BATCH
    local last = if inner then first + STRIPS - 1 else math.min(HALF, first + BATCH - 1)
    for i = first, last do
        local dx = i * (if inner then STRIP_M else 2.1)
        local dy = math.sqrt(reach ^ 2 - math.max(0, math.abs(dx) - WIDE_M) ^ 2) * way
        local ok, id = Native.call("SHAPETEST::START_SHAPE_TEST_CAPSULE", "v3,v3,f32,i32,h,i32->i32", x + dx, y + dy, z - LOW_M,
            x + dx, y - dy, z - LOW_M, WIDE_M, PEOPLE, me, OPTIONS)
        if ok and type(id) == "number" and id ~= 0 then
            table.insert(pending, id)
        else
            refused += 1
        end
    end
    -- Only at request time. A stopped car can be outside the tow search.
    for i = (round - 1) * 4 + 1, math.min(round * 4, #cars) do
        local car = cars[i]
        if not Native.exists(car) then continue end
        local ok, speed = Native.call("ENTITY::GET_ENTITY_SPEED", "h->f32", car)
        if not ok or type(speed) ~= "number" or speed >= 1 then continue end
        for seat = -1, 3 do
            local ped = Native.in_seat(car, seat)
            if ped ~= nil and ped ~= me then
                seen[ped] = State.now.clock
                seated += 1
            end
        end
    end
end

function Lying.start(me: string)
    table.clear(seen)
    started, refused, expired, seated = State.now.clock, 0, 0, 0
    local x, y, z = Native.position(me)
    if x == nil or y == nil or z == nil then
        round = PASSES
        return
    end
    cx, cy, cz = x, y, z
    cars = Nearby.vehicles(me)
    round = 1
    launch(me)
end

function Lying.stop()
    round = 0
    cars = {}
    table.clear(pending)
end

-- Every tick after start. True once, when it is known who lies there.
function Lying.tick(me: string): boolean
    if round == 0 then
        return false
    end
    ticks += 1
    for i = #pending, 1, -1 do
        for _, b in { hit, point, normal, entity } do
            buffer.fill(b, 0, 0)
        end
        local ok, state = Native.call("SHAPETEST::GET_SHAPE_TEST_RESULT", "i32,buf,buf,buf,buf,b->i32", pending[i], hit, point, normal, entity, false)
        if ok and state == WAITS then
            continue
        end
        table.remove(pending, i)
        local h = buffer.readstring(entity, 0, 16)
        if ok and state == HIT and buffer.readu8(hit, 0) ~= 0 and h ~= me and vise.native.handle_valid(h) and Native.exists(h) then
            local ok_p, ped = Native.call("ENTITY::IS_ENTITY_A_PED", "h->b", h)
            if ok_p and ped == true then
                seen[h] = State.now.clock
            end
        end
    end
    if #pending > 0 and ticks < MAX_TICKS then
        return false
    end
    expired += #pending
    if round < PASSES then
        round += 1
        launch(me)
        return false
    end
    Log.info(string.format("services: search %.2fs, %d cars, %d seated, %d probes refused, %d timed out",
        State.now.clock - started, #cars, seated, refused, expired))
    Lying.stop()
    return true
end

-- Everybody found so far who is still there.
function Lying.known(): { string }
    local list: { string } = {}
    for h, since in seen do
        if State.now.clock - since > KEEP_S or not Native.exists(h) then
            seen[h] = nil
        else
            table.insert(list, h)
        end
    end
    return list
end

-- For the log, when nobody could be helped: what the game says about those around you.
function Lying.report(peds: { string })
    for i = 1, math.min(#peds, 5) do
        local ped = peds[i]
        local x, y = Native.position(ped)
        local _, dead = Native.call("ENTITY::IS_ENTITY_DEAD", "h->b", ped)
        local _, down = Native.call("PED::IS_PED_FATALLY_INJURED", "h->b", ped)
        local _, now = Native.call("ENTITY::GET_ENTITY_HEALTH", "h->i32", ped)
        local _, most = Native.call("ENTITY::GET_ENTITY_MAX_HEALTH", "h,b->i32", ped, false)
        Log.info(string.format("services: found %s at %.0f, %.0f, dead %s, dying %s, down %s, health %s of %s", tostring(Native.model(ped)), x or 0, y or 0,
            tostring(dead), tostring(Native.is_dead(ped)), tostring(down), tostring(now), tostring(most)))
    end
end

return Lying
