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

T.test("the keys for the menu and the HUD are letters the game does nothing with", function()
    local before = { duty = "Alt+P" } -- P pauses the game, but players of the old mod may still want it back
    for _, choice in Keys.choices do
        for i, key in choice.keys do
            local letter = Keybinds.parse_key(key).key
            if key ~= before[choice.id] and #letter == 1 then
                T.equal(string.find(Keys.game_letters, letter, 1, true), nil)
            end
            if i == 1 then
                for _, b in Keys.list do
                    if b.id == choice.id then T.equal(b.key, key) end
                end
            end
        end
    end
end)

T.test("the next key: around the list, past one that is taken, saved", function()
    local Store = require("lfr/core/store")
    T.equal(Keybinds.set("duty", "Alt+L", nil), true)
    Keybinds.next_key("menu")
    T.equal(Keybinds.label("menu", false), "Alt + I")
    T.equal(Store.get("keybinds").menu.key, "Alt+I")
    T.equal(Keybinds.label("menu", true), "RB + D-pad Down")
    Keybinds.next_key("menu")
    T.equal(Keybinds.label("menu", false), "Alt + O")
    Keybinds.reset()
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

T.test("a double tap is its own combination", function()
    local function row(id, pad) return { id = id, pad = pad, ready = true } end
    T.equal(#Keybinds.problems({ row("a", "R3"), row("b", "hold R3"), row("c", "double R3") }), 0)
    T.equal(#Keybinds.problems({ row("a", "double R3"), row("b", "double R3") }), 1)
    T.equal(#Keybinds.problems({ row("a", "triple R3") }), 1)
end)

T.test("L3: one tap, two taps and holding are three different things", function()
    local Events = require("lfr/core/events")
    local got = {}
    for _, id in { "lights", "code3", "chirp" } do
        Events.on("key." .. id, function() table.insert(got, id) end)
    end
    local function press(on, s)
        if on then T.pad_hold("L3") else T.pad_release("L3") end
        for _ = 1, math.ceil(s / 0.05) do Keybinds.tick(0.05) end
    end
    press(true, 0.1); press(false, 0.1)
    T.equal(got, {}) -- the second tap may still come
    press(false, 0.4)
    T.equal(got, { "lights" })
    press(true, 0.1); press(false, 0.1); press(true, 0.1); press(false, 0.6)
    T.equal(got, { "lights", "chirp" })
    press(true, 0.8); press(false, 0.6)
    T.equal(got, { "lights", "chirp", "code3" })
end)

T.test("both sticks: a combination of its own, neither of them does anything else", function()
    local Events = require("lfr/core/events")
    local got = {}
    for _, id in { "lights", "code3", "chirp", "siren_sound" } do
        Events.on("key." .. id, function() table.insert(got, id) end)
    end
    local function run(s) for _ = 1, math.ceil(s / 0.05) do Keybinds.tick(0.05) end end
    T.equal(Keybinds.set("siren_sound", nil, "L3+R3"), true) -- no pad button of its own
    T.pad_hold("L3"); run(0.1)
    T.pad_hold("R3"); run(1)
    T.equal(got, { "siren_sound" })
    T.pad_release("L3"); run(0.2)
    T.pad_release("R3"); run(0.6)
    T.equal(got, { "siren_sound" })
    T.pad_hold("L3"); run(0.1); T.pad_release("L3"); run(0.6)
    T.equal(got, { "siren_sound", "lights" })
    Keybinds.reset()
end)

T.test("changing a key: conflicts are refused, a good one is kept", function()
    local ok, why = Keybinds.set("duty", "Alt+R", nil)
    T.equal(ok, false)
    T.expect(why):to_contain("stop")
    T.equal(Keybinds.set("duty", "F4", nil), false)
    T.equal(Keybinds.set("duty", nil, "RB+DPAD_LEFT"), false)
    T.equal(Keybinds.set("duty", nil, "hold DPAD_RIGHT"), false) -- the game's partner menu
    T.equal(Keybinds.label("duty", false), "F3")
    T.equal(Keybinds.set("duty", "F9", nil), true)
    T.equal(Keybinds.label("duty", false), "F9")
    T.equal(Keybinds.label("duty", true), "LB + D-pad Down")
    Keybinds.reset()
    T.equal(Keybinds.label("duty", false), "F3")
end)
