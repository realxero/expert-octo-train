--!strict
-- Pure shift and career logic. The caller owns delivery, clocks, IDs and saves.
local Data = require("lfr/career/data")
local Codec = require("lfr/career/codec")
local Agencies = require("lfr/data/agencies")
local Career = {}

export type ProfileName = "career" | "sandbox"
export type Stop = {id: number, kind: "stop", result: "released" | "warning" | "citation",
    citation_count: number, reason_established: boolean, improper_search: boolean}
export type Arrest = {id: number, kind: "arrest", charges: {string}, result: "booked" | "released" | "escaped", improper_search: boolean}
export type Call = {id: number, kind: "call", callout_id: string, result: "resolved" | "missed" | "cancelled" | "declined" | "abandoned", fits: boolean?}
export type Chase = {id: number, kind: "chase", result: "caught" | "surrendered" | "lost" | "called_off"}
export type Verdict = {id: number, kind: "verdict", case_id: string, charges: {string}}
export type Entry = Stop | Arrest | Call | Chase | Verdict
export type Rank = {level: number, title: string, threshold: number}
export type Commendation = {id: string, title: string, text_en: string}
export type Experience = {kind: string, xp: number, reason: string}
export type Report = {
    profile: ProfileName, agency_id: string, seconds: number, counts: Codec.Counts,
    experience: {Experience}, xp: number, notes: {string}, lines: {string},
    commendations: {Commendation}, rank: Rank?, promotion: Rank?, total_xp: number?,
}
export type View = {
    profile: ProfileName, active: boolean, agency_id: string?, lifetime: Codec.Counts,
    current: Codec.Counts, total_xp: number?, rank_level: number?, commendations: {string},
    entry_high: number, case_high: number,
}
export type RestoreReport = {accepted: number, rejected: {number}, invalid_keys: boolean}
export type Engine = {
    select: (ProfileName) -> (boolean, string?),
    start: (string) -> (boolean, string?),
    note: (Entry) -> (boolean, string?),
    finish: () -> (Report?, string?),
    view: (ProfileName?) -> (View?, string?),
    save: () -> {string},
    restore: (any) -> (RestoreReport?, string?),
}
type Clock = () -> number
type Random = () -> number
type AgencyKind = (string) -> string?

local stopResults: {[string]: string} = {released = "released", warning = "warnings", citation = "cited"}
local arrestResults: {[string]: string} = {booked = "booked", released = "arrest_released", escaped = "escaped"}
local callResults: {[string]: string} = {resolved = "resolved", missed = "missed", cancelled = "cancelled", declined = "declined", abandoned = "abandoned"}
local chaseResults: {[string]: string} = {caught = "caught", surrendered = "surrendered", lost = "lost", called_off = "called_off"}
local outcomes: {[string]: boolean} = {paid = false, guilty_plea = true, plea_deal = true, guilty = true, dismissed = false, not_guilty = false}

local function name(v: any): ProfileName?
    if v == "career" then return "career" elseif v == "sandbox" then return "sandbox" end
    return nil
end

local function stableId(v: any): boolean
    return type(v) == "string" and #v <= 96 and string.match(v, "^[a-zA-Z0-9_.%-]+$") ~= nil
end

local function caseNumber(v: any): number?
    if type(v) ~= "string" or #v ~= 11 then return nil end
    local n = tonumber(string.match(v, "^c%-(%d%d%d%d%d%d%d%d%d)$") or "")
    return if n ~= nil and Codec.integer(n, 1, Codec.MAX - 1) then n else nil
end

local function array(v: any, max: number): number?
    if type(v) ~= "table" then return nil end
    local n, last = 0, 0
    for k in pairs(v) do
        if type(k) ~= "number" or not Codec.integer(k, 1, max) then return nil end
        n += 1
        last = math.max(last, k)
    end
    if n ~= last then return nil end
    return n
end

local function mapped(results: {[string]: string}, v: any): boolean
    return type(v) == "string" and results[v] ~= nil
end

