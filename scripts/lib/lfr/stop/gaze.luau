--!strict
-- The driver you stopped looks at you while you are near, at the window and outside, not straight ahead.
local Log = require("lfr/core/log")
local Faces = require("lfr/world/faces")

local Gaze = {}

local NEAR_M = 12
local AGAIN_S = 2.5 -- before the look is over

local who: string? = nil -- looks at you
local wait = 0.0

-- They look where they like again.
function Gaze.drop()
    if who ~= nil then
        Faces.look_away(who)
        who = nil
    end
end

-- Every tick. free: nothing else has their head, a sobriety test for one.
function Gaze.tick(ped: string, me: string, far: number?, free: boolean, dt: number)
    if not free or far == nil or far > NEAR_M then
        Gaze.drop()
        return
    end
    wait -= dt
    if who == ped and wait > 0 then
        return
    end
    local ok = Faces.look(ped, me)
    if who ~= ped then
        Log.info(string.format("stop: the driver looks at you from %.0f m: %s", far, tostring(ok)))
    end
    who, wait = ped, AGAIN_S
end

return Gaze
