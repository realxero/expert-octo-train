--!strict
-- Where the TALK prompt goes. Over the driver it is fine in a car, but in a truck that is above the reach of somebody who
-- stands beside the cab. There it goes outside the driver's door, at the height of your chest.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local Window = {}

local TALL_M = 1.25 -- a driver who sits higher than this above the road is out of reach. In cars and SUVs it is about 1 m
local CHEST_M = 1.4
local OUT_M = 0.25 -- in front of the door
local MIN_M, MAX_M = 0.4, 1.3 -- from the driver to the door; mirrors make a truck look wider than its cab

local low, high = buffer.create(16), buffer.create(16)

-- car, driver and ground: positions; fx, fy: where the car points; half: half its width.
function Window.beside(cx: number, cy: number, dx: number, dy: number, ground: number, fx: number, fy: number, half: number): (number, number, number)
    local off = (dx - cx) * fy - (dy - cy) * fx -- how far right of the middle the driver sits
    local side = if off > 0.1 then 1 else -1
    local out = math.clamp(half - math.abs(off) + OUT_M, MIN_M, MAX_M) * side
    return dx + fy * out, dy - fx * out, ground + CHEST_M
end

-- nil: over the driver, as in any car. Also when they are not in it, and when the game does not tell enough. The car has to stand.
function Window.spot(car: string, driver: string, model: string): (number?, number?, number?)
    if Native.vehicle(driver) == nil then
        return nil, nil, nil
    end
    local cx, cy, cz = Native.position(car)
    local dx, dy, dz = Native.position(driver)
    if cx == nil or cy == nil or cz == nil or dx == nil or dy == nil or dz == nil then
        return nil, nil, nil
    end
    buffer.fill(low, 0, 0)
    buffer.fill(high, 0, 0)
    local ok = Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", model, low, high)
    local bottom, half = buffer.readf32(low, 8), buffer.readf32(high, 0)
    if not ok or bottom >= 0 or half <= 0 then
        return nil, nil, nil
    end
    local ground = cz + bottom
    local tall = dz - ground > TALL_M
    Log.info(string.format("stop: the driver sits %.1f m above the road, TALK %s", dz - ground, if tall then "at the door" else "over them"))
    if not tall then
        return nil, nil, nil
    end
    local ok_f, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", car)
    if not ok_f or type(fx) ~= "number" or type(fy) ~= "number" then
        return nil, nil, nil
    end
    return Window.beside(cx, cy, dx, dy, ground, fx, fy, half)
end

return Window
