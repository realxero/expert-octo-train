--!nonstrict
local T = require("vise_test")
local Court = require("lfr/court/court")
local Content = require("lfr/court/content")
local Codec = require("lfr/court/codec")
local DATA = require("lfr/court/data") -- generated from content/court.json
local OFFENSES = require("lfr/data/offenses") -- generated from content/offenses.json
local SPEED = "lfr.offense.speeding"
local RECKLESS = "lfr.offense.reckless_driving"
local CARELESS = "lfr.offense.careless_driving"
local DRUG = "lfr.offense.drug_possession"
local FLEE = "lfr.offense.fleeing"

local function copy(x)
    if type(x) ~= "table" then return x end
    local out = {}
    for k, v in pairs(x) do out[k] = copy(v) end
    return out
end
local function same(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local function id(i) return string.format("c-%09d", i) end
local function finding(offense, source, improper)
    return {offense_id = offense, source = source, evidence = "Collected and confirmed by the officer.",
        improper = improper == true, conviction = false}
end
local function evidence(offense, sources)
    local out = {}
    for _, source in ipairs(sources) do table.insert(out, finding(offense, source, false)) end
    return out
end
local function input(i, offense, sources, kind, priors)
    return {id = id(i), person_id = "p-000000001", source = kind or "citation", improper_search = false,
        prior_convictions = priors or 0, charges = {{id = offense, evidence = evidence(offense, sources)}}}
end
local function engine(time, random, data, offenses)
    local e, err = Court.new(function() return time.day end, random or function() return 0.13 end, data or DATA, offenses or OFFENSES)
    assert(e, err)
    return e
end
local function file(e, row)
    local filed, err = e.file(row)
    assert(filed, err)
    return filed.case
end
local function finish(e, time, row)
    local c = file(e, row)
    time.day = c.court_day
    local result, err = e.poll()
    assert(result, err)
    assert(e.ack(c.id))
    return result
end
local function convicted(outcome)
    return outcome == "paid" or outcome == "guilty_plea" or outcome == "plea_deal" or outcome == "guilty"
end
local function zero(s)
    for _, value in pairs(s) do T.equal(value, 0) end
end
local function seeded(seed)
    return function()
        seed = (seed * 16807) % 2147483647
        return (seed - 1) / 2147483646
    end
end
local function assertLine(line)
    T.truthy(line.id:find("^lfr%.court%."))
    T.truthy(#line.text_en <= 160)
    T.truthy(line.text_en:match("^[A-Z].*[%.!?]$"))
    T.equal(line.text_en:find("[{}]"), nil)
end
local STRONG = {"measurement", "record", "photo", "witness"}

T.test("court content validates all offense codes, ranges and permanent complete lines", function()
    local m, err = Content.load(DATA, OFFENSES)
    assert(m, err)
    for _, o in ipairs(OFFENSES) do
        T.truthy(m.by_id[o.id])
        T.equal(m.by_code[m.by_id[o.id].code].id, o.id)
    end
    for group, lines in pairs(m.lines) do
        T.truthy(#lines >= 2)
        local a, b = Content.line(m, group, 0), Content.line(m, group, 1)
        T.truthy(a.id ~= b.id)
        assertLine(a); assertLine(b)
    end
    local time = {day = 10}
    local e = engine(time)
    local filed = assert(e.file(input(1, SPEED, STRONG)))
    assertLine(filed.filed_line); assertLine(filed.date_line)
    T.truthy(filed.case.court_day >= 10 + DATA.court_delay_days.min)
    T.truthy(filed.case.court_day <= 10 + DATA.court_delay_days.max)
end)

T.test("court refuses corrupt content and never uses caller mutation", function()
    local bad = {
        function(d) d.schema_version = 0 end,
        function(d) d.rules_version = 0 end,
        function(d) d.court_delay_days.min = -1 end,
        function(d) d.conviction_chance[2] = 0.9 end,
        function(d) d.conviction_chance[3] = 0/0 end,
        function(d) d.disposition.paid = 1 end,
        function(d) d.miss_chance = -1 end,
        function(d) d.repeat_fraction = 0 end,
        function(d) d.evidence_weights.breath = 9 end,
        function(d) d.evidence_weights.hidden = 1 end,
        function(d) d.sentences.infraction.jail_days.max = 1 end,
        function(d) d.sentences.felony.fine.max = 0 end,
        function(d) d.offenses[1].code = d.offenses[2].code end,
        function(d) d.offenses[1].id = "lfr.offense.not_real" end,
        function(d) d.offenses[1].lesser = RECKLESS end,
        function(d) table.remove(d.offenses) end,
        function(d) d.lines[1].id = d.lines[2].id end,
        function(d) d.lines[1].text_en = "Hearing on {day}." end,
        function(d) d.lines[1].text_en = string.rep("A", 161) end,
        function(d) d.lines[1] = nil end,
    }
    for _, mutate in ipairs(bad) do
        local d = copy(DATA); mutate(d)
        local e, err = Court.new(function() return 0 end, seeded(1), d, OFFENSES)
        T.equal(e, nil); T.truthy(type(err) == "string")
        T.wait(0)
    end
    local d = copy(DATA)
    local time = {day = 0}
    local e = engine(time, nil, d)
    local row = input(1, SPEED, STRONG)
    local c = file(e, row)
    local restored = engine(time)
    assert(restored.restore(e.save()))
    d.conviction_chance[9] = 0
    row.charges[1].evidence = {}
    c.charges[1].score = 0
    time.day = 100
    T.truthy(same(e.poll(), restored.poll()))
end)

T.test("court reload, replay and acknowledgement preserve exact seeded result", function()
    local time = {day = 40}
    local a = engine(time, seeded(75))
    local row = input(1, RECKLESS, STRONG, "arrest", 2)
    local c = file(a, row)
    local b = engine(time, seeded(999))
    T.equal(b.restore(a.save()).accepted, 1)
    T.equal(a.poll(), nil); T.equal(b.poll(), nil)
    T.equal(a.ack(c.id), false)
    time.day = c.court_day
    local result = assert(a.poll())
    T.truthy(same(result, b.poll()))
    local pending = engine(time, seeded(8))
    assert(pending.restore(a.save()))
    time.day = 0
    T.truthy(same(result, pending.poll()))
    result.charges[1].sentence.fine = -100
    T.truthy(same(a.poll(), b.poll()))
    T.equal(a.ack("c-000000002"), false)
    T.truthy(a.ack(c.id))
    T.equal(#a.save(), 0); T.equal(a.ack(c.id), false)
    T.equal(a.poll(), nil)
end)

T.test("court excludes improper findings and does not read conviction or hidden fields", function()
    local time = {day = 0}
    local e = engine(time)
    local row = input(1, DRUG, {}, "arrest")
    row.charges[1].evidence = {finding(DRUG, "search_vehicle:item.1", true)}
    row.charges[1].evidence[1].conviction = true
    row.hidden = {guilty = true}
    local r = finish(e, time, row)
    T.equal(r.charges[1].outcome, "dismissed")
    T.equal(r.charges[1].reason, "The search had no legal basis.")
    T.equal(r.charges[1].score, 0); zero(r.charges[1].sentence)
    T.equal(r.note.situation, "note_excluded")
    row.id = id(2)
    row.improper_search = true
    row.charges[1].evidence[1].improper = false
    r = finish(e, time, row)
    T.equal(r.charges[1].outcome, "dismissed"); T.equal(r.warrant, nil)
    row.id = id(3)
    table.insert(row.charges[1].evidence, finding(DRUG, "record", false))
    r = finish(e, time, row)
    T.equal(r.charges[1].score, DATA.evidence_weights.record)
    T.truthy(r.charges[1].excluded)
    T.truthy(r.charges[1].outcome ~= "dismissed")
    row.id = id(4); row.improper_search = false
    row.charges[1].evidence = {finding(DRUG, "search_vehicle:item.1", true), finding(DRUG, "plain_view:item.1", false)}
    r = finish(e, time, row)
    T.equal(r.charges[1].outcome, "dismissed")
end)

T.test("court rejects invalid case IDs, charges, fabricated sources, bad clocks and RNG", function()
    local time = {day = 0}
    local e = engine(time)
    local row = input(1, SPEED, STRONG)
    local corrupt = {
        function(x) x.id = "wrong" end,
        function(x) x.person_id = "ped-handle" end,
        function(x) x.source = "warning" end,
        function(x) x.prior_convictions = -1 end,
        function(x) x.improper_search = nil end,
        function(x) x.charges = {} end,
        function(x) x.charges[2] = copy(x.charges[1]) end,
        function(x) x.charges[1].id = "lfr.offense.imaginary" end,
        function(x) x.charges[1].evidence[1].offense_id = DRUG end,
        function(x) x.charges[1].evidence[1].source = "hidden" end,
        function(x) x.charges[1].evidence[1].improper = nil end,
        function(x) x.charges[1].evidence[1].evidence = "" end,
        function(x) x.charges[1].evidence[17] = copy(x.charges[1].evidence[1]) end,
        function(x) x.source = "arrest" end,
    }
    for _, mutate in ipairs(corrupt) do
        local bad = copy(row); mutate(bad)
        T.equal(e.file(bad), nil)
        T.equal(#e.save(), 0)
    end
    T.equal(e.file(input(1, DRUG, STRONG, "citation")), nil)
    time.day = 0/0; T.equal(e.file(row), nil)
    time.day = -1; T.equal(e.file(row), nil)
    time.day = 0
    T.equal(engine(time, function() return 1 end).file(row), nil)
    T.equal(engine(time, function() error("rng") end).file(row), nil)
    file(e, row)
    T.equal(e.file(row), nil)
end)

T.test("court latches multiple hearings, supports backward clocks and drains in order", function()
    local time = {day = 10}
    local e = engine(time)
    file(e, input(3, SPEED, STRONG))
    file(e, input(1, SPEED, STRONG))
    file(e, input(2, RECKLESS, STRONG, "arrest"))
    time.day = 8; T.equal(e.poll(), nil)
    time.day = 100
    T.equal(e.poll().id, id(1))
    for _, c in ipairs(e.list()) do T.truthy(c.ready) end
    time.day = 0
    T.equal(e.poll().id, id(1))
    assert(e.ack(id(1)))
    local b = engine(time)
    assert(b.restore(e.save()))
    T.equal(b.poll().id, id(2)); assert(b.ack(id(2)))
    T.equal(b.poll().id, id(3)); assert(b.ack(id(3)))
    T.equal(b.poll(), nil)
end)

T.test("court bounds 40 open cases and 160-byte rows; bad rows do not erase others", function()
    local time = {day = 99990000}
    local e = engine(time, function() return 0.99999999 end)
    local citation = {}
    for _, o in ipairs(OFFENSES) do if o.citation then table.insert(citation, o.id) end end
    for i = 1, 40 do
        local row = input(999999900 + i, SPEED, STRONG, "citation", 999999999)
        row.person_id = "p-999999998"
        row.charges = {}
        for j = 1, 8 do table.insert(row.charges, {id = citation[j], evidence = evidence(citation[j], STRONG)}) end
        file(e, row)
        if i % 4 == 0 then T.wait(0) end
    end
    local rows = e.save()
    T.equal(#rows, 40)
    for _, row in ipairs(rows) do T.truthy(#row + 2 <= 160) end
    T.equal(e.file(input(1, SPEED, STRONG)), nil)
    T.wait(0)
    local b = engine(time)
    T.wait(0)
    T.equal(b.restore(rows).accepted, 40)
    T.wait(0)
    T.truthy(same(rows, b.save()))
    T.wait(0)
    T.equal(b.restore({}), nil)
    local broken = engine(time)
    rows[2] = rows[1] -- duplicate, never overwrite the first
    rows[3] = string.sub(rows[3], 1, -2) .. "!"
    rows[4] = string.rep("x", 161)
    rows[5] = {fake = true}
    rows[6] = nil -- sparse corruption, preserve the subsequent rows
    rows[41] = rows[1]
    T.wait(0)
    local report = assert(broken.restore(rows))
    T.wait(0)
    T.equal(report.accepted, 35); T.equal(#report.rejected, 5)
    T.truthy(report.invalid_keys)
    T.equal(#broken.save(), 35)
    T.wait(0)
    T.equal(engine(time).restore("bad"), nil)
    local changed = copy(DATA); changed.rules_version += 1
    local incompatible = engine(time, nil, changed)
    T.equal(incompatible.restore({rows[1]}).accepted, 0)
end)

T.test("court adding admissible evidence never lowers same-seed conviction; duplicates do not inflate", function()
    local time = {day = 0}
    local rng = seeded(117)
    local counts = {0, 0, 0, 0, 0}
    local seed = 0
    local e = engine(time, function() return seed end)
    local sourceSets = {{}, {"observation"}, {"observation", "record"}, {"observation", "record", "measurement"}, STRONG}
    for i = 1, 200 do
        seed = rng()
        local previously = false
        for j, sources in ipairs(sourceSets) do
            local r = finish(e, time, input(i, SPEED, sources)).charges[1]
            local won = convicted(r.outcome)
            T.truthy(not previously or won)
            previously = won
            if won then counts[j] += 1 end
        end
        if i % 4 == 0 then T.wait(0) end
    end
    T.equal(counts[1], 0)
    T.truthy(counts[2] < counts[5])
    local r = finish(e, time, input(1, SPEED, {"observation", "observation", "observation"}))
    T.equal(r.charges[1].score, DATA.evidence_weights.observation)
end)

T.test("court repeat sentences stay in bounds and warrant is a records result, not guilt", function()
    local d = copy(DATA)
    d.miss_chance, d.warrant_chance = 1, 1
    local time = {day = 0}
    local rng = seeded(77)
    local positive = false
    local seed = 0
    local a = engine(time, function() return seed end, d)
    local b = engine(time, function() return seed end, d)
    for i = 1, 30 do
        seed = rng()
        local low = finish(a, time, input(i, FLEE, STRONG, "arrest"))
        local high = finish(b, time, input(i, FLEE, STRONG, "arrest", 9))
        T.equal(low.charges[1].outcome, high.charges[1].outcome)
        T.truthy(high.missed)
        T.equal(high.warrant.status, "active"); T.equal(high.warrant.reference, id(i))
        assertLine(high.warrant_line)
        if convicted(high.charges[1].outcome) then
            local ranges = DATA.sentences.felony
            for key, value in pairs(high.charges[1].sentence) do
                T.truthy(value >= low.charges[1].sentence[key])
                T.equal(value, ranges[key].max)
                T.truthy(value > 0)
            end
            positive = true
        end
        if i % 4 == 0 then T.wait(0) end
    end
    T.truthy(positive)
    local e = engine(time, nil, d)
    local r = finish(e, time, input(1, FLEE, {}, "arrest"))
    T.equal(r.missed, false); T.equal(r.warrant, nil)
    zero(r.charges[1].sentence)
end)

T.test("10000 court cases match content-derived outcome and warrant shares", function()
    local time = {day = 0}
    local rng, choice = seeded(5193), seeded(8123)
    local e = engine(time, rng)
    local expected = {paid=0, guilty_plea=0, plea_deal=0, guilty=0, not_guilty=0, dismissed=0, warrant=0}
    local actual = copy(expected)
    local catalog = {}
    for _, o in ipairs(OFFENSES) do catalog[o.id] = o end
    for i = 1, 10000 do
        local citation = choice() < 0.5
        local offense = if citation then SPEED else RECKLESS
        local pick = choice()
        local sources = if pick < 0.1 then {} elseif pick < 0.4 then {"observation"} else STRONG
        local score = 0
        for _, source in ipairs(sources) do score += DATA.evidence_weights[source] end
        score = math.min(score, 8)
        local p = DATA.conviction_chance[score + 1]
        local paid = if citation then DATA.disposition.paid else 0
        local deal = if citation then 0 else DATA.disposition.plea_deal
        local plea = DATA.disposition.guilty_plea
        if score == 0 then expected.dismissed += 1
        else
            expected.paid += p * paid
            expected.plea_deal += p * deal
            expected.guilty_plea += p * plea
            expected.guilty += p * (1 - paid - deal - plea)
            expected.not_guilty += 1 - p
            expected.warrant += (1 - p * paid) * DATA.miss_chance * DATA.warrant_chance
        end
        local r = finish(e, time, input(i, offense, sources, if citation then "citation" else "arrest"))
        local c = r.charges[1]
        actual[c.outcome] += 1
        if r.warrant then actual.warrant += 1 end
        if c.outcome == "plea_deal" then T.equal(c.adjudicated_offense_id, CARELESS) end
        if convicted(c.outcome) then
            local ranges = DATA.sentences[catalog[c.adjudicated_offense_id].severity]
            for k, v in pairs(c.sentence) do T.truthy(v >= ranges[k].min and v <= ranges[k].max) end
        else zero(c.sentence) end
        T.truthy(#c.reason > 0 and #c.reason <= 160)
        assertLine(c.line); assertLine(r.note)
        if i % 5 == 0 then T.wait(0) end
    end
    for name, count in pairs(expected) do
        local p = count / 10000
        -- Five binomial standard deviations, with a small finite-sample floor.
        local tolerance = math.max(0.008, 5 * math.sqrt(p * (1 - p) / 10000))
        T.truthy(actual[name] > 0, name .. " was never reached")
        T.truthy(math.abs(actual[name] / 10000 - p) <= tolerance,
            string.format("%s: actual %.4f, expected %.4f", name, actual[name]/10000, p))
    end
end)

T.test("a combined public DUI finding cannot lose strength when roadside evidence is added", function()
    local time = {day = 0}
    local e = engine(time)
    local dui = "lfr.offense.dui"
    local breath = input(1, dui, {"breath"}, "arrest")
    local base = finish(e, time, breath).charges[1]
    -- Evidence.refreshDui reports roadside when both roadside and breath
    -- bases are present, replacing the single charge-linked finding.
    local combined = input(2, dui, {"roadside"}, "arrest")
    combined.charges[1].evidence[1].evidence = "Driving observed by host; Roadside clues: eye, walk_turn; Breath BAC 0.120 (at/above limit)."
    local enhanced = finish(e, time, combined).charges[1]
    T.truthy(enhanced.score >= base.score)
    T.truthy(not convicted(base.outcome) or convicted(enhanced.outcome))
end)
