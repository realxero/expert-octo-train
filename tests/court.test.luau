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
        if o.citation and (o.category == "moving" or o.category == "equipment") then
            T.equal(m.chances[m.by_id[o.id].weights.observation + 1], 0.70)
        end
    end
    for group, lines in pairs(m.lines) do
        T.truthy(#lines >= 4)
        local ids, texts = {}, {}
        for i = 0, 3 do
            local line = Content.line(m, group, i)
            T.truthy(not ids[line.id] and not texts[line.text_en])
            ids[line.id], texts[line.text_en] = true, true
            assertLine(line)
        end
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
        function(d) d.offenses[1].weights.observation = 9 end,
        function(d) d.suspension_chance.first_misdemeanor = -1 end,
        function(d) d.repeat_source_fraction = 1 end,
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
        for j = 1, 8 do table.insert(row.charges, {id = citation[j], evidence = evidence(citation[j], STRONG), fine = 1000000}) end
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
    T.equal(incompatible.restore({rows[1]}).accepted, 1)
    T.equal(incompatible.list()[1].charges[1].fine, 1000000)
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
    T.equal(r.charges[1].score, DATA.offenses[1].weights.observation)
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
        if convicted(high.charges[1].outcome) then
            T.equal(high.warrant.status, "active"); T.equal(high.warrant.reference, id(i))
            assertLine(high.warrant_line)
            local ranges = DATA.sentences.felony
            for key, value in pairs(high.charges[1].sentence) do
                T.truthy(value >= low.charges[1].sentence[key])
                T.equal(value, ranges[key].max)
                T.truthy(value > 0)
            end
            positive = true
        else T.equal(high.warrant, nil) end
        if i % 4 == 0 then T.wait(0) end
    end
    T.truthy(positive)
    local e = engine(time, nil, d)
    local r = finish(e, time, input(1, FLEE, {}, "arrest"))
    T.equal(r.missed, false); T.equal(r.warrant, nil)
    zero(r.charges[1].sentence)
end)

