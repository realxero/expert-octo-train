--!strict
-- What the ground around a callout is like. How a spot at street level is found (never on the roof above) is from Leonida
-- First Responder's own suspects (suspects/suspect.luau), where it worked in the game.
local Native = require("lfr/world/native")

local Ground = {}

local LEVEL_M = 2

local ground, normal = buffer.create(16), buffer.create(32)
local view_x, view_y = buffer.create(16), buffer.create(16)

-- The ground a little above or below the street, looked for from just above it.
function Ground.at(x: number, y: number, street: number): number?
    buffer.fill(ground, 0, 0)
    local ok, hit = Native.call("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, street + 1.1, ground, normal)
    local z = buffer.readf32(ground, 0)
    return if ok and hit == true and z == z and math.abs(z - street) <= LEVEL_M then z else nil
end

function Ground.on_road(x: number, y: number, z: number): boolean
    local ok, road = Native.call("PATH::IS_POINT_ON_ROAD", "v3->b", x, y, z)
    return not ok or road ~= false
end

function Ground.in_view(x: number, y: number, z: number): boolean
    local ok, seen = Native.call("GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "v3,buf,buf->b", x, y, z, view_x, view_y)
    if not ok or seen ~= true then
        return false
    end
    local sx, sy = buffer.readf32(view_x, 0), buffer.readf32(view_y, 0)
    return sx >= 0 and sx <= 1 and sy >= 0 and sy <= 1
end

-- A car or a person stands there. The cells are from Leonida First Responder (renforts/backup.luau).
function Ground.taken(x: number, y: number, z: number, m: number, me: string): boolean
    local ok, taken = Native.call("MISC::IS_POSITION_OCCUPIED", "v3,f32,b,b,b,b,b,h,b->b", x, y, z, m, false, true, true, false, false, me, false)
    return ok and taken == true
end

-- No wall between somebody and that point.
function Ground.clear(from: string, x: number, y: number, z: number): boolean
    local ok, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD", "h,v3,b,b->b", from, x, y, z, true, false)
    return not ok or clear ~= false
end

return Ground
