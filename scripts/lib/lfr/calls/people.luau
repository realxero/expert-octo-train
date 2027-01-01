--!strict
-- Puts the people of a callout next to each other near a point, once you are close, and gives them back to the game.
--
-- The game makes somebody some time after it is asked and does not say who it is: they are found by their model among the
-- people around you. That and the order of the calls are from Leonida First Responder's own suspects
-- (suspects/suspect.luau), where they worked in the game.
local Log = require("lfr/core/log")
local Ground = require("lfr/calls/ground")
local Models = require("lfr/data/people_models")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")

local People = {}

local RINGS = { 8, 15, 23, 30 } -- from the point
local TURNS = { 0, 1, -1, 2, -2, 3, -3, 4 } -- eighths of a circle, from the side you come from
-- After testing known and free ground on every ring, fill the gaps.
-- One ring per check, including when the officer is stationary.
local OFFSETS = { 0, 0.5, 0.25, -0.25, 0.125, -0.125, 0.375, -0.375 }
local FROM_ME_M, SEEN_M = 10, 28 -- never closer to you, and closer than the second one only out of your sight
local REACH_M = 45 -- the game's list of people around you ends at about 50
local NEAR_M = 60 -- you, to the point
local BESIDE_M = 2.2
local FEET_M = 0.8 -- from the ground to the middle of a body, which is where the game has it
local SAME_M = 0.5
local ASIDE_M = 0.7 -- as far may the second one be moved to a place to stand on
local SPOT_EVERY_S, SPOT_S = 0.1, 20
local LOAD_S, FIND_S, SETTLE_S = 10, 6, 0.4
local FOUND_M = 12
local OFF_M = 5 -- who stands further from their spot did not arrive

type Spot = { x: number, y: number, z: number }
export type Somebody = { slot: string, model: string, ped: string?, spot: Spot? }
export type Group = { x: number, y: number, list: { Somebody }, step: string, at: number, time: number, check: number,
    known: { [string]: boolean }, try: number, retry: number?, busy: number? }

