--!strict
-- The light bar's red and blue on the road and the houses around, as VIbrant does it: a coloured lamp on either side of
-- the car, in turns. The game's own flashes are quicker than anything a script can follow, so the two are not in step.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")

local Glow: Types.Module = { name = "glow" }

local TURN_S = 0.33
local SIDE_M, BACK_M, UP_M = 2.4, 3.5, 1.9
local RANGE_M, STRENGTH = 28, 6
local RED, BLUE, YELLOW = { 255, 18, 12 }, { 12, 18, 255 }, { 255, 130, 0 }

local clock = 0.0

local function lamp(car: string, right: number, ahead: number, color: { number })
    local ok, x, y, z = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", car, right, ahead, UP_M)
    if ok and type(x) == "number" and (x ~= 0 or y ~= 0) then
        Native.call("GRAPHICS::DRAW_LIGHT_WITH_RANGE", "v3,i32,i32,i32,f32,f32->", x, y, z, color[1], color[2], color[3], RANGE_M,
            STRENGTH)
    end
end

function Glow.tick(dt: number)
    clock += dt
    local lights = State.now.lights
    local car = lights.car
    if not lights.flashing or car == nil or not Settings.get("glow") or not Native.exists(car) then
        return
    end
    local first = clock % (TURN_S * 2) < TURN_S
    if lights.yellow > 0 then -- 1 left, 2 right, 3 both
        if first then
            lamp(car, if lights.yellow == 1 then -SIDE_M elseif lights.yellow == 2 then SIDE_M else 0, -BACK_M, YELLOW)
        end
    else
        lamp(car, if first then -SIDE_M else SIDE_M, 0, if first then RED else BLUE)
    end
end

return Glow
