--!strict
-- The court in the game. It files a case when a stop or a call ends with citations or a booking (event case.closed), keeps the
-- time in game days, and when a hearing is due it tells you the verdict and lets it count: in the records a warrant or a
-- suspended license, and for the next case the convictions. How a case is decided is up to court/court.
--
-- Its own file is written first and says what has to be true. The records follow it (`follow`), also after a crash between
-- the two. While you have somebody stopped it changes nothing: the driver at the window stays who they are.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local Text = require("lfr/core/text")
local Data = require("lfr/court/data")
local Offenses = require("lfr/data/offenses")
local Court = require("lfr/court/court")
local Docket = require("lfr/court/docket")
local Schema = require("lfr/records/schema")
local Native = require("lfr/world/native")
local CaseFile = require("lfr/stop/case_file")
local Checks = require("lfr/stop/checks")

local t = Text.t

local Office = { name = "court", start = nil :: any, tick = nil :: any, stop = nil :: any }

local SAVED = "lfr.court"
local CHECK_S = 1
local NEXT_S = 20 -- between two verdicts
local SAVE_MINUTES = 360 -- the time alone is written this often
local DAY = 1440
local BACK_MINUTES = 720 -- a clock further ahead than this was set back
local MINUTES_PER_S = 0.5 -- when the game does not tell the time: a day is 48 minutes
local MAX_WARRANTS = 12 -- people with one are never dropped from the records, so the oldest are withdrawn
local SUSPENDED = "license.suspended"
local LOST: { [string]: boolean } = { ["license.valid"] = true, ["license.not_carried"] = true } -- who has a license to lose

-- How you know it. The court counts each kind of evidence once.
local WORDS: { [string]: string } = {
    observation = "Seen by the officer.", record = "Shown by the papers or the records.", measurement = "Measured by the radar.",
    witness = "Told by a witness.", admission = "Admitted at the scene.",
}

Office.random = math.random :: () -> number -- the tests put theirs here

local made: Court.Engine? = nil -- its cases are not read yet
local engine: Court.Engine? = nil
local docket: Docket.Docket = Docket.empty()
local status = "loading"
-- Only plain charge data crosses reload. The check object can still hold live methods.
type Submission = {
    profile: string?, stop: string, person: string, name: string,
    tickets: { Court.ChargeInput }, booked: { Court.ChargeInput },
}
local queue: { Submission } = {} -- to be filed, one each tick
local incoming: { Submission } = {}
local check, pause = 0.0, 0.0
local clock_at: number?, saved_at = nil, 0
local behind = true -- the records may not say yet what the court decided

export type Open = { view: Court.View, name: string, days: number }

local function today(): number
    return math.floor(docket.minutes / DAY)
end

local function save()
    local e = engine
    if e ~= nil then
        saved_at = docket.minutes
        Store.set(SAVED, Docket.encode(docket, e.save(), e.save(true)))
    end
end

-- For the screen: "loading", "ready", or "unreadable".
function Office.status(): string
    return status
end

-- The cases that wait, the next hearing first.
function Office.open(): { Open }
    local list: { Open } = {}
    if engine ~= nil then
        for _, view in engine.list() do
            table.insert(list, { view = view, name = docket.names[view.id] or t("cad.unknown"), days = math.max(0, view.court_day - today()) })
        end
    end
    table.sort(list, function(a, b)
        return if a.view.court_day ~= b.view.court_day then a.view.court_day < b.view.court_day else a.view.id < b.view.id
    end)
    return list
end

-- The newest last. Only to read.
function Office.incident(id: string): string?
    local source = docket.origins[id]
    return if source ~= nil then source.stop else nil
end

function Office.verdicts(): { Docket.Verdict }
    return docket.verdicts
end

function Office.convictions(person: string): number
    local p = docket.people[person]
    return if p ~= nil then p.convictions else 0
end

-- Whoever sits in jail is at no wheel.
function Office.in_jail(person: string): boolean
    local p = docket.people[person]
    return p ~= nil and p.jail_until > today()
end

local function close_down(why: string)
    status = "unreadable" -- and the file stays as it is
    Log.info("court: closed, " .. why)
end

-- This index is derived, never another save key. Rebuild it from both active and waiting cases.
local function retain(e: Court.Engine)
    local book = CaseFile.book()
    local keep: { [string]: boolean } = {}
    local pending = e.pending()
    for _, person in pending do
        keep[person] = true
    end
    if book ~= nil then
        book.setPending(keep)
    end
    for id in docket.origins do
        if pending[id] == nil then docket.origins[id] = nil end
    end
    for id in docket.names do
        if pending[id] == nil then
            docket.names[id] = nil
        end
    end
end

