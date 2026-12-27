--!strict
-- The speed limit signs at the roadside. The game's own numbers are for its traffic and say 40 mph on streets whose signs say
-- 25 or 30 (seen in Nate's videos, 2026-12-25 and 26). But each sign is an object, and its model says what is written on it.
--
-- The radar looks for them around the patrol car while you drive. A sign once seen is remembered until the mod is reloaded, for
-- the street the game names where it stands: there the closest one counts.
--
-- Asking only for the closest object of a model found none in the game, not even 3 m from a sign (log and video, 2026-12-26). So
-- now all objects around are gone through, with the game's own item set, as Florinida FR does (GPL-3.0). The old way is still
-- asked too, with both values of its last argument. Which way a sign faces is only logged: nobody knows yet which way its model
-- points. To find out what else is there, the models around the car are logged a few times when it stands still.
-- Model names: Kerosene's list of objects (MIT), as it comes with VISE.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local Signs = {}

-- There may be more, for other limits: these are the ones in the list.
local MODELS: { { mph: number, model: string } } = {
    { mph = 25, model = "0x7ED1182BF834E011" }, -- vise-validate: model-hash
    { mph = 30, model = "0x9DBF2D817311CEC5" }, -- vise-validate: model-hash
    { mph = 35, model = "0xFEBC893A8F31DC9A" }, -- vise-validate: model-hash
    { mph = 40, model = "0xA85D8011DAF4D660" }, -- vise-validate: model-hash
    { mph = 40, model = "0x287D3861164B0332" }, -- vise-validate: model-hash
    { mph = 55, model = "0xECA3DE7234280686" }, -- vise-validate: model-hash
    { mph = 15, model = "0x750BD0CE0E428C1B" }, -- vise-validate: model-hash
    { mph = 10, model = "0x3E16F51249CE902F" }, -- vise-validate: model-hash
    { mph = 5, model = "0x241FA2B71C7A43A4" }, -- vise-validate: model-hash
}

local MPH: { [string]: number } = {}
for _, m in MODELS do
    MPH[m.model] = m.mph
end

local REACH_M = 40
local HEIGHT_M = 8
local COUNTS_M = 1000 -- a sign counts so far along its street
local SAME_M = 3 -- closer than this it is the same sign
local MAX = 200
local OBJECTS = 3 -- the kind of entity, for the item set
local AHEAD_M, LIST_M = 10, 22 -- the circle whose objects are gone through. Small, as a street is full of them
local PER_LOOK = 80 -- objects gone through in one look, the others in the next ones
local ASK = 2 -- models asked for in one look
local NEAR_M, APART_M, MAX_LISTS, MAX_LISTED = 12, 30, 8, 30 -- the lists in the log

type Sign = { x: number, y: number, mph: number, street: number }
local seen: { Sign } = {}

local turn, from = 0, 0
local told: { [string]: boolean } = {}
local lists: { { x: number, y: number } } = {}
local around: { [string]: number }? = nil -- models near the car, for the log

local name, crossing = buffer.create(16), buffer.create(16)

-- The name of the street there, as a number. nil: the game does not say.
function Signs.street(x: number, y: number, z: number): number?
    buffer.fill(name, 0, 0)
    local ok = Native.call("PATH::GET_STREET_NAME_AT_COORD", "v3,buf,buf->", x, y, z, name, crossing)
    local hash = buffer.readu32(name, 0)
    return if ok and hash ~= 0 then hash else nil
end

local function remember(x: number, y: number, mph: number, street: number): boolean
    for _, s in seen do
        if math.abs(s.x - x) < SAME_M and math.abs(s.y - y) < SAME_M then
            return false
        end
    end
    table.insert(seen, { x = x, y = y, mph = mph, street = street })
    if #seen > MAX then
        table.remove(seen, 1)
    end
    return true
end

-- One object of the game's: remembers it if it is a sign.
local function check(object: any, x: number, y: number, z: number, fx: number, fy: number, how: string)
    if type(object) ~= "string" or not vise.native.handle_valid(object) or not Native.exists(object) then
        return
    end
    local model = Native.model(object)
    local mph = if model ~= nil then MPH[model] else nil
    if model == nil or (mph == nil and around == nil) then
        return
    end
    local sx, sy, sz = Native.position(object)
    if sx == nil or sy == nil or sz == nil then
        return
    end
    if around ~= nil then
        local d = math.sqrt((sx - x) ^ 2 + (sy - y) ^ 2)
        if d <= NEAR_M and d < (around[model] or math.huge) then
            around[model] = d
        end
    end
    if mph == nil or math.abs(sz - z) > HEIGHT_M then
        return
    end
    local street = Signs.street(sx, sy, sz)
    if street == nil then
        if not told["street"] then
            told["street"] = true
            Log.info(string.format("signs: %d mph at %.0f, %.0f, but the game names no street there", mph, sx, sy))
        end
    elseif remember(sx, sy, mph, street) then
        local _, gx, gy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", object)
        Log.info(string.format("signs: %d mph at %.0f, %.0f, %.0f m to the right, facing %.1f, street %08X, by %s", mph, sx, sy,
            (sx - x) * fy - (sy - y) * fx, if type(gx) == "number" and type(gy) == "number" then fx * gx + fy * gy else 0,
            street, how))
    end
end

-- Goes through the game's objects around that place, all within this tick: what a list holds may be gone by the next one.
local function go_through(x: number, y: number, z: number, fx: number, fy: number)
    local ok, set = Native.call("ITEMSETS::CREATE_ITEMSET", "b->i32", true)
    if not ok or type(set) ~= "number" then
        return
    end
    local ok_v, valid = Native.call("ITEMSETS::IS_ITEMSET_VALID", "i32->b", set)
    if not ok_v or valid ~= true then
        return
    end
    Native.call("ENTITY::_GET_ENTITIES_NEAR_POINT", "v3,f32,i32,i32->i32", x + fx * AHEAD_M, y + fy * AHEAD_M, z, LIST_M, set, OBJECTS)
    local ok_s, count = Native.call("ITEMSETS::GET_ITEMSET_SIZE", "i32->i32", set)
    local size = if ok_s and type(count) == "number" then count else 0
    if from >= size then
        from = 0
    end
    local stop = math.min(from + PER_LOOK, size)
    for i = from, stop - 1 do
        local ok_i, item = Native.call("ITEMSETS::GET_INDEXED_ITEM_IN_ITEMSET", "i32,i32->i32", i, set)
        if ok_i and type(item) == "number" then
            local ok_e, object = Native.call("MISC::_GET_ENTITY_FROM_ITEM", "i32->h", item)
            if ok_e then
                check(object, x, y, z, fx, fy, "the list")
            end
        end
    end
    from = stop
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
    Log.info(string.format("signs: standing at %.0f, %.0f, around: %s", x, y, table.concat(names, ", ")))
end

-- Looks for signs around a car that faces (fx, fy). Call it a few times a second. still: the car stands.
function Signs.look(x: number, y: number, z: number, fx: number, fy: number, still: boolean)
    local last = lists[#lists]
    if still and #lists < MAX_LISTS and (last == nil or (last.x - x) ^ 2 + (last.y - y) ^ 2 > APART_M ^ 2) then
        table.insert(lists, { x = x, y = y })
        around = {}
        from = 0
    end
    go_through(x, y, z, fx, fy)
    tell_around(x, y)
    for _ = 1, ASK do
        turn = turn % #MODELS + 1
        for _, flag in { false, true } do
            local ok, object = Native.call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", x, y, z, REACH_M,
                MODELS[turn].model, 0, flag)
            if ok then
                check(object, x, y, z, fx, fy, "its model")
            end
        end
    end
end

-- What the closest sign seen on that street says. nil: none seen yet.
function Signs.limit(x: number, y: number, street: number?): number?
    local best: number?, best_d = nil, COUNTS_M * COUNTS_M
    for _, s in seen do
        if s.street == street then
            local d = (s.x - x) ^ 2 + (s.y - y) ^ 2
            if d < best_d then
                best, best_d = s.mph, d
            end
        end
    end
    return best
end

function Signs.forget()
    table.clear(seen)
    table.clear(told)
    table.clear(lists)
end

return Signs
