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
local RadioLines = require("lfr/data/radio_lines")
local Native = require("lfr/world/native")
local CaseFile = require("lfr/stop/case_file")
local Known = require("lfr/stop/known")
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
type Job = {
    what: string, by: string, wait: number,
    reading: { car: string, model: string, known: CaseFile.Known }?, -- its plate is not read yet
    case: Talk.Case?, known: CaseFile.Known?, car: string?,
    plate: CaseFile.Car?, person: Name?,
}

local Lookup = {
    name = "lookup", start = nil :: any, tick = nil :: any, stop = nil :: any,
    -- what came back last, for the screen
    plate = nil :: CaseFile.Car?,
    person = nil :: Name?,
}

local job: Job? = nil
local held: Types.Person? = nil -- whose license you have at a callout

local function tell(id: string)
    Events.emit("notice", { topic = "lookup", id = id })
end

-- The license you were shown at a callout. nil: the call is over.
function Lookup.hold(person: Types.Person?)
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
    return t("call.unit", { agency = if agency ~= nil then agency.short else "LFR" })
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
        elseif not expired and not uninsured then line_for("plate_clear", values) else nil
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
    local wanted = p.warrant == "active" or p.warrant == "possible"
    local out = { (if p.license == "license.none" then nil else line_for(if suspended then "license_suspended" else "license_clear", values))
        or t("lookup.say.no_license", values) }
    if wanted then
        table.insert(out, line_for("warrant_hit", values) or "")
    end
    table.insert(out, if p.before ~= nil then t("lookup.say.before", p.before) else t("lookup.say.no_before"))
    return out
end

local function answer(j: Job)
    local v, p = j.plate, j.person
    local current = CaseFile.case()
    local parts: { string } = {}
    if v ~= nil then
        Lookup.plate = v
        local known = j.known
        if known ~= nil and j.car ~= nil then
            known.returned = { car = j.car, registration = v.registration, insurance = v.insurance }
        end
        if j.case ~= nil and j.case == current then
            Talk.checked(j.case, "plate", { v.registration, v.insurance })
        end
        parts = answer_plate(v)
    elseif p ~= nil then
        Lookup.person = p
        if j.case ~= nil and j.case == current then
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
    j.reading = nil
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
        send({ what = "plate", by = by, wait = 0, reading = nil, case = case, known = nil, car = nil, plate = v, person = nil })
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
    job = { what = "plate", by = by, wait = READ_S, reading = { car = found.car, model = model, known = Known.of(found.driver, body, model) },
        case = nil, known = nil, car = found.car, plate = nil, person = nil }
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
    send({ what = "name", by = by, wait = 0, reading = nil, case = case, known = nil, car = nil, plate = nil, person = {
        id = if on_file ~= nil then on_file.id else nil, name = who.name, age = who.age,
        license = if on_file ~= nil then on_file.license else who.license,
        warrant = if on_file ~= nil then on_file.warrant.status else "none",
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
    Events.on("duty.changed", function()
        job, held, Lookup.plate, Lookup.person = nil, nil, nil, nil
    end)
end

function Lookup.tick(dt: number)
    local j = job
    if j == nil then
        return
    end
    j.wait -= dt
    local r = j.reading
    if r ~= nil then
        local plate = Plates.of(r.car)
        if plate ~= nil then
            j.known, j.plate = r.known, CaseFile.look_up(r.known, r.model, plate)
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