-- In two ticks: the rules, then the file.
local function begin()
    local new = made
    if new == nil then
        local why: string?
        made, why = Court.new(today, function() return Office.random() end, Data, Offenses)
        if made == nil then
            close_down(tostring(why))
        end
        return
    end
    local d, rows, held = Docket.decode(Store.get(SAVED))
    if d == nil then
        close_down("the saved file is damaged or from a newer version")
        return
    end
    engine, docket, status, saved_at = new, d, "ready", d.minutes
    local report, why = new.restore(rows, held)
    if report == nil then
        Log.info("court: the cases could not be read: " .. tostring(why))
    elseif #report.rejected > 0 then
        Log.info(string.format("court: %d cases could not be read", #report.rejected))
    end
    retain(new)
    Events.emit("court.history", d.verdicts)
    Log.info(string.format("court: day %d, %d cases, %d verdicts", today(), #new.list(), #d.verdicts))
end

-- The game's clock, counted on. Its date is not used: the story sets it.
local function count_time(dt: number)
    local ok, h = Native.call("CLOCK::GET_CLOCK_HOURS", "->i32")
    local ok_m, m = Native.call("CLOCK::GET_CLOCK_MINUTES", "->i32")
    if ok and ok_m and type(h) == "number" and type(m) == "number" then
        local clock = (h * 60 + m) % DAY
        if clock_at ~= nil then
            local ahead = (clock - clock_at) % DAY
            docket.minutes += if ahead < BACK_MINUTES then ahead else 0
        end
        clock_at = clock
    else
        Log.once("court.clock", "court: the game does not tell the time, a day is 48 minutes")
        clock_at = nil
        docket.minutes += dt * MINUTES_PER_S
    end
end

local function evidence(c: CaseFile.Closed, id: string): { Court.Finding }
    local out: { Court.Finding } = {}
    local ways: { string } = c.proof[id] or {}
    for _, source in ways do
        table.insert(out, { offense_id = id, evidence = WORDS[source] or "Written down by the officer.", source = source, improper = false })
    end
    if c.checks ~= nil then
        for _, f in Checks.findings(c.checks) do
            if f.offense_id == id and #out < 16 then
                table.insert(out, { offense_id = id, evidence = f.evidence, source = f.source, improper = f.improper })
            end
        end
    end
    return out
end

local function prepare(c: CaseFile.Closed): Submission
    local tickets: { Court.ChargeInput }, booked: { Court.ChargeInput } = {}, {}
    for _, x in c.citations do
        table.insert(tickets, { id = x.id, evidence = evidence(c, x.id), fine = x.fine })
    end
    for _, id in c.charges do
        table.insert(booked, { id = id, evidence = evidence(c, id) })
    end
    return { profile = c.profile, stop = c.stop, person = c.person, name = c.name, tickets = tickets, booked = booked }
end

-- Key presses run after the court tick. A just-closed stop may still be waiting for its first filing.
function Office.keep(): { Submission }
    -- The new script may itself reload before Runner starts the modules.
    return table.clone(if #incoming > 0 then incoming else queue)
end

function Office.restore(rows: any)
    table.clear(incoming)
    local n = Schema.array(rows, 4)
    if n == nil then return end
    for i = 1, n do
        local c = rows[i]
        if type(c) == "table" and Schema.sequence(c.stop, "s") ~= nil and Schema.sequence(c.person, "p") ~= nil
            and Schema.text(c.name, 80)
            and (c.profile == nil or c.profile == "career" or c.profile == "sandbox")
            and Schema.array(c.tickets, 8) ~= nil and Schema.array(c.booked, 8) ~= nil then
            -- Court.file validates every charge and its evidence before it changes the docket.
            table.insert(incoming, c)
        end
    end
end

local function file_one(e: Court.Engine, c: Submission, source: string, charges: { Court.ChargeInput }): Court.Filing?
    if #charges == 0 then
        return nil
    end
    local id = string.format("c-%09d", docket.next_id)
    local filed, why = e.file({ id = id, person_id = c.person, source = source, charges = charges, improper_search = false,
        prior_convictions = Office.convictions(c.person) }, true)
    if filed == nil then
        Log.info("court: " .. source .. " for " .. c.person .. " not filed: " .. tostring(why))
        return nil
    end
    docket.next_id += 1
    docket.names[id] = c.name
    if (c.profile == "career" or c.profile == "sandbox") and Schema.sequence(c.stop, "s") ~= nil then
        docket.origins[id] = { profile = c.profile, stop = c.stop }
    end
    if not filed.waiting then Events.emit("court.filed", id) end
    Log.info(string.format("court: %s %s, %s of %s, %d charges", id, if filed.waiting then "waiting" else "filed", source, c.person, #charges))
    return filed
end

local function part(f: Court.Filing?): string
    if f == nil then
        return t("court.part.refused")
    elseif f.waiting then
        return t("court.part.waiting")
    end
    return t("court.part.filed", { days = f.case.court_day - today() })
end

local function failed(name: string)
    Events.emit("notice", { topic = "court", id = "court.not_filed", values = { name = name }, slow = true })
end

local function scheduled(name: string, case: Court.View)
    local days = case.court_day - today()
    Events.emit("notice", { topic = "court", id = if days == 1 then "court.filed.one" else "court.filed", values = { name = name, days = days },
        slow = true })
end

-- Contacts close in sequence. Persist the last submitted stop alongside both case IDs so a replay cannot file either again.
local function file(e: Court.Engine, c: Submission)
    local seq = Schema.sequence(c.stop, "s")
    if seq ~= nil and seq <= docket.last_stop then
        Log.info("court: ignored replay of " .. c.stop)
        return
    end
    local tickets, booked = c.tickets, c.booked
    local a, b = file_one(e, c, "citation", tickets), file_one(e, c, "arrest", booked)
    if a ~= nil or b ~= nil then
        docket.last_stop = seq or docket.last_stop
        retain(e)
        save()
    end
    local one = a or b
    if #tickets > 0 and #booked > 0 then
        Events.emit("notice", { topic = "court", id = "court.parts", values = { name = c.name, ticket = part(a), booking = part(b) }, slow = true })
    elseif one == nil then
        failed(c.name)
    elseif one.waiting then
        Events.emit("notice", { topic = "court", id = "court.waiting", values = { name = c.name }, slow = true })
    else
        scheduled(c.name, one.case)
    end
end

local function won(v: Docket.Verdict): number
    local n = 0
    for _, c in v.charges do
        n += if c.outcome == "not_guilty" or c.outcome == "dismissed" then 0 else 1
    end
    return n
end

local SAID: { [string]: string } = {
    paid = "court.said.paid", guilty_plea = "court.said.guilty_plea", plea_deal = "court.said.plea_deal", guilty = "court.said.guilty",
    not_guilty = "court.said.not_guilty", dismissed = "court.said.dismissed",
}

local function tell(v: Docket.Verdict, archived: boolean)
    local fine, jail, suspension = 0, 0, 0
    for _, c in v.charges do
        fine += c.fine
        jail, suspension = math.max(jail, c.jail), math.max(suspension, c.suspension)
    end
    local parts = { if #v.charges == 1 then t(SAID[v.charges[1].outcome]) else t("court.said.some", { won = won(v), count = #v.charges }) }
    if fine > 0 then
        table.insert(parts, t("court.said.fine", { fine = fine }))
    end
    if archived then
        table.insert(parts, t("court.said.archived"))
    elseif v.warrant then
        table.insert(parts, t("court.said.warrant"))
    elseif jail > 0 then
        table.insert(parts, t("court.said.jail", { days = jail }))
    end
    if not archived and suspension > 0 then
        table.insert(parts, t("court.said.suspended", { days = suspension }))
    end
    Events.emit("notice", { topic = "court." .. v.id, id = "court.verdict", values = { name = v.name, result = table.concat(parts, " ") }, slow = true })
end

local function standing(person: string): Docket.Standing
    local p = docket.people[person] or { convictions = 0, jail_until = 0, suspended_until = 0, back = "" }
    docket.people[person] = p
    return p
end

-- One hearing that is due. The verdict, what follows from it and the closed case are one write.
local function hear(e: Court.Engine, book: CaseFile.Book): boolean
    local r = e.poll()
    if r == nil then
        return false
    end
    local v: Docket.Verdict = { id = r.id, person = r.person_id, name = docket.names[r.id] or t("cad.unknown"), day = r.court_day, source = r.source,
        missed = r.missed, warrant = r.warrant ~= nil, note = r.note.text_en, charges = {} }
    local jail, suspension = 0, 0
    for _, c in r.charges do
        local s = c.sentence
        table.insert(v.charges, { offense = c.offense_id, outcome = c.outcome, instead = if c.outcome == "plea_deal" then c.adjudicated_offense_id else nil,
            fine = s.fine, points = s.points, suspension = s.suspension_days, probation = s.probation_days, jail = s.jail_days })
        jail, suspension = math.max(jail, s.jail_days), math.max(suspension, s.suspension_days)
    end
    local origin = docket.origins[r.id]
    if origin ~= nil then
        v.profile, v.stop = origin.profile, origin.stop
    end
    table.insert(docket.verdicts, v)
    if #docket.verdicts > Docket.MAX_RESULTS then
        table.remove(docket.verdicts, 1)
    end
    docket.names[r.id] = nil
    local person = book.getPerson(r.person_id)
    if person ~= nil and won(v) > 0 then -- the oldest records make room for new ones, so theirs may be gone
        local p = standing(r.person_id)
        p.convictions += won(v)
        if jail > 0 and not v.missed then
            p.jail_until = math.max(p.jail_until, today() + jail)
        end
        if suspension > 0 and (p.suspended_until > 0 or LOST[person.license]) then
            p.back = if p.suspended_until > 0 then p.back else person.license
            p.suspended_until = math.max(p.suspended_until, today() + suspension)
        end
    end
    e.ack(r.id)
    retain(e)
    save()
    behind = true
    Log.info(string.format("court: %s decided, %d of %d charges%s", r.id, won(v), #v.charges, if v.warrant then ", warrant" else ""))
    tell(v, person == nil)
    Events.emit("court.decided", v)
    return true
end

-- The warrant with the newest reference that the court gave out, for each person.
local function warrants(): { [string]: string }
    local out: { [string]: string } = {}
    for _, v in docket.verdicts do
        if v.warrant then
            out[v.person] = v.id
        end
    end
    return out
end

-- Changes one thing in the records that does not fit what the court decided. False: all fits.
local function follow(book: CaseFile.Book): boolean
    local given = warrants()
    local active, oldest = 0, nil :: Schema.Person?
    local here: { [string]: Schema.Person } = {}
    for _, p in book.recent(Schema.MAX_PEOPLE) do
        here[p.id] = p
        local mine = given[p.id]
        if mine ~= nil and (p.warrant.reference or "") < mine then
            return (book.setWarrant(p.id, { status = "active", reference = mine }))
        end
        local ref = p.warrant.reference
        if p.warrant.status == "active" and ref ~= nil then
            active += 1
            local old = if oldest ~= nil then oldest.warrant.reference else nil
            oldest = if old == nil or ref < old then p else oldest
        end
    end
    if active > MAX_WARRANTS and oldest ~= nil then
        return (book.setWarrant(oldest.id, { status = "cleared", reference = oldest.warrant.reference }))
    end
    local changed = false
    for id, s in docket.people do
        local p = here[id]
        if p == nil then
            docket.people[id], changed = nil, true
        elseif s.suspended_until > today() then
            if p.license ~= SUSPENDED then
                return (book.setLicense(id, SUSPENDED))
            end
        elseif s.suspended_until > 0 then
            if p.license == SUSPENDED and Schema.license(s.back) and not book.setLicense(id, s.back) then
                return false
            end
            s.suspended_until, s.back = 0, ""
            save()
            return true
        end
    end
    if changed then
        save()
    end
    return false
end

function Office.start()
    made, engine, docket, status = nil, nil, Docket.empty(), "loading"
    clock_at, behind, check, pause = nil, true, 0, 0
    queue, incoming = incoming, {}
    Events.on("case.closed", function(c: any)
        if status == "unreadable" or #queue >= 4 then
            failed(c.name)
            return
        end
        table.insert(queue, prepare(c))
    end)
end

function Office.tick(dt: number)
    pause = math.max(0, pause - dt)
    check += dt
    local e = engine
    if e ~= nil then
        local admitted = e.promote()
        if admitted ~= nil then
            save()
            Events.emit("court.filed", admitted.id)
            scheduled(docket.names[admitted.id] or t("cad.unknown"), admitted)
            return
        end
    end
    if e ~= nil and #queue > 0 then
        file(e, table.remove(queue, 1) :: Submission)
        return
    elseif check < CHECK_S then
        return
    end
    local step = check
    check = 0
    local book = CaseFile.book()
    if status == "unreadable" then
        for _, c in queue do failed(c.name) end
        table.clear(queue)
        return
    elseif e == nil then
        if book ~= nil and book.status() ~= "loading" then
            begin()
        end
        return
    elseif State.now.player.ped == nil or (clock_at == nil and not State.now.player.visible) then
        return -- the clock of a game that is still loading says nothing
    end
    local before = today()
    count_time(step)
    behind = behind or today() ~= before
    if docket.minutes - saved_at >= SAVE_MINUTES then
        save()
        return
    end
    if book == nil or not select(2, book.status()) or CaseFile.case() ~= nil then
        return
    elseif behind then
        behind = follow(book)
    elseif State.now.duty.on and pause <= 0 and State.now.call.stage ~= "on_scene" and hear(e, book) then
        pause = NEXT_S
    end
end

function Office.stop(reason: string)
    if reason == "reload" then
        table.clear(queue) -- the new script has the snapshot and owns the save
        return
    end
    local e = engine
    if e ~= nil then
        for _, c in queue do -- the game may close right after a stop
            file(e, c)
        end
        save()
    else
        for _, c in queue do failed(c.name) end
    end
    table.clear(queue)
end

return Office :: typeof(Office) & Types.Module
