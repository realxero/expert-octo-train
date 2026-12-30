--!nonstrict
-- The computer in the patrol car, with the real pages, records and keys. The car and the screen are stand-ins.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Store = require("lfr/core/store")
local Keybinds = require("lfr/core/keybinds")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local CaseFile = require("lfr/stop/case_file")
local Lookup = require("lfr/stop/lookup")
local Plates = require("lfr/stop/plates")
local Talk = require("lfr/stop/talk")
local Offenses = require("lfr/data/offenses")
local Notices = require("lfr/ui/notices")
local Panel = require("lfr/ui/panel")
local Cad = require("lfr/cad/cad")
local Screen = require("lfr/cad/screen")
local Pages = require("lfr/cad/pages")

local t = Text.t
local CAR, THEIRS = T.handle(2), T.handle(77)
local now = State.now
local car, dead, takes, blocked, mps = CAR, false, true, 0, 0
Native.vehicle = function() return car end
Native.is_dead = function() return dead end
Native.driver = function() return nil end
Native.call = function(name)
    if name == "PAD::DISABLE_CONTROL_ACTION" then blocked += 1 return takes end
    if name == "ENTITY::GET_ENTITY_SPEED" then return true, mps end
    if name == "CLOCK::GET_CLOCK_HOURS" then return true, 9 end
    if name == "CLOCK::GET_CLOCK_MINUTES" then return true, 5 end
    return true, nil
end

local shown, boxes = {}, {}
local w, h, draws = 1920, 1080, true
local screen = {
    viewport_size = function() return w, h end,
    draw_rect = function(x, y, rw, rh) table.insert(boxes, { x, y, rw, rh }) end,
    draw_text_px = function(_, _, text) table.insert(shown, text) return true end,
}
local got = {}
for _, name in { "key.siren", "key.accept", "call.request", "notice" } do
    Events.on(name, function(e) table.insert(got, if name == "notice" then e.id else name) end)
end

local function run(s)
    for _ = 1, math.ceil(s / 0.05) do
        now.clock += 0.05
        Lookup.tick(0.05) Panel.tick(0.05) Cad.tick(0.05)
        if Panel.has_buttons() then Keybinds.tick_quiet("menu")
        elseif Cad.has_buttons() then Keybinds.tick_quiet("computer") else Keybinds.tick(0.05) end
        if draws then
            table.clear(shown) table.clear(boxes)
            Cad.draw(screen)
        end
    end
end
local function key(name) T.hold(name) run(0.05) T.wait(1) run(0.05) T.release(name) T.wait(1) run(0.1) end
local function pad(name) T.pad_hold(name) run(0.1) T.pad_release(name) run(0.1) end
local function press() T.hold("ALT") key("I") T.release("ALT") T.wait(1) run(0.2) end
local function sees(text) return table.find(shown, text) ~= nil end
local function is_open() return sees(t("cad.title")) end
local function row_is(label, value)
    local i = table.find(shown, label)
    return i ~= nil and shown[i + 1] == value
end
local function fresh(saved)
    draws = true run(0.1) -- not an old picture
    if is_open() then press() end
    now.player.ped, now.player.visible, now.duty.on, now.kit.car = T.handle(1), true, true, CAR
    now.call.stage, now.call.title, now.stop.driver = nil, nil, nil
    car, dead, takes, draws, mps, w, h = CAR, false, true, true, 0, 1920, 1080
    Events.emit("duty.changed", { on = true })
    Store.set("lfr.records", saved)
    CaseFile.start()
    for _ = 1, 50 do CaseFile.tick() end
    run(0.3)
    table.clear(got)
end
local function case(name, license)
    return Talk.new_case({ name = name, age = 41, personality = "lfr.personality.friendly", license = license or "license.suspended",
        registration = "registration.expired", insurance = "insurance.valid", papers = {}, visible = {} }, {})
end
local function stopped(name)
    local c = case(name)
    local known = { ped = "", model = "", person = c.person }
    CaseFile.stopped(c, known, "0xE", THEIRS)
    return c, known
end
local function met(name)
    local c, known = stopped(name)
    CaseFile.meet(c, known, "0xE", nil)
    return c
