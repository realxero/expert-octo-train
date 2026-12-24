--!strict
-- Which device the player used last, so hints name the right button. Sets state.pad.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")

local Device: Types.Module = { name = "device" }

local PAD = { "A", "B", "X", "Y", "LB", "RB", "LT", "RT", "L3", "R3", "DPAD_UP", "DPAD_DOWN", "DPAD_LEFT", "DPAD_RIGHT" }
-- mouse buttons, then the keys a player drives and walks with; enough to tell the devices apart
local KEYS = { "LMB", "RMB", "W", "A", "S", "D", "SPACE", "SHIFT", "CTRL", "ALT", "TAB", "ENTER", "E", "F", "R", "Q" }

function Device.tick(_dt: number)
    if not vise.input.pad_connected() then
        State.now.pad = false
        return
    end
    for _, key in KEYS do
        if vise.input.is_down(key) then
            State.now.pad = false
            return
        end
    end
    -- left stick only: some controller tools turn mouse movement into the right stick
    if math.abs(vise.input.pad_axis("LX")) > 0.5 or math.abs(vise.input.pad_axis("LY")) > 0.5 then
        State.now.pad = true
        return
    end
    for _, button in PAD do
        if vise.input.pad_is_down(button) then
            State.now.pad = true
            return
        end
    end
end

return Device
