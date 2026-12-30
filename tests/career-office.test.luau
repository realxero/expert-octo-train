--!nonstrict
-- The career connected to the game: duty, stops, calls, chases and the court, with the real store, settings and menu rows.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Store = require("lfr/core/store")
local Office = require("lfr/career/office")
local Rows = require("lfr/ui/panel_rows")

local now = State.now
local told = {}
Events.on("notice", function(e) table.insert(told, e) end)
Office.random = function() return 0 end

local started = false
local function open_office() -- the listeners are there once
    if not started then started = true Office.start() return end
    local on = Events.on
    Events.on = function() end
    Office.start()
    Events.on = on
end
local function run(s)
    for _ = 1, math.ceil(s) do now.clock += 1 Office.tick(1) end
    T.wait(0)
end
local function restart() open_office() run(3) end
local function fresh()
    now.duty.on, now.duty.agency = false, nil
    Settings.set("career", true)
    Store.set("lfr.career", nil) Store.set("lfr.career.damaged", nil)
    restart()
    table.clear(told)
end
local function duty(on, agency)
    now.duty.on, now.duty.agency = on, agency
    Events.emit("duty.changed", { on = on })
    run(2)
end
local function said(id) for _, e in told do if e.id == id then return e end end return nil end
local function warn_one(reason) Events.emit("stop.ended", { warned = true, citations = {}, reason = reason ~= false, improper = false }) run(1) end
local function verdict(id, outcome) Events.emit("court.decided", { id = id, charges = { { outcome = outcome } } }) run(1) end
local pages = Rows.pages(function() end)
local facts = { vehicle = false, lights = false, stage = nil }
local function row(page, id)
    Rows.values(pages[page], facts)
    for _, r in pages[page].rows do if r.id == id then return r end end
    return nil
end

T.test("career: a shift counts what you did, and the report says so", function()
    fresh()
    duty(true, "vcpd")
    T.equal(row("career_page", "career_rank").value, "OFFICER")
    warn_one() warn_one()
    Events.emit("stop.ended", { warned = false, citations = { { id = "lfr.offense.speeding", fine = 100 } }, reason = true, improper = false })
    Events.emit("stop.booked", { charges = {}, improper = false }) -- a warrant alone
    Events.emit("call.over", { id = "lfr.callout.gator_queue", result = "resolved", fits = true })
    Events.emit("call.over", { id = "lfr.callout.gator_queue", result = "missed" })
    Events.emit("chase.over", "called_off")
    run(600)
    T.equal(row("career_page", "career_shift").value, "10 MIN")
    duty(false)
    local text = said("career.report").values.report
    T.truthy(string.find(text, "Three stops: two warnings, one ticket", 1, true))
    T.truthy(string.find(text, "XP", 1, true))
    T.truthy(said("career.awards.more"))
    T.equal(Office.book().xp, 12 + 12 + 6 + 15 + 20 + 10)
    T.equal(Office.book().on, false)
    local all = {}
    row("career_last", "")
    for _, r in pages.career_last.rows do table.insert(all, r.label) end
    T.truthy(string.find(table.concat(all, "|"), "One arrest: one booked", 1, true))
    T.equal(row("career_awards", "lfr.career.first_contact").value, "EARNED")
    T.equal(row("career_awards", "lfr.career.local_legend").value, "--")
end)

