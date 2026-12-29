--!strict
-- The speed limit signs at the roadside. The game's own numbers are for its traffic and say 40 mph on streets whose signs say
-- 25 or 30 (seen in Nate's videos, 2026-12-25 and 26). But each sign is an object, and its model says what is written on it.
--
-- The radar looks for them around the patrol car while you drive, by going through all objects there with the game's own item
-- set, as Florinida FR does (GPL-3.0). That found 26 signs in one session (log, 2026-12-27); asking for the closest object of a
-- model found none. A sign seems to point along the way of those it is for: 18 pointed the car's way, and of the 8 others 6
-- stood on its left (same log).
--
-- Going through them costs four calls into the game for each object, up to 256 of them, which was more than all the rest of LFR
-- together (counted offline, 2026-12-29). So one place is gone through once, then again only when the car is somewhere else or
-- after a while, and what turned out to be no sign is not asked again.
--
-- A sign is remembered until the mod is reloaded, for the street the game names where it stands, or for yours if it stands right
-- at your road. Highways have no name, and signs there count too: `beside` needs none.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local Signs = {}

-- The names in Kerosene's list of objects (MIT, comes with VISE) are 05, 10, 15, 25, 30, 35, 40 and 55, with _01a and one _01b.
-- The game knows a model by a number made from its name, so names that do not exist do no harm: they match nothing.
local MPH: { [string]: number } = {}
for mph = 5, 80, 5 do
    for number = 1, 3 do
        for _, letter in { "a", "b", "c" } do
            MPH["0x" .. string.upper(string.sub(vise.mm3_64(string.format("prop_am_sign_reg_speed_%02d_%02d%s", mph, number, letter)), 3))] = mph
        end
    end
end

local HEIGHT_M = 8
local SAME_WAY = 0.7 -- cosine
local BESIDE_M, WIDE_M = 10, 22 -- so far to the side a sign is surely for your road, or may be
local REACHED_M, BEHIND_M = 6, 15 -- a sign counts from this close ahead of you
local COUNTS_M = 2500 -- so far along its street
local AHEAD_COST, OTHER_WAY_COST = 2500, 5000
local SAME_M = 3 -- closer than this it is the same sign
local MAX = 200
local OBJECTS = 3 -- the kind of entity, for the item set
local AHEAD_M, LIST_M = 10, 22 -- the circle whose objects are gone through. Small, as a street is full of them
local PER_LOOK = 120 -- objects gone through in one look, the others in the next ones
local STEP_M = 15 -- the next circle is this far from the last one: they overlap, so each sign at your road is in at least one
local REST = 20 -- looks before the same place is gone through again: objects come and go
local MAX_PLAIN = 4000 -- so many objects are remembered as no signs
local CAR_M, NEAR_M, APART_M, MAX_LISTS, MAX_LISTED, PER_LINE = 3.5, 12, 30, 8, 40, 7 -- the lists in the log

type Sign = { x: number, y: number, z: number, fx: number, fy: number, mph: number, street: number? }
local seen: { Sign } = {}

type Round = { x: number, y: number, z: number, from: number, done: boolean, looks: number } -- one circle, and how far we are in it
local round: Round? = nil
local plain: { [string]: boolean } = {} -- objects that are no signs
local plain_count = 0
local told: { [string]: boolean } = {}
local lists: { { x: number, y: number } } = {}
local around: { [string]: number }? = nil -- models near the car, for the log

local name, crossing = buffer.create(16), buffer.create(16)

-- The name of the street there, as a number. nil: it has none, like a highway, or the game does not say.
function Signs.street(x: number, y: number, z: number): number?
    buffer.fill(name, 0, 0)
    local ok = Native.call("PATH::GET_STREET_NAME_AT_COORD", "v3,buf,buf->", x, y, z, name, crossing)
    local hash = buffer.readu32(name, 0)
    return if ok and hash ~= 0 then hash else nil
end

local function known(x: number, y: number): boolean
    for _, s in seen do
        if math.abs(s.x - x) < SAME_M and math.abs(s.y - y) < SAME_M then
            return true
        end
    end
    return false
end

-- How far the sign is ahead of (x, y), how far to the right, and whether it is for those who drive along (fx, fy).
local function place(s: Sign, x: number, y: number, fx: number, fy: number): (number, number, boolean)
    local dx, dy = s.x - x, s.y - y
    return dx * fx + dy * fy, dx * fy - dy * fx, fx * s.fx + fy * s.fy >= SAME_WAY
end

-- One object of the game's: remembers it if it is a sign.
local function check(object: any, x: number, y: number, z: number, fx: number, fy: number, mine: number?)
    if type(object) ~= "string" or (around == nil and plain[object]) or not vise.native.handle_valid(object) or not Native.exists(object) then
        return
    end
    local model = Native.model(object)
    local mph = if model ~= nil then MPH[model] else nil
    if model ~= nil and mph == nil and not plain[object] then
        if plain_count >= MAX_PLAIN then
            table.clear(plain)
            plain_count = 0
        end
        plain[object] = true
        plain_count += 1
    end
    if model == nil or (mph == nil and around == nil) then
        return
    end
    local sx, sy, sz = Native.position(object)
    if sx == nil or sy == nil or sz == nil then
        return
    end
    if around ~= nil then
        local d = math.sqrt((sx - x) ^ 2 + (sy - y) ^ 2)
        if d >= CAR_M and d <= NEAR_M and d < (around[model] or math.huge) then
            around[model] = d
        end
    end
    if mph == nil or math.abs(sz - z) > HEIGHT_M or known(sx, sy) then
        return
    end
    local ok, gx, gy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", object)
    if not ok or type(gx) ~= "number" or type(gy) ~= "number" then
        return
    end
    local sign: Sign = { x = sx, y = sy, z = sz, fx = gx, fy = gy, mph = mph, street = Signs.street(sx, sy, sz) }
    local ahead, right, for_you = place(sign, x, y, fx, fy)
    if mine ~= nil and for_you and math.abs(right) <= BESIDE_M then
        sign.street = mine -- at a corner the game may name the other street
    end
    table.insert(seen, sign)
    if #seen > MAX then
        table.remove(seen, 1)
    end
    Log.info(string.format("signs: %d mph at %.0f, %.0f, %.0f m ahead, %.0f m to the right, facing %.1f, street %08X, you on %08X", mph,
        sx, sy, ahead, right, fx * gx + fy * gy, sign.street or 0, mine or 0))
end

-- The circle to go through now: the one that is not done yet, or a new one. nil: nothing new here.
local function next_round(x: number, y: number, z: number): Round?
    local r = round
    if r ~= nil then
        r.looks += 1
        local far = (r.x - x) ^ 2 + (r.y - y) ^ 2
        if not r.done and far < (LIST_M * 2) ^ 2 then
            return r -- to its end where it began, or objects would be left out
        elseif r.done and r.looks < REST and far < STEP_M ^ 2 and math.abs(r.z - z) < HEIGHT_M then
            return nil
        end
    end
    local new: Round = { x = x, y = y, z = z, from = 0, done = false, looks = 0 }
    round = new
    return new
end

-- Goes through the game's objects around that place, all within this tick: what a list holds may be gone by the next one.
local function go_through(x: number, y: number, z: number, fx: number, fy: number, mine: number?)
    local r = next_round(x + fx * AHEAD_M, y + fy * AHEAD_M, z)
    if r == nil then
        return
    end
    local ok, set = Native.call("ITEMSETS::CREATE_ITEMSET", "b->i32", true)
    if not ok or type(set) ~= "number" then
        return
    end
    local ok_v, valid = Native.call("ITEMSETS::IS_ITEMSET_VALID", "i32->b", set)
    if not ok_v or valid ~= true then
        return
    end
    Native.call("ENTITY::_GET_ENTITIES_NEAR_POINT", "v3,f32,i32,i32->i32", r.x, r.y, r.z, LIST_M, set, OBJECTS)
    local ok_s, count = Native.call("ITEMSETS::GET_ITEMSET_SIZE", "i32->i32", set)
    local size = if ok_s and type(count) == "number" then count else 0
    local stop = math.min(r.from + PER_LOOK, size)
    for i = r.from, stop - 1 do
        local ok_i, item = Native.call("ITEMSETS::GET_INDEXED_ITEM_IN_ITEMSET", "i32,i32->i32", i, set)
        if ok_i and type(item) == "number" then
            local ok_e, object = Native.call("MISC::_GET_ENTITY_FROM_ITEM", "i32->h", item)
            if ok_e then
                check(object, x, y, z, fx, fy, mine)
            end
        end
    end
    r.from, r.done = stop, stop >= size
    Native.call("ITEMSETS::DESTROY_ITEMSET", "i32->", set)
    local key = if size > 0 then "some" else "none"
    if not told[key] then
        told[key] = true
        Log.info(string.format("signs: the game lists %d objects near %.0f, %.0f", size, x, y))
    end
end

local function tell_around(x: number, y: number)
    if around == nil then
        return
    end
    local names: { string } = {}
    for model, d in around do
        if #names < MAX_LISTED then
            table.insert(names, string.format("%s %.0f m", model, d))
        end
    end
    around = nil
    table.sort(names)
    for i = 1, math.max(#names, 1), PER_LINE do -- VISE cuts a line at 256 letters
        Log.info(string.format("signs: around %.0f, %.0f: %s", x, y, table.concat(names, ", ", i, math.min(i + PER_LINE - 1, #names))))
    end
end

-- Looks for signs around a car that faces (fx, fy). street: the one it is on, nil when that is not sure. Call it a few times a second. still: the car stands.
function Signs.look(x: number, y: number, z: number, fx: number, fy: number, street: number?, still: boolean)
    local last = lists[#lists]
    if still and #lists < MAX_LISTS and (last == nil or (last.x - x) ^ 2 + (last.y - y) ^ 2 > APART_M ^ 2) then
        table.insert(lists, { x = x, y = y })
        around = {}
        round = nil
    end
    go_through(x, y, z, fx, fy, street)
    tell_around(x, y)
end

-- The sign you are just passing on that street. nil: none.
function Signs.beside(x: number, y: number, z: number, fx: number, fy: number, street: number?): number?
    local best: number?, best_d = nil, math.huge
    for _, s in seen do
        local ahead, right, for_you = place(s, x, y, fx, fy)
        local aside = math.abs(right)
        if for_you and ahead <= REACHED_M and ahead >= -BEHIND_M and math.abs(s.z - z) <= HEIGHT_M and aside < best_d
            and (aside <= BESIDE_M or (aside <= WIDE_M and s.street == street)) then
            best, best_d = s.mph, aside
        end
    end
    return best
end

-- What the signs seen on that street say for who drives there along (fx, fy): the closest one behind them, else one further on,
-- else one for the other direction. nil: none seen yet, or the street has no name.
function Signs.limit(x: number, y: number, fx: number, fy: number, street: number?): number?
    if street == nil then
        return nil
    end
    local best: number?, best_cost = nil, math.huge
    for _, s in seen do
        local d = math.sqrt((s.x - x) ^ 2 + (s.y - y) ^ 2)
        if s.street == street and d <= COUNTS_M then
            local ahead, _, for_you = place(s, x, y, fx, fy)
            local cost = d + (if ahead > REACHED_M then AHEAD_COST else 0) + (if for_you then 0 else OTHER_WAY_COST)
            if cost < best_cost then
                best, best_cost = s.mph, cost
            end
        end
    end
    return best
end

function Signs.forget()
    table.clear(seen)
    table.clear(told)
    table.clear(lists)
    table.clear(plain)
    around, round, plain_count = nil, nil, 0
end

return Signs