end
local function go_to(tab) -- 1 calls, 2 plate, 3 name, 4 history, 5 court, then onto the page
    for _ = 1, 4 do key("BACK") if not is_open() then press() end end
    for _ = 1, 4 do key("UP") end
    for _ = 2, tab do key("DOWN") end
    key("RIGHT")
end

Notices.start() Panel.start() Lookup.start() Cad.start()

T.test("cad: it opens in your standing patrol car, with the clock, and the key closes it", function()
    fresh()
    press()
    T.truthy(is_open() and sees(t("cad.available")) and sees(t("cad.call.none")))
    T.truthy(now.computer)
    press()
    T.equal(is_open(), false); T.equal(now.computer, false); T.equal(Cad.has_buttons(), false)
end)

T.test("cad: the first frame keeps captions below the computer and clears the patrol stack", function()
    fresh()
    w, h = 1440, 1080
    now.lights.car = CAR
    Panel.draw(screen) -- report the new size, then draw at that size before accepting speech
    run(0.2)
    Panel.draw(screen)
    T.truthy(sees("ADVISOR"))
    run(0.2)
    T.truthy(now.subtitles)
    Events.emit("speech", { title = "Radio", body = "Dispatch: Traffic is clear." })
    run(0.2)
    Events.emit("key.computer", {})
    run(0.05) -- Panel.tick ran before Cad.tick opened the computer
    T.truthy(is_open() and now.computer)
    local count = #boxes
    Panel.draw(screen)
    T.truthy(#boxes > count and sees("Traffic is clear.") and not sees("ADVISOR"))
    for i = count + 1, #boxes do
        T.truthy(boxes[i][2] >= 870 * Screen.scale(w, h))
    end
    now.lights.car = nil
    press()
end)

T.test("cad: not on foot, in another car, while driving or off duty, and it says why", function()
    for id, how in {
        ["cad.not_in_car"] = function() car = nil end,
        ["cad.driving"] = function() mps = 8 end,
        ["car.off_duty"] = function() now.duty.on = false end,
        ["cad.failed"] = function() takes = false end,
    } do
        fresh() how() press()
        T.equal(is_open(), false); T.equal(got, { id })
    end
    fresh() car = THEIRS press()
    T.equal(got, { "cad.not_in_car" })
end)

T.test("cad: it closes when you drive off, get out, die or VISE's menu opens, and gives the buttons back", function()
    for _, why in { function() mps = 5 end, function() car = nil end, function() dead = true end, function() now.duty.on = false end,
        function() draws = false end, function() Panel.vise_menu() end } do
        fresh() press()
        T.truthy(now.computer)
        why() run(1.5)
        T.equal(now.computer, false); T.equal(Cad.has_buttons(), false)
        now.clock += 10
    end
end)

T.test("cad: the game and our keys get nothing until the buttons are let go", function()
    fresh() press()
    blocked = 0
    key("G")
    T.truthy(blocked > 0); T.equal(got, {})
    T.pad_hold("B") run(0.5)
    T.equal(is_open(), false); T.truthy(Cad.has_buttons())
    T.pad_release("B") run(0.2)
    T.equal(Cad.has_buttons(), false)
end)

T.test("cad: a call can be asked for and taken on the first page", function()
    fresh() go_to(1)
    key("DOWN") key("DOWN") key("DOWN") key("RETURN")
    T.equal(got, { "call.request" })
    now.call.stage, now.call.title = "offered", "Shoplifter" run(0.4)
    T.truthy(row_is("Shoplifter", t("cad.call.offered")))
    for _ = 1, 5 do key("UP") end
    for _ = 1, 3 do key("DOWN") end
    key("RETURN")
    T.equal(got, { "call.request", "key.accept" })
end)

T.test("cad: a live offer shows the location, dispatch and time, then interview progress", function()
    T.wait(0)
    fresh()
    local call = now.call
    call.stage, call.title, call.token = "offered", "New call", 100
    call.place, call.line, call.deadline = "the car park", "Two drivers need assistance.", now.clock + 5.9
    press()
    T.truthy(sees(t("call.where", { place = call.place })))
    T.truthy(sees(t("call.dispatch", { line = call.line })))
    T.truthy(row_is(t("panel.radio.accept"), t("cad.call.seconds", { seconds = 6 })))
    T.wait(0)
    local function accept_row()
        for _, row in Pages.view("calls").rows do
            if row.label == t("panel.radio.accept") then return row end
        end
    end
    local old = accept_row()
    T.truthy(old.enabled)
    call.token = 101
    old.act()
    T.equal(got, {}) -- an old screen cannot accept a replacement offer
    call.deadline = now.clock + 2.9
    run(0.4)
    T.truthy(row_is(t("panel.radio.accept"), t("cad.call.seconds", { seconds = 3 })))
    call.deadline = now.clock
    T.equal(accept_row().enabled, false)
    T.wait(0)
    call.stage, call.deadline, call.pending = "on_scene", nil, { driver = "Driver", caller = "Caller" }
    run(0.4)
    T.truthy(sees(t("cad.call.pending", { people = "Caller, Driver" })))
    T.equal(sees(t("cad.call.seconds", { seconds = 3 })), false)
    T.wait(0)
    table.clear(call.pending)
    run(0.4)
    T.truthy(sees(t("cad.call.heard")))
    call.stage, call.title, call.token, call.place, call.line = nil, nil, nil, nil, nil
    call.automatic = false
    T.wait(0)
    run(0.4)
    T.truthy(row_is(t("cad.unit.status"), t("panel.radio.busy")))
    T.equal(sees(t("cad.call.heard")), false)
    call.automatic = true
    press()
end)

T.test("cad: during a stop it opens on the plate, which is run by you and comes back after a moment", function()
    fresh()
    local c = stopped("Ana Test")
    now.stop.driver = T.handle(9)
    press()
    T.truthy(sees(t("cad.run.reading")))
    Plates.ask(THEIRS)
    local hex = string.gsub(THEIRS, ".", function(ch) return string.format("%02x", string.byte(ch)) end)
    vise.events.emit("lfr:plate.answer", hex .. " FWA 75V") run(0.4)
    T.truthy(sees(t("cad.run.plate", { plate = "FWA 75V" })) and sees(t("cad.plate.none")))
    key("RIGHT") key("RETURN")
    T.truthy(sees(t("cad.searching"))); T.equal(sees("Ana Test"), false)
    run(1.5)
    T.truthy(sees(t("cad.alert.expired")) and row_is(t("cad.owner"), "Ana Test") and row_is(t("cad.registration"), t("cad.expired")))
    T.truthy(c.ran.plate)
    CaseFile.close(c, false)
end)

T.test("cad: a name needs the license in your hand, and their file shows only after you ran it", function()
    fresh()
    local c = met("Ana Test")
    go_to(4)
    T.truthy(sees(t("cad.history.nobody")))
    go_to(3) key("RETURN") run(1.5)
    T.truthy(sees(t("cad.run.no_name"))); T.equal(sees(t("cad.age")), false)
    c.papers = true run(0.4)
    key("RETURN") run(1.5)
    T.truthy(sees(t("cad.alert.suspended")) and row_is(t("cad.license"), t("cad.suspended")) and row_is(t("cad.age"), "41"))
    T.truthy(row_is(t("cad.before.stops"), t("cad.none")))
    for _ = 1, 9 do key("DOWN") end
    key("RETURN") -- the file
    T.truthy(sees(t("cad.stop.latest")) and row_is(t("cad.stop.latest"), t("cad.now")))
    key("BACK")
    T.truthy(sees(t("cad.open_file")))
    CaseFile.close(c, true)
end)

T.test("cad: the return and the file use the same confirmation and lose it on a different warrant", function()
    T.wait(0)
    fresh()
    local c = met("Ana Test")
    c.papers = true
    local b, id = CaseFile.book(), CaseFile.current().person
    b.setWarrant(id, { status = "active", reference = "A" })
    go_to(3); key("RETURN"); run(1.5)
    T.truthy(sees(t("cad.alert.confirmed")) and row_is(t("cad.warrant"), t("cad.active")))
    T.equal(sees(t("cad.alert.warrant")), false)
    for _ = 1, 10 do key("DOWN") end
    key("RETURN")
    T.truthy(sees(t("cad.alert.confirmed")))
    b.setWarrant(id, { status = "active", reference = "B" }); run(0.4)
    T.truthy(sees(t("cad.alert.warrant")) and row_is(t("cad.warrant"), t("cad.possible")))
    key("BACK")
    T.truthy(sees(t("cad.alert.warrant")) and row_is(t("cad.warrant"), t("cad.possible")))
    b.setWarrant(id, { status = "cleared", reference = "B" }); run(0.4)
    T.truthy(row_is(t("cad.warrant"), t("cad.none")))
    T.equal(sees(t("cad.alert.warrant")) or sees(t("cad.alert.confirmed")), false)
    CaseFile.close(c, true)
end)

T.test("cad: what you did at a stop, down to the fine, and the car they drove", function()
    fresh()
    local c = met("Ana Test")
    c.warned, c.warned_for = true, Offenses[1].id
    c.cited = { { id = Offenses[2].id, fine = 120 } }
    CaseFile.close(c, true)
    go_to(4)
    T.truthy(row_is("Ana Test", t("cad.cited") .. "   >"))
    key("RETURN")
    T.truthy(row_is(Offenses[1].name, t("cad.warned")) and row_is(Offenses[2].name, "$120") and row_is(t("cad.stop.latest"), t("cad.let_go")))
    for _ = 1, 5 do key("DOWN") end
    key("RETURN")
    T.truthy(row_is(t("cad.owner"), "Ana Test"))
    key("BACK") key("LEFT")
    T.truthy(row_is("Ana Test", t("cad.cited") .. "   >"))
end)

T.test("cad: the court page is there, also with nothing on it", function()
    fresh() go_to(5)
    T.truthy(sees(t("cad.court.loading")) or sees(t("cad.court.open.none")))
end)

T.test("cad: a full list, newest first, and somebody who has made room meanwhile", function()
    fresh()
    for i = 1, 32 do CaseFile.close(met("Driver " .. i), true) if i % 4 == 0 then T.wait(0) end end
    go_to(4)
    T.truthy(sees("Driver 32") and sees("1 / 32")); T.equal(sees("Driver 1"), false)
    for _ = 1, 32 do key("DOWN") end
    T.truthy(sees("Driver 1") and sees("32 / 32"))
    key("RETURN")
    T.truthy(row_is(t("cad.age"), "41"))
    CaseFile.close(met("Somebody new"), true) run(0.4)
    T.truthy(sees(t("cad.gone")))
    key("BACK")
    T.truthy(is_open() and sees("32 / 32"))
end)

T.test("cad: while the records are read, and when they cannot be read", function()
    fresh()
    CaseFile.close(met("Ana Test"), true)
    T.wait(0)
    CaseFile.start() -- the mod starts again and reads bit by bit
    go_to(4)
    T.truthy(sees(t("cad.records.loading")))
    for _ = 1, 50 do CaseFile.tick() end
    run(0.4)
    T.truthy(sees("Ana Test"))
    fresh({ version = 99 }) go_to(4)
    T.truthy(sees(t("cad.records.unreadable")))
    fresh()
    local book = CaseFile.book
    CaseFile.book = function() return nil end
    go_to(4)
    T.truthy(sees(t("cad.records.loading")))
    CaseFile.book = book
end)

T.test("cad: it stays on the screen, whatever its size", function()
    for _, size in { { 1280, 720 }, { 1920, 1080 }, { 2560, 1080 }, { 3840, 2160 } } do
        fresh()
        w, h = size[1], size[2]
        run(0.1) press()
        T.truthy(is_open())
        for _, b in boxes do
            T.truthy(b[1] >= 0 and b[2] >= 0 and b[1] + b[3] <= w + 1 and b[2] + b[4] <= h + 1)
        end
        press()
    end
    T.equal(Screen.scale(0, 0), 0)
end)

T.test("cad: when it fails, the buttons are given back", function()
    fresh() press()
    Events.emit("module.failed", "cad")
    T.equal(now.computer, false); T.equal(Cad.has_buttons(), false)
end)
