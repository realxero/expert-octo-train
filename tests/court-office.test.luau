--!nonstrict
-- The court in the game, with the real records, store and pages. The clock is a stand-in.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Store = require("lfr/core/store")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local CaseFile = require("lfr/stop/case_file")
local Talk = require("lfr/stop/talk")
local Known = require("lfr/stop/known")
local Pages = require("lfr/cad/pages")
local Docket = require("lfr/court/docket")
local Office = require("lfr/court/office")

local t = Text.t
local now = State.now
local SPEEDING, RECKLESS, FLEE = "lfr.offense.speeding", "lfr.offense.reckless_driving", "lfr.offense.fleeing"
local minute, tells = 600, true
Native.model = function() return "0xA" end
Native.call = function(name)
    if name == "CLOCK::GET_CLOCK_HOURS" then return tells, math.floor(minute / 60) % 24 end
    if name == "CLOCK::GET_CLOCK_MINUTES" then return tells, minute % 60 end
    return true, nil
end
local latest
Events.on("case.closed", function(c) latest = c end)
local told, filed, decided = {}, {}, {}
Events.on("court.filed", function(id) table.insert(filed, id) end)
Events.on("court.decided", function(v) table.insert(decided, v) end)
Events.on("notice", function(e) table.insert(told, e) end)
local seed = 1
Office.random = function() seed = (seed * 16807) % 2147483647 return (seed - 1) / 2147483646 end

local started = false
local function open_office() -- the listener is there once
    if not started then started = true Office.start() return end
    local on = Events.on
    Events.on = function() end
    Office.start()
    Events.on = on
end
local function restart() -- the mod starts again with what is in the store
    CaseFile.start()
    for i = 1, 50 do
        CaseFile.tick()
        if i % 5 == 0 and CaseFile.book().status() == "loading" then T.wait(0) end
    end
    open_office()
    for _ = 1, 3 do T.wait(0); Office.tick(1) end
end
local function fresh()
    now.player.ped, now.player.visible, now.duty.on, now.call.stage = T.handle(1), true, true, nil
    minute, tells = 600, true
    Store.set("lfr.records", nil) Store.set("lfr.court", nil)
    restart()
    table.clear(told)
end
local function days(n)
    for i = 1, n do
        for _ = 1, 3 do T.wait(0); minute += 480 Office.tick(1) end
        for _ = 1, 25 do Office.tick(1) end -- as long as two verdicts are apart
        T.wait(0)
    end
end
local function person(name, license)
    return { name = name, age = 30, personality = "lfr.personality.friendly", license = license or "license.valid",
        registration = "registration.valid", insurance = "insurance.valid", papers = {}, visible = {} }
end
local n = 0
-- a stop that ends with these. how: the evidence for each
local function stop(name, citations, charges, how, record, license)
    n += 1
    local c = Talk.new_case(person(name, license), {})
    local known = { ped = "", model = "", person = c.person, record = record }
    CaseFile.stopped(c, known, "0xE" .. n, T.handle(3))
    CaseFile.meet(c, known, "0xE" .. n, nil)
    for _, id in citations do table.insert(c.cited, { id = id, fine = 120 }) Talk.prove(c, id, how) end
    for _, id in charges do table.insert(c.charges, id) Talk.prove(c, id, how) end
    c.booked = #charges > 0
    CaseFile.close(c, true)
    Office.tick(0.05)
    return known.record
end
local function saved() return Store.get("lfr.court") end
local function find(view, label)
    for _, r in view.rows do if r.label == label then return r end end
    return nil
