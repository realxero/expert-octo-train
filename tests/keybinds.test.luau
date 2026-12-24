--!nonstrict
local T = require("vise_test")
local Keys = require("lfr/data/keys")
local Keybinds = require("lfr/core/keybinds")

T.test("no two bindings share a key or a controller combination, VISE's menu and the game's own buttons included", function()
    local all = table.clone(Keys.list)
    for _, b in Keys.taken do
        table.insert(all, b)
    end
    T.equal(Keybinds.problems(all), {})
end)

T.test("the conflict check finds what it should", function()
    local function row(id, key, pad) return { id = id, key = key, pad = pad, ready = true } end
    T.equal(#Keybinds.problems({ row("a", "Alt+P"), row("b", "alt+p") }), 1)
    T.equal(#Keybinds.problems({ row("a", "Ctrl+Alt+P"), row("b", "Alt+Ctrl+P") }), 1)
    T.equal(#Keybinds.problems({ row("a", nil, "LB+DPAD_UP"), row("b", nil, "LB+DPAD_UP") }), 1)
    T.equal(#Keybinds.problems({ row("a", "Alt+"), row("b", nil, "hold LB") }), 2)
    -- a tap and a hold of the same button can live together
    T.equal(#Keybinds.problems({ row("a", nil, "DPAD_UP"), row("b", nil, "hold DPAD_UP") }), 0)
end)

T.test("changing a key: conflicts are refused, a good one is kept", function()
    local ok, why = Keybinds.set("duty", "Alt+R", nil)
    T.equal(ok, false)
    T.expect(why):to_contain("stop")
    T.equal(Keybinds.set("duty", "F4", nil), false)
    T.equal(Keybinds.set("duty", nil, "RB+DPAD_LEFT"), false)
    T.equal(Keybinds.set("duty", nil, "hold DPAD_RIGHT"), false) -- the game's partner menu
    T.equal(Keybinds.label("duty", false), "Alt + P")
    T.equal(Keybinds.set("duty", "F9", nil), true)
    T.equal(Keybinds.label("duty", false), "F9")
    T.equal(Keybinds.label("duty", true), "LB + D-pad Down")
    Keybinds.reset()
    T.equal(Keybinds.label("duty", false), "Alt + P")
end)