function People.new(x: number, y: number, slots: { string }, random: () -> number): Group
    local left = table.clone(Models) :: { string }
    local list: { Somebody } = {}
    for _, slot in slots do -- everybody another model, or they could not be told apart
        local model = table.remove(left, math.min(#left, math.floor(random() * #left) + 1)) :: string
        table.insert(list, { slot = slot, model = model, ped = nil, spot = nil })
    end
    return { x = x, y = y, list = list, step = "spot", at = 1, time = 0, check = 0, known = {}, try = 0 }
end

local function go(g: Group, step: string)
    g.step, g.time = step, 0
end

local function good(x: number, y: number, street: number, px: number, py: number): Spot?
    local far = math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
    if far < FROM_ME_M or far > REACH_M then
        return nil
    end
    local z = Ground.at(x, y, street)
    if z == nil or Ground.on_road(x, y, z) or Ground.indoors(x, y, z + 1) or (far < SEEN_M and Ground.in_view(x, y, z + 1)) then
        return nil
    end
    return { x = x, y = y, z = z + FEET_M }
end

-- Next to somebody, where the game lets people stand.
local function next_to(one: Spot, street: number, px: number, py: number): Spot?
    for i = 0, 7 do
        local a = i * math.pi / 4
        local x, y = one.x + math.cos(a) * BESIDE_M, one.y + math.sin(a) * BESIDE_M
        local sx, sy = Ground.standing(x, y, street)
        if sx ~= nil and sy ~= nil and (sx - x) ^ 2 + (sy - y) ^ 2 <= ASIDE_M ^ 2 then
            local s = good(sx, sy, street, px, py)
            if s ~= nil and math.abs(s.z - one.z) <= SAME_M then
                return s
            end
        end
    end
    return nil
end

-- A place for all of them in a row. One ring at a time: first all rings with places the game knows, then any free ground.
local function find_spots(g: Group, me: string): boolean
    local px, py, pz = Native.position(me)
    if px == nil or py == nil or pz == nil then
        return false
    end
    local street = Ground.at(px, py, pz - 1) or pz - 1
    local offset = OFFSETS[g.try // (2 * #RINGS) % #OFFSETS + 1]
    local from = math.atan2(py - g.y, px - g.x) + offset * math.pi / 4
    local r, known = RINGS[g.try % #RINGS + 1], g.try % (2 * #RINGS) < #RINGS
    g.try += 1
    for _, turn in TURNS do
        local a = from + turn * math.pi / 4
        local x, y = g.x + math.cos(a) * r, g.y + math.sin(a) * r
        local spots: { Spot } = {}
        for i in g.list do
            local s: Spot? = nil
            if not known then
                s = good(x - math.sin(a) * BESIDE_M * (i - 1), y + math.cos(a) * BESIDE_M * (i - 1), street, px, py)
            elseif i == 1 then
                local sx, sy = Ground.standing(x, y, street)
                s = if sx ~= nil and sy ~= nil then good(sx, sy, street, px, py) else nil
            else
                s = next_to(spots[i - 1], street, px, py)
            end
            if s == nil or (i > 1 and math.abs(s.z - spots[1].z) > SAME_M) then
                break
            end
            table.insert(spots, s)
        end
        if #spots == #g.list then
            for i, somebody in g.list do
                somebody.spot = spots[i]
            end
            return true
        end
    end
    return false
end

local function near(ped: string, s: Spot, m: number): boolean
    local x, y, z = Native.position(ped)
    return x ~= nil and y ~= nil and z ~= nil and (x - s.x) ^ 2 + (y - s.y) ^ 2 <= m * m and math.abs(z - s.z) <= m
end

local function face(ped: string, x: number, y: number)
    local ok, heading = Native.call("MISC::GET_HEADING_FROM_VECTOR_2D", "f32,f32->f32", x, y) -- in the game's own unit
    if ok and type(heading) == "number" then
        Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", ped, heading)
    end
end

local function stay(ped: string)
    Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", ped, true)
    Native.call("PED::SET_PED_KEEP_TASK", "h,b->", ped, true)
    Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, -1)
end

local function fail(g: Group, why: string): string
    Log.info("calls: nobody is there, " .. why)
    go(g, "failed")
    return "failed"
end

local function load(g: Group, me: string, s: Somebody, spot: Spot): string?
    local ok, loaded = Native.call("STREAMING::HAS_MODEL_LOADED", "u64->b", s.model)
    if ok and loaded == true and g.time <= LOAD_S and g.time >= (g.retry or 0) then
        table.clear(g.known)
        for _, ped in Nearby.people(me) do
            g.known[ped] = true
        end
        local asked, taken = Native.call("VISE::_CREATE_PED", "u64,v3,f32->i32", s.model, spot.x, spot.y, spot.z, 0)
        if not asked or (taken ~= 0 and taken ~= 1) then
            return fail(g, "the game makes no people: " .. tostring(taken))
        elseif taken == 1 then
            if g.busy ~= nil then
                Log.info(string.format("calls: person queued after %d busy replies in %.2f s", g.busy, g.time))
            end
            g.busy, g.retry = nil, nil
            go(g, "find")
            return nil
        end
        g.busy, g.retry = (g.busy or 0) + 1, g.time + 0.25
    end
    if g.time > LOAD_S then
        return fail(g, if g.busy ~= nil then "spawn queue stayed busy" else "the model " .. s.model .. " did not come")
    end
    return nil
end

local function find(g: Group, me: string, s: Somebody, spot: Spot): string?
    for _, ped in Nearby.people(me) do
        if ped ~= me and not g.known[ped] and Native.model(ped) == s.model and near(ped, spot, FOUND_M) then
            s.ped = ped
            Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", ped, true, true)
            Native.place(ped, spot.x, spot.y, spot.z)
            -- they can come unseen
            Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", ped, true)
            Native.call("ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", ped, 255, false)
            stay(ped)
            go(g, "settle")
            return nil
        end
    end
    return if g.time > FIND_S then fail(g, "somebody was asked for and did not come") else nil
end

-- Every tick until it says "ready" or "failed". me: you.
function People.tick(g: Group, me: string, dt: number): string?
    if g.step == "ready" or g.step == "failed" then
        return g.step
    end
    g.time += dt
    g.check -= dt
    local s = g.list[g.at]
    local spot = s.spot
    if g.step == "spot" then
        local x, y = Native.position(me)
        if x == nil or y == nil or (x - g.x) ^ 2 + (y - g.y) ^ 2 > NEAR_M * NEAR_M then
            g.time = 0 -- you drove past: it goes on when you are back
        elseif g.check <= 0 then
            g.check = SPOT_EVERY_S
            if find_spots(g, me) then
                go(g, "ask")
            elseif g.time > SPOT_S then
                return fail(g, "no free ground there")
            end
        end
    elseif spot == nil then
        return fail(g, "no spot")
    elseif g.step == "ask" then
        Native.call("STREAMING::REQUEST_MODEL", "u64->", s.model)
        go(g, "load")
    elseif g.step == "load" then
        return load(g, me, s, spot)
    elseif g.step == "find" then
        return find(g, me, s, spot)
    elseif g.step == "settle" and g.time >= SETTLE_S then
        Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", s.model)
        if s.ped == nil or not near(s.ped, spot, OFF_M) then
            return fail(g, "somebody did not stay where they were put")
        elseif g.at < #g.list then
            g.at += 1
            go(g, "ask")
            return nil
        end
        local first, last = g.list[1], g.list[#g.list]
        if first ~= last and first.ped ~= nil and first.spot ~= nil then -- the two at the ends look at each other
            face(first.ped, spot.x - first.spot.x, spot.y - first.spot.y)
            face(s.ped, first.spot.x - spot.x, first.spot.y - spot.y)
        end
        Log.info(string.format("calls: %d people stand at %.0f, %.0f, %.1f", #g.list, spot.x, spot.y, spot.z))
        go(g, "ready")
        return "ready"
    end
    return nil
end

function People.of(g: Group, slot: string): string?
    for _, s in g.list do
        if s.slot == slot then
            return s.ped
        end
    end
    return nil
end

-- One of them is dead or gone. A handle can come to stand for somebody else, so the model has to fit too.
function People.lost(g: Group): boolean
    for _, s in g.list do
        local ped = s.ped
        if ped ~= nil and (not Native.same_model(ped, s.model) or Native.is_dead(ped)) then
            return true
        end
    end
    return false
end

function People.look_at(ped: string, me: string)
    Native.call("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", ped, me, -1, 0, 0, 0)
end

-- They walk on as the game likes, or run from somebody. Also in the middle of making them.
function People.release(g: Group, from: string?)
    if g.step == "load" or g.step == "find" or g.step == "settle" then
        Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", g.list[g.at].model)
    end
    for _, s in g.list do
        local ped = s.ped
        s.ped = nil
        if ped ~= nil and Native.same_model(ped, s.model) then
            Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", ped, false)
            Native.call("PED::SET_PED_KEEP_TASK", "h,b->", ped, false)
            if not Native.is_dead(ped) then
                Native.call("TASK::CLEAR_PED_TASKS", "h,b->", ped, true)
            end
            Native.let_go(ped)
            if from ~= nil and not Native.is_dead(ped) then -- as Leonida First Responder's suspects run (suspects/foot.luau)
                Native.call("TASK::TASK_FLEE_PED", "h,h,i32,u64->", ped, from, 0, 0)
            end
        end
    end
    go(g, "failed")
end

return People
