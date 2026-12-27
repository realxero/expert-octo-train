--!strict
-- What stands on the pages of the police computer. It only reads, and asks for things with events like every other menu.
-- The records belong to stop/case_file, and what came back for a plate or a name to stop/lookup.
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local Agencies = require("lfr/data/agencies")
local Schema = require("lfr/records/schema")
local CaseFile = require("lfr/stop/case_file")
local Lookup = require("lfr/stop/lookup")
local Person = require("lfr/stop/person")

local t = Text.t

local Pages = {}

-- kind: "action" does something, "link" leads to the page `to`, "field" tells something, "head" starts a part,
-- "alert" is what you must not miss, "note" explains. tone: "good", "bad" or "warn", the colour of the value.
export type Row = { kind: string, label: string, value: string?, tone: string?, to: string?, act: (() -> ())?, enabled: boolean? }
export type View = { title: string, rows: { Row } }

Pages.TABS = { "calls", "plate", "name", "history" }

-- What the records say, in a word, and how bad it is.
local WORDS: { [string]: { string } } = {
    ["license.valid"] = { "cad.valid", "good" }, ["license.not_carried"] = { "cad.valid", "good" },
    ["license.suspended"] = { "cad.suspended", "bad" }, ["license.suspended_unaware"] = { "cad.suspended", "bad" },
    ["license.none"] = { "cad.not_on_file", "bad" },
    ["registration.valid"] = { "cad.valid", "good" }, ["registration.expired"] = { "cad.expired", "bad" },
    ["insurance.valid"] = { "cad.valid", "good" }, ["insurance.no_proof"] = { "cad.valid", "good" },
    ["insurance.none"] = { "cad.not_on_file", "bad" },
    ["warrant.none"] = { "cad.none", "good" }, ["warrant.cleared"] = { "cad.none", "good" },
    ["warrant.possible"] = { "cad.possible", "warn" }, ["warrant.active"] = { "cad.active", "bad" },
    ["stolen.clear"] = { "cad.no", "good" }, ["stolen.stolen"] = { "cad.yes", "bad" },
}
local ALERTS: { [string]: string } = {
    ["license.suspended"] = "cad.alert.suspended", ["license.suspended_unaware"] = "cad.alert.suspended",
    ["license.none"] = "cad.alert.no_license", ["registration.expired"] = "cad.alert.expired",
    ["insurance.none"] = "cad.alert.uninsured", ["warrant.active"] = "cad.alert.warrant",
    ["warrant.possible"] = "cad.alert.warrant", ["stolen.stolen"] = "cad.alert.stolen",
}
local STAGES: { [string]: string } = { offered = "cad.call.offered", en_route = "panel.call.en_route", on_scene = "panel.call.on_scene" }
local ENDS: { [string]: string } = { open = "cad.now", completed = "cad.let_go", interrupted = "cad.interrupted" }
local PROBLEMS: { [string]: string } = {
    loading = "cad.records.loading", unreadable = "cad.records.unreadable", stopped = "cad.records.stopped",
}

type Book = typeof(assert(CaseFile.book()))

local function add(rows: { Row }, kind: string, label: string, value: string?, tone: string?)
    table.insert(rows, { kind = kind, label = label, value = value, tone = tone, to = nil, act = nil, enabled = nil })
end

local function status(rows: { Row }, label: string, id: string)
    local word = WORDS[id]
    add(rows, "field", label, t(if word ~= nil then word[1] else "cad.unknown"), if word ~= nil then word[2] else nil)
end

local function link(rows: { Row }, label: string, value: string?, to: string, tone: string?)
    table.insert(rows, { kind = "link", label = label, value = value, tone = tone, to = to, act = nil, enabled = nil })
end

local function action(rows: { Row }, label: string, value: string?, enabled: boolean, act: () -> ())
    table.insert(rows, { kind = "action", label = label, value = value, tone = nil, to = nil, act = act, enabled = enabled })
end

-- All that is wrong, first.
local function alerts(rows: { Row }, ids: { string })
    for _, id in ids do
        local text = ALERTS[id]
        if text ~= nil then
            add(rows, "alert", t(text))
        end
    end
end

local function offense(id: string): string
    local known = Person.offense(id)
    return if known ~= nil then known.name else id
end

local function wanted(p: Schema.Person): boolean
    return p.warrant.status == "active" or p.warrant.status == "possible"
end