-- Validate the entire entry before checking deduplication or changing any state.
local function valid(row: any): boolean
    if type(row) ~= "table" or not Codec.integer(row.id, 1, Codec.MAX) then return false end
    if row.kind == "stop" then
        return mapped(stopResults, row.result) and Codec.integer(row.citation_count, 0, 8)
            and ((row.result == "citation") == (row.citation_count > 0))
            and type(row.reason_established) == "boolean" and type(row.improper_search) == "boolean"
    elseif row.kind == "arrest" then
        local n = array(row.charges, 8)
        if n == nil or (row.result == "booked" and n == 0) or not mapped(arrestResults, row.result)
            or type(row.improper_search) ~= "boolean" then return false end
        local ids: {[string]: boolean} = {}
        for i = 1, n do
            local id = row.charges[i]
            if not stableId(id) or ids[id] then return false end
            ids[id] = true
        end
        return true
    elseif row.kind == "call" then
        return stableId(row.callout_id) and mapped(callResults, row.result)
            and (row.fits == nil or type(row.fits) == "boolean")
    elseif row.kind == "chase" then
        return mapped(chaseResults, row.result)
    elseif row.kind == "verdict" then
        local n = array(row.charges, 8)
        if n == nil or n == 0 or caseNumber(row.case_id) == nil then return false end
        for i = 1, n do
            local outcome = row.charges[i]
            if type(outcome) ~= "string" or outcomes[outcome] == nil then return false end
        end
        return true
    end
    return false
end

local function add(c: Codec.Counts, key: string, value: number?)
    c[key] = math.min(Codec.MAX, c[key] + (value or 1))
end

-- The carry contains completed short shifts only. Expiry drops their
-- contribution without refreshing any rewards already used in this report.
local function reward(p: Codec.Profile, key: string, count: number, schedule: {number})
    if p.window.seconds + p.shift.seconds < Data.reward_window_seconds then
        count += p.window[key]
    end
    add(p.points, key, schedule[count] or 0)
end

