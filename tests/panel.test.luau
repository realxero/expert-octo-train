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
for _, name in { "duty.toggle", "key.lights", "key.code3", "key.siren", "key.stop", "car.bring", "key.hazards", "bar.swap", "notice", "key.duty", "call.request", "key.accept", "key.decline", "key.computer", "contact.request" } do
    Events.on(name, function(e) table.insert(got, if name == "notice" then e.id else name) end)
end

-- as in lfr.luau
local function run(s)
    for frame = 1, math.ceil(s / 0.05) do
        -- Split long runs of simulated frames across host ticks, even with the menu open.
        if frame > 1 and (frame - 1) % 5 == 0 then T.wait(0) end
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
    T.wait(0)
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
    local at_first = menu_is_open() and sees("1 / 10") -- nine applicable rows plus Close menu
    open() -- closed by key, while the pad button is still down
    local held = Panel.has_buttons()
    T.pad_release("DPAD_DOWN") T.pad_release("RB") run(0.5)
    T.truthy(at_first)
    T.truthy(held)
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
    for _ = 1, 7 do key("DOWN") end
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
    Events.emit("stop.stage", "chase") run(0.2)
    T.truthy(sees(Text.t("panel.stage.chase")))
    Events.emit("stop.stage", nil)
    run(0.2)
    T.equal(sees("TRAFFIC STOP"), false)
end)

