--!strict
-- Runs a plate or a name: on the computer of the patrol car, or by asking dispatch over the radio, who answers aloud.
--
-- A plate is that of the car you have stopped, else of the car ahead of yours. A name takes the license in your hand: of the
-- driver you stopped, or of somebody at a callout. What comes back is what the records say (stop/case_file). Only from here
-- on you know that a license is suspended or that there is no insurance.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Agencies = require("lfr/data/agencies")
local Assignment = require("lfr/duty/assignment")
local RadioLines = require("lfr/data/radio_lines")
local Native = require("lfr/world/native")
local Board = require("lfr/lookout/board")
local CaseFile = require("lfr/stop/case_file")
local Known = require("lfr/stop/known")
local Person = require("lfr/stop/person")
local Plates = require("lfr/stop/plates")
local Talk = require("lfr/stop/talk")
local Target = require("lfr/stop/target")
local Yield = require("lfr/stop/yield")

local t = Text.t

local COMPUTER_S = 1.2 -- until the screen shows it
local RADIO_S = 4 -- until dispatch answers: you have to say it first
local READ_S = 1.5 -- for the plugin to read a plate

export type Name = {
    id: string?, name: string, age: number, license: string, warrant: string,
    before: { stops: number, warnings: number, citations: number, arrests: number }?,
}
type Ahead = { car: string, model: string, known: CaseFile.Known }
type Job = {
    what: string, by: string, wait: number,
    ahead: Ahead?, -- a check started before the stop
    case: Talk.Case?, subject: Types.Person?, reference: string?,
    plate: CaseFile.Car?, person: Name?,
}

local Lookup = {
    name = "lookup", start = nil :: any, tick = nil :: any, stop = nil :: any,
    -- what came back last, for the screen
    plate = nil :: CaseFile.Car?,
    model = nil :: string?, -- present only for an observed plate return
    person = nil :: Name?,
}

local job: Job? = nil
local returned: { target: Ahead, plate: CaseFile.Car }? = nil -- one return, consumed by the next stop
local checked: Talk.Case? = nil -- the stop to which that exact return was applied
local held: Types.Person? = nil -- whose license you have at a callout

local function tell(id: string)
    Events.emit("notice", { topic = "lookup", id = id })
end

local function bulletin(id: string, plate: string)
    Events.emit("notice", { topic = "lookout", id = id, values = { plate = plate }, slow = true })
end

local function accepted(ok: boolean, why: string?): boolean
    if why == "full" then tell("bolo.full")
    elseif why == "unavailable" then tell("bolo.unavailable") end
    return ok
end

-- A matching plate and model can justify a follow-up, never a charge.
local function observe(v: CaseFile.Car, model: string?)
    Lookup.model = model
    local board = CaseFile.lookouts()
    if model == nil or board == nil then return end
    if board.reported(v.plate, model) then v.stolen = "stolen" end
    if v.stolen == "stolen" then
        if board.add(v.plate, model, true) or board.reported(v.plate, model) then
            bulletin("bolo.match", v.plate)
        elseif not board.available() then
            tell("bolo.unavailable")
        else
            tell("bolo.full")
        end
    elseif not board.available() then
        v.stolen = "unknown"
    end
end

local function brief()
    local board = CaseFile.lookouts()
    if board == nil or not accepted(board.nextShift()) then return end
    for _, row in board.list() do
        if row.stage == "stolen" then
            bulletin("bolo.brief", row.plate)
            return
        elseif row.stage == "pending" then
            tell("bolo.ready")
            return
        end
    end
end

function Lookup.flag(v: CaseFile.Car)
    local board, model = CaseFile.lookouts(), Lookup.model
    if State.now.duty.on and job == nil and board ~= nil and model ~= nil and v == Lookup.plate and v.stolen == "clear" then
        accepted(board.add(v.plate, model, false))
    end
end

function Lookup.sighting(row: Board.Lead): string?
    local v = Lookup.plate
    if not State.now.duty.on or job ~= nil or checked == nil or checked ~= CaseFile.case() or v == nil
        or v.plate ~= row.plate or Lookup.model ~= row.model or row.stage ~= "stolen" then return nil end
    return CaseFile.sighting(row.plate, row.model)
end

function Lookup.resolve(row: Board.Lead, incident: string?)
    local board = CaseFile.lookouts()
    if not State.now.duty.on or board == nil or job ~= nil then return end
    if incident ~= nil and incident ~= Lookup.sighting(row) then return end
    if accepted(board.resolve(row, incident)) and row.stage == "pending" and board.reported(row.plate, row.model) then
        CaseFile.report_theft(row.plate, row.model)
        local v = Lookup.plate
        if v ~= nil and v.plate == row.plate and Lookup.model == row.model then v.stolen = "stolen" end
        bulletin("bolo.brief", row.plate)
    end
end

-- The license you were shown at a callout. nil: the call is over.
function Lookup.hold(person: Types.Person?)
    if held ~= person then
        Lookup.person = nil
    end
    held = person
