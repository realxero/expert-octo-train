--!strict
-- Pure court simulation. The host supplies absolute game days, a [0,1) random
-- function for filing seeds, and validated content. No records writes or game calls.
local Content = require("lfr/court/content")
local Codec = require("lfr/court/codec")
local Court = {}
Court.MAX_WAITING = 4 -- overflow held by the host until a hearing frees a slot

export type Finding = { offense_id: string, evidence: string, source: string, improper: boolean, conviction: boolean? }
export type ChargeInput = { id: string, evidence: {Finding}, fine: number? }
export type Input = { id: string, person_id: string, source: string, charges: {ChargeInput}, improper_search: boolean, prior_convictions: number }
export type Sentence = { fine: number, points: number, suspension_days: number, probation_days: number, jail_days: number }
export type ChargeResult = {
    offense_id: string, outcome: string, adjudicated_offense_id: string?, reason: string,
    score: number, excluded: boolean, sentence: Sentence, line: Content.Line,
}
export type Result = {
    id: string, person_id: string, court_day: number, source: string, charges: {ChargeResult},
    missed: boolean, warrant: {status: string, reference: string}?, warrant_line: Content.Line?,
    note: Content.Line,
}
export type ViewCharge = { offense_id: string, score: number, excluded: boolean, fine: number? }
export type View = {
    id: string, person_id: string, source: string, filed_day: number, court_day: number,
    prior_convictions: number, improper_search: boolean, ready: boolean, charges: {ViewCharge},
}
export type Filing = { waiting: boolean, case: View, filed_line: Content.Line, date_line: Content.Line }
export type RestoreReport = { accepted: number, rejected: {number}, invalid_keys: boolean }
export type Engine = {
    file: (Input, boolean?) -> (Filing?, string?),
    promote: () -> View?,
    pending: () -> {[string]: string},
    poll: () -> (Result?, string?),
    ack: (string) -> (boolean, string?),
    list: () -> {View},
    save: (boolean?) -> {string},
    restore: (any, {any}?) -> (RestoreReport?, string?),
}
type Clock = () -> number
type Random = () -> number
type EvidenceBucket = { weight: number, excluded: boolean, family: string }
type Family = { full: number, partial: number }

local MAX_FINDINGS = 16
local searchSources: {[string]: boolean} = {pat_down = true, search_person = true, search_vehicle = true, plain_view = true}

-- Evidence findings are the public shape from evidence/evidence.luau. Traffic
-- observations/records use the same shape. The conviction field is never consulted.
-- Source extensions name a collected item or record, never a hidden fact.
local function summarize(model: Content.Model, id: string, evidence: any, improper: boolean): Codec.Charge?
    local n = Content.array(evidence, MAX_FINDINGS)
    if n == nil then return nil end
    local buckets: {[string]: EvidenceBucket} = {}
    for i = 1, n do
        local item = evidence[i]
        if type(item) ~= "table" or item.offense_id ~= id or type(item.evidence) ~= "string"
            or #item.evidence == 0 or #item.evidence > 512 or string.find(item.evidence, "%S") == nil
            or string.find(item.evidence, "%c") ~= nil or type(item.improper) ~= "boolean"
            or type(item.source) ~= "string" or #item.source > 64 then return nil end
        local base, suffix = string.match(item.source, "^([a-z_]+):([a-zA-Z0-9_.%-]+)$")
        local kind: string = base or item.source
        local itemSlot = suffix ~= nil and string.match(suffix, "^item%.%d+$") ~= nil
            and (kind == "observation" or searchSources[kind] == true)
        -- An observed item is a confirmed inspection finding, not a casual glance.
        if itemSlot and kind == "observation" then kind = "plain_view" end
        local weight = model.by_id[id].weights[kind]
        if weight == nil then return nil end
        local key: string = "base:" .. kind
        local family = kind
        if itemSlot and suffix ~= nil then
            key, family = "slot:" .. suffix, "item"
        elseif suffix ~= nil then
            key = "named:" .. kind .. ":" .. suffix
        elseif searchSources[kind] then
            -- A bare finding has no item identity. Distinct descriptions do not
            -- taint one another; contradictory provenance of an exact repeat does.
            key = "bare:" .. kind .. ":" .. item.evidence
        end
        local excluded = item.improper or (improper and searchSources[kind] == true)
        local prior = buckets[key]
        if prior == nil then
            buckets[key] = {weight = weight, excluded = excluded, family = family}
        else
            prior.weight = math.max(prior.weight, weight)
            prior.excluded = prior.excluded or excluded
        end
    end
    local score, excluded = 0, false
    local families: {[string]: Family} = {}
    for _, b in pairs(buckets) do
        if b.excluded then excluded = true
        else
            local discounted = math.max(1, math.floor(b.weight * model.repeat_source_fraction))
            local family = families[b.family]
            if family == nil then
                families[b.family] = {full = b.weight - discounted, partial = discounted}
            else
                family.full = math.max(family.full, b.weight - discounted)
                family.partial += discounted
            end
        end
    end
    -- Order-independent: every distinct corroborating source contributes a
    -- discounted weight, with the strongest source receiving full weight.
    for _, family in pairs(families) do score += family.full + family.partial end
    return {code = model.by_id[id].code, score = math.min(8, score), excluded = excluded}
