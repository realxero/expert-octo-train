--!nonstrict
-- The rows of the menu and what a click on them does. VISE is a stand-in here: it reads our rows when read() is called, and
-- a click is on a row as VISE read it last. That this stand-in is like VISE's own menu is not tested here.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Store = require("lfr/core/store")
local List = require("lfr/data/settings")
local Log = require("lfr/core/log")
local Garage = require("lfr/duty/garage")
local Menu = require("lfr/ui/f4_menu")

local link, duty = Menu.link, State.now.duty
local sent, takes, seen, syncs = "", true, "", 0
local slot, seq = nil, 0
link.sync = function(json)
    syncs += 1
    if takes == "error" then error("disk") end
    if takes then sent = json end
    return takes
end
link.poll = function()
    local raw = slot
    slot = nil
    return raw and link.bridge:dispatch_command_json(raw)
end

local lines, info = {}, Log.info
Log.info = function(m) table.insert(lines, m) info(m) end
local function logged(text)
    for _, l in lines do
        if string.find(l, text, 1, true) then return true end
    end
    return false
end

local function run(s)
    for i = 1, math.ceil(s / 0.016) do
        Menu.tick(0.016)
        if i % 50 == 1 then T.wait(1) end -- not all in one tick of the test: VISE limits that
    end
end
local function read()
    seen = sent
end
-- The row as VISE read it: what it says, and what a click on it asks for.
local function row(id)
    local word, sign, name = string.match(seen, '"id":"' .. id .. '%.(%l+)","label":"%[(.)%] ([^"]*)"')
    if word == nil then
        error("no row " .. id)
    end
    return sign == "*", word, name
end
local function click(id)
    local _, word = row(id)
    seq += 1
    local page = if id == "duty" then "lfr_1" elseif id == "glow" then "lfr_3"
        elseif id == "any_car" or id == "patrol_car" then "lfr_2" else "lfr_4"
    slot = string.format('{"session":"a","seq":%d,"menu_id":"%s","item_id":"%s.%s","type":"action"}', seq, page, id, word)
end

local refused = false
Events.on("duty.toggle", function()
    if not refused then
        duty.on = not duty.on
        Events.emit("duty.changed", { on = duty.on })
    end
end)
Menu.start()
read()

T.test("menu: every setting says what is true, and a click asks for the opposite", function()
    for _, s in List do
        if s.locked then continue end
        T.wait(0) -- each lookup scans the whole JSON document, unlike a single player click
        local on, word = row(s.id)
        T.equal(on, Settings.get(s.id), s.id)
        T.equal(word, if on then "off" else "on", s.id)
    end
    T.equal((row("duty")), false)
end)

T.test("menu: there and back, for all of them", function()
    for _, s in List do
        if s.locked then continue end
        for _ = 1, 2 do
            T.wait(0) -- each simulated click starts a fresh VISE callback
            local before = Settings.get(s.id)
            click(s.id)
            run(0.2)
            read()
            T.equal(Settings.get(s.id), not before, s.id)
            T.equal((row(s.id)), not before, s.id)
            T.equal(Store.get("settings")[s.id], not before, s.id)
        end
    end
end)

T.test("menu: a locked setting says so, and a click changes nothing", function()
    local told, before = nil, Settings.get("officer_body")
    Events.on("notice", function(e) told = e.id end)
    local on, word, name = row("officer_body")
    T.equal({ on, word, name }, { false, "locked", "Play as an officer (locked in this version)" })
    click("officer_body")
    run(0.2)
    T.equal(told, "body.locked")
    T.equal(Settings.get("officer_body"), before)
end)

T.test("menu: clicks on a row that VISE did not read again yet ask for the same thing", function()
    for _ = 1, 3 do
        click("uniform")
        run(0.2)
        T.equal(Settings.get("uniform"), false)
    end
    read()
    click("uniform")
    run(0.2)
    T.equal(Settings.get("uniform"), true)
    read()
    click("duty")
    run(0.2)
    click("duty")
    run(0.2)
    T.equal(duty.on, true)
    read()
    click("duty")
    run(0.2)
    T.equal(duty.on, false)
    read()
end)

T.test("menu: a lost click leaves the row as it is, and the next one does it", function()
    click("uniform") -- nobody looks before the next one
    click("loadout")
    run(0.2)
    read()
    T.equal({ Settings.get("uniform"), (row("uniform")) }, { true, true })
    T.equal({ Settings.get("loadout"), (row("loadout")) }, { false, false })
    click("uniform")
    run(0.2)
    read()
    T.equal({ Settings.get("uniform"), (row("uniform")) }, { false, false })
    Settings.set("uniform", true)
    Settings.set("loadout", true)
    run(0.2)
    read()
end)