-- What came of a stop, in a word.
local function result(stop: Schema.Stop): string
    local o = stop.outcome
    return t(if stop.status == "open" then "cad.now"
        elseif #o.charges > 0 or o.warrant_arrest then "cad.arrested"
        elseif #o.citations > 0 then "cad.cited"
        elseif #o.warnings > 0 or o.general_warning then "cad.warned" else "cad.no_action")
end

-- Why the records cannot be read, or nil.
local function problem(book: Book?): string?
    if book == nil then
        return "loading"
    end
    local state, usable = book.status()
    if usable then
        return nil
    end
    return if state == "loading" then "loading" elseif state == "write_uncertain" then "stopped" else "unreadable"
end

local function calls_page(): View
    local now = State.now
    local rows: { Row } = {}
    local agency = Agencies.get(now.duty.agency)
    local call = now.call
    add(rows, "head", t("cad.unit"))
    add(rows, "field", t("cad.unit.name"), t("call.unit", { agency = if agency ~= nil then agency.short else "LFR" }))
    add(rows, "field", t("cad.unit.status"), t(if CaseFile.case() ~= nil then "panel.busy"
        elseif call.stage ~= nil and call.stage ~= "offered" then "panel.on_call" else "cad.available"))
    add(rows, "head", t("cad.call"))
    if call.stage ~= nil and call.title ~= nil then
        add(rows, "field", call.title, t(STAGES[call.stage] or "cad.unknown"), "warn")
        action(rows, t("panel.radio.accept"), nil, call.stage == "offered", function() Events.emit("key.accept") end)
        action(rows, t("panel.radio.decline"), nil, true, function() Events.emit("key.decline") end)
    else
        add(rows, "note", t("cad.call.none"))
        action(rows, t("panel.radio.request"), nil, CaseFile.case() == nil and Settings.get("callouts") == true,
            function() Events.emit("call.request") end)
    end
    return { title = t("cad.tab.calls"), rows = rows }
end

local function car_rows(rows: { Row }, v: CaseFile.Car)
    alerts(rows, { "stolen." .. v.stolen, v.registration, v.insurance })
    add(rows, "field", t("cad.plate"), v.plate)
    add(rows, "field", t("cad.owner"), v.owner_name or t("cad.unknown"))
    status(rows, t("cad.registration"), v.registration)
    status(rows, t("cad.insurance"), v.insurance)
    status(rows, t("cad.stolen"), "stolen." .. v.stolen)
end

local function searching(rows: { Row }, what: string): boolean
    if Lookup.busy() == what then
        add(rows, "note", t("cad.searching"))
        return true
    end
    return false
end

local function plate_page(): View
    local rows: { Row } = {}
    local stopped = CaseFile.case() ~= nil
    local car = CaseFile.car()
    local label = if car ~= nil then t("cad.run.plate", { plate = car.plate }) elseif stopped then t("cad.run.reading") else t("cad.run.ahead")
    action(rows, label, t(if stopped then "cad.run.stopped" else "cad.run.ahead.where"), Lookup.busy() == nil and (car ~= nil or not stopped),
        function() Lookup.run("plate", "computer") end)
    local v = Lookup.plate
    if not searching(rows, "plate") then
        if v ~= nil then
            add(rows, "head", t("cad.return", { what = v.plate }))
            car_rows(rows, v)
        else
            add(rows, "note", t("cad.plate.none"))
        end
    end
    return { title = t("cad.tab.plate"), rows = rows }
end

local function name_page(book: Book?): View
    local rows: { Row } = {}
    local who = Lookup.holds()
    action(rows, if who ~= nil then t("cad.run.name", { name = who.name }) else t("cad.run.no_name"), nil,
        who ~= nil and Lookup.busy() == nil, function() Lookup.run("name", "computer") end)
    if who == nil then
        add(rows, "note", t("cad.name.how"))
    end
    local p = Lookup.person
    if not searching(rows, "name") and p ~= nil then
        add(rows, "head", t("cad.return", { what = p.name }))
        alerts(rows, { "warrant." .. p.warrant, p.license })
        add(rows, "field", t("cad.name"), p.name)
        add(rows, "field", t("cad.age"), tostring(p.age))
        status(rows, t("cad.license"), p.license)
        status(rows, t("cad.warrant"), "warrant." .. p.warrant)
        local b = p.before
        if b ~= nil then
            add(rows, "field", t("cad.before.stops"), tostring(b.stops))
            add(rows, "field", t("cad.before.warnings"), tostring(b.warnings))
            add(rows, "field", t("cad.before.citations"), tostring(b.citations))
            add(rows, "field", t("cad.before.arrests"), tostring(b.arrests), if b.arrests > 0 then "warn" else nil)
        else
            add(rows, "field", t("cad.before.stops"), t("cad.none"))
        end
        if p.id ~= nil and book ~= nil and problem(book) == nil and book.getPerson(p.id) ~= nil then
            link(rows, t("cad.open_file"), nil, "person." .. p.id)
        end
    end
    return { title = t("cad.tab.name"), rows = rows }
end

-- True once you may see the file of whom you have stopped now: after you ran the name.
local function may_see(id: string): boolean
    local here = CaseFile.current()
    local case = CaseFile.case()
    return here == nil or here.person ~= id or (case ~= nil and case.ran.name == true)
end

local function history_page(book: Book): View
    local rows: { Row } = {}
    for _, p in book.recent(Schema.MAX_PEOPLE) do
        if may_see(p.id) then
            link(rows, p.name, if wanted(p) then t("cad.warrant") else result(p.history[#p.history]), "person." .. p.id,
                if wanted(p) then "bad" else nil)
        end
    end
    if #rows == 0 then
        add(rows, "note", t("cad.history.nobody"))
    end
    return { title = t("cad.tab.history"), rows = rows }
end

local function stop_rows(rows: { Row }, stop: Schema.Stop, latest: boolean)
    local o = stop.outcome
    add(rows, "head", t(if latest then "cad.stop.latest" else "cad.stop.earlier"), t(ENDS[stop.status] or "cad.unknown"))
    for _, c in o.citations do
        add(rows, "field", offense(c.id), t("cad.fine", { fine = c.fine }))
    end
    for _, w in o.warnings do
        add(rows, "field", offense(w), t("cad.warned"))
    end
    if o.general_warning then
        add(rows, "field", t("cad.general"), t("cad.warned"))
    end
    for _, c in o.charges do
        add(rows, "field", offense(c), t("cad.arrested"), "warn")
    end
    if o.warrant_arrest then
        add(rows, "field", t("cad.warrant"), t("cad.arrested"), "warn")
    end
    if #o.citations + #o.warnings + #o.charges == 0 and not o.general_warning and not o.warrant_arrest then
        add(rows, "field", t("cad.no_action"))
    end
end

local function person_page(book: Book, id: string): View
    local rows: { Row } = {}
    local p = book.getPerson(id)
    if p == nil or not may_see(id) then
        add(rows, "note", t("cad.gone"))
        return { title = t("cad.tab.history"), rows = rows }
    end
    alerts(rows, { "warrant." .. p.warrant.status, p.license })
    add(rows, "field", t("cad.age"), tostring(p.age))
    status(rows, t("cad.license"), p.license)
    status(rows, t("cad.warrant"), "warrant." .. p.warrant.status)
    local last = p.history[#p.history]
    local car = if last ~= nil and last.vehicle_id ~= nil then book.getVehicle(last.vehicle_id) else nil
    if car ~= nil then
        link(rows, t("cad.car"), car.plate, "car." .. car.id)
    end
    for i = #p.history, 1, -1 do
        stop_rows(rows, p.history[i], i == #p.history)
    end
    return { title = p.name, rows = rows }
end

local function car_page(book: Book, id: string): View
    local rows: { Row } = {}
    local v = book.getVehicle(id)
    if v == nil then
        add(rows, "note", t("cad.gone"))
        return { title = t("cad.tab.history"), rows = rows }
    end
    car_rows(rows, v)
    return { title = v.plate, rows = rows }
end

-- tab: one of TABS. path: the file that is open on it, as a link gave it, nil for the page itself.
function Pages.view(tab: string, path: string?): View
    if path == nil and tab == "calls" then
        return calls_page()
    elseif path == nil and tab == "plate" then
        return plate_page()
    end
    local book = CaseFile.book()
    if path == nil and tab == "name" then
        return name_page(book)
    end
    local why = problem(book)
    if book == nil or why ~= nil then
        local rows: { Row } = {}
        add(rows, "note", t(PROBLEMS[why or "loading"]))
        return { title = t("cad.tab.history"), rows = rows }
    end
    local kind, id = string.match(path or "", "^(%a+)%.(.+)$")
    if kind == "person" and id ~= nil then
        return person_page(book, id)
    elseif kind == "car" and id ~= nil then
        return car_page(book, id)
    end
    return history_page(book)
end

return Pages
