--!strict
-- What stands on the pages of the police computer. It only reads, and asks for things with events like every other menu.
-- The records belong to stop/case_file, and what came back for a plate or a name to stop/lookup.
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local Paint = require("lfr/ui/kit/paint")
local Agencies = require("lfr/data/agencies")
local Assignment = require("lfr/duty/assignment")
local Docket = require("lfr/court/docket")
local Office = require("lfr/court/office")
local Schema = require("lfr/records/schema")
local CaseFile = require("lfr/stop/case_file")
local Lookup = require("lfr/stop/lookup")
local Portrait = require("lfr/cad/portrait")
local Person = require("lfr/stop/person")

local t = Text.t

local Pages = {}

-- kind: "action" does something, "link" leads to the page `to`, "field" tells something, "head" starts a part,
-- "alert" is what you must not miss, "note" explains. tone: "good", "bad" or "warn", the colour of the value.
export type Row = { kind: string, label: string, value: string?, tone: string?, to: string?, act: (() -> ())?, enabled: boolean? }
export type View = { title: string, rows: { Row }, portrait: string? }

Pages.TABS = { "calls", "plate", "name", "history", "court" }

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
    ["insurance.none"] = "cad.alert.uninsured", ["warrant.active"] = "cad.alert.confirmed",
    ["warrant.possible"] = "cad.alert.warrant", ["stolen.stolen"] = "cad.alert.stolen",
}
local STAGES: { [string]: string } = { offered = "cad.call.offered", en_route = "panel.call.en_route", on_scene = "panel.call.on_scene" }
local ENDS: { [string]: string } = { open = "cad.now", completed = "cad.let_go", interrupted = "cad.interrupted" }
local PROBLEMS: { [string]: string } = {
    loading = "cad.records.loading", unreadable = "cad.records.unreadable", stopped = "cad.records.stopped",
}

type Book = CaseFile.Book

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

