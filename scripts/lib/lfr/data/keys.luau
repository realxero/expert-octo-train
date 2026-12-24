--!strict
-- Every key and controller combination of the mod, in one table. A test fails when two of them collide.
--
-- key  modifiers and one key: "Alt+P". The modifiers must match exactly, so "Q" does not fire on Shift+Q.
-- pad  "LB+DPAD_UP"       fires when the D-pad goes down while LB is held
--      "DPAD_RIGHT"       a tap: fires on release, before the hold time is up
--      "hold DPAD_RIGHT"  fires once after the hold time
-- ready = false reserves a combination for a feature that comes in a later step. Nothing listens to it yet.
-- Each id needs a line key.<id> in text/en.
--
-- Most combinations are the ones from the old mod, so your hands do not have to relearn them.
local Types = require("lfr/core/types")

local list: { Types.Binding } = {
    -- step 1
    -- Not D-pad Right: the game opens its own Jason & Lucia menu on it, held or not (seen in game, 2026-12-23).
    -- LB+DPAD_DOWN was the radio in the old mod. Step 6 gives it back to the radio, with duty inside.
    { id = "duty", key = "Alt+P", pad = "LB+DPAD_DOWN", ready = true },
    -- step 2: traffic stop. Check in game first that holding D-pad Down (and Left, below) opens nothing of the game.
    { id = "stop", key = "Alt+R", pad = "LB+DPAD_UP", ready = false },
    { id = "computer", key = "Alt+C", pad = "hold DPAD_DOWN", ready = false },
    { id = "lights", key = "Q", pad = "RB+DPAD_UP", ready = false },
    { id = "light_pattern", key = "Shift+Q", pad = nil, ready = false },
    { id = "siren", key = nil, pad = "RB+DPAD_DOWN", ready = false },
    -- step 3: arrest
    { id = "transport", key = "Alt+T", pad = "RB+DPAD_RIGHT", ready = false },
    -- step 5: callouts
    { id = "accept", key = "Alt+Y", pad = "LB+DPAD_RIGHT", ready = false },
    { id = "decline", key = "Alt+N", pad = "hold DPAD_LEFT", ready = false },
    { id = "end_call", key = "Alt+X", pad = "LB+DPAD_LEFT", ready = false },
    -- step 6: backup and services
    { id = "radio", key = "F6", pad = nil, ready = false },
    { id = "backup", key = "Alt+B", pad = nil, ready = false },
    -- step 8: HUD
    { id = "hud", key = "Alt+H", pad = nil, ready = false },
}

return {
    list = list,
    -- VISE's own menu: nothing of ours may use these
    taken = {
        { id = "VISE menu", key = "F4", pad = "RB+DPAD_LEFT", ready = true },
    } :: { Types.Binding },
}
