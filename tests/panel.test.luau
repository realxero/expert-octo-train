--!nonstrict
-- Our own menu and HUD with the real rows, settings and keys. The car, the plugin and the screen are stand-ins.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Store = require("lfr/core/store")
local Keybinds = require("lfr/core/keybinds")
local Native = require("lfr/world/native")
local Text = require("lfr/core/text")
local Talk = require("lfr/stop/talk")
local Notices = require("lfr/ui/notices")
local Panel = require("lfr/ui/panel")
local CaseFile = require("lfr/stop/case_file")
local Plates = require("lfr/stop/plates")
local Offenses = require("lfr/data/offenses")

local DISABLE = "PAD::DISABLE_CONTROL_ACTION"
local CAR = T.handle(2)
local now = State.now
local car, dead, takes, blocked = nil, false, true, 0
Native.vehicle = function() return car end
Native.is_dead = function() return dead end
Native.call = function(name)
    if name == DISABLE then
        blocked += 1
        return takes
    end
    return true, nil
end

local shown = {} -- the texts of the last picture
local w, h, draws = 1920, 1080, true
local screen = {
    viewport_size = function() return w, h end,
    draw_rect = function() end,
    draw_text_px = function(_, _, text) table.insert(shown, text) return true end,
}

local got = {}
for _, name in { "duty.toggle", "key.lights", "key.code3", "key.siren", "key.stop", "car.bring", "key.hazards", "bar.swap", "notice", "key.duty", "call.request", "key.accept", "key.decline" } do
    Events.on(name, function(e) table.insert(got, if name == "notice" then e.id else name) end)
end

-- as in lfr.luau
local function run(s)
    for _ = 1, math.ceil(s / 0.05) do
        now.clock += 0.05
        Panel.tick(0.05)
        if Panel.has_buttons() then Keybinds.tick_quiet("menu") else Keybinds.tick(0.05) end
        if draws then
            table.clear(shown)
            Panel.draw(screen)
        end
    end
end
local function key(name)
    T.hold(name) run(0.05) T.wait(1) run(0.05) T.release(name) T.wait(1) run(0.1)
end
local function pad(name) T.pad_hold(name) run(0.1) T.pad_release(name) run(0.1) end
local function open() T.hold("ALT") key("O") T.release("ALT") T.wait(1) run(0.2) end
local function sees(text) return table.find(shown, text) ~= nil end
local function menu_is_open() return sees("LFR  /  PATROL CONTROL") end
local function fresh()
    table.clear(got)
    if menu_is_open() then open() end
    now.player.ped, now.player.visible, now.duty.on, now.duty.agency = T.handle(1), true, true, nil
    now.lights.car, now.lights.red_blue, now.lights.siren, now.lights.yellow = CAR, false, false, 0
    car, dead, takes, draws, w, h = CAR, false, true, true, 1920, 1080
    run(0.3)
end

Notices.start()
Panel.start()

T.test("panel: the key opens the menu and closes it again", function()
    fresh()
    T.equal(menu_is_open(), false)
    open()
    T.truthy(menu_is_open() and sees(Text.t("panel.duty")) and sees(Text.t("panel.settings")))
    open()
    T.equal(menu_is_open(), false)
    T.equal(Panel.has_buttons(), false)
end)

T.test("panel: a row does its work, and shows what is true", function()
    fresh()
    open()
    key("RETURN")
    T.truthy(sees(Text.t("key.duty")) and sees("ON"))
    key("RETURN")
    T.equal(got, { "duty.toggle" })
    now.duty.on = false
    run(0.2)
    T.truthy(sees("OFF"))
end)

