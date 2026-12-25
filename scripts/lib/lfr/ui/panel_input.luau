--!strict
-- The buttons of our own menu: arrows, Enter and Backspace, or the D-pad, A and B. And keeping the game off its own
-- controls meanwhile. Never the left stick: it steers the car, which may be moving.
local Native = require("lfr/world/native")

local Input = {}

Input.ACTIONS = { "up", "down", "left", "right", "select", "back" }

-- VISE's keyboard mapper turns these keys into the same pad buttons a moment later, so both count as one press.
local KEYS: { [string]: string } = { up = "UP", down = "DOWN", left = "LEFT", right = "RIGHT", select = "RETURN", back = "BACK" }
local PAD: { [string]: string } = { up = "DPAD_UP", down = "DPAD_DOWN", left = "DPAD_LEFT", right = "DPAD_RIGHT", select = "A", back = "B" }
local REPEATS: { [string]: boolean } = { up = true, down = true, left = true, right = true }
local FIRST_S, NEXT_S = 0.38, 0.085

-- What VISE's own UI kit switches off while a menu is open (scripts/lib/ui_kit_game.luau in VISE 0.9.10, MIT), with the
-- same arguments. Gas, brake and steering are not in it: a moving car stays yours.
local BLOCK: { number } = {
    0x4CF871D0, -- phone
    0x0F39B3D4, -- radar mode
    0x972F8D1E, -- character wheel
    0xE8342FF2, -- multiplayer info
    0x580C4473, -- HUD special
    0xF1301666, -- headlights
    0xAC4BD4F1, -- wheel menu
    0xD9D0E1C0, -- jump
    0x8FFC75D6, -- sprint
    0xCEFD9220, -- enter vehicle
    0x07CE1E61, -- attack
    0xF84FA74F, -- aim
    0xB2F377E8, -- melee
    0xE30CD707, -- reload
    0xDE794E3E, -- cover
    0xDB096B85, -- duck
    0x06052D11, -- dive
    0x7DCA9C75, -- talk
    0xB73BCA77, -- context
    0xF19BE385, -- second context
    0x9469BE68, -- draw weapon
    0xCEE12B50, -- special ability
    0xD0842EDF, -- next weapon
    0xF78D7337, -- previous weapon
    0x7F8D09B8, -- next camera
    0x9959A6F0, -- look behind
    0xF8982F00, -- lock on
    0xF63A17F9, 0x26A18F47, 0x09A92B8B, -- lock-on options
    0xF6BB7378, 0x424BD2D2, -- interact
    0xFEFAB9B4, -- leave the vehicle
    0x63A0D258, -- horn
    0x65D24C98, -- handbrake
    0x22E0F7E7, 0x9785CE13, -- radio
    0x889A626F, -- vehicle weapon
    0x4D8FB4C1, 0xFDA83190, -- walk
}

local held: { [string]: number } = {} -- seconds until it counts again

-- For one tick. False when the game did not take it: then no menu may open.
function Input.block(): boolean
    local all = true
    for _, control in BLOCK do
        local ok = Native.call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, control, false)
        all = all and ok
    end
    return all
end

local function is_down(action: string, pad: boolean): boolean
    return vise.input.is_down(KEYS[action]) or (pad and vise.input.pad_is_down(PAD[action]))
end

-- What is down now does nothing until it is let go: it opened the menu.
function Input.settle()
    table.clear(held)
    local pad = vise.input.pad_connected()
    for _, action in Input.ACTIONS do
        if is_down(action, pad) then
            held[action] = math.huge
        end
    end
end

-- The actions of this tick, a held direction again and again.
function Input.poll(dt: number): { string }
    local pressed = {}
    local pad = vise.input.pad_connected()
    for _, action in Input.ACTIONS do
        local left = held[action]
        if not is_down(action, pad) then
            held[action] = nil
        elseif left == nil then
            held[action] = if REPEATS[action] then FIRST_S else math.huge
            table.insert(pressed, action)
        else
            left -= dt
            if left <= 0 then
                left = NEXT_S
                table.insert(pressed, action)
            end
            held[action] = left
        end
    end
    return pressed
end

function Input.any_held(): boolean
    return next(held) ~= nil
end

return Input