T.test("career: on and off again gives no report", function()
    fresh()
    duty(true, "vcpd") duty(false)
    T.equal(#told, 0)
end)

T.test("career: without a department and as a sheriff", function()
    fresh()
    duty(true, nil)
    T.equal(Office.book().on, true)
    duty(false)
    duty(true, "mcso")
    T.equal(Office.book().title, "Deputy")
    duty(false)
    restart()
    T.equal(Office.book().title, "Deputy")
end)

T.test("career: freed prisoners, improper searches and stops without a reason", function()
    fresh()
    duty(true, "vcpd")
    Events.emit("stop.ended", { warned = false, citations = {}, reason = true, improper = false, arrested = { "lfr.offense.dui" } })
    warn_one(false)
    Events.emit("stop.booked", { charges = { "lfr.offense.dui", "lfr.offense.dui" }, improper = true })
    run(70)
    duty(false)
    local text = table.concat(Office.last(), "|")
    T.truthy(string.find(text, "Two arrests: one booked, one released", 1, true))
    T.truthy(string.find(text, "Tip:", 1, true))
end)

T.test("career: it survives a restart, also in the middle of a shift", function()
    fresh()
    duty(true, "vcpd")
    warn_one() run(100)
    restart() -- a reload, still on duty
    T.equal(Office.book().on, true)
    warn_one() run(1)
    now.duty.on = false -- the game was closed, and you come back off duty
    restart()
    T.equal(Office.book().on, false)
    T.equal(Office.book().xp, 24)
    T.truthy(said("career.report"))
    local lines = #Office.last()
    restart()
    T.equal(Office.book().xp, 24)
    T.equal(#Office.last(), lines)
end)

T.test("career: a promotion is told", function()
    fresh()
    for _ = 1, 4 do
        duty(true, "vcpd")
        for _ = 1, 6 do warn_one() end
        for _ = 1, 3 do Events.emit("call.over", { id = "lfr.callout.gator_queue", result = "resolved", fits = true }) end
        run(1810)
        duty(false)
    end
    T.equal(said("career.promotion").values.title, "Senior Officer")
    T.equal(row("career_page", "career_rank").value, "SENIOR OFFICER")
end)

T.test("career: the sandbox keeps its own book, and each verdict goes where its case belongs", function()
    fresh()
    duty(true, "vcpd")
    Events.emit("court.filed", "c-000000001")
    warn_one() run(70)
    Settings.set("career", false) run(2)
    T.truthy(said("career.report"))
    T.equal(Office.book().title, nil)
    T.equal(Office.book().on, true)
    T.equal(row("career_page", "career_rank").value, "SANDBOX")
    Events.emit("court.filed", "c-000000002") run(2)
    verdict("c-000000001", "guilty") -- the career's
    Settings.set("career", true) run(2)
    verdict("c-000000002", "guilty") -- the sandbox's
    run(70) duty(false)
    T.equal(Office.book().xp, 12 + 30)
    verdict("c-000000001", "guilty") -- once only
    duty(true, "vcpd") run(70) duty(false)
    T.equal(Office.book().xp, 12 + 30)
end)

T.test("career: a damaged file is left as it is, a damaged part is kept aside", function()
    fresh()
    duty(true, "vcpd") warn_one() run(70) duty(false)
    local good = Store.get("lfr.career")
    for _, bad in { "x", { version = 2, rows = good.rows }, { version = 1, rows = { "a", "b" } } } do
        Store.set("lfr.career", bad)
        restart()
        T.equal(Office.status(), "unreadable")
        duty(true, "vcpd") warn_one() duty(false)
        Office.stop("quit")
        T.equal(Store.get("lfr.career"), bad)
        T.equal(row("career_page", "career_rank").value, "NOT READABLE")
    end
    local part = { version = 1, rows = table.clone(good.rows), sandbox = { 1, "c-000000009" }, last = "?", kind = 5 }
    part.rows[3] = "R3|broken"
    Store.set("lfr.career", part)
    restart()
    T.equal(Office.status(), "ready")
    T.equal(Office.book().xp, 12)
    T.equal(Store.get("lfr.career.damaged").rows[3], "R3|broken")
end)

T.test("career: what is saved stays small", function()
    fresh()
    Settings.set("career", false)
    duty(true, "vcpd")
    for i = 1, 90 do Events.emit("court.filed", string.format("c-%09d", i)) end
    warn_one() run(70) duty(false)
    local s = Store.get("lfr.career")
    T.equal(#s.sandbox, 64)
    local size = 0
    for _, list in { s.rows, s.sandbox, s.last } do for _, line in list do size += #line + 3 end end
    T.truthy(size < 6500)
end)
