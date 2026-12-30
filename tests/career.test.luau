--!nonstrict
local T = require("vise_test")
local Career = require("lfr/career/career")
local Codec = require("lfr/career/codec")
local DATA = require("lfr/career/data")

local function engine(time)
    return Career.new(function() return time.now end, function() return 0.3 end)
end
local function stop(id, result, reason, improper, count)
    return {id = id, kind = "stop", result = result, reason_established = reason,
        improper_search = improper or false, citation_count = count or (if result == "citation" then 1 else 0)}
end
local function arrest(id, result, improper)
    return {id = id, kind = "arrest", result = result, charges = {"lfr.offense.dui"}, improper_search = improper or false}
end
local function call(id, result, fits)
    return {id = id, kind = "call", callout_id = "lfr.callout.roadside", result = result, fits = fits}
end
local function chase(id, result)
    return {id = id, kind = "chase", result = result}
end
local function verdict(id, case, charges)
    return {id = id, kind = "verdict", case_id = string.format("c-%09d", case), charges = charges}
end
local function same(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local function points(report, kind)
    for _, part in ipairs(report.experience) do if part.kind == kind then return part.xp end end
    error(kind)
end
local function reportLines(report)
    T.truthy(#report.notes <= 3)
    for _, line in ipairs(report.lines) do T.truthy(#line <= 160) end
    for _, note in ipairs(report.notes) do T.truthy(#note <= 160) end
    local sum = 0
    for _, part in ipairs(report.experience) do
        T.truthy(#part.reason <= 160)
        sum += part.xp
    end
    T.equal(sum, report.xp)
    for _, a in ipairs(report.commendations) do T.truthy(#a.title <= 160 and #a.text_en <= 160) end
end

T.test("all entry kinds and outcome names count; duplicate and invalid entries are atomic", function()
    local clock = {now = 10}
    local e = engine(clock)
    T.equal(e.start("unknown"), false)
    T.equal(e.note(stop(1, "warning", true)), false)
    assert(e.start("vcpd"))
    T.equal(e.start("mcso"), false)
    local entries = {
        stop(1, "released", false), stop(2, "warning", true), stop(3, "citation", true, false, 3),
        arrest(4, "booked"), arrest(5, "released"), arrest(6, "escaped"),
        call(7, "resolved", true), call(8, "missed", nil), call(9, "cancelled", true),
        call(10, "declined", true), call(11, "abandoned", false),
        chase(12, "caught"), chase(13, "surrendered"), chase(14, "lost"), chase(15, "called_off"),
        verdict(16, 1, {"paid", "guilty_plea", "plea_deal", "guilty", "dismissed", "not_guilty"}),
    }
    for _, row in ipairs(entries) do
        assert(e.note(row))
        local ok, status = e.note(row)
        T.equal(ok, true); T.equal(status, "duplicate")
    end
    local initial = e.save()
    T.wait(0)
    for _, row in ipairs({
        {id = 17, kind = "other"}, stop(17, "ticket", true), stop(17, "citation", true, false, 0),
        stop(17, "warning", true, false, 1), stop(17, "warning", "yes"), chase(17, "unknown"),
        call(17, "resolved", "yes"), call(17, "resolved", true), verdict(17, 2, {"acquitted"}),
        {id = 17, kind = "arrest", charges = {}, result = "booked", improper_search = false},
        {id = 17, kind = "arrest", charges = {[2]="x"}, result = "released", improper_search = false},
        {id = -1, kind = "chase", result = "lost"},
    }) do
        if row.kind == "call" and row.fits == true then row.callout_id = "bad|id" end
        T.equal(e.note(row), false)
        T.truthy(same(initial, e.save()))
        T.wait(0)
    end
    clock.now = 110
    local r = assert(e.finish())
    reportLines(r)
    T.equal(r.seconds, 100)
    for key, value in pairs({stops=3,released=1,warnings=1,cited=1,citations=3,arrests=3,booked=1,
        arrest_released=1,escaped=1,calls=5,resolved=1,missed=1,cancelled=1,declined=1,abandoned=1,
        fit_calls=3,unknown_calls=1,misjudged_calls=1,chases=4,caught=1,surrendered=1,lost=1,
        called_off=1,verdicts=1,verdict_charges=6,paid=1,guilty_plea=1,plea_deal=1,guilty=1,dismissed=1,
        not_guilty=1,upheld_cases=1,upheld_charges=3}) do T.equal(r.counts[key], value) end
    T.equal(r.rank.title, "Officer")
    T.equal(e.finish(), nil)
    T.equal(e.note(entries[1]), true) -- accepted ID remains a duplicate after shift end
end)

T.test("late verdicts queue off duty, case dedup survives restore, and bounded windows fail closed", function()
    local clock = {now = 0}
    local e = engine(clock)
    assert(e.start("vcpd")); assert(e.note(arrest(1, "booked"))); assert(e.finish())
    assert(e.note(verdict(2, 100, {"guilty"})))
    local a = engine(clock)
    local saved = e.save()
    T.wait(0)
    T.equal(assert(a.restore(saved)).accepted, 3)
    T.wait(0)
    local ok, status = a.note(verdict(3, 100, {"guilty"}))
    T.equal(ok, true); T.equal(status, "duplicate_case")
    ok, status = a.note(verdict(3, 101, {"guilty"}))
    T.equal(ok, true); T.equal(status, "duplicate")
    for i = 1, 20 do assert(a.start("vcpd")); clock.now += 1800; assert(a.finish()); T.wait(0) end
    assert(a.note(verdict(4, 2, {"plea_deal"}))) -- unseen, out of order, later shift
    assert(a.start("vcpd"))
    clock.now += 1800
    local r = assert(a.finish())
    T.equal(r.counts.verdicts, 1)
    T.equal(points(r, "verdict"), 30)
    assert(a.note(verdict(1000, 2000, {"guilty"})))
    ok, status = a.note(verdict(1001, 100, {"guilty"}))
    T.equal(ok, false); T.equal(status, "stale_case")
    ok, status = a.note(verdict(2, 2001, {"paid"}))
    T.equal(ok, false); T.equal(status, "stale_entry")
    assert(a.note(verdict(999, 1999, {"paid"}))) -- in both windows
    assert(a.start("vcpd"))
    r = assert(a.finish())
    T.equal(r.counts.verdicts, 2)
    T.equal(points(r, "verdict"), 30)
end)

T.test("equal warnings and citations, diminishing rewards, safety first and small coaching deductions", function()
    local clock = {now = 0}
    local e = engine(clock)
    assert(e.start("vcpd"))
    local id = 0
    local last = 0
    local awards = {}
    for i = 1, 9 do
        id += 1
        assert(e.note(stop(id, "warning", true)))
        local saved = e.save()
        T.wait(0)
        local copy = engine(clock); assert(copy.restore(saved))
        T.wait(0)
        local r = assert(copy.finish())
        awards[i] = points(r, "stop") - last
        last = points(r, "stop")
        T.wait(0)
    end
    T.truthy(awards[1] > awards[3] and awards[3] > awards[5] and awards[5] > awards[7])
    clock.now += 1800
    local warning = assert(e.finish())
    assert(e.start("vcpd"))
    for i = 1, 9 do id += 1; assert(e.note(stop(id, "citation", true, false, 8))) end
    clock.now += 1800
    local ticket = assert(e.finish())
    T.equal(warning.xp, ticket.xp)
    assert(e.start("vcpd")); id += 1; assert(e.note(chase(id, "called_off")))
    clock.now += 1800
    local safe = assert(e.finish())
    assert(e.start("vcpd")); id += 1; assert(e.note(chase(id, "caught")))
    T.equal(assert(e.finish()).xp, safe.xp)
    assert(e.start("vcpd"))
    id += 1; assert(e.note(stop(id, "warning", true)))
    for _ = 1, 10 do id += 1; assert(e.note(stop(id, "citation", false, true))) end
    local bad = assert(e.finish())
    T.equal(points(bad, "stop"), 12)
    T.equal(points(bad, "penalty"), -12)
    T.equal(bad.xp, 0)
    T.truthy(table.concat(bad.notes, " "):find("lawful search grounds"))
    T.equal(bad.rank.level, ticket.rank.level)
end)

T.test("paid charges are statistics only and leave the verdict reward available", function()
    local clock = {now = 0}
    local e = engine(clock)
    assert(e.note(verdict(1, 1, {"paid", "paid"})))
    local saved = e.save()
    T.wait(0)
    local copy = engine(clock)
    T.equal(assert(copy.restore(saved)).accepted, 3)
    T.wait(0)
    assert(copy.start("vcpd"))
    local paid = assert(copy.finish())
    T.equal(paid.xp, 0)
    T.equal(paid.counts.paid, 2)
    T.equal(paid.counts.verdicts, 1)
    T.equal(paid.counts.upheld_cases, 0)
    T.equal(#paid.commendations, 0)
    assert(copy.start("vcpd"))
    assert(copy.note(verdict(2, 2, {"paid"})))
    assert(copy.note(verdict(3, 3, {"paid", "dismissed"})))
    assert(copy.note(verdict(4, 4, {"guilty", "paid", "guilty_plea"})))
    local mixed = assert(copy.finish())
    T.equal(points(mixed, "verdict"), 30)
    T.equal(mixed.counts.upheld_cases, 1)
    T.equal(mixed.counts.upheld_charges, 2)
    T.equal(assert(copy.view()).lifetime.paid, 5)
end)

T.test("60 shifts without arrests: warnings keep pace with tickets paid later", function()
    local clock = {now = 0}
    local warnings, tickets = engine(clock), engine(clock)
    local seq, case = 0, 0
    for shift = 1, 60 do
        -- Six separate cases from the previous shift arrive while off duty.
        if shift > 1 then
            for _ = 1, 6 do
                seq += 1; case += 1
                assert(tickets.note(verdict(seq, case, {"paid"})))
            end
        end
        assert(warnings.start("vcpd")); assert(tickets.start("vcpd"))
        -- Space the nine decisions five minutes apart, across the 30-minute mark.
        for i = 1, 9 do
            clock.now += DATA.normal_shift.seconds / 9
            seq += 1
            if i % 3 == 0 then
                assert(warnings.note(call(seq, "resolved", true)))
                assert(tickets.note(call(seq, "resolved", true)))
            else
                assert(warnings.note(stop(seq, "warning", true)))
                assert(tickets.note(stop(seq, "citation", true)))
            end
        end
        local w, t = assert(warnings.finish()), assert(tickets.finish())
        T.equal(t.counts.paid, if shift > 1 then 6 else 0)
        T.equal(points(t, "verdict"), 0)
        T.equal(w.xp, 92); T.equal(t.xp, w.xp)
        T.truthy(w.rank.level >= t.rank.level)
        T.equal(w.total_xp, t.total_xp)
        if shift == 3 then T.equal(w.promotion.level, 2); T.equal(t.promotion.level, 2) end
        T.wait(0)
    end
    T.equal(assert(tickets.view()).lifetime.paid, 354)
    for _, e in ipairs({warnings, tickets}) do
        local v = assert(e.view())
        T.equal(v.total_xp, 5520); T.equal(v.rank_level, 6)
        T.equal(v.lifetime.arrests, 0)
    end
end)

T.test("six one-minute shifts pay the same as six stops together across breaks and reloads", function()
    local clock = {now = 0}
    local fullShift = {now = 0}
    local e, continuous = engine(clock), engine(fullShift)
    assert(continuous.start("vcpd"))
    for i, expected in ipairs({12, 12, 6, 6, 3, 3}) do
        assert(e.start(if i % 2 == 0 then "mcso" else "vcpd"))
        assert(e.note(stop(i, "warning", true)))
        assert(continuous.note(stop(i, "warning", true)))
        clock.now += 60
        local r = assert(e.finish())
        T.equal(r.seconds, 60); T.equal(r.counts.stops, 1); T.equal(r.xp, expected)
        if i == 3 then
            local saved = e.save()
            T.wait(0)
            clock.now += 86400
            e = engine(clock)
            T.equal(assert(e.restore(saved)).accepted, 3)
            T.wait(0)
        end
    end
    local v = assert(e.view())
    fullShift.now = 2700
    local full = assert(continuous.finish())
    T.equal(full.seconds, 2700)
    T.equal(v.total_xp, 42); T.equal(v.total_xp, full.xp)
    T.equal(v.lifetime.seconds, 360); T.equal(v.lifetime.stops, 6)
end)

T.test("all five reward schedules pause off duty and reset after 1800 active seconds", function()
    local clock = {now = 0}
    local e = engine(clock)
    local function work(id)
        assert(e.note(stop(id, "warning", true)))
        assert(e.note(arrest(id+1, "booked")))
        assert(e.note(call(id+2, "resolved", true)))
        assert(e.note(chase(id+3, "called_off")))
        assert(e.note(verdict(id+4, id, {"guilty"})))
    end
    assert(e.start("vcpd"))
    work(1); work(6)
    clock.now += 900
    local first = assert(e.finish())
    T.equal(points(first, "verdict"), 30)
    clock.now += 7200
    assert(e.start("vcpd"))
    clock.now += 800
    assert(e.select("sandbox")); assert(e.start("mcso"))
    clock.now += 3600
    work(1)
    T.equal(assert(e.finish()).xp, 87)
    assert(e.select("career"))
    local rows = e.save()
    T.wait(0)
    clock.now = 0
    e = engine(clock)
    T.equal(assert(e.restore(rows)).accepted, 3)
    T.wait(0)
    clock.now = 99
    work(11)
    local second = assert(e.finish())
    T.equal(second.seconds, 899)
    T.equal(points(second, "stop"), 6); T.equal(points(second, "arrest"), 3)
    T.equal(points(second, "call"), 10); T.equal(points(second, "chase"), 2)
    T.equal(points(second, "verdict"), 0)
    assert(e.start("vcpd"))
    clock.now += 1
    work(16)
    local third = assert(e.finish())
    T.equal(third.seconds, 1); T.equal(third.xp, 87)
end)

T.test("a long shift keeps its own limits and leaves the next shift fresh", function()
    local clock = {now = 0}
    local e = engine(clock)
    assert(e.start("vcpd"))
    assert(e.note(verdict(1, 1, {"guilty"})))
    clock.now = 1800
    assert(e.note(verdict(2, 2, {"plea_deal"})))
    clock.now = 2700
    for i = 3, 8 do assert(e.note(stop(i, "warning", true))) end
    local first = assert(e.finish())
    T.equal(points(first, "verdict"), 30)
    T.equal(points(first, "stop"), 42)
    assert(e.note(verdict(9, 3, {"guilty_plea"})))
    assert(e.start("vcpd"))
    assert(e.note(stop(10, "warning", true)))
    local second = assert(e.finish())
    T.equal(points(second, "verdict"), 30)
    T.equal(points(second, "stop"), 12)
end)

T.test("only individual shifts of at least 600 seconds count toward service commendations", function()
    local clock = {now = 0}
    local e = engine(clock)
    local function shift(seconds)
        assert(e.start("vcpd"))
        clock.now += seconds
        return assert(e.finish())
    end
    for i = 1, 60 do
        T.equal(#shift(0).commendations, 0)
        if i % 5 == 0 then T.wait(0) end
    end
    for _ = 1, 5 do T.equal(#shift(599).commendations, 0) end
    for _ = 1, 4 do T.equal(#shift(600).commendations, 0) end
    local saved = e.save()
    T.wait(0)
    e = engine(clock)
    T.equal(assert(e.restore(saved)).accepted, 3)
    T.wait(0)
    local fifth = shift(600)
    T.equal(fifth.commendations[1].id, "lfr.career.regular")
    local v = assert(e.view())
    T.equal(v.lifetime.shifts, 70)
    T.equal(v.lifetime.qualified_shifts, 5)
    T.equal(v.lifetime.seconds, 5995)
end)

T.test("reports use minutes, omit empty categories and distinguish tickets from stops", function()
    local clock = {now = 0}
    local e = engine(clock)
    assert(e.start("vcpd"))
    T.equal(#assert(e.finish()).lines, 0)
    assert(e.start("vcpd"))
    for i = 1, 6 do assert(e.note(stop(i, if i <= 4 then "warning" else "citation", true))) end
    clock.now += 2700
    local r = assert(e.finish())
    reportLines(r)
    T.equal(r.seconds, 2700)
    T.equal(#r.lines, 3)
    T.equal(r.lines[1], "Time on duty: 45 min")
    T.equal(r.lines[2], "Six stops: four warnings, two tickets.")
    T.equal(r.lines[3], "You earned 42 XP this shift.")

    assert(e.start("vcpd"))
    assert(e.note(stop(7, "citation", true, false, 3)))
    assert(e.note(verdict(8, 1, {"paid", "paid", "dismissed"})))
    clock.now += 30
    r = assert(e.finish())
    reportLines(r)
    T.equal(r.lines[1], "Time on duty: under a minute")
    T.equal(r.lines[2], "One stop: one driver cited (three tickets).")
    T.equal(r.lines[3], "One case: two fines paid, one dismissal.")
end)

local function simulate(policy)
    local clock = {now = 0}
    local e = engine(clock)
    local seq, case, first, top = 0, 0, nil, nil
    local ranks = {}
    local normal = DATA.normal_shift
    for shift = 1, 100 do
        assert(e.start(if policy == "careful" then "mcso" else "vcpd"))
        for i = 1, normal.stops do
            seq += 1
            local result = if policy == "careful" and i <= 5 then "warning" else "citation"
            assert(e.note(stop(seq, result, policy ~= "careless" or i <= 2)))
        end
        for _ = 1, normal.arrests do seq += 1; assert(e.note(arrest(seq, "booked", policy == "careless"))) end
        for i = 1, normal.calls do seq += 1; assert(e.note(call(seq, "resolved", policy ~= "careless" or i == 1))) end
        -- Prior-shift arrest verdict. The all-ticket policy also creates extra
        -- supported cases, but the cap must not give incentives for ticket volume.
        if shift > 1 then
            local n = normal.verdicts + (if policy == "average" then normal.stops else 0)
            for _ = 1, n do
                seq += 1; case += 1
                assert(e.note(verdict(seq, case, {if policy == "careless" then "dismissed" else "guilty"})))
            end
        end
        clock.now += normal.seconds
        local r = assert(e.finish())
        ranks[shift] = r.rank.level
        if r.promotion then
            first = first or shift
            if r.rank.level == #DATA.ranks then top = top or shift end
        end
        if shift > 1 then T.truthy(ranks[shift] >= ranks[shift-1]) end
        if shift == 2 and policy == "careful" then T.equal(r.promotion.title, "Senior Deputy") end
        if shift == 2 and policy == "average" then T.equal(r.promotion.title, "Senior Officer") end
        if shift % 5 == 0 then T.wait(0) end
    end
    return first, top, ranks, assert(e.view()).total_xp
end

T.test("100-shift pace: first promotion 2, top 60, careful warnings keep pace with all tickets", function()
    local first, top, careful, xp = simulate("careful")
    local f2, t2, average, xp2 = simulate("average")
    local f3, t3, careless, xp3 = simulate("careless")
    T.equal(first, 2); T.equal(top, 60); T.equal(f2, 2); T.equal(t2, 60)
    T.equal(f3, 8); T.equal(t3, nil)
    T.equal(xp, 13670); T.equal(xp2, xp); T.equal(xp3, 3200)
    for i = 1, 100 do T.truthy(careful[i] >= average[i] and careful[i] >= careless[i]) end
end)

T.test("every permanent commendation is reachable exactly once", function()
    local clock = {now = 0}
    local e = engine(clock)
    local awarded, id = {}, 0
    for shift = 1, 61 do
        assert(e.start("vcpd"))
        local rows = {stop(id+1,"released",false), stop(id+2,"warning",true), arrest(id+3,"booked"),
            call(id+4,"resolved",true), call(id+5,"declined",true), chase(id+6,"called_off"),
            chase(id+7,"surrendered"), verdict(id+8,shift,{"guilty_plea","plea_deal"})}
        id += #rows
        for _, row in ipairs(rows) do assert(e.note(row)) end
        clock.now += 2700
        local r = assert(e.finish())
        for _, award in ipairs(r.commendations) do
            T.equal(awarded[award.id], nil)
            awarded[award.id] = true
        end
        if shift % 5 == 0 then T.wait(0) end
    end
    for _, award in ipairs(DATA.commendations) do T.equal(awarded[award.id], true) end
    T.equal(#assert(e.view()).commendations, #DATA.commendations)
end)

T.test("profiles pause independently and both survive a mid-shift save with a clock reset", function()
    local clock = {now = 1000}
    local e = engine(clock)
    assert(e.start("mcso")); assert(e.note(stop(1,"warning",true)))
    clock.now = 1060
    assert(e.select("sandbox")); assert(e.start("vcpd")); assert(e.note(stop(1,"citation",true)))
    clock.now = 1080
    local saved = e.save()
    T.wait(0)
    clock.now = 10
    local b = engine(clock)
    T.equal(assert(b.restore(saved)).accepted, 3)
    T.wait(0)
    T.equal(assert(b.view()).profile, "sandbox")
    clock.now = 40
    local sandbox = assert(b.finish())
    T.equal(sandbox.seconds, 50); T.equal(sandbox.counts.cited, 1); T.equal(sandbox.counts.warnings, 0)
    T.equal(sandbox.rank, nil); T.equal(sandbox.promotion, nil); T.equal(sandbox.total_xp, nil)
    assert(b.select("career"))
    T.equal(assert(b.view()).current.warnings, 1)
    local ok, status = b.note(stop(1,"warning",true))
    T.equal(ok, true); T.equal(status, "duplicate")
    clock.now = 55; assert(b.view())
    clock.now = 2; assert(b.view()) -- rebase without subtracting duty time
    clock.now = 7
    local career = assert(b.finish())
    T.equal(career.seconds, 80)
    T.equal(career.rank.title, "Deputy")
    T.equal(career.total_xp, 12)
    T.equal(assert(b.view("sandbox")).lifetime.cited, 1)
    T.equal(assert(b.view("career")).lifetime.cited, 0)
    T.equal(assert(b.view("sandbox")).total_xp, nil)
end)

T.test("damaged rows preserve good profiles, legacy R1 keeps sequences and unknown versions fail", function()
    local clock = {now = 0}
    local e = engine(clock)
    assert(e.start("vcpd")); assert(e.note(verdict(1,1,{"guilty"}))); assert(e.finish())
    assert(e.select("sandbox")); assert(e.start("vcpd")); assert(e.note(stop(1,"warning",true))); assert(e.finish())
    local saved = e.save()
    T.wait(0)
    local b = engine(clock)
    local r = assert(b.restore({saved[1], saved[2], saved[3] .. "0"}))
    T.equal(r.accepted, 2); T.equal(r.rejected[1], 3)
    T.equal(assert(b.view("career")).total_xp, 30)
    T.equal(assert(b.view("sandbox")).lifetime.warnings, 0)
    T.wait(0)
    assert(b.restore({saved[3]}))
    T.wait(0)
    T.equal(assert(b.view("sandbox")).lifetime.warnings, 1)
    local fields = string.split(saved[2], "|")
    fields[1] = "R1"
    fields[5] = string.sub(fields[5], 1, 42 * 8)
    local legacy = Codec.checked(table.concat(fields, "|", 1, 7))
    r = assert(b.restore({legacy, Codec.checked("R9|career"), "junk", [5]=saved[3], bad="bad"}))
    T.equal(r.accepted, 2); T.equal(#r.rejected, 2); T.equal(r.invalid_keys, true)
    T.wait(0)
    T.equal(assert(b.view("career")).entry_high, 1)
    assert(b.select("career"))
    local ok, dup = b.note(verdict(2,1,{"paid"}))
    T.equal(ok, true); T.equal(dup, "duplicate_case")
    T.equal(assert(b.view()).total_xp, 30)
    T.truthy(b.save()[2]:find("^R3|"))
end)

T.test("R2 restores earned XP and unfinished work without granting pending payments XP", function()
    local p = Codec.profile()
    p.xp, p.awards, p.life.shifts = 240, 1, 4
    p.agency, p.kind = "vcpd", "police"
    p.shift.stops, p.shift.warnings, p.shift.fair_stops = 2, 2, 2
    p.shift.verdicts, p.shift.verdict_charges, p.shift.paid = 1, 2, 2
    p.shift.upheld_cases, p.shift.upheld_charges = 1, 2
    p.shift.seconds, p.points.stop, p.points.verdict = 120, 24, 30
    Codec.mark(p.entries, 3); Codec.mark(p.cases, 1)
    local fields = string.split(Codec.encode("career", p), "|")
    fields[1] = "R2"
    fields[5] = string.sub(fields[5], 1, 42 * 8)
    fields[10] = string.sub(fields[10], 1, 42 * 8)
    local legacy = Codec.checked(table.concat(fields, "|", 1, 11))
    T.wait(0)
    local e = engine({now = 0})
    T.equal(assert(e.restore({legacy})).accepted, 1)
    local r = assert(e.finish())
    T.equal(r.counts.paid, 2); T.equal(r.counts.upheld_cases, 0)
    T.equal(r.total_xp, 264); T.equal(r.seconds, 120)
    T.equal(assert(e.view()).lifetime.qualified_shifts, 0)
    T.equal(assert(e.view()).commendations[1], "lfr.career.first_contact")
    assert(e.start("vcpd"))
    assert(e.note(stop(4, "warning", true)))
    assert(e.note(verdict(5, 2, {"guilty"})))
    local nextShift = assert(e.finish())
    T.equal(points(nextShift, "stop"), 6)
    T.equal(points(nextShift, "verdict"), 30)
end)

T.test("invalid R3 window counters are rejected even with a valid checksum", function()
    local e = engine({now = 0})
    assert(e.start("vcpd")); assert(e.note(stop(1, "warning", true)))
    local p = Codec.profile()
    p.window.seconds = DATA.reward_window_seconds
    local badTime = Codec.encode("career", p)
    p.window.seconds = 0
    p.window.verdict = #DATA.rewards.verdict + 1
    local badCount = Codec.encode("career", p)
    T.wait(0)
    local r = assert(e.restore({badTime, badCount}))
    T.equal(r.accepted, 0); T.equal(#r.rejected, 2)
    T.equal(assert(e.finish()).xp, 12)
end)

T.test("maximum fixed-width profile rows stay within the full save budget", function()
    local profile = Codec.profile()
    profile.xp = Codec.MAX
    profile.awards = 2 ^ #DATA.commendations - 1
    profile.agency = string.rep("a",32); profile.kind = "sheriff"
    for _, key in ipairs(DATA.metrics) do profile.life[key] = Codec.MAX; profile.shift[key] = Codec.MAX end
    profile.shift.shifts, profile.shift.qualified_shifts = 0, 0
    profile.window.seconds = DATA.reward_window_seconds - 1
    for _, key in ipairs({"stop", "arrest", "call", "chase", "verdict"}) do profile.window[key] = #DATA.rewards[key] end
    for _, key in ipairs(Codec.pointKeys) do
        if key == "penalty" then profile.points[key] = DATA.rewards.penalty_cap
        else for _, v in ipairs(DATA.rewards[key]) do profile.points[key] += v end end
    end
    for index, w in ipairs({profile.entries, profile.cases}) do
        local size = #w.words * 32
        local limit = if index == 1 then Codec.MAX else Codec.MAX - 1
        for i = limit - size + 1, limit do
            Codec.mark(w, i)
            if i % 32 == 0 then T.wait(0) end
        end
    end
    T.wait(0)
    local career = Codec.encode("career", profile)
    profile.xp = 0
    local sandbox = Codec.encode("sandbox", profile)
    local rows = {Codec.selection("sandbox"), career, sandbox}
    local bytes = #career + #sandbox + #rows[1] + 10 -- JSON array overhead
    -- Use the maximum decimal checksum length for every row.
    local bound = bytes
    for _, row in ipairs(rows) do bound += 10 - #(assert(string.match(row, "%d+$"))) end
    T.equal(bound, 2570)
    T.truthy(bound < 3000)
    local b = engine({now=0})
    T.equal(assert(b.restore(rows)).accepted, 3)
    T.wait(0)
    T.truthy(same(b.save(), rows))
end)

T.test("sequence windows retain exact boundaries and never reopen an evicted ID", function()
    local p = Codec.profile()
    for _, w in ipairs({p.entries, p.cases}) do
        local width = #w.words * 32
        Codec.mark(w, 1)
        Codec.mark(w, 31)
        Codec.mark(w, 32)
        Codec.mark(w, width)
        T.equal(Codec.seen(w, 1), "duplicate")
        T.equal(Codec.seen(w, 31), "duplicate")
        T.equal(Codec.seen(w, 32), "duplicate")
        T.equal(Codec.seen(w, 33), "new")
        Codec.mark(w, width + 1)
        T.equal(Codec.seen(w, 1), "stale")
        T.equal(Codec.seen(w, width + 1), "duplicate")
        T.equal(Codec.seen(w, 31), "duplicate")
        Codec.mark(w, width * 3)
        T.equal(Codec.seen(w, width + 1), "stale")
        T.equal(Codec.seen(w, width * 3 - 1), "new")
        T.wait(0)
    end
    local row = Codec.encode("career", p)
    T.wait(0)
    local name, decoded = Codec.decode(row)
    T.equal(name, "career")
    T.equal(Codec.seen(decoded.entries, 1536), "duplicate")
    T.equal(Codec.seen(decoded.cases, 3072), "duplicate")
    T.equal(Codec.seen(decoded.cases, 2048), "stale")
    T.wait(0)
    local empty = string.split(Codec.encode("career", Codec.profile()), "|")
    empty[6] = "00000000" .. "00000001" .. string.rep("00000000", Codec.ENTRY_WORDS - 1)
    T.equal(Codec.decode(Codec.checked(table.concat(empty, "|", 1, 12))), nil)
    local invalid = Codec.profile(); Codec.mark(invalid.cases, Codec.MAX)
    T.equal(Codec.decode(Codec.encode("career", invalid)), nil)
    T.wait(0)
    local rows = {[16] = row}
    for i = 17, 100 do rows[i] = "ignored" end
    local e = engine({now=0})
    local result = assert(e.restore(rows))
    T.equal(result.accepted, 1); T.equal(result.invalid_keys, true)
    T.equal(assert(e.view()).case_high, 3072)
end)