end

local function view(model: Content.Model, c: Codec.Case): View
    local charges: {ViewCharge} = {}
    for _, charge in ipairs(c.charges) do
        table.insert(charges, {offense_id = model.by_code[charge.code].id, score = charge.score, excluded = charge.excluded, fine = charge.fine})
    end
    return {id = c.id, person_id = c.person_id, source = c.source, filed_day = c.filed_day, court_day = c.court_day,
        prior_convictions = c.priors, improper_search = c.improper, ready = c.ready, charges = charges}
end

local function within(r: Content.Range, random: Random, prior: number, fraction: number): number
    local span = r.max - r.min
    local base = r.min + math.floor(random() * (span + 1))
    return math.min(r.max, base + prior * math.ceil(span * fraction))
end

local function sentence(model: Content.Model, offense: Content.Offense?, prior: number, random: Random,
    originalFine: number?, paid: boolean): Sentence
    if offense == nil then return {fine = 0, points = 0, suspension_days = 0, probation_days = 0, jail_days = 0} end
    local r = model.sentences[offense.severity]
    local f = model.repeat_fraction
    local fine = within(r.fine, random, prior, f)
    if originalFine ~= nil then fine = if paid then originalFine else math.max(originalFine, fine) end
    local points = within(r.points, random, prior, f)
    local suspensionRoll = random()
    local days = within(r.suspension_days, random, prior, f)
    local chance = 0
    if offense.road then
        if offense.severity == "infraction" and prior > 0 and offense.suspend_infraction then
            chance = model.suspension.repeat_infraction
        elseif offense.severity == "misdemeanor" then
            chance = if prior > 0 then model.suspension.repeat_misdemeanor
                elseif offense.serious_driving then model.suspension.first_serious_driving else model.suspension.first_misdemeanor
        elseif offense.severity == "felony" then chance = model.suspension.felony end
    end
    local suspension = if r.suspension_days.max > 0 and suspensionRoll < chance then math.max(1, days) else 0
    return {fine = fine, points = if offense.road then points else 0, suspension_days = suspension,
        probation_days = within(r.probation_days, random, prior, f), jail_days = within(r.jail_days, random, prior, f)}
end

local function decide(model: Content.Model, c: Codec.Case): Result
    local charges: {ChargeResult} = {}
    local hearing, convictedHearing = false, false
    local mostSerious: ChargeResult? = nil
    local highestRank = 0
    -- Attendance draws are independent of evidence, charge order and the clock.
    local attendance = Codec.random(c.seed)
    attendance()
    local absent = attendance() < model.miss
    local issue = attendance() < model.warrant
    for i, charge in ipairs(c.charges) do
        local offense = model.by_code[charge.code]
        local seed = (c.seed * (104729 + charge.code * 251)) % 2147483647
        local random = Codec.random(seed)
        random(); random(); random()
        local convictionRoll, dispositionRoll = random(), random()
        local outcome, reason = "dismissed", "No admissible evidence supported the charge."
        local adjudicated: Content.Offense? = nil
        if charge.score == 0 then
            if charge.excluded then reason = "The search had no legal basis." end
        elseif convictionRoll >= model.chances[charge.score + 1] then
            outcome, reason = "not_guilty", "The evidence did not establish guilt."
        else
            adjudicated = offense
            if c.source == "citation" and offense.severity == "infraction" then
                if dispositionRoll < model.paid then outcome, reason = "paid", "The supported citation was paid."
                elseif dispositionRoll < model.paid + model.plea then outcome, reason = "guilty_plea", "The defendant admitted the charge."
                else outcome, reason = "guilty", "The collected evidence supported the charge." end
            elseif dispositionRoll < model.plea then
                outcome, reason = "guilty_plea", "The defendant admitted the charge."
            elseif offense.lesser ~= nil and dispositionRoll < model.plea + model.deal then
                outcome, reason = "plea_deal", "The court accepted a plea to a related lesser charge."
                adjudicated = model.by_id[offense.lesser]
            else
                outcome, reason = "guilty", "The collected evidence supported the charge."
            end
            if charge.excluded then reason = "Independent admissible evidence supported this outcome." end
            if absent and outcome ~= "paid" then
                -- Decide the original charge on the same merits roll, not a
                -- plea the absent defendant could not enter.
                outcome, adjudicated = "guilty", offense
                reason = if charge.excluded then "Independent evidence supported a guilty verdict in the defendant's absence."
                    else "The court found the defendant guilty in their absence."
            end
        end
        if outcome ~= "paid" and outcome ~= "dismissed" then hearing = true end
        if adjudicated ~= nil and outcome ~= "paid" then convictedHearing = true end
        local lineGroup = if absent and outcome == "guilty" then "guilty_absent" else outcome
        local result: ChargeResult = {offense_id = offense.id, outcome = outcome, reason = reason,
            adjudicated_offense_id = if adjudicated ~= nil then adjudicated.id else nil,
            score = charge.score, excluded = charge.excluded, sentence = sentence(model, adjudicated, c.priors, random, charge.fine, outcome == "paid"),
            line = Content.line(model, lineGroup, c.seed + i)}
        table.insert(charges, result)
        -- Stable tie break: filing/codec sort by permanent charge code.
        if offense.rank > highestRank then mostSerious, highestRank = result, offense.rank end
    end
    local missed = hearing and absent
    local warrant = if missed and convictedHearing and issue then {status = "active", reference = c.id} else nil
    local focus = assert(mostSerious)
    local won = focus.adjudicated_offense_id ~= nil
    local strong = focus.score >= model.strong_score
    local note = if focus.excluded then "note_excluded"
        elseif won then (if strong then "note_won_strong" else "note_won_thin")
        else (if strong then "note_lost_strong" else "note_lost_thin")
    return {id = c.id, person_id = c.person_id, court_day = c.court_day, source = c.source, charges = charges,
        missed = missed, warrant = warrant, warrant_line = if warrant ~= nil then Content.line(model, "warrant", c.seed) else nil,
        note = Content.note(model, note, model.by_id[focus.offense_id].advice, c.seed)}