end
local function until_warrant() -- somebody who did not come
    for i = 1, 400 do
        local id = stop("Driver " .. i, {}, { FLEE }, "observation")
        days(8)
        local v = Office.verdicts()[#Office.verdicts()]
        if v.warrant then return id, v end
    end
    error("nobody missed a hearing")
end

T.test("office: a citation is filed, heard when its day comes, told, and stays on file", function()
    fresh()
    local id = stop("Ana Test", { SPEEDING }, {}, "measurement")
    local open = Office.open()
    T.equal(#open, 1); T.equal(open[1].name, "Ana Test"); T.equal(open[1].view.person_id, id)
    T.equal(open[1].view.charges[1].score, 7); T.equal(open[1].view.charges[1].fine, 120)
    T.truthy(open[1].days >= 2 and open[1].days <= 7)
    T.equal(told[1].id, "court.filed"); T.equal(told[1].values, { name = "Ana Test", days = open[1].days })
    days(open[1].days - 1)
    T.equal(#Office.verdicts(), 0)
    days(2)
    T.equal(#Office.open(), 0); T.equal(#Office.verdicts(), 1); T.equal(#told, 2); T.equal(told[2].id, "court.verdict")
    T.equal(decided[#decided].id, filed[#filed]); T.truthy(decided[#decided].charges[1].outcome ~= nil)
    T.truthy(string.find(t("court.verdict", told[2].values), "^Court, Ana Test: "))
    T.equal(string.find(t("court.verdict", told[2].values), "{", 1, true), nil)
    days(8); T.equal(#told, 2)
end)

T.test("office: tickets and an arrest at one stop are two cases, and nothing on record is no case", function()
    fresh()
    stop("Ana Test", { SPEEDING }, { RECKLESS }, "observation")
    T.equal(#Office.open(), 2)
    T.equal(#told, 1)
    stop("Bo Test", {}, {}, "observation")
    T.equal(#Office.open(), 2)
end)

T.test("office: a call with a citation goes to court, on what both of them said", function()
    fresh()
    local c = CaseFile.open_contact(person("Cal Test"))
    CaseFile.close_contact(c, { { id = "lfr.offense.trespass", fine = 100 } }, true)
    Office.tick(0.05)
    local o = Office.open()[1]
    T.equal(o.name, "Cal Test"); T.equal(o.view.source, "citation"); T.equal(o.view.charges[1].score, 4)
end)

T.test("office: cases, verdicts and the time are there after a restart, and no case is heard twice", function()
    fresh()
    for i = 1, 6 do stop("Driver " .. i, { SPEEDING }, {}, "observation") end
    days(4)
    local open, decided = #Office.open(), #Office.verdicts()
    T.equal(open + decided, 6)
    Office.stop("shutdown")
    T.truthy(Store.flush())
    restart()
    T.equal(#Office.open(), open); T.equal(#Office.verdicts(), decided)
    days(20)
    T.equal(#Office.open(), 0); T.equal(#Office.verdicts(), 6)
    local seen = {}
    for _, v in Office.verdicts() do T.equal(seen[v.id], nil) seen[v.id] = true end
end)

T.test("office: a mixed incident retains its record and profile through both hearings and restart", function()
    T.wait(0)
    fresh()
    local Settings = require("lfr/core/settings")
    Settings.set("career", false)
    local person_id = stop("Jordan Test", { SPEEDING }, { RECKLESS }, "observation")
    local incident = latest.stop
    T.equal(latest.profile, "sandbox")
    Settings.set("career", true)
    restart()
    T.equal(find(Pages.view("history", "person." .. person_id), t("cad.incident")).value, incident)
    T.equal(#Office.open(), 2)
    for _, row in Office.open() do
        T.equal(Office.incident(row.view.id), incident)
        T.equal(find(Pages.view("court", "case." .. row.view.id), t("cad.incident")).value, incident)
    end
    days(9)
    restart()
    T.equal(#Office.verdicts(), 2)
    for _, v in Office.verdicts() do
        T.equal(v.stop, incident); T.equal(v.profile, "sandbox")
        T.equal(find(Pages.view("court", "verdict." .. v.id), t("cad.incident")).value, incident)
    end
    local legacy = saved()
    local links = legacy.links
    T.equal(#links, 38)
    legacy.links = string.sub(links, 1, 9) .. "C" .. string.sub(links, 11)
    T.equal(Docket.decode(legacy), nil)
    legacy.links = "999999998" .. string.sub(links, 10)
    T.equal(Docket.decode(legacy), nil)
    legacy.links = string.sub(links, 1, 10) .. "999999998" .. string.sub(links, 20)
    T.equal(Docket.decode(legacy), nil)
    legacy.links = nil
    local d = Docket.decode(legacy)
    T.equal(d.verdicts[1].profile, nil)
    legacy.links = "broken"
    T.equal(Docket.decode(legacy), nil)
end)

T.test("office: a stop just before the game closes is filed as well", function()
    fresh()
    local c = Talk.new_case(person("Late Test"), {})
    local known = { ped = "", model = "", person = c.person }
    CaseFile.meet(c, known, "0xLATE", nil)
    c.cited = { { id = SPEEDING, fine = 120 } } Talk.prove(c, SPEEDING, "observation")
    CaseFile.close(c, true)
    Office.stop("shutdown")
    T.equal(#saved().cases, 1)
end)

T.test("office: a clock that is set back or not told does not move a hearing away", function()
    fresh()
    stop("Ana Test", { SPEEDING }, {}, "observation")
    local left = Office.open()[1].days
    minute = 540 Office.tick(1)
    T.equal(Office.open()[1].days, left)
    tells = false
    for i = 1, 8 * 48 do Office.tick(60) if i % 40 == 0 then T.wait(0) end end
    T.equal(#Office.verdicts(), 1)
end)

T.test("office: verdicts wait while somebody is stopped, at a call and off duty", function()
    fresh()
    stop("Ana Test", { SPEEDING }, {}, "observation")
    local c = Talk.new_case(person("Bo Test"), {})
    CaseFile.stopped(c, { ped = "", model = "", person = c.person }, "0xE", T.handle(3))
    days(9); T.equal(#Office.verdicts(), 0)
    CaseFile.close(c, false)
    now.duty.on = false days(1); T.equal(#Office.verdicts(), 0)
    now.duty.on, now.call.stage = true, "on_scene" days(1); T.equal(#Office.verdicts(), 0)
    now.call.stage = nil days(1); T.equal(#Office.verdicts(), 1)
end)

T.test("office: convictions count and weigh in the next case", function()
    fresh()
    local id = nil
    for _ = 1, 6 do id = stop("Ana Test", { SPEEDING }, {}, "measurement", id) days(9) end
    local won = 0
    for _, v in Office.verdicts() do
        if v.charges[1].outcome ~= "not_guilty" and v.charges[1].outcome ~= "dismissed" then won += 1 end
    end
    T.truthy(won > 0); T.equal(Office.convictions(id), won)
    stop("Ana Test", { SPEEDING }, {}, "measurement", id)
    T.equal(Office.open()[1].view.prior_convictions, won)
end)

T.test("office: a suspension is in the records, and ends", function()
    fresh()
    local id
    for i = 1, 100 do
        id = stop("Driver " .. i, {}, { FLEE }, "observation", nil, "license.not_carried")
        days(8)
        if CaseFile.book().getPerson(id).license == "license.suspended" then break end
    end
    local book = CaseFile.book()
    T.equal(book.getPerson(id).license, "license.suspended")
    book.setLicense(id, "license.valid") -- as if the game had closed between the two files
    restart() Office.tick(1) Office.tick(1)
    book = CaseFile.book()
    T.equal(book.getPerson(id).license, "license.suspended")
    days(62)
    T.equal(book.getPerson(id).license, "license.not_carried")
end)

T.test("office: who does not come gets a warrant, once, also when it was not written the first time", function()
    fresh()
    local id, v = until_warrant()
    Office.tick(1)
    local book = CaseFile.book()
    T.equal(book.getPerson(id).warrant, { status = "active", reference = v.id })
    T.equal(Office.in_jail(id), false)
    book.setWarrant(id, { status = "cleared", reference = v.id }) -- served
    restart() days(1)
    T.equal(CaseFile.book().getPerson(id).warrant.status, "cleared")
end)

T.test("office: with too many warrants the oldest is withdrawn, so that the records never fill up with them", function()
    fresh()
    local book, ids = CaseFile.book(), {}
    for i = 1, 14 do
        ids[i] = stop("Driver " .. i, {}, {}, "observation")
        book.setWarrant(ids[i], { status = "active", reference = string.format("c-%09d", 100 + i) })
    end
    days(1) for _ = 1, 5 do Office.tick(1) end
    for i, id in ids do T.equal(book.getPerson(id).warrant.status, if i <= 2 then "cleared" else "active") end
end)

T.test("office: whoever is in jail does not drive around", function()
    fresh()
    local id
    for i = 1, 60 do
        id = stop("Driver " .. i, {}, { FLEE }, "observation") days(8)
        if Office.in_jail(id) then break end
    end
    T.truthy(Office.in_jail(id))
    local returning, asked = CaseFile.returning, nil
    CaseFile.returning = function(_, is_here) asked = is_here(id) return nil end
    Known.of(T.handle(50), "0xD", "0xE")
    T.equal(asked, true)
    days(31); Known.of(T.handle(51), "0xD", "0xE"); T.equal(asked, false)
    CaseFile.returning = returning
end)

T.test("office: a file that is damaged or from a newer version is left as it is", function()
    for _, bad in { { version = 2 }, { version = 1, minutes = -1 }, "x" } do
        fresh()
        Store.set("lfr.court", bad) restart()
        T.equal(Office.status(), "unreadable")
        stop("Ana Test", { SPEEDING }, {}, "observation") days(1) Office.stop("shutdown")
        T.equal(told[#told].id, "court.not_filed")
        T.equal(Store.get("lfr.court"), bad)
        T.equal(Pages.view("court").rows[1].label, t("cad.court.unreadable"))
    end
end)

T.test("office: a damaged row is left out and the others stay", function()
    fresh()
    stop("Ana Test", { SPEEDING }, {}, "measurement") days(8)
    stop("Bo Test", { SPEEDING }, {}, "measurement") stop("Cal Test", { SPEEDING }, {}, "measurement")
    local file = saved()
    file.cases[1] = "C2|broken" table.insert(file.verdicts, "broken") table.insert(file.people, 5)
    Store.set("lfr.court", file) restart()
    T.equal(#Office.open(), 1); T.equal(Office.open()[1].name, "Cal Test"); T.equal(#Office.verdicts(), 1)
    local names = 0
    for _ in saved().names do names += 1 end
    stop("Dee Test", { SPEEDING }, {}, "measurement")
    T.equal(#saved().cases, 2)
end)

T.test("office: at 39 cases both decisions survive, replay never duplicates and the booking gets the next opening", function()
    T.wait(0)
    fresh()
    local random = Office.random
    Office.random = function() return 0 end -- same delay for all cases, oldest case is heard first
    local oldest
    for i = 1, 39 do
        T.wait(0)
        local id = stop("Driver " .. i, { SPEEDING }, {}, "measurement")
        oldest = oldest or id
    end
    T.wait(0)
    local person_id = stop("Both", { SPEEDING }, { RECKLESS }, "observation")
    Office.random = random
    T.equal(#saved().cases, 40); T.equal(#saved().waiting, 1)
    T.equal(told[#told].id, "court.parts")
    T.equal(told[#told].values.booking, t("court.part.waiting"))
    T.equal(told[#told].values.ticket, t("court.part.filed", { days = 2 }))
    T.equal(CaseFile.book().getPerson(oldest), nil)
    local again = latest
    T.wait(0)
    Office.stop("shutdown")
    T.wait(0)
    restart()
    T.wait(0)
    Events.emit("case.closed", again)
    Office.tick(0.05)
    T.equal(saved().next_id, 42); T.equal(#saved().waiting, 1)
    T.wait(0)
    tells = false
    Office.tick(3 * 48 * 60)
    for _ = 1, 4 do T.wait(0); Office.tick(1) end
    T.equal(#saved().waiting, 0); T.equal(#saved().cases, 40)
    T.equal(Office.verdicts()[1].person, oldest)
    local archived = false
    for _, line in told do
        if line.id == "court.verdict" and line.values.name == "Driver 1" then
            archived = string.find(line.values.result, t("court.said.archived"), 1, true) ~= nil
        end
    end
    T.truthy(archived)
    T.wait(0)
    local seen = {}
    for _, row in Office.open() do
        if row.view.person_id == person_id then
            T.equal(row.name, "Both"); T.equal(seen[row.view.source], nil)
            seen[row.view.source] = row.view.id
        end
    end
    T.equal(seen, { citation = "c-000000040", arrest = "c-000000041" })
    T.wait(0)
    restart()
    T.equal(#Office.open(), 40); T.equal(#saved().waiting, 0)
end)

T.test("office: pending identity survives a restart and a 33rd contact when another record can be pruned", function()
    T.wait(0)
    fresh()
    local defendant = stop("Pending", { SPEEDING }, {}, "measurement")
    local old = stop("No case", {}, {}, "observation")
    for i = 3, 32 do T.wait(0); stop("Contact " .. i, {}, {}, "observation") end
    T.wait(0)
    restart()
    T.wait(0)
    stop("New contact", {}, {}, "observation")
    T.truthy(CaseFile.book().getPerson(defendant))
    T.equal(CaseFile.book().getPerson(old), nil)
end)

T.test("office: a rejected booking does not hide a filed ticket or cause another filing", function()
    T.wait(0)
    fresh()
    local id = stop("Both", {}, {}, "observation")
    local c = { stop = "s-000000101", name = "Both", person = id, charges = { SPEEDING }, proof = {},
        citations = { { id = SPEEDING, fine = 120 } } }
    Events.emit("case.closed", c); Office.tick(0.05)
    T.equal(told[#told].id, "court.parts")
    T.equal(told[#told].values.booking, t("court.part.refused"))
    T.equal(#Office.open(), 1); T.equal(Office.open()[1].view.source, "citation")
    Events.emit("case.closed", c); Office.tick(0.05)
    T.equal(#Office.open(), 1); T.equal(#told, 1)
end)

T.test("office: a reload after closing the contact keeps both filings and no live methods", function()
    T.wait(0)
    fresh()
    local id = stop("Last button", {}, {}, "observation")
    local c = { stop = "s-000000090", person = id, name = "Last button", profile = "sandbox",
        citations = { { id = SPEEDING, fine = 120 } }, charges = { RECKLESS }, proof = { [SPEEDING] = { "measurement" } },
        checks = { case = { findings = function() return {} end } } }
    Events.emit("case.closed", c)
    local kept = Office.keep()
    T.equal(#kept, 1); T.equal(kept[1].checks, nil)
    Office.stop("reload")
    Office.restore(kept)
    T.equal(#Office.keep(), 1)
    Office.restore(Office.keep()) -- another reload before the first tick
    restart()
    T.equal(#Office.open(), 2)
    T.equal(#Office.keep(), 0)
    for _, row in Office.open() do
        if row.view.source == "citation" then T.equal(row.view.charges[1].score, 7) end
        T.equal(Office.incident(row.view.id), c.stop)
    end
    T.wait(0)
    Office.restore(kept)
    restart()
    T.equal(#Office.open(), 2)
    Office.restore({ { stop = "bad", person = id, name = "Broken" } })
    restart()
    T.equal(#Office.open(), 2)
end)

T.test("office: old saves load and a failed contact close sends nothing to court", function()
    T.wait(0)
    fresh()
    stop("Before upgrade", { SPEEDING }, {}, "measurement")
    local previous = saved()
    previous.waiting, previous.last_stop, previous.links = nil, nil, nil
    Store.set("lfr.court", previous)
    restart()
    T.equal(#Office.open(), 1)
    local c = CaseFile.open_contact(person("No ticket"))
    T.equal(CaseFile.close_contact(c, { { id = SPEEDING, fine = -1 } }, true), false)
    T.equal(CaseFile.close_contact(c, { { id = SPEEDING, fine = 120 } }, true), false)
    Office.tick(0.05)
    T.equal(#Office.open(), 1)
    T.equal(CaseFile.book().getPerson(c.person).history[1].status, "interrupted")
end)

T.test("office: the file stays small, also when the court is full", function()
    fresh()
    local eight = { SPEEDING, "lfr.offense.red_light", "lfr.offense.stop_sign", "lfr.offense.careless_driving", "lfr.offense.unsafe_lane_change",
        "lfr.offense.no_signal", "lfr.offense.following_close", "lfr.offense.wrong_way" }
    for i = 1, 25 do T.wait(0); stop("Bartholomew Featherstone " .. i, eight, {}, "measurement") end
    T.wait(0)
    days(12)
    for i = 1, 45 do
        T.wait(0)
        stop("Bartholomew Featherstone " .. i, eight, {}, "measurement")
    end
    T.wait(0)
    local deferred = 0
    for _, line in told do if line.id == "court.waiting" then deferred += 1 end end
    T.equal(deferred, 4)
    T.equal(#saved().waiting, 4)
    T.equal(#Office.open(), 40); T.equal(told[#told].id, "court.not_filed")
    local bytes, values = 0, 0
    local function count(x)
        if type(x) == "table" then for k, y in x do bytes += #tostring(k) + 5 count(y) end else
            values += 1
            local _, extra = string.gsub(tostring(x), "[\t\n]", "") bytes += #tostring(x) + extra + 3 end
    end
    count(saved())
    T.truthy(bytes < 16000, tostring(bytes)); T.truthy(values < 1024)
    T.truthy(Store.flush())
    T.wait(0)
    restart()
    T.wait(0)
    T.equal(#Office.open(), 40)
    T.equal(#saved().waiting, 4)
    for _, row in Office.open() do T.truthy(Office.incident(row.view.id)) end
end)

T.test("pages: open cases with their evidence, verdicts with all that came of them, and the file of the person", function()
    fresh()
    local id = stop("Ana Test", { SPEEDING }, { RECKLESS }, "observation")
    local view = Pages.view("court")
    local link
    for _, r in view.rows do if r.kind == "link" then link = link or r end end
    T.equal(link.label, "Ana Test")
    local case = Pages.view("court", link.to)
    T.equal(case.title, "Ana Test"); T.equal(case.rows[#case.rows].value, t("cad.court.evidence.good"))
    T.truthy(find(Pages.view("history", "person." .. id), t("cad.court.hearing")))
    for i = 1, 25 do stop("Driver " .. i, {}, { FLEE }, "observation") days(8) end
    T.equal(Pages.view("court", link.to).rows[1].label, t("cad.gone"))
    local seen = 0
    for _, r in Pages.view("court").rows do
        if r.kind == "link" then
            seen += 1
            local v = Pages.view("court", r.to)
            T.truthy(#v.rows >= 4)
            for _, x in v.rows do T.truthy(#x.label <= 130 and string.find(x.label .. (x.value or ""), "{", 1, true) == nil, x.label) end
        end
    end
    T.equal(seen, Docket.MAX_RESULTS)
    local page = Pages.view("history", "person." .. Office.verdicts()[20].person)
    T.truthy(find(page, t("cad.convictions")) and find(page, t("cad.tab.court")))
end)
