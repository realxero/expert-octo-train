--!strict
-- The career in the game. A shift begins and ends with your duty. What stops, arrests, calls, chases and the court report
-- counts toward it, and at the end you get a report. What counts how much is up to career/career.
--
-- There are two books, career and sandbox; the setting "career" says which one is open. A verdict comes days after its case,
-- so the cases of the sandbox are remembered and theirs go back there. Nothing in the game is locked by any of this.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Store = require("lfr/core/store")
local Text = require("lfr/core/text")
local Data = require("lfr/career/data")
local Career = require("lfr/career/career")
local Agencies = require("lfr/data/agencies")

local t = Text.t

local Office = { name = "career", start = nil :: any, tick = nil :: any, stop = nil :: any }

local SAVED = "lfr.career"
local DAMAGED = "lfr.career.damaged" -- what was there when a part of it could not be read
local SAVE_S = 300 -- the time on duty alone is written this often
local NOWHERE = "lhp" -- your department where there is none: the Highway Patrol is responsible everywhere
local WARRANT = "lfr.warrant" -- stands for the charge when a warrant was the only reason
local SHORT_S = 60 -- a shift with nothing in it is not worth a report before this
local MAX_CASES = 64
local MAX_LINES, MAX_BYTES = 16, 160
local LINES_SHOWN, AWARDS_SHOWN = 4, 2

Office.random = math.random :: () -> number -- the tests put theirs here

export type Book = { title: string?, xp: number?, next_title: string?, next_xp: number?, on: boolean, seconds: number, awards: { [string]: boolean }, count: number }

local engine: Career.Engine? = nil
local status = "loading"
local queue: { { entry: any, case: string? } } = {} -- one each tick
local sandbox: { string } = {} -- the cases that belong there
local last: { string } = {} -- the report of the last shift
local kind = "police"
local dirty, since = false, 0.0

local function in_sandbox(): boolean
    return not Settings.get("career")
end

local function open_book(e: Career.Engine, of_sandbox: boolean)
    if of_sandbox then
        e.select("sandbox")
    else
        e.select("career")
    end
end

local function save()
    local e = engine
    dirty, since = false, 0
    if e ~= nil then
        Store.set(SAVED, { version = 1, rows = e.save(), sandbox = table.clone(sandbox), kind = kind, last = table.clone(last) })
    end
end

local function tell(topic: string, id: string, values: { [string]: any }?)
    Events.emit("notice", { topic = "career." .. topic, id = id, values = values, slow = true })
end

local function title(level: number): string
    local r = Data.ranks[level]
    return if kind == "sheriff" then r.sheriff else r.police
end

