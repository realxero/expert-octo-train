--!strict
-- What stays of a traffic stop: the driver, the car and what you did about them, in the lasting records (lfr/records).
--
-- A driver gets a record when you talk to them, not before. From then on each warning and citation is written at once, and the
-- stop is closed whatever ends it. Now and then somebody from the records sits at the wheel again (Records.REPEAT_CHANCE).
-- The stop itself never waits for the records and never fails because of them: without them it goes on as before.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Settings = require("lfr/core/settings")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local Native = require("lfr/world/native")
local Board = require("lfr/lookout/board")
local Records = require("lfr/records/records")
local Schema = require("lfr/records/schema")
local Checks = require("lfr/stop/checks")
local Person = require("lfr/stop/person")
local Age = require("lfr/data/age_bands")
local Plates = require("lfr/stop/plates")
local Talk = require("lfr/stop/talk")

local CaseFile = {}

local PLATE_TRIES = 5
local PLATE_LETTERS = "ABCDEFGHJKLMNPRSTUVWXYZ" -- without those that look like digits

-- Somebody you stopped since the game started, and their record once they have one.
export type Known = {
    ped: string, model: string, person: Types.Person,
    record: string?,
    car: string?, car_model: string?, -- the record of the car they were in, and its model
    checks: Checks.Checks?, -- what they carry stays the same when you stop them twice
}

export type Book = typeof(Records.new(Store, vise.time.now, math.random))
-- The car of this stop before you have talked: nothing is written yet, but its plate can be checked.
type Ahead = { case: Talk.Case, known: Known, model: string, car: string, parked: boolean, made_up: string? }
-- A car as the records have it, or as they will.
export type Car = { id: string?, plate: string, owner_name: string?, registration: string, insurance: string, stolen: string }
-- What goes to court. proof: how you know of each offense, as court/court names it. checks: with what the tests and searches found
export type Closed = {
    profile: string?,
    stop: string, person: string, name: string, citations: { { id: string, fine: number } }, charges: { string },
    proof: { [string]: { string } }, checks: Checks.Checks?,
}
type Open = { stop: string, case: Talk.Case, person: string, car: string?, confirmed: string?, identity: Known? }

local book: Book? = nil
local lookouts: typeof(Board.new(Store))? = nil
local loading = false
local open: Open? = nil
local ahead: Ahead? = nil

-- For the menu: nil until the mod has started. Look at its status() first.
function CaseFile.book(): Book?
    return book
end

-- For the menu: whom you have stopped now, once you have talked to them, and whether you have seen their papers.
function CaseFile.current(): { person: string, car: string?, papers: boolean }?
    local o = open
    return if o ~= nil then { person = o.person, car = o.car, papers = o.case.papers } else nil
end

-- The stop that is on, from the moment the car pulls over.
function CaseFile.case(): (Talk.Case?, Known?)
    local a, o = ahead, open
    if a ~= nil then return a.case, a.known end
    if o ~= nil and o.identity ~= nil then return o.case, o.identity end
    return nil, nil
end

function CaseFile.matches(known: Known, car: string, model: string): boolean
    local a = ahead
    return a ~= nil and a.known == known and a.car == car and a.model == model
end

-- A stored flag alone is a possible match. Only the same stop, person and warrant can still be confirmed.
function CaseFile.warrant(p: Schema.Person): string
    local o, w = open, p.warrant
    if w.status ~= "active" then
        return w.status
    end
    if o ~= nil and o.person == p.id and o.confirmed ~= nil and o.confirmed == w.reference
        and o.case.person.name == p.name and o.case.person.age == p.age then
        return "active"
    end
    return "possible"
end

-- Check the file again when dispatch answers. A different warrant needs its own check.
function CaseFile.confirm(case: Talk.Case, id: string, reference: string?): Schema.Person?
    local o, b = open, book
    if o == nil or o.case ~= case or o.person ~= id or b == nil then
        return nil
    end
    o.confirmed = nil
    local p = b.getPerson(id)
    if p == nil or p.id ~= id or p.name ~= case.person.name or p.age ~= case.person.age then
        return nil
    end
    if reference ~= nil and p.warrant.status == "active" and p.warrant.reference == reference and b.setWarrant(id, p.warrant) then
        o.confirmed = reference
    end
    return p