T.test("10000 typical game cases match the content-derived conviction, disposition and warrant shares", function()
    local time = {day = 0}
    local rng = seeded(5193)
    local e = engine(time, rng)
    local model = assert(Content.load(DATA, OFFENSES))
    local expected = {paid=0, guilty_plea=0, plea_deal=0, guilty=0, not_guilty=0, dismissed=0, warrant=0}
    local actual = copy(expected)
    local scenarios = {
        {SPEED, "citation", "observation", 0.70},
        {"lfr.offense.headlights", "citation", "observation", 0.70},
        {"lfr.offense.illegal_parking", "citation", "observation", 0.70},
        {SPEED, "citation", "measurement", 0.85},
        {"lfr.offense.expired_registration", "citation", "record", 0.85},
        {"lfr.offense.dui", "arrest", "breath", 0.80},
        {"lfr.offense.dui", "arrest", "roadside", 0.80},
        {DRUG, "arrest", "search_vehicle:item.1", 0.85},
        {DRUG, "arrest", "observation:item.1", 0.85},
        {FLEE, "arrest", "observation", 0.75},
        {"lfr.offense.resist_nonviolent", "arrest", "observation", 0.75},
        {"lfr.offense.resist_violent", "arrest", "observation", 0.75},
        {"lfr.offense.battery", "arrest", "observation", 0.25},
        {"lfr.offense.petit_theft", "arrest", "witness", 0.35},
        {RECKLESS, "arrest", "measurement", 0.85},
        {SPEED, "citation", nil, 0},
    }
    local trials, wins, probabilities = {}, {}, {}
    for i, scenario in ipairs(scenarios) do
        trials[i], wins[i] = 0, 0
        local o = model.by_id[scenario[1]]
        local kind = scenario[3] and (scenario[3]:match("^[a-z_]+") or scenario[3])
        if scenario[3] == "observation:item.1" then kind = "plain_view" end
        local score = kind and o.weights[kind] or 0
        probabilities[i] = DATA.conviction_chance[score + 1]
        T.equal(probabilities[i], scenario[4])
    end
    for i = 1, 10000 do
        local j = (i - 1) % #scenarios + 1
        local case = scenarios[j]
        local offense, source, evidenceSource = case[1], case[2], case[3]
        local o = model.by_id[offense]
        local p = probabilities[j]
        local paid = if source == "citation" and o.severity == "infraction" then DATA.disposition.paid else 0
        local deal = if o.lesser then DATA.disposition.plea_deal else 0
        local plea = DATA.disposition.guilty_plea
        local miss = DATA.miss_chance
        if p == 0 then expected.dismissed += 1
        else
            expected.paid += p * paid
            expected.plea_deal += p * deal * (1 - miss)
            expected.guilty_plea += p * plea * (1 - miss)
            expected.guilty += p * (1 - paid - (deal + plea) * (1 - miss))
            expected.not_guilty += 1 - p
            expected.warrant += p * (1 - paid) * miss * DATA.warrant_chance
        end
        local r = finish(e, time, input(i, offense, if evidenceSource then {evidenceSource} else {}, source))
        local c = r.charges[1]
        actual[c.outcome] += 1
        trials[j] += 1
        if convicted(c.outcome) then wins[j] += 1 else zero(c.sentence) end
        if r.warrant then actual.warrant += 1; T.truthy(convicted(c.outcome) and c.outcome ~= "paid") end
        if c.outcome == "plea_deal" then T.equal(c.adjudicated_offense_id, o.lesser) end
        if r.missed then T.truthy(c.outcome ~= "guilty_plea" and c.outcome ~= "plea_deal") end
        if convicted(c.outcome) then
            local ranges = DATA.sentences[model.by_id[c.adjudicated_offense_id].severity]
            for k, v in pairs(c.sentence) do T.truthy(v >= 0 and v <= ranges[k].max) end
        end
        T.truthy(#c.reason > 0 and #c.reason <= 160)
        assertLine(c.line); assertLine(r.note)
        if i % 5 == 0 then T.wait(0) end
    end
    for j, p in ipairs(probabilities) do
        local tolerance = 5 * math.sqrt(p * (1 - p) / trials[j])
        T.truthy(math.abs(wins[j] / trials[j] - p) <= tolerance,
            string.format("%s %s: %.4f vs %.4f", scenarios[j][1], tostring(scenarios[j][3]), wins[j] / trials[j], p))
    end
    for name, count in pairs(expected) do
        local p = count / 10000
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

T.test("confirmed plain sight and distinct corroboration use correct weights and provenance", function()
    local time = {day = 0}
    local e = engine(time)
    local a = finish(e, time, input(1, DRUG, {"observation:item.1"}, "arrest")).charges[1]
    local b = finish(e, time, input(2, DRUG, {"plain_view:item.1"}, "arrest")).charges[1]
    T.equal(a.score, b.score); T.equal(a.score, DATA.evidence_weights.plain_view)
    T.equal(a.outcome, b.outcome)
    for _, family in ipairs({"record", "witness"}) do
        local one = finish(e, time, input(3, DRUG, {family .. ":first"}, "arrest")).charges[1]
        local two = finish(e, time, input(4, DRUG, {family .. ":first", family .. ":second", family .. ":first"}, "arrest")).charges[1]
        T.equal(two.score, one.score + math.max(1, math.floor(one.score * DATA.repeat_source_fraction)))
    end
    local row = input(5, DRUG, {"search_vehicle:item.2"}, "arrest")
    table.insert(row.charges[1].evidence, finding(DRUG, "search_vehicle", true))
    local r = finish(e, time, row).charges[1]
    T.equal(r.score, DATA.evidence_weights.search_vehicle); T.truthy(r.excluded)
    row.id = id(6)
    row.charges[1].evidence[1].source = "search_vehicle"
    row.charges[1].evidence[1].evidence = "Separately confirmed lawful recovery."
    r = finish(e, time, row).charges[1]
    T.equal(r.score, DATA.evidence_weights.search_vehicle); T.truthy(r.excluded)
    row.id = id(7)
    row.charges[1].evidence = {finding(DRUG, "search_vehicle:bag", false), finding(DRUG, "search_vehicle", true)}
    row.charges[1].evidence[2].evidence = "bag" -- not the named source identity
    T.equal(finish(e, time, row).charges[1].score, DATA.evidence_weights.search_vehicle)
    row.id = id(8)
    row.charges[1].evidence = {finding(DRUG, "observation:item.1", false), finding(DRUG, "search_vehicle:item.1", true)}
    T.equal(finish(e, time, row).charges[1].outcome, "dismissed")
end)

T.test("citation fine survives reload exactly for payment and is a floor for convictions", function()
    local time = {day = 0}
    local seed = 0
    local rng = seeded(431)
    local e = engine(time, function() return seed end)
    local paid, guilty = false, false
    for i = 1, 60 do
        seed = rng()
        local row = input(i, SPEED, STRONG)
        row.charges[1].fine = 987654
        local case = file(e, row)
        T.equal(case.charges[1].fine, 987654)
        local saved = e.save()
        local b = engine(time)
        assert(b.restore(saved))
        T.equal(b.list()[1].charges[1].fine, 987654)
        time.day = case.court_day
        local r = assert(b.poll())
        T.truthy(same(r, e.poll()))
        local c = r.charges[1]
        if c.outcome == "paid" then T.equal(c.sentence.fine, 987654); paid = true
        elseif convicted(c.outcome) then T.truthy(c.sentence.fine >= 987654); guilty = true
        else T.equal(c.sentence.fine, 0) end
        assert(e.ack(case.id))
        T.wait(0)
    end
    T.truthy(paid and guilty)
    for _, bad in ipairs({-1, 1.5, 1000001, "50"}) do
        local row = input(1, SPEED, STRONG); row.charges[1].fine = bad
        T.equal(e.file(row), nil)
    end
    local row = input(1, DRUG, STRONG, "arrest"); row.charges[1].fine = 50
    T.equal(e.file(row), nil)
    row = input(1, SPEED, STRONG); row.charges[1].fine = 0
    T.equal(file(e, row).charges[1].fine, 0)
    local b = engine(time); assert(b.restore(e.save()))
    T.equal(b.list()[1].charges[1].fine, 0)
end)

T.test("suspension is restricted by offense and prior convictions; parking never has points", function()
    local time = {day = 0}
    local rng = seeded(214)
    local d = copy(DATA); d.miss_chance = 0
    local e = engine(time, rng, d)
    local parking, docs, dui = "lfr.offense.illegal_parking", "lfr.offense.no_license", "lfr.offense.dui"
    local repeatSuspensions, ordinaryWins, ordinarySuspensions, seriousWins, seriousSuspensions = 0, 0, 0, 0, 0
    T.truthy(d.suspension_chance.first_misdemeanor <= 0.10)
    for i = 1, 180 do
        for _, scenario in ipairs({{SPEED, "citation", 0}, {SPEED, "citation", 4}, {parking, "citation", 4},
            {"lfr.offense.expired_registration", "citation", 4}, {docs, "arrest", 0}, {dui, "arrest", 0}}) do
            local c = finish(e, time, input(i, scenario[1], STRONG, scenario[2], scenario[3])).charges[1]
            local suspension = c.sentence.suspension_days
            if scenario[1] == parking then T.equal(c.sentence.points, 0); T.equal(suspension, 0)
            elseif scenario[1] == SPEED and scenario[3] == 4 then
                if suspension > 0 then repeatSuspensions += 1 end
            elseif scenario[1] == docs and c.adjudicated_offense_id == docs then
                ordinaryWins += 1; if suspension > 0 then ordinarySuspensions += 1 end
            elseif scenario[1] == dui and convicted(c.outcome) then
                seriousWins += 1; if suspension > 0 then seriousSuspensions += 1 end
            else T.equal(suspension, 0) end
        end
        T.wait(0)
    end
    T.truthy(repeatSuspensions > 0 and repeatSuspensions < 90)
    T.truthy(ordinaryWins > 50 and ordinarySuspensions / ordinaryWins < 0.20)
    T.truthy(seriousWins > 50 and seriousSuspensions / seriousWins > 0.35)
end)

T.test("absence never changes conviction odds, never permits pleas or an acquittal warrant", function()
    local time = {day = 0}
    local rng = seeded(812)
    local seed = 0
    local present, absent = copy(DATA), copy(DATA)
    present.miss_chance, absent.miss_chance, absent.warrant_chance = 0, 1, 1
    local a = engine(time, function() return seed end, present)
    local b = engine(time, function() return seed end, absent)
    local plea, deal, lost, paid = false, false, false, false
    for i = 1, 150 do
        seed = rng()
        local row = input(i, RECKLESS, {"measurement"}, "arrest")
        local x, y = finish(a, time, row), finish(b, time, row)
        local before, after = x.charges[1], y.charges[1]
        T.equal(convicted(before.outcome), convicted(after.outcome))
        if before.outcome == "guilty_plea" then plea = true elseif before.outcome == "plea_deal" then deal = true end
        if convicted(after.outcome) then
            T.equal(after.outcome, "guilty"); T.equal(after.adjudicated_offense_id, RECKLESS)
            T.equal(after.line.situation, "guilty_absent"); T.truthy(after.reason:find("absence"))
            T.truthy(y.warrant); T.truthy(y.missed)
        else T.equal(after.outcome, "not_guilty"); T.equal(y.warrant, nil); lost = true end
        local citation = finish(b, time, input(i, SPEED, {"measurement"}))
        if citation.charges[1].outcome == "paid" then
            paid = true; T.equal(citation.missed, false); T.equal(citation.warrant, nil)
        end
        if i % 4 == 0 then T.wait(0) end
    end
    T.truthy(plea and deal and lost and paid)
end)

T.test("notes follow the actual outcome and strongest charge severity with specific next steps", function()
    local time = {day = 0}
    local e = engine(time, seeded(412))
    local seen = {}
    for i = 1, 120 do
        local r = finish(e, time, input(i, SPEED, {if i % 2 == 0 then "observation" else "measurement"}))
        local c = r.charges[1]
        local group = "note_" .. (if convicted(c.outcome) then "won_" else "lost_") .. (if c.score >= DATA.strong_score then "strong" else "thin")
        T.equal(r.note.situation, group)
        T.truthy(r.note.text_en:lower():find("radar") or r.note.text_en:lower():find("speed measurement"))
        seen[group] = true
        if i % 4 == 0 then T.wait(0) end
    end
    for _, group in ipairs({"note_won_thin", "note_won_strong", "note_lost_thin", "note_lost_strong"}) do T.truthy(seen[group]) end
    local row = input(1, RECKLESS, STRONG, "arrest")
    table.insert(row.charges, {id = DRUG, evidence = {finding(DRUG, "search_person:item.2", true)}})
    local r = finish(e, time, row)
    T.equal(r.note.situation, "note_excluded")
    T.truthy(r.note.id:find("advice_item"))
    local d = finish(e, time, input(2, "lfr.offense.dui", {"breath"}, "arrest"))
    T.truthy(d.note.id:find("advice_dui"))
    local l = finish(e, time, input(3, "lfr.offense.no_license", {"record"}, "arrest"))
    T.truthy(l.note.id:find("advice_documents"))
end)

T.test("forty future cases rebase after older save clock; ready cases and merits stay stable", function()
    local time = {day = 5000}
    local e = engine(time)
    local first = file(e, input(1, SPEED, STRONG))
    local delay = first.court_day - first.filed_day
    for i = 2, 40 do file(e, input(i, SPEED, STRONG)); if i % 5 == 0 then T.wait(0) end end
    local rows = e.save()
    T.wait(0)
    local original = engine(time); assert(original.restore(rows))
    T.wait(0)
    local b = engine(time); assert(b.restore(rows))
    T.wait(0)
    time.day = 0; T.equal(b.poll(), nil)
    for _, c in ipairs(b.list()) do T.equal(c.filed_day, 0); T.equal(c.court_day, delay) end
    time.day = delay
    local shifted = assert(b.poll())
    time.day = first.court_day
    local unshifted = assert(original.poll())
    T.truthy(same(shifted.charges, unshifted.charges))
    T.truthy(same(shifted.note, unshifted.note))
    T.equal(shifted.missed, unshifted.missed)
    time.day = 0
    T.truthy(same(shifted, b.poll()))
    for i = 1, 40 do
        local r = assert(b.poll()); assert(b.ack(r.id))
        if i % 5 == 0 then T.wait(0) end
    end
    T.equal(#b.save(), 0)
end)

local function checked(body)
    local h = 0
    for i = 1, #body do h = (h * 31 + string.byte(body, i)) % 1000000007 end
    return body .. "|" .. tostring(h)
end
T.test("C1 and older C2 rows migrate without today's delay range; future and invalid rows refused", function()
    local time = {day = 5000}
    local d = copy(DATA); d.court_delay_days = {min=30,max=40}
    local e = engine(time, nil, d)
    local old = checked("C1|1|c-000000001|p-000000001|C|5000|5002|12345|0|0|0|0140")
    local unknown = checked("C1|1|c-000000002|p-000000001|C|5000|5002|12345|0|0|0|ff40")
    local future = checked("C1|3|c-000000003|p-000000001|C|5000|5002|12345|0|0|0|0140")
    local reversed = checked("C1|1|c-000000004|p-000000001|C|5000|4999|12345|0|0|0|0140")
    local report = assert(e.restore({old, unknown, future, reversed, old .. "0"}))
    T.equal(report.accepted, 1); T.equal(#report.rejected, 4)
    T.equal(e.list()[1].charges[1].score, 4); T.equal(e.list()[1].charges[1].fine, nil)
    T.truthy(e.save()[1]:find("^C2|2|"))
    local nextRules = copy(d); nextRules.rules_version = 3; nextRules.court_delay_days = {min=100,max=120}
    local b = engine(time, nil, nextRules); T.equal(b.restore(e.save()).accepted, 1)
    time.day = 5002
    T.truthy(same(e.poll(), b.poll()))
end)

T.test("all requested lesser-charge mappings can actually produce a plea", function()
    local time = {day = 0}
    local d = copy(DATA); d.miss_chance = 0
    local e = engine(time, seeded(443), d)
    local mapping = {reckless_driving="careless_driving", aggravated_battery="battery",
        suspended_license="suspended_license_unaware", no_license="license_not_carried",
        street_racing="careless_driving", fleeing="reckless_driving", hit_run_injury="hit_run_property",
        vehicle_theft="petit_theft", burglary="trespass"}
    for original, lesser in pairs(mapping) do
        local reached = false
        for i = 1, 80 do
            local c = finish(e, time, input(i, "lfr.offense." .. original, STRONG, "arrest")).charges[1]
            if c.outcome == "plea_deal" then
                T.equal(c.adjudicated_offense_id, "lfr.offense." .. lesser); reached = true; break
            end
            if i % 4 == 0 then T.wait(0) end
        end
        T.truthy(reached, original)
        T.wait(0)
    end
end)