T.test("panel: the HUD is there on duty only, and its lights in your car only", function()
    fresh()
    now.duty.agency = "vcpd"
    now.lights.yellow = 1
    run(0.2)
    T.truthy(sees("VCPD 12") and sees("ADVISOR") and sees("LEFT"))
    car = nil
    run(0.2)
    T.truthy(sees("VCPD 12"))
    T.equal(sees("ADVISOR"), false)
    T.equal(sees("SIREN"), false)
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
    T.truthy(sees("55") and sees("71") and sees("+16") and sees("SIGN") and sees("SPD"))
    T.truthy(sees("40") and sees("EST.") and sees("+4")) -- limits belong to the individual targets
    now.radar.rear = { car = "", side = "rear", mph = 36, limit = 25, line = 40, posted = true, over = false, at = 0 } -- normal traffic
    run(0.2)
    T.truthy(sees("36") and not sees("+11") and not sees("SPD"))
    now.radar.limit, now.radar.front, now.radar.rear = nil, nil, nil
    run(0.2)
    T.truthy(sees("RADAR / MPH") and sees("--") and not sees("SIGN") and not sees("EST."))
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

T.test("panel: service captions follow the current response even without voices", function()
    fresh()
    local old = { current = true, expires = now.clock + 6 }
    Events.emit("speech", { title = "Radio", body = "Dispatch: On the way.", radio = { old } })
    run(0.3)
    T.truthy(sees("On the way."))
    old.current = false
    Events.emit("speech", { title = "Radio", body = "Dispatch: On scene.", radio = { {current = true, expires = now.clock + 1} } })
    run(0.3)
    T.truthy(sees("On scene.") and not sees("On the way."))
    run(1.1)
    T.equal(sees("On scene."), false)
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

T.test("panel: the last caption slot keeps the reply without interrupting the person on screen", function()
    for _, answer in { "Driver: In the glove box.", "In the glove box." } do
        fresh()
        local pending = {}
        for i = 1, 5 do
            pending[i] = { spoken = false, over = false }
            Events.emit("speech", { title = "Contact", body = "Line " .. i, voices = { pending[i] } })
        end
        run(0.2)
        local reply = { spoken = false, over = false }
        Events.emit("speech", { title = "Sam", body = "You: Where is it?\n" .. answer, voices = { [2] = reply } })
        for i = 1, 5 do
            run(0.2)
            T.truthy(sees("Line " .. i))
            pending[i].spoken, pending[i].over = true, true
        end
        run(0.2)
        T.truthy(sees("Sam") and sees("In the glove box.") and not sees("Where is it?"))
        reply.spoken, reply.over = true, true
        run(0.2)
        T.equal(sees("COMMUNICATIONS"), false)
    end
end)

T.test("panel: only a question and a civilian reply are a paired exchange", function()
    T.truthy(Text.exchange({ "You: Where?", "Driver: There." }))
    T.truthy(Text.exchange({ "You: Where?", "There." }))
    for _, other in { "You: Look.", "Crew: Copy.", "Dispatch: Stand by.", "" } do
        T.equal(Text.exchange({ "You: Where?", other }), false)
    end
    T.equal(Text.exchange({ "Dispatch: Copy.", "Driver: There." }), false)
    T.equal(Text.exchange({ "You: Where?", "There.", "Another line." }), false)
end)

T.test("panel: a reply heard behind a caption gets its own reading time", function()
    fresh()
    local next_voice = { spoken = true, over = false }
    Events.emit("speech", { title = "Sam", body = "It was a blue car." })
    Events.emit("speech", { title = "Pat", body = "I saw it too.", voices = { next_voice } })
    run(1)
    next_voice.over = true
    run(1.8)
    T.truthy(sees("Pat") and sees("I saw it too."))
    run(1.9)
    T.truthy(sees("I saw it too."))
    run(0.6)
    T.equal(sees("COMMUNICATIONS"), false)
end)

T.test("panel: a speaking radio line finishes before a delayed reply and expired updates stay gone", function()
    fresh()
    local tag = { current = true, expires = now.clock + 1 }
    local live = { spoken = true, over = false }
    Events.emit("speech", { title = "Radio", body = "Dispatch: Checking.\nCrew: Still moving.", radio = { tag, tag }, voices = { live } })
    local late = { spoken = true, over = false }
    Events.emit("speech", { title = "Witness", body = "Just past the bank.", voices = { late } })
    run(0.3)
    late.over = true
    run(1)
    T.truthy(sees("Checking."))
    live.over = true
    run(1.8)
    T.truthy(sees("Just past the bank.") and not sees("Still moving."))
    run(1)
    T.equal(sees("COMMUNICATIONS"), false)
end)

T.test("panel: a real return immediately replaces a voice test, including a silent preview", function()
    fresh()
    local Voice = require("lfr/voice/voice")
    Voice.sample()
    run(0.2)
    T.truthy(sees(Text.t("lookup.say.sample")))
    local line = { spoken = true, over = false }
    Events.emit("speech", { title = "Radio", body = "Dispatch: Check the plate.", voices = { line } })
    run(0.1)
    T.truthy(sees("Check the plate.") and not sees(Text.t("lookup.say.sample")))
    Events.emit("speech", { title = "Test", body = "Dispatch: Another sample.", preview = true })
    line.spoken, line.over = false, true -- volume set to zero mid-sentence
    run(1)
    T.truthy(sees("Check the plate."))
    T.wait(0)
    run(2)
    T.equal(sees("COMMUNICATIONS"), false)
end)

T.test("panel: a dispatch reply remains readable on a menu and in the sample editor", function()
    fresh()
    open()
    Events.emit("speech", { title = "Radio", body = "Dispatch: Stand by for a plate return." })
    run(0.2)
    T.truthy(menu_is_open() and sees("Dispatch") and sees("Stand by for a plate return."))
    for _ = 1, 7 do key("DOWN") end
    T.wait(0)
    key("RETURN") key("RETURN")
    T.wait(0)
    T.truthy(sees("HUD PREVIEW  /  SAMPLE DATA") and sees("Stand by for a plate return."))
    for _ = 1, 3 do run(1) T.wait(0) end
    T.equal(sees("Stand by for a plate return."), false)
    open()
end)

T.test("panel: a part of the HUD that was moved is saved, and can be put back", function()
    T.wait(0)
    fresh()
    open()
    for _ = 1, 7 do key("DOWN") end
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
    T.truthy(sees(Text.t("panel.call.new")) and sees(Text.t("panel.call.offered", { key = Keybinds.label("accept", now.pad) })))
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
        local n = if now.call.stage == "offered" then 6 else 4
        for _ = 1, n do key("DOWN") end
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

T.test("panel: the computer has a row that opens it, only in a car", function()
    fresh()
    open()
    for _ = 1, 6 do key("DOWN") end
    T.truthy(sees(Text.t("key.computer")))
    key("RETURN")
    T.equal(got, { "key.computer" })
    T.equal(menu_is_open(), false)
    fresh()
    car = nil
    open()
    T.equal(sees(Text.t("key.computer")), false)
    T.equal(got, {})
end)

T.test("panel: pedestrian contact is offered only on foot and never replaces a selected computer", function()
    fresh()
    open()
    for _ = 1, 6 do key("DOWN") end
    T.equal(sees(Text.t("panel.contact")), false)
    car = nil
    run(0.2)
    key("RETURN")
    T.equal(got, {})
    T.truthy(menu_is_open())
    open() open()
    -- Career is in Duty. On foot the contact row immediately follows Settings.
    for _ = 1, 7 do key("DOWN") end
    T.truthy(sees(Text.t("panel.contact")) and sees("8 / 10"))
    key("RETURN")
    T.equal(got, { "contact.request" })
    T.equal(menu_is_open(), false)
end)

T.test("panel: dispatch runs a plate, and a license only when you have one", function()
    local Lookup = require("lfr/stop/lookup")
    local asked = {}
    Events.on("radio.run", function(what) table.insert(asked, what) end)
    local function radio(row)
        fresh()
        open()
        for _ = 1, 4 do key("DOWN") end
        key("RETURN")
        for _ = 1, row do key("DOWN") end
        key("RETURN")
    end
    radio(3)
    T.equal(asked, { "plate" })
    T.equal(menu_is_open(), false)
    radio(4)
    T.equal(asked, { "plate" })
    Lookup.hold({ name = "Ana Test" })
    radio(4)
    T.equal(asked, { "plate", "name" })
    Lookup.hold(nil)
end)

T.test("panel: it does not open over the computer", function()
    fresh()
    now.computer = true
    open()
    T.equal(menu_is_open(), false)
    now.computer = false
end)

T.test("panel: act on the offer directly, never abandon a call that is already accepted", function()
    fresh()
    now.call.stage, now.call.title = "offered", "Test"
    open()
    T.truthy(sees(Text.t("panel.radio.accept")))
    key("RETURN")
    T.equal(got, { "key.accept" })
    fresh()
    open()
    key("DOWN")
    now.call.stage = "en_route"
    run(0.2)
    key("RETURN")
    T.equal(got, {})
    T.truthy(menu_is_open())
    now.call.stage, now.call.title = nil, nil
end)

T.test("panel: backup and air support lead a chase menu and go stale when it ends", function()
    fresh()
    now.stop.driver, now.stop.chase = T.handle(42), "vehicle"
    open()
    T.truthy(sees(Text.t("panel.radio.backup")) and sees(Text.t("services.helicopter")))
    key("DOWN")
    now.stop.driver, now.stop.chase = nil, nil
    run(0.2)
    key("RETURN")
    T.truthy(menu_is_open())
    T.equal(got, {})
end)

T.test("panel: full dispatch and the sixth unit share a compact selector, stale orders expire", function()
    local Rows = require("lfr/ui/panel_rows")
    local Backup = require("lfr/backup/backup")
    local oldView, oldOn, oldCount = Backup.view, State.now.duty.on, State.now.backup.units
    local token, dispatched, target = 620, 0, nil
    State.now.duty.on, State.now.backup.units = true, 0
    Events.on("backup.full", function() dispatched += 1 end)
    Events.on("backup.command", function(e) target = e.token end)
    Backup.view = function(slot)
        if slot == 6 then return { token = token, ready = true, held = false, agency = "LFR", stage = "on_scene" } end
        return nil
    end
    local radio = Rows.pages(function() end).radio_page
    local facts = { vehicle = false, lights = false }
    local values = Rows.values(radio, facts)
    T.truthy(values["backup_full.enabled"])
    Rows.act("backup_full", nil)
    T.equal(dispatched, 1)
    State.now.backup.units = 6
    Rows.act("backup_slot", 6)
    values = Rows.values(radio, facts)
    T.equal(values["backup_full.enabled"], false)
    T.equal(values.backup_slot, 6)
    T.truthy(values["unit.hold.enabled"])
    token = 621
    Rows.act("unit.hold", nil)
    T.equal(target, nil)
    Rows.values(radio, facts)
    Rows.act("unit.hold", nil)
    T.equal(target, 621)
    Backup.view, State.now.duty.on, State.now.backup.units = oldView, oldOn, oldCount
end)