local function carryRewards(p: Codec.Profile)
    local w, c = p.window, p.shift
    w.seconds += c.seconds
    if w.seconds >= Data.reward_window_seconds then
        p.window = Codec.counts(Codec.windowKeys)
        return
    end
    w.stop = math.min(w.stop + c.fair_stops, #Data.rewards.stop)
    w.arrest = math.min(w.arrest + c.fair_arrests, #Data.rewards.arrest)
    w.call = math.min(w.call + c.fit_calls, #Data.rewards.call)
    w.chase = math.min(w.chase + c.caught + c.surrendered + c.called_off, #Data.rewards.chase)
    w.verdict = math.min(w.verdict + c.upheld_cases, #Data.rewards.verdict)
end

local function mistake(p: Codec.Profile)
    p.points.penalty = math.min(Data.rewards.penalty_cap, p.points.penalty + Data.rewards.mistake)
end

local function record(p: Codec.Profile, row: Entry)
    local c = p.shift
    if row.kind == "stop" then
        add(c, "stops")
        add(c, stopResults[row.result])
        add(c, "citations", row.citation_count)
        local supported = row.reason_established or row.result == "released"
        if not supported then add(c, "unsupported_stops"); mistake(p) end
        if row.improper_search then add(c, "improper_searches"); mistake(p) end
        if supported and not row.improper_search then
            add(c, "fair_stops")
            reward(p, "stop", c.fair_stops, Data.rewards.stop)
        end
    elseif row.kind == "arrest" then
        add(c, "arrests")
        add(c, arrestResults[row.result])
        add(c, "charges", #row.charges)
        if row.improper_search then add(c, "improper_searches"); mistake(p)
        elseif row.result ~= "escaped" then
            if row.result == "booked" then add(c, "fair_bookings") end
            add(c, "fair_arrests")
            reward(p, "arrest", c.fair_arrests, Data.rewards.arrest)
        end
    elseif row.kind == "call" then
        add(c, "calls")
        add(c, callResults[row.result])
        if row.fits == true then
            if row.result == "declined" then add(c, "fit_declines") end
            add(c, "fit_calls")
            reward(p, "call", c.fit_calls, Data.rewards.call)
        elseif row.fits == false then add(c, "misjudged_calls"); mistake(p)
        else add(c, "unknown_calls") end
    elseif row.kind == "chase" then
        add(c, "chases")
        add(c, chaseResults[row.result])
        if row.result ~= "lost" then
            -- Safe termination and capture receive the same modest credit.
            local n = c.caught + c.surrendered + c.called_off
            reward(p, "chase", n, Data.rewards.chase)
        end
    elseif row.kind == "verdict" then
        add(c, "verdicts")
        local supported = 0
        for _, outcome in ipairs(row.charges) do
            add(c, "verdict_charges")
            add(c, outcome)
            if outcomes[outcome] then supported += 1 end
        end
        if supported > 0 then
            add(c, "upheld_charges", supported)
            add(c, "upheld_cases")
            reward(p, "verdict", c.upheld_cases, Data.rewards.verdict)
        end
        -- Acquittals and dismissals are not proof of misconduct.
    end
end

local function rankLevel(xp: number): number
    local level = 1
    for i, rank in ipairs(Data.ranks) do if xp >= rank.xp then level = i end end
    return level
end

local function rankAt(level: number, kind: string): Rank
    local r = Data.ranks[level]
    return {level = level, title = if kind == "sheriff" then r.sheriff else r.police, threshold = r.xp}
end

local function awardMet(award: Data.Commendation, p: Codec.Profile): boolean
    local c = if award.scope == "shift" then p.shift else p.life
    if award.clean and (c.improper_searches > 0 or c.unsupported_stops > 0 or c.misjudged_calls > 0) then return false end
    for key, minimum in pairs(award.minimum) do if c[key] < minimum then return false end end
    return true
end

local function defaultKind(id: string): string?
    local agency = Agencies.get(id)
    return if agency ~= nil then agency.kind else nil
end

local smallNumbers = {"one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"}

local function quantity(n: number, singular: string, plural: string?): string
    local label = if n == 1 then singular else plural or singular
    return (smallNumbers[n] or tostring(n)) .. " " .. label
end

local function reportLines(counts: Codec.Counts, total: number): {string}
    local lines: {string} = {}
    local parts: {string} = {}
    local function detail(n: number, singular: string, plural: string?)
        if n > 0 then table.insert(parts, quantity(n, singular, plural)) end
    end
    local function summary(n: number, label: string)
        if n > 0 then
            local title = quantity(n, label, label .. "s")
            local suffix = if #parts > 0 then ": " .. table.concat(parts, ", ") else ""
            table.insert(lines, string.upper(string.sub(title, 1, 1)) .. string.sub(title, 2) .. suffix .. ".")
        end
        table.clear(parts)
    end

    if counts.seconds > 0 then
        local minutes = math.floor(counts.seconds / 60)
        table.insert(lines, if minutes == 0 then "Time on duty: under a minute" else "Time on duty: " .. tostring(minutes) .. " min")
    end
    detail(counts.warnings, "warning", "warnings")
    if counts.citations > counts.cited then
        local tickets = " (" .. quantity(counts.citations, "ticket", "tickets") .. ")"
        detail(counts.cited, "driver cited" .. tickets, "drivers cited" .. tickets)
    else
        detail(counts.citations, "ticket", "tickets")
    end
    detail(counts.released, "driver released", "drivers released")
    summary(counts.stops, "stop")

    detail(counts.booked, "booked")
    detail(counts.arrest_released, "released")
    detail(counts.escaped, "escaped")
    summary(counts.arrests, "arrest")

    detail(counts.resolved, "resolved")
    detail(counts.missed, "missed")
    detail(counts.cancelled, "cancelled")
    detail(counts.declined, "declined")
    detail(counts.abandoned, "abandoned")
    summary(counts.calls, "call")

    detail(counts.caught, "suspect caught", "suspects caught")
    detail(counts.surrendered, "surrender", "surrenders")
    detail(counts.lost, "suspect lost", "suspects lost")
    detail(counts.called_off, "called off")
    summary(counts.chases, "chase")

    detail(counts.paid, "fine paid", "fines paid")
    detail(counts.guilty, "guilty verdict", "guilty verdicts")
    detail(counts.guilty_plea, "guilty plea", "guilty pleas")
    detail(counts.plea_deal, "plea deal", "plea deals")
    detail(counts.dismissed, "dismissal", "dismissals")
    detail(counts.not_guilty, "acquittal", "acquittals")
    summary(counts.verdicts, "case")

    if total > 0 then table.insert(lines, string.format("You earned %d XP this shift.", total)) end
    return lines
end

function Career.new(clock: Clock, random: Random, agencyKind: AgencyKind?): Engine
    local function resolve(id: string): string?
        if agencyKind ~= nil then return agencyKind(id) end
        return defaultKind(id)
    end
    local profiles: {[string]: Codec.Profile} = {career = Codec.profile(), sandbox = Codec.profile()}
    local selected: ProfileName = "career"
    local anchor: number? = nil
    local function now(): number?
        local t = clock()
        if type(t) ~= "number" or t ~= t or t < 0 or t > 9007199254740991 then return nil end
        return math.floor(t)
    end
    local function advance()
        local p = profiles[selected]
        local t = now()
        if p.agency ~= "" and t ~= nil and anchor ~= nil and t >= anchor then add(p.shift, "seconds", t - anchor) end
        -- Rebase on a rollback. Never count an offline interval or negative time.
        anchor = if p.agency ~= "" then t else nil
    end
    local function selectProfile(profile: ProfileName): (boolean, string?)
        local n = name(profile)
        if n == nil then return false, "invalid_profile" end
        if n ~= selected then
            advance()
            selected = n :: ProfileName
            anchor = if profiles[selected].agency ~= "" then now() else nil
        end
        return true
    end
    local function start(agency: string): (boolean, string?)
        local p = profiles[selected]
        if p.agency ~= "" then return false, "shift_active" end
        if not Codec.agency(agency) then return false, "invalid_agency" end
        local kind = resolve(agency)
        if kind ~= "police" and kind ~= "sheriff" then return false, "invalid_agency" end
        p.agency, p.kind = agency, kind
        anchor = now()
        -- Keep verdicts queued while off duty.
        return true
    end
    local function note(row: Entry): (boolean, string?)
        if not valid(row) then return false, "invalid_entry" end
        local p = profiles[selected]
        local entryState = Codec.seen(p.entries, row.id)
        if entryState == "duplicate" then return true, "duplicate" end
        if entryState == "stale" then return false, "stale_entry" end
        local caseId: number? = nil
        if row.kind == "verdict" then
            caseId = caseNumber(row.case_id)
            assert(caseId ~= nil)
            local caseState = Codec.seen(p.cases, caseId)
            if caseState == "duplicate" then
                -- A replay with a fresh delivery ID is consumed without credit.
                Codec.mark(p.entries, row.id)
                return true, "duplicate_case"
            end
            if caseState == "stale" then return false, "stale_case" end
        elseif p.agency == "" then return false, "no_shift" end
        advance()
        Codec.mark(p.entries, row.id)
        if caseId ~= nil then Codec.mark(p.cases, caseId) end
        record(p, row)
        return true
    end
    local function finish(): (Report?, string?)
        local p = profiles[selected]
        if p.agency == "" then return nil, "no_shift" end
        advance()
        p.shift.shifts = 1
        p.shift.qualified_shifts = if p.shift.seconds >= Data.commendation_min_seconds then 1 else 0
        local counts = table.clone(p.shift)
        local experience: {Experience} = {}
        local total = 0
        for _, key in ipairs(Codec.pointKeys) do
            local points = p.points[key]
            if key == "penalty" then points = -math.min(total, points) end
            total += points
            table.insert(experience, {kind = key, xp = points, reason = Data.reasons[key]})
        end
        local report: Report = {
            profile = selected, agency_id = p.agency, seconds = counts.seconds, counts = counts, xp = total,
            experience = experience, notes = {}, lines = {}, commendations = {},
        }
        for _, key in ipairs(Data.metrics) do add(p.life, key, counts[key]) end
        if selected == "career" then
            local before = rankLevel(p.xp)
            p.xp = math.min(Codec.MAX, p.xp + total)
            local after = rankLevel(p.xp)
            report.total_xp, report.rank = p.xp, rankAt(after, p.kind)
            if after > before then report.promotion = rankAt(after, p.kind) end
        end
        for i, award in ipairs(Data.commendations) do
            local mask = bit32.lshift(1, i - 1)
            if bit32.band(p.awards, mask) == 0 and awardMet(award, p) then
                p.awards = bit32.bor(p.awards, mask)
                table.insert(report.commendations, {id = award.id, title = award.title, text_en = award.text_en})
            end
        end
        local praises: {string} = {}
        for _, message in ipairs(Data.praise) do
            if counts[message.metric] > 0 then table.insert(praises, message.text) end
        end
        if #praises > 0 then
            local roll = random()
            local i = if roll >= 0 and roll < 1 then math.floor(roll * #praises) + 1 else 1
            table.insert(report.notes, praises[i])
        elseif counts.stops + counts.arrests + counts.calls + counts.chases + counts.verdicts == 0 then
            table.insert(report.notes, Data.empty_note)
        end
        local tip = Data.neutral_note
        for _, message in ipairs(Data.tips) do
            if counts[message.metric] > 0 then tip = message.text; break end
        end
        table.insert(report.notes, tip)
        report.lines = reportLines(counts, total)
        if report.promotion ~= nil then table.insert(report.lines, "Promoted to " .. report.promotion.title .. ".") end
        carryRewards(p)
        p.agency, p.kind = "", ""
        p.shift, p.points = Codec.counts(Data.metrics), Codec.counts(Codec.pointKeys)
        anchor = nil
        return report
    end
    local function view(profile: ProfileName?): (View?, string?)
        local n = if profile == nil then selected else name(profile)
        if n == nil then return nil, "invalid_profile" end
        if n == selected then advance() end
        local p = profiles[n]
        local ids: {string} = {}
        for i, award in ipairs(Data.commendations) do
            if bit32.band(p.awards, bit32.lshift(1, i - 1)) ~= 0 then table.insert(ids, award.id) end
        end
        return {profile = n :: ProfileName, active = p.agency ~= "", agency_id = if p.agency ~= "" then p.agency else nil,
            lifetime = table.clone(p.life), current = table.clone(p.shift), total_xp = if n == "career" then p.xp else nil,
            rank_level = if n == "career" then rankLevel(p.xp) else nil, commendations = ids,
            entry_high = p.entries.high, case_high = p.cases.high}
    end
    local function save(): {string}
        advance()
        return {Codec.selection(selected), Codec.encode("career", profiles.career), Codec.encode("sandbox", profiles.sandbox)}
    end
    local function restore(rows: any): (RestoreReport?, string?)
        if type(rows) ~= "table" then return nil, "invalid_rows" end
        local result: RestoreReport = {accepted = 0, rejected = {}, invalid_keys = false}
        -- Inspect at most 17 keys, then read the supported row positions
        -- directly in order. Excess keys never crowd out good rows.
        local scanned = 0
        for k in pairs(rows) do
            scanned += 1
            if not Codec.integer(k, 1, 16) then result.invalid_keys = true end
            if scanned > 16 then result.invalid_keys = true; break end
        end
        local replacements: {[string]: Codec.Profile} = {}
        local newSelection: ProfileName? = nil
        for i = 1, 16 do
            local row = rows[i]
            if row == nil then continue end
            local accepted = false
            if type(row) == "string" and string.sub(row, 1, 1) == "S" then
                local n = name(Codec.readSelection(row))
                if n ~= nil and newSelection == nil then newSelection = n :: ProfileName; accepted = true end
            else
                local profile, p = Codec.decode(row)
                local n = name(profile)
                if n ~= nil and p ~= nil and replacements[n] == nil then replacements[n] = p; accepted = true end
            end
            if accepted then result.accepted += 1 else table.insert(result.rejected, i) end
        end
        if result.accepted > 0 then
            advance()
            for n, p in pairs(replacements) do profiles[n] = p end
            if newSelection ~= nil then selected = newSelection :: ProfileName end
            anchor = if profiles[selected].agency ~= "" then now() else nil
        end
        return result
    end
    return {select = selectProfile, start = start, note = note, finish = finish, view = view, save = save, restore = restore}
end

return Career
