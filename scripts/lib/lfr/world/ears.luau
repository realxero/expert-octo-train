--!strict
-- Where our own sounds are heard from: the camera, as with the game's.
local Native = require("lfr/world/native")

local Ears = {}

local CAM_ORDER = 2

-- audio: vise.audio. The answer: where the camera is, nil when the game does not say.
function Ears.listen(audio: any): (number?, number?, number?)
    local ok, x, y, z = Native.call("CAMERA::GET_FINAL_RENDERED_CAM_COORD", "->v3")
    local ok_r, _, _, heading = Native.call("CAMERA::GET_FINAL_RENDERED_CAM_ROT", "i32->v3", CAM_ORDER)
    if ok and ok_r and type(x) == "number" and type(heading) == "number" then
        audio.listener(x, y, z, heading)
        return x, y, z
    end
    return nil, nil, nil
end

return Ears