end

-- Whose license you have. Of somebody under arrest you have it too, whether you asked for it before or not.
function Lookup.holds(): Types.Person?
    local case = CaseFile.case()
    if case ~= nil then
        return if case.papers or State.now.custody.on then case.person else nil
    end
    return held
end

-- "plate" or "name" while it runs.
function Lookup.busy(): string?
    return if job ~= nil then job.what else nil
end

local function unit(): string
    local agency = Agencies.get(State.now.duty.agency)
    return Assignment.unit(agency)
end

-- One of dispatch's lines for this, filled in. A line that needs something else is passed over.
local function line_for(situation: string, values: { [string]: string }): string?
    local fit: { string } = {}
    for _, l in RadioLines do
        if l.speaker == "dispatcher" and l.situation == situation then
            local text = string.gsub(l.text_en, "{(%a+)}", values)
            if string.find(text, "{", 1, true) == nil then
                table.insert(fit, text)
            end
        end
    end
    return if #fit > 0 then fit[math.random(#fit)] else nil
end

local function speak(parts: { string })
    Events.emit("speech", { title = t("call.radio"), body = table.concat(parts, "\n") })
end

local function answer_plate(v: CaseFile.Car): { string }
    local values = { unit = unit(), plate = v.plate }
    local expired, uninsured = v.registration == "registration.expired", v.insurance == "insurance.none"
    local first = if v.stolen == "stolen" then line_for("stolen_vehicle", values)
        elseif v.stolen == "clear" and not expired and not uninsured then line_for("plate_clear", values) else nil
    local more: { string } = {}
    if v.owner_name ~= nil then
        table.insert(more, t("lookup.say.owner", { name = v.owner_name }))
    end
    if expired then
        table.insert(more, t("lookup.say.expired"))
    end
    if uninsured then
        table.insert(more, t("lookup.say.uninsured"))
    end
    return { first or t("lookup.say.plate", values), table.concat(more, " ") }
end

local function answer_name(p: Name): { string }
    local values = { unit = unit(), name = p.name }
    local suspended = p.license == "license.suspended" or p.license == "license.suspended_unaware"
    local license = if p.license == "license.none" then t("lookup.say.no_license", values)
        elseif suspended then line_for("license_suspended", values)
        elseif p.warrant == "none" then line_for("license_clear", values)
        else t("lookup.say.valid", values)
    local out: { string } = { license or "" }
    if p.warrant == "active" then
        table.insert(out, line_for("warrant_confirmed", values) or t("talk.warrant"))
    elseif p.warrant == "possible" then
        table.insert(out, t("lookup.say.pending"))
    elseif p.warrant == "cleared" then
        table.insert(out, t("lookup.say.cleared", values))
    elseif p.warrant == "unknown" then
        table.insert(out, t("lookup.say.unknown"))
        return out
    end
    if p.before ~= nil then
        table.insert(out, t("lookup.say.before", p.before))
    elseif p.warrant == "none" then
        table.insert(out, t("lookup.say.no_before"))
    end
    return out
end

-- A return can beat the stop, or the stop can beat the return. Wait for a fresh plate read on that same car.
local function apply_return(): boolean
    local r = returned
    local case = CaseFile.case()
    if r == nil or case == nil then
        return true
    end
    local a, v = r.target, r.plate
    local plate = Plates.of(a.car)
    -- Talking first can put a fallback plate or an earlier car on file. A late read cannot change that contact.
    local recorded = CaseFile.current() ~= nil
    local car = if recorded then CaseFile.car() else nil
    if not CaseFile.matches(a.known, a.car, a.model) or (plate ~= nil and plate ~= v.plate)
        or (recorded and (car == nil or car.plate ~= v.plate)) then
        returned, Lookup.plate, Lookup.model, checked = nil, nil, nil, nil
        return false
    end
    if plate ~= nil then
        returned = nil
        checked = case
        if Lookup.plate == v and Lookup.model == nil then observe(v, CaseFile.observed(v.plate)) end
        Talk.checked(case, "plate", { v.registration, v.insurance })
        if case.reason == nil then
            case.reason = Person.proves(v.registration) or (if v.insurance == "insurance.none" then Person.proves(v.insurance) else nil)
        end
    end
    return true
end

