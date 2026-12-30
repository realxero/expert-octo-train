--!nonstrict
-- Persistence at the boundary between contacts, the court and career. Only the simulated store is used.
local T = require("vise_test")
local Store = require("lfr/core/store")
local CaseFile = require("lfr/stop/case_file")
local Office = require("lfr/court/office")
local Talk = require("lfr/stop/talk")

local function person(name)
    return { name = name, age = 30, personality = "lfr.personality.friendly", license = "license.valid",
        registration = "registration.valid", insurance = "insurance.valid", papers = {}, visible = {} }
end

local function reopen()
    T.wait(0)
    CaseFile.start()
    local b = CaseFile.book()
    for _ = 1, 50 do
        if b.status() ~= "loading" then break end
        T.wait(0)
        CaseFile.tick()
    end
    T.truthy(select(2, b.status()))
    return b
end

local function fresh()
    Store.set("lfr.court", nil)
    Store.set("lfr.career", nil)
    Store.set("lfr.records", nil)
    return reopen()
end

local function ticket(name)
    local c = CaseFile.open_contact(person(name))
    T.truthy(c)
    T.truthy(CaseFile.close_contact(c, { { id = "lfr.offense.trespass", fine = 100 } }, true))
    Office.tick(0.05)
    return c
end

T.test("case file: a court write ahead of records cannot attach an old case to the next person", function()
    fresh()
    local first = CaseFile.open_contact(person("Earlier contact"))
    T.truthy(CaseFile.close_contact(first, {}, true))
    local earlier = Store.get("lfr.records")
    Office.start()
    for _ = 1, 2 do T.wait(0); Office.tick(1) end
    local lost = ticket("Old case")
    T.equal(#Office.open(), 1)

    -- The records key did not reach disk. The court key did.
    Store.set("lfr.records", earlier)
    local b = reopen()
    local later = ticket("New case")
    T.equal(b.getPerson(lost.person), nil)
    T.truthy(b.getPerson(first.person))
    T.truthy(lost.person ~= later.person and lost.stop ~= later.stop)
    T.equal(#Office.open(), 2)
    T.equal(Store.get("lfr.court").last_stop, 6)
end)

T.test("case file: the newest of all three files sets the first available ID", function()
    fresh()
    Store.set("lfr.court", { version = 1, last_stop = 10 })
    Store.set("lfr.career", { version = 1, last_stop = 15 })
    reopen()
    local c = CaseFile.open_contact(person("New contact"))
    T.equal(c.person, "p-000000016")
    T.equal(c.stop, "s-000000017")
    T.truthy(CaseFile.close_contact(c, {}, true))
    reopen()
    local next_contact = CaseFile.open_contact(person("Another"))
    T.equal(next_contact.person, "p-000000018")
    T.equal(next_contact.stop, "s-000000019")
    T.truthy(CaseFile.close_contact(next_contact, {}, true))
end)

T.test("case file: a confirmed booking never needs a second warrant write", function()
    local b = fresh()
    local c = Talk.new_case(person("Booked"), {})
    local known = { ped = "", model = "", person = c.person }
    CaseFile.meet(c, known, "0xA", "LFR 123")
    T.truthy(b.setWarrant(known.record, { status = "active", reference = "W-1" }))
    T.truthy(CaseFile.confirm(c, known.record, "W-1"))
    b.setWarrant = function() return false, "unexpected second write" end
    c.booked = true
    CaseFile.close(c, true)
    local p = reopen().getPerson(known.record)
    T.equal(p.warrant, { status = "cleared", reference = "W-1" })
    T.equal(p.history[1].status, "completed")
    T.truthy(p.history[1].outcome.warrant_arrest)
end)
