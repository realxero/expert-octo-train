--!strict
-- The speed limit signs at the roadside. The game's own numbers are for its traffic and say 40 mph on streets whose signs say
-- 25 or 30 (seen in Nate's video, 2026-12-25). But each sign is an object, and its model says what is written on it.
--
-- The radar looks for them around the patrol car while you drive. A sign once seen is remembered until the mod is reloaded, for
-- its street: there the closest one counts. Which way a sign faces is not told apart, as both directions mostly have the same
-- limit; one that stands across, for a side street, is left out.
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

local REACH_M = 40
local ASIDE_M, HEIGHT_M = 20, 8
local SAME_WAY = 0.7 -- cosine
local COUNTS_M = 1000 -- a sign counts so far along its street
local SAME_M = 3 -- closer than this it is the same sign
local MAX = 200

type Sign = { x: number, y: number, mph: number, street: number }
local seen: { Sign } = {}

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

-- Looks for signs around a car on that street which faces (fx, fy).
function Signs.look(x: number, y: number, z: number, fx: number, fy: number, street: number)
    for _, m in MODELS do
        local ok, sign = Native.call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", x, y, z, REACH_M, m.model, 0,
            false)
        if not ok then
            return
        elseif type(sign) ~= "string" or not vise.native.handle_valid(sign) or not Native.exists(sign)
            or Native.model(sign) ~= m.model then
            continue
        end
        local sx, sy, sz = Native.position(sign)
        local ok_f, gx, gy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", sign)
        if sx == nil or sy == nil or sz == nil or not ok_f or type(gx) ~= "number" or type(gy) ~= "number" then
            continue
        end
        local right, along = (sx - x) * fy - (sy - y) * fx, fx * gx + fy * gy
        if math.abs(right) <= ASIDE_M and math.abs(sz - z) <= HEIGHT_M and math.abs(along) >= SAME_WAY
            and remember(sx, sy, m.mph, street) then
            Log.info(string.format("signs: %d mph at %.0f, %.0f, %.0f m to the right, facing %.1f, street %08X", m.mph, sx, sy,
                right, along, street))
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
end

return Signs