-- The CAD redraws every quarter second. A previous row must never answer a different offer.
local function call_details(rows: { Row })
    local now, call = State.now, State.now.call
    local token, stage, deadline = call.token, call.stage, call.deadline
    local left = if stage == "offered" and deadline ~= nil then math.max(0, math.ceil(deadline - now.clock)) else nil
    local timer = if left ~= nil then t("cad.call.seconds", { seconds = left }) else nil
    action(rows, t("panel.radio.accept"), timer, stage == "offered" and (left == nil or left > 0), function()
        if call.token == token and call.stage == stage then Events.emit("key.accept") end
    end)
    action(rows, t("panel.radio.decline"), nil, true, function()
        if call.token == token and call.stage == stage then Events.emit("key.decline") end
    end)
    if call.place ~= nil then
        add(rows, "field", t("call.where", { place = call.place }))
    end
    if call.line ~= nil then
        -- Full-width rows on the computer have 1094 logical pixels for text.
        for _, line in Paint.wrap(t("call.dispatch", { line = call.line }), 1060, 18, 3) do
            add(rows, "note", line)
        end
    end
    if stage == "on_scene" then
        local people: { string } = {}
        for _, title in call.pending do
            table.insert(people, title)
        end
        table.sort(people)
        add(rows, "field", if #people > 0 then t("cad.call.pending", { people = table.concat(people, ", ") }) else t("cad.call.heard"))
    end
end

local function calls_page(): View
    local now = State.now
    local rows: { Row } = {}
    local agency = Agencies.get(now.duty.agency)
    local call = now.call
    add(rows, "head", t("cad.unit"))
    add(rows, "field", t("cad.unit.name"), Assignment.unit(agency))
    add(rows, "field", t("cad.unit.status"), t(if CaseFile.case() ~= nil then "panel.busy"
        elseif call.stage ~= nil and call.stage ~= "offered" then "panel.on_call"
        elseif now.custody.on or not call.automatic or not Settings.get("callouts") then "panel.radio.busy" else "cad.available"))
    add(rows, "head", t("cad.call"))
    if call.stage ~= nil and call.title ~= nil then
        add(rows, "field", call.title, t(STAGES[call.stage] or "cad.unknown"), "warn")
        call_details(rows)
    else
        add(rows, "note", t("cad.call.none"))
        action(rows, t("panel.radio.request"), nil, CaseFile.case() == nil and not now.custody.on and Settings.get("callouts") == true,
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

local LEAD: { [string]: string } = {
    pending = "bolo.pending", stolen = "bolo.stolen", clear = "bolo.clear", located = "bolo.located", referred = "bolo.referred",
}

local function lookouts(rows: { Row }, v: CaseFile.Car?)
    local board, model = CaseFile.lookouts(), Lookup.model
    if board == nil then return end
    if not board.available() then
        add(rows, "alert", t("bolo.unavailable"))
        return
    end
    if v ~= nil and model ~= nil and v.stolen == "clear" and board.find(v.plate, model) == nil then
        action(rows, t("bolo.flag"), v.plate, Lookup.busy() == nil, function() Lookup.flag(v) end)
    end
    local list = board.list()
    if #list == 0 then return end
    add(rows, "head", t("bolo.title"))
    local free = Lookup.busy() == nil
    for _, row in list do
        local hit = row.stage == "stolen"
        add(rows, "field", row.plate, t(LEAD[row.stage]), if hit then "bad" else nil)
        if row.stage == "pending" and row.ready then
            action(rows, t("bolo.review"), row.plate, free, function() Lookup.resolve(row, nil) end)
        elseif hit then
            local incident = Lookup.sighting(row)
            if incident ~= nil then
                action(rows, t("bolo.submit"), incident, free, function() Lookup.resolve(row, incident) end)
            else
                add(rows, "note", t("bolo.verify"))
                if row.ready then
                    action(rows, t("bolo.refer"), row.plate, free, function() Lookup.resolve(row, nil) end)
                end
            end
        elseif row.stage == "pending" then
            add(rows, "note", t("bolo.later"))
        elseif row.stop ~= nil then
            add(rows, "field", t("cad.incident"), row.stop)
        end
    end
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
        lookouts(rows, v)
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
        local file = if p.id ~= nil and book ~= nil and problem(book) == nil then book.getPerson(p.id) else nil
        local warrant = if file ~= nil then CaseFile.warrant(file) else "unknown"
        add(rows, "head", t("cad.return", { what = p.name }))
        alerts(rows, { "warrant." .. warrant, p.license })
        add(rows, "field", t("cad.name"), p.name)
        add(rows, "field", t("cad.age"), tostring(p.age))
        status(rows, t("cad.license"), p.license)
        status(rows, t("cad.warrant"), "warrant." .. warrant)
        local b = p.before
        if b ~= nil then
            add(rows, "field", t("cad.before.stops"), tostring(b.stops))
            add(rows, "field", t("cad.before.warnings"), tostring(b.warnings))
            add(rows, "field", t("cad.before.citations"), tostring(b.citations))
            add(rows, "field", t("cad.before.arrests"), tostring(b.arrests), if b.arrests > 0 then "warn" else nil)
        else
            add(rows, "field", t("cad.before.stops"), t(if file ~= nil then "cad.none" else "cad.unknown"))
        end
        if file ~= nil then
            link(rows, t("cad.open_file"), nil, "person." .. file.id)
        end
    end
    return { title = t("cad.tab.name"), rows = rows, portrait = Portrait.path(who) }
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
    add(rows, "field", t("cad.incident"), stop.id)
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

local OUTCOMES: { [string]: { string } } = { -- good for your case, or bad
    paid = { "cad.court.paid", "good" }, guilty_plea = { "cad.court.guilty_plea", "good" }, plea_deal = { "cad.court.plea_deal", "warn" },
    guilty = { "cad.court.guilty", "good" }, not_guilty = { "cad.court.not_guilty", "bad" }, dismissed = { "cad.court.dismissed", "bad" },
}

local function days(n: number): string
    return if n == 1 then t("cad.court.for_one") else t("cad.court.for_days", { days = n })
end

local function hearing(o: Office.Open): string
    return if o.days == 0 then t("cad.court.today") elseif o.days == 1 then t("cad.court.tomorrow") else t("cad.court.days", { days = o.days })
end

local function open_link(rows: { Row }, label: string, o: Office.Open)
    link(rows, label, hearing(o), "case." .. o.view.id)
end

local function verdict_link(rows: { Row }, label: string, v: Docket.Verdict)
    local won = 0
    for _, c in v.charges do
        won += if OUTCOMES[c.outcome][2] == "bad" then 0 else 1
    end
    if #v.charges == 1 then
        local word = OUTCOMES[v.charges[1].outcome]
        link(rows, label, t(word[1]), "verdict." .. v.id, word[2])
    else
        link(rows, label, t("cad.court.some", { won = won, count = #v.charges }), "verdict." .. v.id,
            if won == 0 then "bad" elseif won < #v.charges then "warn" else "good")
    end
end

local function court_page(): View
    local rows: { Row } = {}
    local state = Office.status()
    if state ~= "ready" then
        add(rows, "note", t(if state == "loading" then "cad.court.loading" else "cad.court.unreadable"))
        return { title = t("cad.tab.court"), rows = rows }
    end
    add(rows, "head", t("cad.court.open"))
    local open = Office.open()
    for _, o in open do
        open_link(rows, o.name, o)
    end
    if #open == 0 then
        add(rows, "note", t("cad.court.open.none"))
    end
    add(rows, "head", t("cad.court.decided"))
    local verdicts = Office.verdicts()
    for i = #verdicts, 1, -1 do
        verdict_link(rows, verdicts[i].name, verdicts[i])
    end
    if #verdicts == 0 then
        add(rows, "note", t("cad.court.decided.none"))
    end
    return { title = t("cad.tab.court"), rows = rows }
end

local function court_case_page(id: string): View
    local rows: { Row } = {}
    for _, o in Office.open() do
        if o.view.id == id then
            local stop = Office.incident(id)
            if stop ~= nil then add(rows, "field", t("cad.incident"), stop) end
            add(rows, "field", t("cad.court.kind"), t(if o.view.source == "arrest" then "cad.court.arrest" else "cad.court.citation"))
            add(rows, "field", t("cad.court.hearing"), hearing(o))
            add(rows, "head", t("cad.court.evidence"))
            for _, c in o.view.charges do
                local word, tone = "cad.court.evidence.strong", "good"
                if c.score == 0 then
                    word, tone = "cad.court.evidence.none", "bad"
                elseif c.score <= 3 then
                    word, tone = "cad.court.evidence.thin", "warn"
                elseif c.score <= 6 then
                    word = "cad.court.evidence.good"
                end
                add(rows, "field", offense(c.offense_id), t(word), tone)
                if c.excluded then
                    add(rows, "note", t("cad.court.excluded"))
                end
            end
            return { title = o.name, rows = rows }
        end
    end
    add(rows, "note", t("cad.gone")) -- it was decided meanwhile
    return { title = t("cad.tab.court"), rows = rows }
end

local function verdict_page(id: string): View
    local rows: { Row } = {}
    for _, v in Office.verdicts() do
        if v.id == id then
            if v.stop ~= nil then add(rows, "field", t("cad.incident"), v.stop) end
            local book = CaseFile.book()
            if book ~= nil and problem(book) == nil and book.getPerson(v.person) == nil then
                add(rows, "note", t("court.said.archived"))
            elseif v.warrant then
                add(rows, "alert", t("cad.court.warrant"))
            end
            add(rows, "field", t("cad.court.kind"), t(if v.source == "arrest" then "cad.court.arrest" else "cad.court.citation"))
            if v.missed then
                add(rows, "field", t("cad.court.missed"))
            end
            for _, c in v.charges do
                local word = OUTCOMES[c.outcome]
                add(rows, "head", offense(c.offense), t(word[1]))
                if c.instead ~= nil then
                    add(rows, "field", t("cad.court.instead"), offense(c.instead))
                end
                if c.fine > 0 then
                    add(rows, "field", t("cad.court.fine"), t("cad.fine", { fine = c.fine }))
                end
                if c.points > 0 then
                    add(rows, "field", t("cad.court.points"), tostring(c.points))
                end
                if c.jail > 0 then
                    add(rows, "field", t("cad.court.jail"), days(c.jail))
                end
                if c.probation > 0 then
                    add(rows, "field", t("cad.court.probation"), days(c.probation))
                end
                if c.suspension > 0 then
                    add(rows, "field", t("cad.court.suspension"), days(c.suspension))
                end
            end
            add(rows, "head", t("cad.court.note"))
            for sentence in string.gmatch(v.note, "[^%.!%?]+[%.!%?]+") do
                add(rows, "note", (string.gsub(sentence, "^%s+", "")))
            end
            return { title = v.name, rows = rows }
        end
    end
    add(rows, "note", t("cad.gone"))
    return { title = t("cad.tab.court"), rows = rows }
end

local function person_page(book: Book, id: string): View
    local rows: { Row } = {}
    local p = book.getPerson(id)
    if p == nil or not may_see(id) then
        add(rows, "note", t("cad.gone"))
        return { title = t("cad.tab.history"), rows = rows }
    end
    local warrant = CaseFile.warrant(p)
    alerts(rows, { "warrant." .. warrant, p.license })
    add(rows, "field", t("cad.age"), tostring(p.age))
    status(rows, t("cad.license"), p.license)
    status(rows, t("cad.warrant"), "warrant." .. warrant)
    add(rows, "field", t("cad.convictions"), tostring(Office.convictions(id)))
    if Office.in_jail(id) then
        add(rows, "field", t("cad.in_jail"), t("cad.yes"), "warn")
    end
    for _, o in Office.open() do
        if o.view.person_id == id then
            open_link(rows, t("cad.court.hearing"), o)
        end
    end
    for _, v in Office.verdicts() do
        if v.person == id then
            verdict_link(rows, t("cad.tab.court"), v)
        end
    end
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
    local board = CaseFile.lookouts()
    if board ~= nil and board.reported(v.plate, v.model) then v.stolen = "stolen" end
    car_rows(rows, v)
    return { title = v.plate, rows = rows }
end

-- tab: one of TABS. path: the file that is open on it, as a link gave it, nil for the page itself.
function Pages.view(tab: string, path: string?): View
    if path == nil and tab == "calls" then
        return calls_page()
    elseif path == nil and tab == "plate" then
        return plate_page()
    elseif path == nil and tab == "court" then
        return court_page()
    end
    local kind, id = string.match(path or "", "^(%a+)%.(.+)$")
    if kind == "case" and id ~= nil then
        return court_case_page(id)
    elseif kind == "verdict" and id ~= nil then
        return verdict_page(id)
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
    if kind == "person" and id ~= nil then
        return person_page(book, id)
    elseif kind == "car" and id ~= nil then
        return car_page(book, id)
    end
    return history_page(book)
end

return Pages