local function finish(e: Career.Engine)
    local r, why = e.finish()
    if r == nil then
        Log.info("career: no report: " .. tostring(why))
        return
    end
    local c = r.counts
    if r.seconds < SHORT_S and c.stops + c.arrests + c.calls + c.chases + c.verdicts == 0 then
        dirty = true
        return -- on and off again
    end
    Log.info(string.format("career: shift over in %s, %d s, %d XP, %d commendations", r.profile, r.seconds, r.xp, #r.commendations))
    table.clear(last)
    local function add(line: string)
        if #last < MAX_LINES then
            table.insert(last, string.sub(line, 1, MAX_BYTES))
        end
    end
    for _, line in r.lines do
        add(line)
    end
    for _, a in r.commendations do
        add(t("career.award", { title = a.title }))
    end
    for _, note in r.notes do
        add(note)
    end
    dirty = true
    -- the box is small: how it went, and the experience, which is the last line but for a promotion
    local shown: { string } = {}
    for i = 1, math.min(#r.lines, LINES_SHOWN) do
        table.insert(shown, r.lines[i])
    end
    local xp_line = #r.lines - (if r.promotion ~= nil then 1 else 0)
    if xp_line > LINES_SHOWN then
        shown[LINES_SHOWN] = r.lines[xp_line]
    end
    tell("report", "career.report", { report = table.concat(shown, "\n") })
    if r.promotion ~= nil then
        tell("promotion", "career.promotion", { title = r.promotion.title })
    end
    local names: { string } = {}
    for i = 1, math.min(#r.commendations, AWARDS_SHOWN) do
        table.insert(names, r.commendations[i].title)
    end
    if #names > 0 then
        local more = #r.commendations - #names
        tell("awards", if more > 0 then "career.awards.more" else "career.awards", { titles = table.concat(names, ", "), more = more })
    end
end

local function begin_shift(e: Career.Engine)
    local agency = Agencies.get(State.now.duty.agency)
    local id = if agency ~= nil then agency.id else NOWHERE
    kind = if agency ~= nil then agency.kind else "police"
    local ok, why = e.start(id)
    if not ok then
        Log.info("career: no shift: " .. tostring(why))
    end
    dirty = true
end

local function on_shift(e: Career.Engine): boolean
    local v = e.view(nil)
    return v ~= nil and v.active
end

-- Brings the book in line with your duty and the setting. It also finishes a shift that a crash cut off.
local function follow(e: Career.Engine)
    local v = e.view(nil)
    if v == nil then
        return
    end
    local elsewhere = (v.profile == "sandbox") ~= in_sandbox()
    if v.active and (not State.now.duty.on or elsewhere) then
        finish(e)
    end
    if elsewhere then
        open_book(e, in_sandbox())
        dirty = true
    end
    if State.now.duty.on and not on_shift(e) then
        begin_shift(e)
    end
end

local function note(e: Career.Engine, entry: any, case: string?)
    local index = if case ~= nil then table.find(sandbox, case) else nil
    local home = in_sandbox()
    local book = if case ~= nil then index ~= nil else home
    if book ~= home then
        open_book(e, book)
    end
    local v = e.view(nil)
    if v ~= nil then
        entry.id = v.entry_high + 1
        local ok, why = e.note(entry)
        if not ok or why ~= nil then
            Log.info(string.format("career: %s not counted: %s", entry.kind, tostring(why)))
        end
    end
    if book ~= home then
        open_book(e, home)
    end
    if index ~= nil then
        table.remove(sandbox, index)
    end
    dirty = true
end

local function count(entry: any, case: string?)
    if status ~= "unreadable" then
        table.insert(queue, { entry = entry, case = case })
    end
end

local function drain(e: Career.Engine)
    for _, q in queue do
        note(e, q.entry, q.case)
    end
    table.clear(queue)
end

local function strings(v: any, most: number): { string }
    local out: { string } = {}
    if type(v) == "table" then
        for i = 1, most do
            local s = v[i]
            if type(s) == "string" and #s <= MAX_BYTES then
                table.insert(out, s)
            end
        end
    end
    return out
end

local function load()
    local e = Career.new(function() return State.now.clock end, function() return Office.random() end)
    local saved = Store.get(SAVED)
    if saved ~= nil then
        local report = if type(saved) == "table" and saved.version == 1 then e.restore(saved.rows) else nil
        if report == nil or report.accepted == 0 then
            status = "unreadable" -- and the file stays as it is
            table.clear(queue)
            Log.info("career: closed, the saved file is damaged or from a newer version")
            return
        elseif #report.rejected > 0 or report.accepted < 3 then
            Log.info("career: a part of it could not be read, the old file is kept as " .. DAMAGED)
            Store.set(DAMAGED, saved)
        end
        sandbox, last = strings(saved.sandbox, MAX_CASES), strings(saved.last, MAX_LINES)
        kind = if saved.kind == "sheriff" then "sheriff" else "police"
    end
    engine, status = e, "ready"
    local v = e.view("career")
    Log.info(string.format("career: ready, %d XP, %s", if v ~= nil then v.total_xp or 0 else 0, if in_sandbox() then "sandbox" else "career"))
end

-- For the menu: "loading", "ready" or "unreadable".
function Office.status(): string
    return status
end

-- For the menu: where you stand. The titles are nil in the sandbox.
function Office.book(): Book?
    local v = if engine ~= nil then engine.view(nil) else nil
    if v == nil then
        return nil
    end
    local awards: { [string]: boolean } = {}
    for _, id in v.commendations do
        awards[id] = true
    end
    local level = v.rank_level
    local above = if level ~= nil then Data.ranks[level + 1] else nil
    return { title = if level ~= nil then title(level) else nil, xp = v.total_xp, next_xp = if above ~= nil then above.xp else nil,
        next_title = if level ~= nil and above ~= nil then title(level + 1) else nil, on = v.active, seconds = v.current.seconds,
        awards = awards, count = #v.commendations }
end

-- Line by line, only to read.
function Office.last(): { string }
    return last
end

function Office.start()
    engine, status, dirty, since, kind = nil, "loading", false, 0, "police"
    sandbox, last = {}, {}
    table.clear(queue)
    Events.on("duty.changed", function()
        local e = engine
        if e ~= nil then
            drain(e) -- it still belongs to this shift
            follow(e)
        end
    end)
    Events.on("setting.changed", function(s: any)
        local e = engine
        if s.id == "career" and e ~= nil then
            follow(e)
        end
    end)
    Events.on("stop.ended", function(s: any)
        if s.arrested ~= nil then -- under arrest, and you let them go
            count({ kind = "arrest", charges = table.clone(s.arrested), result = "released", improper_search = s.improper == true })
            return
        end
        local n = math.min(#s.citations, 8)
        count({ kind = "stop", result = if n > 0 then "citation" elseif s.warned then "warning" else "released", citation_count = n,
            reason_established = s.reason == true, improper_search = s.improper == true })
    end)
    Events.on("stop.booked", function(s: any)
        local charges: { string } = {}
        for _, id in s.charges do
            if #charges < 8 and table.find(charges, id) == nil then
                table.insert(charges, id)
            end
        end
        if #charges == 0 then
            table.insert(charges, WARRANT)
        end
        count({ kind = "arrest", charges = charges, result = "booked", improper_search = s.improper == true })
    end)
    Events.on("chase.over", function(result: any)
        count({ kind = "chase", result = result })
    end)
    Events.on("call.over", function(c: any)
        count({ kind = "call", callout_id = c.id, result = c.result, fits = c.fits })
    end)
    Events.on("court.filed", function(id: any)
        if in_sandbox() and status ~= "unreadable" then
            table.insert(sandbox, id)
            if #sandbox > MAX_CASES then
                table.remove(sandbox, 1)
            end
            dirty = true
        end
    end)
    Events.on("court.decided", function(v: any)
        local charges: { string } = {}
        for i = 1, math.min(#v.charges, 8) do
            table.insert(charges, v.charges[i].outcome)
        end
        count({ kind = "verdict", case_id = v.id, charges = charges }, v.id)
    end)
end

-- At most one of the heavier things each tick: reading, counting, writing.
function Office.tick(dt: number)
    local e = engine
    if status == "loading" then
        load()
        if engine ~= nil then
            follow(engine)
        end
        return
    elseif e == nil then
        return
    end
    since += dt
    local q = table.remove(queue, 1)
    if q ~= nil then
        note(e, q.entry, q.case)
    elseif dirty or (since >= SAVE_S and State.now.duty.on) then
        save()
    end
end

function Office.stop(_reason: string)
    local e = engine
    if e ~= nil then
        drain(e)
        save()
    end
end

return Office :: typeof(Office) & Types.Module
