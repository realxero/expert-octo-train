--!nonstrict
-- First duty and the real Radio rows, with a simulated player and store.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Keybinds = require("lfr/core/keybinds")
local Settings = require("lfr/core/settings")
local Store = require("lfr/core/store")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local Places = require("lfr/data/callout_places")
local CaseFile = require("lfr/stop/case_file")
local Rows = require("lfr/ui/panel_rows")
local Calls = require("lfr/calls/calls")

local now, saved, notices = State.now, {}, {}
local AUTO = "lfr.dispatch_available"
Store.get = function(id) return saved[id] end
Store.set = function(id, value) saved[id] = value end
Native.is_dead = function() return false end
Native.position = function() return Places[1].x + 500, Places[1].y, 4 end
now.player.ped, now.player.visible = T.handle(1), true
Settings.set("callouts", true)
Settings.set("patrol_car", true)
Events.on("notice", function(e) table.insert(notices, e) end)

local function duty(on, station)
    table.clear(notices)
    now.duty.on, now.duty.agency = on, if on then "vcpd" else nil
    Events.emit("duty.changed", { on = on, station = station })
end

local function advance(s)
    now.clock += s
    Calls.tick(0.05)
end

local function load_dispatch()
    for i = 1, 150 do
        advance(0.05)
        if i % 4 == 0 then T.wait(0) end
    end
end

local facts = { vehicle = false, lights = false, stage = nil }
local radio
local function enabled(id)
    return Rows.values(radio, facts)[id .. ".enabled"]
end

T.test("dispatch: first shift shows real bindings and waits for an explicit check-in", function()
    T.wait(0)
    CaseFile.start()
    Calls.start()
    radio = Rows.pages(function() end).radio_page
    T.equal(enabled("panel.radio.available"), false)
    T.truthy(Keybinds.set("menu", "Alt+L", nil))
    now.pad = false
    duty(true, false)
    local note = notices[1]
    T.equal(note.id, "call.first_shift")
    T.equal(note.topic, "call.availability")
    T.equal(note.values.unit, Text.t("call.unit", { agency = "VCPD" }))
    T.equal(note.values.menu, Keybinds.label("menu", false))
    T.truthy(string.find(Text.t(note.id, note.values), "Alt + L", 1, true))
    T.equal(now.call.automatic, false)
    load_dispatch()
    advance(400)
    T.equal(now.call.stage, nil)
    duty(false)
    now.pad = true
    duty(true, true)
    note = notices[1]
    T.equal(note.id, "call.first_station")
    T.equal(note.values.menu, Keybinds.label("menu", true))
    T.truthy(string.find(Text.t(note.id, note.values), note.values.menu, 1, true))
end)

T.test("dispatch: a manual offer before check-in does not resume automatic calls after reload", function()
    T.wait(0)
    Rows.act("call_request")
    T.equal(now.call.stage, "offered")
    Events.emit("key.decline")
    T.truthy(saved["lfr.callouts"])
    table.clear(notices)
    local on = Events.on
    Events.on = function() end -- reuse the original handlers
    Calls.start()
    Events.on = on
    T.equal(now.call.automatic, false)
    T.equal(notices[1].id, "call.first_shift")
    load_dispatch()
    advance(400)
    T.equal(now.call.stage, nil)
end)

T.test("dispatch: Busy skips the introduction and permits a requested call without resuming offers", function()
    T.wait(0)
    T.truthy(enabled("panel.radio.busy"))
    Rows.act("panel.radio.busy")
    T.equal(saved[AUTO], false)
    duty(false)
    duty(true)
    T.equal(#notices, 0)
    now.custody.on = true
    T.equal(enabled("call_request"), false)
    Rows.act("call_request")
    T.equal(now.call.stage, nil)
    now.custody.on = false
    T.truthy(enabled("call_request"))
    Rows.act("call_request")
    T.equal(now.call.stage, "offered")
    advance(1)
    T.equal(now.call.stage, "offered")
    T.equal(now.call.automatic, false)
    duty(false)
    T.equal(now.call.stage, nil)
    duty(true)
    advance(1)
    advance(400)
    T.equal(now.call.stage, nil)
    Rows.act("panel.radio.available")
    T.equal(saved[AUTO], true)
    T.equal(Rows.values(radio, facts)["panel.radio.available.text"], Text.t("panel.radio.current"))
    advance(1)
    advance(400)
    T.equal(now.call.stage, "offered")
    Rows.act("panel.radio.busy")
    advance(1)
    T.equal(now.call.stage, "offered") -- only future offers are paused
    Events.emit("key.decline")
    advance(1)
    advance(400)
    T.equal(now.call.stage, nil)
end)

T.test("dispatch: disabled calls and off duty reject even stale availability actions", function()
    Settings.set("callouts", false)
    T.equal(enabled("panel.radio.available"), false)
    T.equal(enabled("panel.radio.busy"), false)
    T.equal(enabled("call_request"), false)
    Rows.act("panel.radio.available")
    Rows.act("call_request")
    T.equal(saved[AUTO], false)
    T.equal(now.call.stage, nil)
    duty(false)
    Settings.set("callouts", true)
    Rows.act("panel.radio.available")
    T.equal(saved[AUTO], false)
    T.equal(now.call.stage, nil)
end)

T.test("dispatch: reload respects Busy, Available and existing players without a preference", function()
    T.wait(0)
    -- Exercise initialization alone without registering another copy of the same handlers.
    local on = Events.on
    Events.on = function() end
    saved[AUTO] = false
    Calls.start()
    T.equal(now.call.automatic, false)
    saved[AUTO] = true
    Calls.start()
    T.equal(now.call.automatic, true)
    saved[AUTO] = nil
    T.truthy(saved["lfr.callouts"])
    Calls.start()
    T.equal(now.call.automatic, true)
    saved["lfr.callouts"] = nil
    local book = CaseFile.book
    CaseFile.book = function() return { status = function() return "loading" end } end
    Calls.start() -- a saved contact list still loading
    T.equal(now.call.automatic, true)
    CaseFile.book, Events.on = book, on
end)
