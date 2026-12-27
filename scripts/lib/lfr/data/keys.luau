--!strict
-- Every key and controller combination of the mod, in one table. A test fails when two of them collide.
--
-- key  modifiers and one key: "Alt+P". The modifiers must match exactly, so "Q" does not fire on Shift+Q.
-- pad  "LB+DPAD_UP"       fires when the D-pad goes down while LB is held
--      "DPAD_RIGHT"       a tap: fires on release, before the hold time is up
--      "hold DPAD_RIGHT"  fires once after the hold time
--      "double L3"        two quick taps; the single tap of that button then waits a moment
--      "L3+R3"            both sticks pressed; neither of them does anything else then
-- ready = false reserves a combination for a feature that comes in a later step. Nothing listens to it yet.
-- Each id needs a line key.<id> in text/en.
--
-- Most combinations are the ones from the old mod, so your hands do not have to relearn them.
local Types = require("lfr/core/types")

local list: { Types.Binding } = {
    -- step 1
    -- Step 2 gives LB+DPAD_DOWN to the computer, with duty inside.
    -- No Alt+P: the game sees the P and pauses. Not F5 either: larp-more-better switches its mouse mode with it.
    { id = "duty", key = "F3", pad = "LB+DPAD_DOWN", ready = true },
    -- step 2: traffic stop
    { id = "stop", key = "Alt+R", pad = "LB+DPAD_UP", ready = true },
    -- With your gun in hand. The left hand reaches it, and the game does not use the letter. Not Alt+Z: NVIDIA's overlay opens with it.
    { id = "order", key = "Alt+T", pad = "RB+DPAD_UP", ready = true },
    { id = "computer", key = "Alt+C", pad = nil, ready = false },
    -- L3 is the horn; in a police car on duty it works the lights instead (duty/lights keeps the game off it).
    { id = "lights", key = "Q", pad = "L3", ready = true },
    { id = "code3", key = nil, pad = "hold L3", ready = true },
    { id = "chirp", key = "Shift+G", pad = "double L3", ready = true },
    { id = "light_pattern", key = "Shift+Q", pad = nil, ready = true },
    { id = "siren", key = "G", pad = nil, ready = true },
    -- One key, for controller tools that send a single one. No pad: both sticks are the game's Eagle Eye (a player, in game).
    { id = "siren_sound", key = "F1", pad = nil, ready = true },
    -- The game's own blinkers are on D-pad left and right, and the light bar follows them. Both sides at once:
    { id = "hazards", key = nil, pad = "double DPAD_DOWN", ready = true },
    -- step 3: arrest
    { id = "transport", key = nil, pad = "RB+DPAD_RIGHT", ready = false },
    -- step 5: callouts
    { id = "accept", key = "Alt+Y", pad = "LB+DPAD_RIGHT", ready = true },
    { id = "decline", key = "Alt+N", pad = "LB+DPAD_LEFT", ready = true }, -- also gives up a call you took, pressed twice
    -- step 6: backup and services
    { id = "radio", key = "F6", pad = nil, ready = false },
    { id = "backup", key = "Alt+B", pad = nil, ready = false },
    -- step 8: HUD
    -- Alt does not keep the game from seeing the letter: M opens its map and pauses it, H is the headlights in a car.
    { id = "hud", key = "Alt+U", pad = nil, ready = true },
    { id = "menu", key = "Alt+O", pad = "RB+DPAD_DOWN", ready = true },
}

return {
    list = list,
    -- What the settings offer for a key, one after the other. The first one is the default.
    choices = {
        { id = "menu", keys = { "Alt+O", "Alt+L", "Alt+I" } },
        { id = "hud", keys = { "Alt+U", "Alt+K" } },
        { id = "duty", keys = { "F3", "Alt+J", "Alt+P" } },
    },
    -- The letters the game itself uses, in every control scheme of larp-more-better 0.8.1 (bin/presets).
    game_letters = "ACDEFGHMPQRSVWX",
    -- Nothing of ours may use these.
    taken = {
        { id = "VISE menu", key = "F4", pad = "RB+DPAD_LEFT", ready = true },
        -- The game's own layout (Settings, Controller, control scheme 1, build 1.0.2.1): every plain D-pad press and
        -- hold is in use. In a car RB alone also shoots, so prefer LB there.
        { id = "game: phone", key = nil, pad = "DPAD_UP", ready = true },
        { id = "game: Waink app", key = nil, pad = "hold DPAD_UP", ready = true },
        { id = "game: objective and minimap", key = nil, pad = "DPAD_DOWN", ready = true },
        { id = "game: quick navigation", key = nil, pad = "hold DPAD_DOWN", ready = true },
        { id = "game: radio, left indicator", key = nil, pad = "DPAD_LEFT", ready = true },
        { id = "game: radio menu", key = nil, pad = "hold DPAD_LEFT", ready = true },
        { id = "game: detonate, right indicator", key = nil, pad = "DPAD_RIGHT", ready = true },
        { id = "game: partner menu", key = nil, pad = "hold DPAD_RIGHT", ready = true },
    } :: { Types.Binding },
}