end

-- Store retries each key separately. If a records write lagged behind the other
-- files at shutdown, never reuse a person or contact ID they still refer to.
local function last_stop(key: string): number?
    local ok, value = pcall(Store.get, key)
    if not ok then
        return nil
    end
    if type(value) == "table" and value.version == 1 and Schema.integer(value.last_stop, 0, Schema.MAX_SEQUENCE - 1) then
        return value.last_stop
    end
    return 0 -- no saved sequence before this version
end

function CaseFile.lookouts(): typeof(Board.new(Store))?
    return lookouts
end

-- The plugin supplied this plate for the same car. A guessed plate or a previous
-- car of the same model cannot be used to create a lead or confirm a sighting.
function CaseFile.observed(plate: string): string?
    local a = ahead
    if a ~= nil and Plates.of(a.car) == plate and Native.exists(a.car) and Native.model(a.car) == a.model then
        return a.model
    end
    return nil
end

function CaseFile.sighting(plate: string, model: string): string?
    local a, b, o = ahead, book, open
    if a == nil or b == nil or o == nil or o.car == nil or a.case ~= o.case or not o.case.papers
        or CaseFile.observed(plate) ~= model or not select(2, b.status()) then return nil end
    local v = b.getVehicle(o.car)
    return if v ~= nil and v.plate == plate and v.model == model then o.stop else nil
end

-- Persist a later dispatch hit only against an unambiguous record. The board
-- remains the source of the report even if the driver was never contacted.
function CaseFile.report_theft(plate: string, model: string)
    local b = book
    if b == nil then return end
    local result = b.lookupPlate(plate)
    if result.status ~= "match" then return end
    local v = result.matches[1]
    if v.model == model and not b.setVehicleStatus(v.id, v.registration, v.insurance, "stolen") then
        Events.emit("notice", { topic = "records", id = "records.no_update", slow = true })
    end
end

function CaseFile.start()
    local board = Board.new(Store)
    lookouts = board
    local court, career = last_stop("lfr.court"), last_stop("lfr.career")
    if court == nil or career == nil then
        book, open, ahead, loading = nil, nil, nil, false
        Log.info("records: could not read the last issued contact ID")
        return
    end
    local last = math.max(court, career)
    -- A queued sighting can also have reached disk before its incident.
    for _, row in board.list() do
        last = math.max(last, Schema.sequence(row.stop, "s") or 0)
    end
    local b = Records.new(Store, function() return vise.time.now() end, math.random, last)
    book, open, ahead = b, nil, nil
    local status = b.status()
    loading = status == "loading"
    if not loading then
        Log.info("records: " .. status)
    end
end