T.test("panel: lights off means the siren too, and needs your car", function()
    fresh()
    now.lights.red_blue, now.lights.siren = true, true
    open()
    pad("DPAD_DOWN") pad("DPAD_DOWN") pad("A")
    T.truthy(sees(Text.t("panel.lights_on")))
    pad("A")
    T.equal(got, { "key.code3" })
    now.lights.siren = false
    run(0.2)
    pad("A")
    T.equal(got, { "key.code3", "key.lights" })
    car = nil -- got out
    run(0.2)
    pad("A")
    T.equal(#got, 2)
    T.truthy(sees("UNAVAILABLE"))
end)

T.test("panel: the light bar can be turned round, from your car", function()
    fresh()
    open()
    key("DOWN") key("DOWN") key("RETURN")
    for _ = 1, 7 do key("DOWN") end
    T.truthy(sees(Text.t("menu.bar_swap")))
    key("RETURN")
    T.equal(got, { "bar.swap" })
    car = nil
    run(0.2)
    key("RETURN")
    T.equal(#got, 1)
end)

T.test("panel: the game and our keys get nothing until the buttons are let go", function()
    fresh()
    open()
    blocked = 0
    T.pad_hold("LB") run(0.1) pad("DPAD_DOWN") T.pad_release("LB") -- that is the duty button
    pad("DPAD_DOWN") pad("DPAD_DOWN") pad("DPAD_UP")
    T.truthy(blocked > 0)
    T.equal(got, {})
    pad("B") -- closes
    T.equal(menu_is_open(), false)
    fresh()
    open()
    T.pad_hold("B") run(0.5)
    T.equal(menu_is_open(), false)
    T.truthy(Panel.has_buttons())
    blocked = 0
    run(0.2)
    T.truthy(blocked > 0)
    T.pad_release("B") run(0.2)
    T.equal(Panel.has_buttons(), false)
    blocked = 0
    run(0.2)
    T.equal(blocked, 0)
end)

T.test("panel: the button that opened it does not move the marker, and works no key when it closes", function()
    fresh()
    T.pad_hold("RB") run(0.1) T.pad_hold("DPAD_DOWN") run(1)
    T.truthy(menu_is_open() and sees("1 / 8"))
    open() -- closed by key, while the pad button is still down
    T.truthy(Panel.has_buttons())
    T.pad_release("DPAD_DOWN") T.pad_release("RB") run(0.5)
    T.equal(got, {})
end)

T.test("panel: it does not open, and says so, when the game keeps its controls", function()
    fresh()
    takes = false
    open()
    T.equal(menu_is_open(), false)
    T.equal(Panel.has_buttons(), false)
    T.equal(got, { "panel.failed" })
end)

T.test("panel: it closes by itself and gives the buttons back", function()
    for _, why in { function() dead = true end, function() now.player.visible = false end, function() now.player.ped = nil end,
        function() draws = false end } do
        fresh()
        open()
        T.truthy(Panel.has_buttons())
        why()
        run(1.5)
        T.equal(Panel.has_buttons(), false)
    end
    fresh()
    open()
    for _ = 1, 4 do Panel.vise_menu() run(0.05) end
    T.equal(Panel.has_buttons(), false)
    open() -- not over VISE's menu either
    Panel.vise_menu()
    fresh()
end)

T.test("panel: another key for the menu, from its settings", function()
    fresh()
    open()
    for _ = 1, 6 do key("DOWN") end
    key("RETURN") key("DOWN") key("RETURN")
    T.truthy(sees(Text.t("key.menu")) and sees("Alt + O"))
    key("RETURN")
    T.truthy(sees("Alt + L"))
    open() -- the old key does nothing now
    T.truthy(menu_is_open())
    T.hold("ALT") key("L") T.release("ALT") T.wait(1) run(0.2)
    T.equal(menu_is_open(), false)
    Keybinds.reset()
end)

T.test("panel: pulling over a car closes the menu first", function()
    fresh()
    open()
    for _ = 1, 3 do key("DOWN") end
    key("RETURN") key("RETURN")
    T.equal(got, { "key.stop" })
    T.equal(menu_is_open(), false)
    Events.emit("stop.stage", "pulling_over")
    run(0.2)
    T.truthy(sees(Text.t("panel.stage.pulling_over")))
    Events.emit("stop.stage", nil)
    run(0.2)
    T.equal(sees("TRAFFIC STOP"), false)
end)

T.test("panel: the HUD is there on duty only, and its lights in your car only", function()
    fresh()
    now.lights.yellow = 1
    run(0.2)
    T.truthy(sees("UNIT STATUS") and sees("< LEFT"))
    car = nil
    run(0.2)
    T.truthy(sees("UNIT STATUS"))
    T.equal(sees("TURN SIGNAL"), false)
    Settings.set("hud", false)
    run(0.2)
    T.equal(shown, {})
    Settings.set("hud", true)
    now.duty.on = false
    run(0.2)
    T.equal(shown, {})
end)

T.test("panel: the radar shows the limit, both cars and who is speeding, in your car only", function()
    fresh()
    run(0.2)
    T.equal(sees("RADAR / MPH"), false)
    now.radar.on, now.radar.limit = true, 40
    now.radar.front = { car = "", side = "front", mph = 44, limit = 40, line = 40, posted = false, over = false, at = 0 }
    run(0.2)
    T.truthy(sees("RADAR / MPH") and sees("40") and sees("44") and sees("+4") and sees("EST.") and sees("--"))
    now.radar.rear = { car = "", side = "rear", mph = 71, limit = 55, line = 55, posted = true, over = true, at = 0 } -- on another street
    run(0.2)
    T.truthy(sees("55") and sees("71") and sees("+16") and sees("SIGN"))
    now.radar.rear = { car = "", side = "rear", mph = 36, limit = 25, line = 40, posted = true, over = false, at = 0 } -- normal traffic
    run(0.2)
    T.truthy(sees("36") and not sees("+11"))
    now.radar.limit, now.radar.front, now.radar.rear = nil, nil, nil
    run(0.2)
    T.truthy(sees("RADAR / MPH") and sees("--"))
    car = nil
    run(0.2)
    T.equal(sees("RADAR / MPH"), false)
    now.radar.on = false
end)

T.test("panel: speech goes to the HUD, one line after the other, and to the tip box without it", function()
    fresh()
    local tips = 0
    local GameUI = require("game_ui")
    GameUI.notice = function(_, title) if title == "Driver" then tips += 1 end return 1 end
    Events.emit("speech", { title = "Driver", body = "You: Good evening.\nDriver: Evening." })
    run(0.2) Notices.tick(5)
    T.truthy(sees("You") and sees("Good evening."))
    run(3)
    T.truthy(sees("Driver") and sees("Evening."))
    run(3)
    T.equal(sees("COMMUNICATIONS"), false)
    T.equal(tips, 0)
    Settings.set("hud", false)
    run(0.2)
    Events.emit("speech", { title = "Driver", body = "Driver: Hello." })
    for _ = 1, 20 do Notices.tick(5) end
    T.equal(tips, 1)
    Settings.set("hud", true)
end)

T.test("panel: a line stays until it is said, and as long as it takes to read when nobody says it", function()
    fresh()
    local first, second = { over = false, spoken = false }, { over = false, spoken = false }
    Events.emit("speech", { title = "Driver", body = "You: Good evening.\nDriver: Evening.", voices = { first, second } })
    for _ = 1, 4 do run(2) vise.wait(0) end
    T.truthy(sees("Good evening."))
    first.spoken = true run(1) first.over = true run(0.3)
    T.truthy(sees("Evening.") and not sees("Good evening."))
    second.over = true -- it could not be made
    run(1.5) T.truthy(sees("Evening."))
    run(2) T.equal(sees("COMMUNICATIONS"), false)
    Events.emit("speech", { title = "Driver", body = "Driver: Hello.", voices = { { over = false, spoken = true } } })
    for _ = 1, 16 do run(2) vise.wait(0) end
    T.equal(sees("COMMUNICATIONS"), false) -- whatever happens to the voice
end)

T.test("panel: a part of the HUD that was moved is saved, and can be put back", function()
    fresh()
    open()
    for _ = 1, 6 do key("DOWN") end
    key("RETURN") key("RETURN") key("RETURN") -- settings, HUD, unit status
    T.truthy(sees("HUD PREVIEW  /  SAMPLE DATA"))
    key("DOWN") key("LEFT")
    T.near(Store.get("hud_layout").unit.x, 0.975, 0.001)
    key("BACK")
    for _ = 1, 6 do key("DOWN") end
    key("RETURN")
    T.equal(Store.get("hud_layout"), nil)
end)

T.test("panel: another screen size", function()
    fresh()
    open()
    w, h = 3440, 1440
    run(0.2)
    T.truthy(menu_is_open())
end)

T.test("panel: a call has its own card, a traffic stop comes first, and the menu closes for a talk", function()
    fresh()
    T.equal(sees(Text.t("panel.call")), false)
    now.call.stage = "offered" run(0.2)
    T.truthy(sees(Text.t("panel.call")) and sees(Text.t("panel.call.offered", { key = Keybinds.label("accept", now.pad) })))
    T.truthy(sees(Text.t("panel.on_duty")))
    now.call.stage = "en_route" run(0.2)
    T.truthy(sees(Text.t("panel.call.en_route")) and sees(Text.t("panel.on_call")))
    Events.emit("stop.stage", "parked") run(0.2)
    T.equal(sees(Text.t("panel.call")), false)
    T.truthy(sees(Text.t("panel.stage.parked")))
    Events.emit("stop.stage", nil) run(0.2)
    now.call.stage = "on_scene" run(0.2)
    T.truthy(sees(Text.t("panel.call.on_scene")))
    open()
    T.truthy(menu_is_open())
    now.call.talking = true run(0.3)
    T.equal(menu_is_open(), false)
    T.truthy(sees(Text.t("panel.call.talking")))
    open()
    T.equal(menu_is_open(), false)
    now.call.stage, now.call.talking = nil, false run(0.2)
    T.equal(sees(Text.t("panel.call")), false)
end)

T.test("panel: the radio page asks for a call, takes it and turns it down", function()
    local function radio_page()
        fresh()
        open()
        for _ = 1, 4 do key("DOWN") end
        key("RETURN")
        T.truthy(sees(Text.t("panel.radio.request")))
    end
    radio_page() key("RETURN")
    T.equal(got, { "call.request" })
    T.equal(menu_is_open(), false)
    now.call.stage = "offered"
    radio_page() key("DOWN") key("RETURN")
    T.equal(got, { "key.accept" })
    radio_page() key("DOWN") key("DOWN") key("RETURN")
    T.equal(got, { "key.decline" })
    now.call.stage = nil
end)

T.test("panel: talk and menu are never open together", function()
    fresh()
    local is_on = Talk.is_on
    Talk.is_on = function() return true end
    open()
    T.equal(menu_is_open(), false)
    Talk.is_on = is_on
end)

-- the records -------------------------------------------------------------------------------------------------------------

local function records(saved) -- as after a start with that file
    fresh()
    Store.set("lfr.records", saved)
    CaseFile.start()
    for _ = 1, 50 do CaseFile.tick() end
end
local function open_records()
    open()
    for _ = 1, 5 do key("DOWN") end
    key("RETURN")
end
local function case(name)
    return Talk.new_case({ name = name, age = 41, personality = "lfr.personality.friendly", license = "license.suspended",
        registration = "registration.expired", insurance = "insurance.valid", papers = {}, seen = {} }, {})
end
local function meet(name)
    local c = case(name)
    CaseFile.meet(c, { ped = "", model = "", person = c.person }, "0xE")
    return c
end
local function row_is(label, value) -- the value stands right after its label
    local i = table.find(shown, label)
    return i ~= nil and shown[i + 1] == value
end

T.test("panel records: nobody on record yet, and nothing to check", function()
    records(nil)
    open_records()
    T.truthy(sees(Text.t("panel.records.nobody")))
    T.truthy(row_is(Text.t("panel.records.plate"), "UNAVAILABLE") and row_is(Text.t("panel.records.license"), "UNAVAILABLE"))
    key("RETURN")
    T.truthy(sees(Text.t("panel.records.nobody"))) -- a row that is off leads nowhere
end)

T.test("panel records: the car at once, the driver only with their papers", function()
    records(nil)
    local c = meet("Ana Test")
    open_records()
    T.equal(sees("Ana Test"), false)
    local v = CaseFile.book().getVehicle(CaseFile.current().car)
    T.truthy(row_is(Text.t("panel.records.plate"), v.plate .. " >") and row_is(Text.t("panel.records.license"), "UNAVAILABLE"))
    key("RETURN")
    T.truthy(row_is(Text.t("panel.records.owner"), "Ana Test") and row_is(Text.t("panel.records.registration"), "EXPIRED"))
    key("BACK")
    c.papers = true
    run(1.2)
    T.truthy(row_is("Ana Test", "NOW >"))
    key("DOWN") key("RETURN")
    T.truthy(row_is(Text.t("panel.records.license_row"), "SUSPENDED") and row_is(Text.t("panel.records.age"), "41"))
    key("RETURN") -- a row that only tells something does nothing
    T.truthy(row_is(Text.t("panel.records.age"), "41"))
    CaseFile.close(c, true)
    run(1.2)
    T.truthy(row_is(Text.t("panel.records.last_stop"), "NO ACTION >"))
    T.equal(CaseFile.current(), nil)
end)

T.test("panel records: the plate of a stopped car before you talk, the same one on record later, and gone after the stop", function()
    records(nil)
    local car = T.handle(77)
    local c = case("Ana Test")
    local known = { ped = "", model = "", person = c.person }
    CaseFile.stopped(c, known, "0xE", car)
    open_records()
    T.truthy(row_is(Text.t("panel.records.plate"), "UNAVAILABLE")) -- not read yet, still driving
    Plates.ask(car)
    vise.events.emit("lfr:plate.answer", "4d" .. " no")
    local hex = string.gsub(car, ".", function(ch) return string.format("%02x", string.byte(ch)) end)
    vise.events.emit("lfr:plate.answer", hex .. " FWA 75V")
    run(1.2)
    T.truthy(row_is(Text.t("panel.records.plate"), "FWA 75V >") and row_is(Text.t("panel.records.license"), "UNAVAILABLE"))
    T.equal(#CaseFile.book().recent(32), 0)
    key("RETURN")
    T.truthy(row_is(Text.t("panel.records.owner"), "Ana Test") and row_is(Text.t("panel.records.registration"), "EXPIRED"))
    CaseFile.meet(c, known, "0xE", Plates.of(car)); run(1.2)
    T.truthy(row_is(Text.t("panel.records.plate_row"), "FWA 75V"))
    CaseFile.close(c, true); run(1.2)
    T.truthy(sees(Text.t("panel.records.over")))
    -- a plate that cannot be read is made up once the car stands, and stays the same on record
    local d = case("Bo Test")
    CaseFile.stopped(d, { ped = "", model = "", person = d.person }, "0xF", T.handle(78))
    T.equal(CaseFile.car(), nil)
    CaseFile.parked(d)
    local plate = CaseFile.car().plate
    T.equal(CaseFile.car().plate, plate)
    CaseFile.close(d, false) -- ended before you talked
    T.equal(CaseFile.car(), nil); T.equal(#CaseFile.book().recent(32), 1)
    local who = { ped = "", model = "", person = d.person }
    CaseFile.stopped(d, who, "0xF", T.handle(78)); CaseFile.parked(d)
    plate = CaseFile.car().plate
    CaseFile.meet(d, who, "0xF", nil)
    T.equal(CaseFile.car().plate, plate); T.truthy(CaseFile.car().id)
    CaseFile.close(d, true)
end)

T.test("panel records: what you did at a stop, down to the fine", function()
    records(nil)
    local c = meet("Ana Test")
    c.warned, c.warned_for = true, Offenses[1].id
    c.cited = { { id = Offenses[2].id, fine = 120 } }
    CaseFile.close(c, true)
    open_records()
    T.truthy(row_is("Ana Test", "CITED >"))
    key("DOWN") key("DOWN") key("RETURN")
    for _ = 1, 4 do key("DOWN") end
    key("RETURN")
    T.truthy(row_is(Offenses[1].name, "WARNED") and row_is(Offenses[2].name, "$120") and row_is(Text.t("panel.records.end"), "LET GO"))
    key("BACK") key("BACK")
    T.truthy(row_is("Ana Test", "CITED >"))
end)

T.test("panel records: a full list, newest first, and somebody who has made room meanwhile", function()
    records(nil)
    for i = 1, 32 do CaseFile.close(meet("Driver " .. i), true) end
    open_records()
    T.truthy(sees("Driver 32") and sees("Driver 31") and sees("1 / 35"))
    T.equal(sees("Driver 1"), false)
    for _ = 1, 33 do key("DOWN") end
    T.truthy(sees("Driver 1") and sees("34 / 35"))
    key("RETURN")
    T.truthy(row_is(Text.t("panel.records.age"), "41"))
    CaseFile.close(meet("Somebody new"), true)
    run(1.2)
    T.truthy(sees(Text.t("panel.records.gone")) and sees("Driver 1"))
    key("BACK")
    T.truthy(menu_is_open() and sees("34 / 35"))
end)

T.test("panel records: while they are read, and when they cannot be read", function()
    records(nil)
    CaseFile.close(meet("Ana Test"), true)
    T.wait(0)
    CaseFile.start() -- the mod starts again and reads bit by bit
    T.equal(CaseFile.book().status(), "loading")
    open_records()
    T.truthy(sees(Text.t("panel.records.loading")))
    for _ = 1, 50 do CaseFile.tick() end
    run(1.2)
    T.truthy(sees("Ana Test"))
    records({ version = 99 })
    open_records()
    T.truthy(sees(Text.t("panel.records.unreadable")))
    T.equal(sees(Text.t("panel.records.plate")), false)
    records(nil)
end)

T.test("panel records: before the records are there at all", function()
    records(nil)
    local book = CaseFile.book
    CaseFile.book = function() return nil end
    open_records()
    T.truthy(sees(Text.t("panel.records.loading")))
    CaseFile.book = book
end)