end

function Court.new(clock: Clock, random: Random, data: any, offenses: any): (Engine?, string?)
    if type(clock) ~= "function" or type(random) ~= "function" then return nil, "clock/random required" end
    local loaded, err = Content.load(data, offenses)
    if loaded == nil then return nil, err end
    local model: Content.Model = loaded
    local cases: {Codec.Case} = {}
    local waiting: {Codec.Case} = {}
    local delivered: string? = nil
    local engine = {}

    local function day(): number?
        local ok, value = pcall(clock)
        if not ok or type(value) ~= "number" or not (value >= 0 and value <= Codec.MAX_DAY) then return nil end
        return math.floor(value)
    end

    -- The regular API still refuses a full court. The office can also keep a bounded waiting list.
    function engine.file(input: Input, allow_wait: boolean?): (Filing?, string?)
        local wait: boolean = #cases >= Codec.MAX_CASES or #waiting > 0
        if wait and (not allow_wait or #waiting >= Court.MAX_WAITING) then return nil, "court_full" end
        if type(input) ~= "table" or not Codec.id(input.id, "c") or not Codec.id(input.person_id, "p")
            or (input.source ~= "citation" and input.source ~= "arrest") or type(input.improper_search) ~= "boolean"
            or not Content.integer(input.prior_convictions, 0, Codec.MAX_PRIORS) then return nil, "invalid_case" end
        for _, c in ipairs(cases) do if c.id == input.id then return nil, "duplicate_case" end end
        for _, c in ipairs(waiting) do if c.id == input.id then return nil, "duplicate_case" end end
        local count = Content.array(input.charges, Codec.MAX_CHARGES)
        if count == nil or count == 0 then return nil, "invalid_charges" end
        local seen: {[string]: boolean} = {}
        local charges: {Codec.Charge} = {}
        -- A case-wide search flag is conservative: all search-derived evidence
        -- is excluded when provenance has not identified the particular search.
        for i = 1, count do
            local row = input.charges[i]
            if type(row) ~= "table" or type(row.id) ~= "string" or seen[row.id] then return nil, "invalid_charge" end
            local offense = model.by_id[row.id]
            if offense == nil or (input.source == "citation" and not offense.citation)
                or (input.source == "arrest" and not offense.arrest) then return nil, "invalid_charge" end
            local charge = summarize(model, row.id, row.evidence, input.improper_search)
            if charge == nil then return nil, "invalid_evidence" end
            if row.fine ~= nil then
                if input.source ~= "citation" or not Content.integer(row.fine, 0, Codec.MAX_FINE) then return nil, "invalid_fine" end
                charge.fine = row.fine
            end
            seen[row.id] = true
            table.insert(charges, charge)
        end
        table.sort(charges, function(a, b) return a.code < b.code end)
        local now = day()
        if now == nil or now > Codec.MAX_DAY - model.delay.max then return nil, "invalid_clock" end
        local ok, r = pcall(random)
        if not ok or type(r) ~= "number" or not (r >= 0 and r < 1) then return nil, "invalid_random" end
        local seed = math.floor(r * Codec.MAX_SEED) + 1
        local nextDraw = Codec.random(seed)
        local delay = model.delay.min + math.floor(nextDraw() * (model.delay.max - model.delay.min + 1))
        local c: Codec.Case = {id = input.id, person_id = input.person_id, source = input.source,
            filed_day = now, court_day = now + delay, seed = seed, priors = input.prior_convictions,
            improper = input.improper_search, ready = false, charges = charges}
        table.insert(if wait then waiting else cases, c)
        local result: Filing = {waiting = #waiting > 0, case = view(model, c), filed_line = Content.line(model, "filed", seed),
            date_line = Content.line(model, "court_date", seed)}
        return result, nil
    end

    -- Move, never refile: keep the ID, evidence, fine and random seed, and start the delay on admission.
    function engine.promote(): View?
        local c = waiting[1]
        if c == nil or #cases >= Codec.MAX_CASES then return nil end
        local now = day()
        local delay = c.court_day - c.filed_day
        if now == nil or now > Codec.MAX_DAY - delay then return nil end
        table.remove(waiting, 1)
        c.filed_day, c.court_day = now, now + delay
        table.insert(cases, c)
        return view(model, c)
    end

    function engine.pending(): {[string]: string}
        local people: {[string]: string} = {}
        for _, c in cases do people[c.id] = c.person_id end
        for _, c in waiting do people[c.id] = c.person_id end
        return people
    end

    -- Latch all due rows (40 max); evaluate only one case per call. Backward
    -- clocks cannot revoke a latched hearing. Keep replaying until acknowledged.
    function engine.poll(): (Result?, string?)
        local now = day()
        local chosen: Codec.Case? = nil
        for _, c in ipairs(cases) do
            if now ~= nil and not c.ready then
                if now < c.filed_day then
                    c.court_day = now + (c.court_day - c.filed_day)
                    c.filed_day = now
                end
                if now >= c.court_day then c.ready = true end
            end
            if c.ready then
                local old = chosen
                if c.id == delivered or (old == nil or (old.id ~= delivered and
                    (c.court_day < old.court_day or (c.court_day == old.court_day and c.id < old.id)))) then chosen = c end
            end
        end
        if chosen == nil then return nil, if now == nil then "invalid_clock" else nil end
        delivered = chosen.id
        return decide(model, chosen), nil
    end

    -- The consumer must durably apply/deduplicate the result by case ID before ack.
    function engine.ack(id: string): (boolean, string?)
        if id ~= delivered or delivered == nil then return false, "not_delivered" end
        for i, c in ipairs(cases) do
            if c.id == id and c.ready then
                table.remove(cases, i)
                delivered = nil
                return true, nil
            end
        end
        return false, "not_found"
    end

    function engine.list(): {View}
        local out: {View} = {}
        for _, c in ipairs(cases) do table.insert(out, view(model, c)) end
        return out
    end

    function engine.save(held: boolean?): {string}
        local out: {string} = {}
        for _, c in ipairs(if held then waiting else cases) do table.insert(out, Codec.encode(model, c)) end
        return out
    end

    -- Restore only into an empty engine. Each slot is validated independently,
    -- including checksum, version, canonical form and known offense codes.
    function engine.restore(rows: any, held: {any}?): (RestoreReport?, string?)
        if #cases ~= 0 or #waiting ~= 0 then return nil, "court_not_empty" end
        if type(rows) ~= "table" then return nil, "invalid_save" end
        local report: RestoreReport = {accepted = 0, rejected = {}, invalid_keys = false}
        local seen: {[string]: boolean} = {}
        local keys = 0
        for k in pairs(rows) do
            keys += 1
            if not Content.integer(k, 1, Codec.MAX_CASES) then report.invalid_keys = true end
            if keys > Codec.MAX_CASES then report.invalid_keys = true; break end
        end
        local highest = 0
        for i = 1, Codec.MAX_CASES do
            if rawget(rows, i) ~= nil then highest = i end
        end
        for i = 1, highest do
            local c = Codec.decode(model, rawget(rows, i))
            if c == nil or seen[c.id] then table.insert(report.rejected, i)
            else
                seen[c.id] = true
                table.insert(cases, c)
                report.accepted += 1
            end
        end
        if held ~= nil then
            for i = 1, Court.MAX_WAITING do
                if held[i] ~= nil then
                    local c = Codec.decode(model, held[i])
                    if c == nil or c.ready or seen[c.id] then
                        table.insert(report.rejected, Codec.MAX_CASES + i)
                    else
                        seen[c.id] = true
                        table.insert(waiting, c)
                        report.accepted += 1
                    end
                end
            end
        end
        return report, nil
    end

    return engine, nil
end

return Court
