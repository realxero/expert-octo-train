--!strict
-- The career in the game. A shift begins and ends with your duty. What stops, arrests, calls, chases and the court report
-- counts toward it, and at the end you get a report. What counts how much is up to career/career.
--
-- There are two books, career and sandbox; the setting "career" says which one is open. A verdict comes days after its case,
-- so the court carries its original profile. A legacy verdict of unknown origin never advances either profile.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Store = require("lfr/core/store")
local Text = require("lfr/core/text")
local Data = require("lfr/career/data")
local Codec = require("lfr/career/codec")
local Schema = require("lfr/records/schema")
local Career = require("lfr/career/career")
local Agencies = require("lfr/data/agencies")

local t = Text.t

local Office = { name = "career", start = nil :: any, tick = nil :: any, stop = nil :: any }

local SAVED = "lfr.career"
local SAVE_S = 300 -- the time on duty alone is written this often
local NOWHERE = "lhp" -- your department where there is none: the Highway Patrol is responsible everywhere
local WARRANT = "lfr.warrant" -- stands for the charge when a warrant was the only reason
local SHORT_S = 60 -- a shift with nothing in it is not worth a report before this
local MAX_LINES, MAX_BYTES = 16, 160
local REPORT_BYTES = 560 -- per profile, with escapes. Three checksummed career rows take under 3 KiB together.
local LINES_SHOWN, AWARDS_SHOWN = 4, 2

Office.random = math.random :: () -> number -- the tests put theirs here

export type Book = { title: string?, xp: number?, next_title: string?, next_xp: number?, on: boolean, seconds: number, awards: { [string]: boolean }, count: number }

local engine: Career.Engine? = nil
local status = "loading"
local history: { any } = {} -- at most 20 verdicts restored from the durable court file
local last_stop = 0 -- the records owner closes exactly one contact at a time, in ID order across both profiles
local reports: { [string]: { string } } = { career = {}, sandbox = {} }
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

local function compact(lines: { string }): { string }
    local out: { string } = {}
    local left = REPORT_BYTES
    for _, line in lines do
        local _, escapes = string.gsub(line, '[\\"\t\n]', "")
        local bytes = #line + escapes + 3
        if bytes <= left and string.find(line, "[%c]") == nil then
            table.insert(out, line)
            left -= bytes
        end
    end
    return out
end

local function save()
    local e = engine
    if e ~= nil then
        Store.set(SAVED, { version = 1, rows = e.save(), last_stop = last_stop, kind = kind,
            reports = { career = compact(reports.career), sandbox = compact(reports.sandbox) } })
        dirty, since = false, 0
    end
end

-- Called before Store.keep reads the pending values, while the old script still owns them.
function Office.checkpoint()
    if dirty or State.now.duty.on then
        save()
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
    local last = reports[r.profile]
    table.clear(last)
    local function add(line: string)
        if #last < MAX_LINES then
            table.insert(last, string.sub(line, 1, MAX_BYTES))
        end
    end
    -- The rules also score a sandbox shift for comparison, but no XP is awarded in that book.
    if r.profile == "sandbox" and r.xp > 0 then
        table.remove(r.lines)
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
    if not in_sandbox() then
        kind = if agency ~= nil then agency.kind else "police"
    end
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

-- Account a live event synchronously. There is no unowned queue left over when a setting or duty changes.
local function count(entry: any): boolean
    local e = engine
    if e == nil then return false end
    local v = e.view(nil)
    if v == nil then return false end
    entry.id = v.entry_high + 1
    local ok, why = e.note(entry)
    if not ok then
        Log.info(string.format("career: %s not counted: %s", entry.kind, tostring(why)))
    elseif why == nil then
        dirty = true
        return true
    end
    return false
end

local function recorded(stop: any, entry: any)
    local seq = Schema.sequence(stop, "s")
    if seq ~= nil and seq > last_stop and count(entry) then
        last_stop = seq
    end
end

local function verdict(v: any)
    local e = engine
    if e == nil or type(v) ~= "table" or (v.profile ~= "career" and v.profile ~= "sandbox")
        or type(v.charges) ~= "table" or #v.charges > 8 then return end
    local charges: { string } = {}
    for _, c in v.charges do
        if type(c) ~= "table" or type(c.outcome) ~= "string" then return end
        table.insert(charges, c.outcome)
    end
    local home = in_sandbox()
    open_book(e, v.profile == "sandbox")
    count({ kind = "verdict", case_id = v.id, charges = charges })
    open_book(e, home)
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
    local ok, saved = pcall(Store.get, SAVED)
    if not ok or saved ~= nil then
        local report = if ok and type(saved) == "table" and saved.version == 1 then e.restore(saved.rows) else nil
        if report == nil or report.accepted ~= 3 or #report.rejected > 0 or report.invalid_keys
            or (saved.last_stop ~= nil and not Codec.integer(saved.last_stop, 0, Schema.MAX_SEQUENCE - 1)) then
            -- Never replace a damaged profile with a fresh one. A second copy could also overflow the shared 64 KiB.
            status = "unreadable"
            table.clear(history)
            Log.info("career: closed, the saved file is damaged or from a newer version")
            return
        end
        last_stop = saved.last_stop or 0
        if type(saved.reports) == "table" then
            reports.career = compact(strings(saved.reports.career, MAX_LINES))
            reports.sandbox = compact(strings(saved.reports.sandbox, MAX_LINES))
        end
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
    return table.clone(if in_sandbox() then reports.sandbox else reports.career)
end

function Office.start()
    engine, status, dirty, since, kind = nil, "loading", false, 0, "police"
    reports, last_stop = { career = {}, sandbox = {} }, 0
    table.clear(history)
    Events.on("duty.changed", function()
        local e = engine
        if e ~= nil then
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
            recorded(s.stop, { kind = "arrest", charges = table.clone(s.arrested), result = "released", improper_search = s.improper == true })
            return
        end
        local n = math.min(#s.citations, 8)
        recorded(s.stop, { kind = "stop", result = if n > 0 then "citation" elseif s.warned then "warning" else "released", citation_count = n,
            reason_established = s.reason == true, improper_search = s.improper == true })
    end)
    Events.on("stop.booked", function(s: any)
        local charges: { string } = {}
        for _, id in s.charges do
            if #charges < 8 and table.find(charges, id) == nil then
                table.insert(charges, id)
            end
        end
        if #charges == 0 and s.warrant == true then
            table.insert(charges, WARRANT)
        end
        recorded(s.stop, { kind = "arrest", charges = charges, result = "booked", improper_search = s.improper == true })
    end)
    Events.on("chase.over", function(result: any)
        count({ kind = "chase", result = result })
    end)
    Events.on("call.over", function(c: any)
        if c.result == "resolved" then
            recorded(c.stop, { kind = "call", callout_id = c.id, result = c.result, fits = c.fits })
        else
            count({ kind = "call", callout_id = c.id, result = c.result })
        end
    end)
    Events.on("court.decided", verdict)
    Events.on("court.history", function(rows: any)
        if status == "unreadable" or type(rows) ~= "table" then return end
        table.clear(history)
        for i = 1, math.min(#rows, 20) do
            table.insert(history, rows[i])
        end
    end)
end

-- Recovery replays at most one durable verdict per tick. The engine deduplicates by case ID in its original profile.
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
    if #history > 0 then
        verdict(table.remove(history, 1))
    elseif dirty or (since >= SAVE_S and State.now.duty.on) then
        save()
    end
end

function Office.stop(_reason: string)
    local e = engine
    if e ~= nil then
        save()
    end
end

return Office :: typeof(Office) & Types.Module