T.test("menu: the shift is refused, the row stays off", function()
    refused = true
    click("duty")
    run(0.2)
    refused = false
    read()
    T.equal((row("duty")), false)
end)

T.test("menu: the letters of a row stay, VISE makes the id for the player's keys from them", function()
    local _, _, before = row("uniform")
    click("uniform")
    run(0.2)
    read()
    local _, _, after = row("uniform")
    T.equal(after, before)
    T.equal(before, "Wear the uniform on duty")
    click("uniform")
    run(0.2)
    read()
end)

T.test("menu: VISE does not take the rows: tried again until it does, and only then done", function()
    for _, how in { false, "error" } do
        takes, syncs = how, 0
        click("uniform")
        run(2.5)
        T.truthy(syncs >= 2 and syncs <= 4)
        read()
        T.equal((row("uniform")), true) -- the old row
        takes = true
        run(1.2)
        read()
        T.equal((row("uniform")), false)
        syncs = 0
        run(3)
        T.equal(syncs, 0)
        click("uniform")
        run(0.2)
        read()
    end
end)

T.test("menu: a name that cannot be made, and a change that fails, do no lasting harm", function()
    local label, set = Garage.label, Settings.set
    Garage.label = function() error("no car") end
    Events.emit("car.chosen")
    run(6)
    Garage.label = label
    run(1.2)
    T.truthy(logged("no car"))
    Settings.set = function() error("bang") end
    click("uniform")
    run(0.2)
    Settings.set = set
    T.truthy(logged("uniform.off failed"))
    click("uniform")
    run(0.2)
    read()
    T.equal({ Settings.get("uniform"), (row("uniform")) }, { false, false })
    click("uniform")
    run(0.2)
    read()
end)

T.test("menu: one row that cannot be made does not keep the others from being right", function()
    local label = Garage.label
    Garage.label = function() error("no car") end
    Events.emit("car.chosen")
    for _, want in { false, true } do
        click("uniform")
        run(1.2)
        read()
        T.equal({ Settings.get("uniform"), (row("uniform")) }, { want, want })
    end
    T.truthy(string.find(seen, '"id":"car_next"', 1, true)) -- as it was
    Garage.label = label
    run(1.2)
end)

local function run_store(s)
    for _ = 1, s * 20 do
        Store.tick(0.05)
    end
    T.wait(1)
end

T.test("store: what was not written yet goes to the next version", function()
    Store.flush()
    vise.storage.set("x", { a = 0 })
    Store.set("x", { a = 1 })
    Store.set("gone", nil)
    local kept = Store.keep()
    T.equal(kept[1], { key = "x", value = { a = 1 }, seen = true })
    T.equal(#kept, 2)
    Store.flush()
    T.equal(#Store.keep(), 0)
    kept[1].value.a = 2
    Store.restore(kept)
    Store.restore("nonsense")
    Store.restore({ 5, { value = 3 } })
    T.equal(Store.get("x"), { a = 2 })
    run_store(2)
    T.equal(vise.storage.get("x"), { a = 2 })
end)

T.test("store: a value the disk does not take waits, and does not hold up the others", function()
    Store.set("bad", "a\0b") -- VISE refuses such a text
    run_store(8)
    T.equal(Store.get("bad"), "a\0b")
    T.equal(vise.storage.get("bad"), nil)
    Store.set("good", 1)
    run_store(1)
    T.equal(vise.storage.get("good"), 1)
    Store.set("bad", "ab")
    run_store(1)
    T.equal(vise.storage.get("bad"), "ab")
    Store.set("bad", "a\0b")
    T.equal(Store.flush(), false) -- the game closes: a few tries, no waiting, and the log says what is not saved
    T.equal(Store.pending_count(), 1)
    Store.set("bad", "ab")
    T.equal(Store.flush(), true)
end)

T.test("store: values made without the file do not replace what is in the file", function()
    Store.flush()
    vise.storage.set("s", { a = false, b = false })
    Store.restore({ { key = "s", value = { a = true, b = true }, seen = false } })
    T.equal(#Store.keep(), 0)
    T.equal(Store.get("s"), { a = false, b = false })
    Store.restore({ { key = "new", value = 1, seen = false } }) -- not in the file: nothing to lose
    T.equal(Store.get("new"), 1)
    Store.flush()
end)