local function answer(j: Job)
    local v, p = j.plate, j.person
    local current = CaseFile.case()
    local parts: { string } = {}
    if v ~= nil then
        local model: string? = nil
        checked = nil
        if j.ahead ~= nil then
            local a = j.ahead
            if Native.exists(a.car) and Native.model(a.car) == a.model and Plates.of(a.car) == v.plate then
                model = a.model
            end
            returned = { target = a, plate = v }
            if not apply_return() then
                return
            end
        elseif j.case ~= nil and j.case == current then
            model = CaseFile.observed(v.plate)
            checked = current
            Talk.checked(j.case, "plate", { v.registration, v.insurance })
        else
            return
        end
        Lookup.plate = v
        observe(v, model)
        parts = answer_plate(v)
    elseif p ~= nil then
        if j.case ~= current or j.subject ~= Lookup.holds() then
            return
        end
        if j.case ~= nil and p.id ~= nil then
            local person = CaseFile.confirm(j.case, p.id, j.reference)
            if person == nil then
                Lookup.person = nil
                tell("lookup.no_name")
                return
            end
            p.warrant, p.license = CaseFile.warrant(person), person.license
        end
        Lookup.person = p
        if j.case ~= nil then
            Talk.checked(j.case, "name", { p.license, "warrant." .. p.warrant })
        end
        parts = answer_name(p)
    end
    Log.info(string.format("lookup: %s by %s came back", j.what, j.by))
    if j.by == "radio" then
        for i, part in parts do
            parts[i] = t("call.dispatch", { line = part })
        end
        speak(parts)
    end
end

-- All is known that you ask with: say it, or wait for the screen.
local function send(j: Job)
    j.wait = COMPUTER_S
    if j.by == "radio" then
        j.wait = RADIO_S
        local v, p = j.plate, j.person
        speak({ t("talk.you", { line = if v ~= nil then t("lookup.ask.plate", { unit = unit(), plate = v.plate })
            elseif p ~= nil then t("lookup.ask.name", { unit = unit(), name = p.name, age = p.age }) else "" }) })
        Events.emit("radio.wait", RADIO_S)
    end
    job = j
end

local function run_plate(by: string)
    local case = CaseFile.case()
    if case ~= nil then
        local v = CaseFile.car()
        if v == nil then
            tell("lookup.no_plate")
            return
        end
        returned = nil
        send({ what = "plate", by = by, wait = 0, case = case, plate = v })
        return
    end
    local me = State.now.player.ped
    local mine = if me ~= nil then Native.vehicle(me) else nil
    local found = if me ~= nil and mine ~= nil and Native.driver(mine) == me then Target.ahead(me, mine, Yield.has) else nil
    local model = if found ~= nil then Native.model(found.car) else nil
    local body = if found ~= nil then Native.model(found.driver) else nil
    if found == nil or model == nil or body == nil then
        tell("lookup.nobody")
        return
    end
    Plates.ask(found.car)
    returned = nil
    job = { what = "plate", by = by, wait = READ_S, ahead = { car = found.car, model = model, known = Known.of(found.driver, body, model) } }
end

local function run_name(by: string)
    local who = Lookup.holds()
    if who == nil then
        tell("lookup.no_name")
        return
    end
    local case = CaseFile.case()
    local here, book = CaseFile.current(), CaseFile.book()
    local on_file = if case ~= nil and here ~= nil and book ~= nil then book.getPerson(here.person) else nil
    send({ what = "name", by = by, wait = 0, case = case, subject = who,
        reference = if on_file ~= nil and on_file.warrant.status == "active" then on_file.warrant.reference else nil, person = {
        id = if on_file ~= nil then on_file.id else nil, name = who.name, age = who.age,
        license = if on_file ~= nil then on_file.license else who.license,
        warrant = "unknown",
        before = if case ~= nil then case.before else nil,
    } })
end

-- what: "plate" or "name". by: "computer" or "radio".
function Lookup.run(what: string, by: string)
    if not State.now.duty.on then
        tell("car.off_duty")
    elseif job ~= nil then
        tell("lookup.busy")
    elseif what == "plate" then
        run_plate(by)
    else
        run_name(by)
    end
end

function Lookup.start()
    Events.on("radio.run", function(what: any)
        Lookup.run(what, "radio")
    end)
    local onDuty = State.now.duty.on
    Events.on("duty.changed", function(e: any)
        job, returned, held, Lookup.plate, Lookup.person = nil, nil, nil, nil, nil
        Lookup.model, checked = nil, nil
        if e.on and not onDuty then brief() end
        onDuty = e.on == true
    end)
    Events.on("stop.stage", function(stage: any)
        if stage == nil then
            job, returned, checked = nil, nil, nil
        elseif stage == "pulling_over" then
            Lookup.person = nil
            local a = if job ~= nil then job.ahead else nil
            if a ~= nil and not CaseFile.matches(a.known, a.car, a.model) then
                job = nil
            end
            apply_return()
        end
    end)
end

function Lookup.tick(dt: number)
    if returned ~= nil then
        apply_return()
    end
    local j = job
    if j == nil then
        return
    end
    j.wait -= dt
    local r = j.ahead
    if r ~= nil and j.plate == nil then
        local plate = Plates.of(r.car)
        if plate ~= nil then
            j.plate = CaseFile.look_up(r.known, r.model, plate)
            send(j)
        elseif j.wait <= 0 then
            job = nil
            tell("lookup.no_plate")
        end
    elseif j.wait <= 0 then
        job = nil -- first: the answer may lead to the next question
        answer(j)
    end
end

return Lookup :: typeof(Lookup) & Types.Module