-- Every tick: the records are read bit by bit.
function CaseFile.tick()
    local b = book
    if b == nil or not loading then
        return
    end
    local status = b.loadStep()
    if status ~= "loading" then
        loading = false
        Log.info(string.format("records: %s, %d people", status, #b.recent(Schema.MAX_PEOPLE)))
    end
end

-- Which of the two you play. Drivers remember the one who stopped them, not the other.
local function officer(): string
    local me = State.now.player.ped
    local model = if me ~= nil then Native.model(me) else nil
    return if model ~= nil then string.sub(model, -8) else "unknown"
end

-- Somebody from the records for the car you are about to stop, or nil: then it is somebody new.
-- is_here: that person already sits in another car around you.
function CaseFile.returning(car_model: string, is_here: (string) -> boolean, model: string?): Known?
    local b = book
    if b == nil then
        return nil
    end
    local p = b.pickRepeat()
    if p == nil or is_here(p.id) then
        return nil
    end
    if model ~= nil then
        local lo, hi = Age.range(model)
        if p.age < lo or p.age > hi then return nil end -- leave the old file intact for a plausible match
    end
    local known: Known = { ped = "", model = "", record = p.id, person = nil :: any }
    local last = p.history[#p.history]
    local car = if last ~= nil and last.vehicle_id ~= nil then b.getVehicle(last.vehicle_id) else nil
    if car ~= nil and car.owner_id == p.id and car.model == car_model then
        known.car, known.car_model = car.id, car.model
        known.person = Person.again(p, car.registration, car.insurance, math.random)
    else
        known.person = Person.again(p, nil, nil, math.random)
    end
    Log.info("records: somebody you know is at the wheel, " .. p.id)
    return known
end

-- Only for a car whose own plate cannot be read.
local function made_up(b: Book): string?
    for _ = 1, PLATE_TRIES do
        local text = ""
        for i = 1, 6 do
            if i <= 3 then
                local n = math.random(#PLATE_LETTERS)
                text ..= string.sub(PLATE_LETTERS, n, n) .. (if i == 3 then " " else "")
            else
                text ..= tostring(math.random(0, 9))
            end
        end
        if b.lookupPlate(text).status == "not_found" then
            return text
        end
    end
    return nil
end

local function outcome(case: Talk.Case): Schema.Outcome
    local o = Schema.emptyOutcome()
    if case.warned then
        if case.warned_for ~= nil then
            o.warnings = { case.warned_for }
        else
            o.general_warning = true
        end
    end
    for _, c in case.cited do
        table.insert(o.citations, { id = c.id, fine = c.fine })
    end
    o.charges = table.clone(case.charges)
    -- the friendly tone for most of the talk; none of the tones is rude
    o.treatment = if case.friendly * 2 > case.said then "respectful" else "neutral"
    return o
end

-- The record of the car they are in. on_car: the plate you see on it, nil when it cannot be read: then a car of the same model
-- as last time is taken for the same one.
local function same_car(b: Book, known: Known, car_model: string, on_car: string?): Schema.Vehicle?
    local last = if known.car ~= nil and known.car_model == car_model then b.getVehicle(known.car) else nil
    if on_car == nil or (last ~= nil and last.plate == on_car) then
        return last
    end
    for _, v in b.lookupPlate(on_car).matches do
        if v.model == car_model then
            return v
        end
    end
    return nil
end

local function reported(plate: string, model: string): boolean
    local board = lookouts
    return Board.initial(plate, model) or (board ~= nil and board.reported(plate, model))
end

local function new_car(known: Known, plate: string, model: string?): Car
    local p = known.person
    local hit = model ~= nil and reported(plate, model)
    return { id = nil, plate = plate, owner_name = if hit then nil else p.name, registration = p.registration,
        insurance = p.insurance, stolen = if hit then "stolen" else "clear" }
end

-- A stop begins. car: its handle.
function CaseFile.stopped(case: Talk.Case, known: Known, car_model: string, car: string)
    ahead = { case = case, known = known, model = car_model, car = car, parked = false, made_up = nil }
end

-- It stands now. From here on a plate that cannot be read is made up when you check it.
function CaseFile.parked(case: Talk.Case)
    if ahead ~= nil and ahead.case == case then
        ahead.parked = true
    end
end

-- For the menu: the car of this stop as the records have it, or as they will once you have talked. nil: no stop, or its plate
-- is not read yet. Only a car that is on record has an id.
function CaseFile.car(): Car?
    local b, o, a = book, open, ahead
    if b == nil then
        return nil
    elseif o ~= nil then
        return if o.car ~= nil then b.getVehicle(o.car) else nil
    elseif a == nil then
        return nil
    end
    local on_car = Plates.of(a.car)
    if on_car == nil and not a.parked then
        return nil
    end
    local there = same_car(b, a.known, a.model, on_car)
    if there ~= nil then
        return there
    end
    if on_car == nil and a.made_up == nil then
        a.made_up = made_up(b)
    end
    local plate = on_car or a.made_up
    return if plate ~= nil then new_car(a.known, plate, if on_car ~= nil then a.model else nil) else nil
end

-- The same for a car you have not stopped, by the plate on it.
function CaseFile.look_up(known: Known, car_model: string, plate: string): Car
    local b = book
    if b == nil then
        return new_car(known, plate, car_model)
    end
    b.discardCandidate() -- running a plate is no contact: the next driver may be somebody you know again
    return same_car(b, known, car_model, plate) or new_car(known, plate, car_model)
end

local function begin(b: Book, known: Known, car_model: string, on_car: string?): (Records.Encounter?, string?)
    local p = known.person
    local vehicle: Records.VehicleInput? = nil
    local car = same_car(b, known, car_model, on_car)
    if car ~= nil then
        vehicle = { id = car.id }
        if car.id ~= known.car then -- somebody else had it before: its papers are what they were
            local again = Person.again(p, car.registration, car.insurance, math.random)
            p.registration, p.insurance, p.papers = again.registration, again.insurance, again.papers
        end
    else
        local text = on_car or (if ahead ~= nil and ahead.known == known then ahead.made_up else nil) or made_up(b)
        if text ~= nil then
            local hit = on_car ~= nil and reported(text, car_model)
            vehicle = { plate = text, model = car_model, owner_is_driver = not hit, registration = p.registration,
                insurance = p.insurance, stolen = if hit then "stolen" else "clear" }
        end
    end
    -- the oldest records make room for new ones, so theirs may be gone
    local id = if known.record ~= nil and b.getPerson(known.record) ~= nil then known.record else nil
    local candidate = { name = p.name, age = p.age, personality = p.personality, license = p.license }
    return b.begin(candidate, vehicle, officer(), id)
end

local function attach(b: Book, e: Records.Encounter, case: Talk.Case, known: Known, car_model: string?)
    open = { stop = e.stop_id, case = case, person = e.person.id, identity = if car_model == nil then known else nil,
        car = if e.vehicle ~= nil then e.vehicle.id else nil }
    case.check_warrant = function()
        local o = open
        if o == nil or o.case ~= case or o.confirmed == nil then
            return false
        end
        local p = b.getPerson(o.person)
        return p ~= nil and CaseFile.warrant(p) == "active"
    end
    known.record = e.person.id
    case.voice_record = known.record
    if e.vehicle ~= nil then
        known.car, known.car_model = e.vehicle.id, car_model
    end
    case.again = e.again
    local before = { stops = 0, warnings = 0, citations = 0, arrests = 0 }
    for _, h in e.person.history do
        if h.id ~= e.stop_id then
            before.stops += 1
            before.warnings += #h.outcome.warnings + (if h.outcome.general_warning then 1 else 0)
            before.citations += #h.outcome.citations
            before.arrests += if #h.outcome.charges > 0 or h.outcome.warrant_arrest then 1 else 0
        end
    end
    case.before = if before.stops > 0 then before else nil
    Log.info(string.format("records: %s, %s, %d stops before", e.stop_id, e.person.id, before.stops))
end

-- You talk to the driver for the first time in this stop. Fills in what the records say about them.
-- plate: what it says on the car, nil when it cannot be read.
function CaseFile.meet(case: Talk.Case, known: Known, car_model: string, plate: string?)
    local b = book
    if b == nil or open ~= nil then
        return
    end
    local ok, met, why = pcall(begin, b, known, car_model, plate)
    if not ok or met == nil then
        Log.info("records: this stop is not recorded: " .. tostring(if ok then why else met))
        Events.emit("notice", { topic = "records", id = "records.no_stop", slow = true })
        return
    end
    attach(b, met :: Records.Encounter, case, known, car_model)
end

-- A willing person presents an ID at a call. Reuse the live records and
-- radio confirmation path without inventing a plate or a vehicle.
function CaseFile.identify(known: Known): Talk.Case?
    local b, p = book, known.person
    if b == nil or open ~= nil or ahead ~= nil then return nil end
    if known.record ~= nil then
        local old = b.getPerson(known.record)
        if old == nil or old.name ~= p.name or old.age ~= p.age then return nil end
    end
    local ok, met, why = pcall(b.begin, { name = p.name, age = p.age, personality = p.personality, license = p.license },
        nil, officer(), known.record)
    if not ok or met == nil then
        Log.info("records: ID check refused: " .. tostring(if ok then why else met))
        return nil
    end
    local case = Talk.new_case(p, {})
    case.met, case.papers = true, true
    attach(b, met :: Records.Encounter, case, known, nil)
    return case
end

export type Contact = { person: string, stop: string }

local function to_court(c: Closed)
    if #c.citations + #c.charges > 0 then
        c.profile = if Settings.get("career") then "career" else "sandbox"
        Events.emit("case.closed", c)
    end
end

-- Somebody you dealt with at a callout, on foot. It goes on record at once, so open and close it in the same tick: the
-- records know one contact at a time. nil: not recorded.
function CaseFile.open_contact(p: Types.Person): Contact?
    local b = book
    if b == nil or open ~= nil then
        return nil
    end
    local ok, met, why = pcall(b.begin, { name = p.name, age = p.age, personality = p.personality, license = p.license }, nil, officer(), nil)
    if not ok or met == nil then
        Log.info("records: this contact is not recorded: " .. tostring(if ok then why else met))
        return nil
    end
    local e = met :: Records.Encounter
    return { person = e.person.id, stop = e.stop_id }
end

-- A matching finish is terminal even on refusal. Never submit the same contact a second time.
function CaseFile.close_contact(c: Contact, citations: { { id: string, fine: number } }, completed: boolean,
    charges: { string }?, sources: { [string]: { string } }?): boolean
    local b = book
    if b == nil then
        return false
    end
    local o = Schema.emptyOutcome()
    if completed and charges ~= nil then
        for _, id in charges do table.insert(o.charges, id) end
    end
    for _, x in citations do
        table.insert(o.citations, { id = x.id, fine = x.fine })
    end
    local ok, saved, why = pcall(b.finish, c.stop, o, completed)
    if not ok or not saved then
        Log.info("records: contact not closed: " .. tostring(if ok then why else saved))
        return false
    end
    if not completed then return false end
    local p = b.getPerson(c.person)
    local proof: { [string]: { string } } = sources or {}
    for _, x in citations do
        proof[x.id] = { "witness", "admission" } -- in every scene with an offense both of them say so
    end
    if p == nil then
        return false
    end
    to_court({ stop = c.stop, person = p.id, name = p.name, citations = citations, charges = o.charges, proof = proof, checks = nil })
    return true
end

-- A warning or a citation was given.
function CaseFile.acted(case: Talk.Case)
    local b, o = book, open
    if b == nil or o == nil or o.case ~= case then
        return
    end
    local ok, saved, why = pcall(b.checkpoint, o.stop, outcome(case))
    if not ok or not saved then
        Log.info("records: not written: " .. tostring(if ok then why else saved))
        Events.emit("notice", { topic = "records", id = "records.no_update", slow = true })
    end
end

-- The stop is over. completed: you let the driver go or booked them; false when something else ended it.
function CaseFile.close(case: Talk.Case, completed: boolean): (string?, boolean)
    local b, o = book, open
    if ahead ~= nil and ahead.case == case then
        ahead = nil
    end
    if b == nil then
        return nil, false
    end
    if o == nil or o.case ~= case then
        b.discardCandidate() -- you never talked: the next stop may draw again
        return nil, false
    end
    local result = outcome(case)
    local p = b.getPerson(o.person)
    local served = if completed and case.booked and p ~= nil and CaseFile.warrant(p) == "active" then p.warrant.reference else nil
    open = nil
    result.warrant_arrest = served ~= nil
    local ok, saved, why = pcall(b.finish, o.stop, result, completed, served)
    if not ok or not saved then
        Log.info("records: not closed: " .. tostring(if ok then why else saved))
        Events.emit("notice", { topic = "records", id = "records.no_close", slow = true })
        return nil, false
    end
    to_court({ stop = o.stop, person = o.person, name = case.person.name, citations = result.citations, charges = result.charges, proof = case.proof,
        checks = case.checks })
    return o.stop, result.warrant_arrest == true
end

return CaseFile
