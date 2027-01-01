--!strict
-- The host here is just a table of observations and a ledger of requested actions.
-- No elapsed wall time, actors, storage or weapon tasks are needed.
local T = require("vise_test")
local Armed = require("lfr/armed/armed")
local Data = require("lfr/armed/data")
local limits = Data.limits
local SHOTS, ROBBERY = "lfr.armed.shots_fired", "lfr.armed.store_robbery"
local KNIFE, HOSTAGE = "lfr.armed.knife", "lfr.armed.hostage"
local calls = {SHOTS, ROBBERY, KNIFE, HOSTAGE}
local choices = {"order_drop_weapon", "order_hands_up", "talk", "calm", "offer_deal", "ask_witness", "wait_for_backup", "order_assault"}
local actions = {"stand", "threaten", "aim", "shoot", "stop_shooting", "take_cover", "run", "run_to_car",
    "hide", "drop_weapon", "hands_up", "kneel", "hold_hostage", "release_hostage", "say", "remove", "release"}
local choiceSet: {[string]: boolean} = {}
local actionSet: {[string]: boolean} = {}
for _, id in choices do choiceSet[id] = true end
for _, id in actions do actionSet[id] = true end

local function seeded(seed: number): () -> number
    return function()
        seed = seed * 16807 % 2147483647
        return (seed - 1) / 2147483646
    end
end

local function version(call: string, mode: string): string
    for _, v in Data.calls[call].versions do
        if v.mode == mode then return v.id end
    end
    error("missing version for " .. mode)
end

local function facts(call: string, variant: string?): any
    return {place = Data.calls[call].places[1], capacity = 7, backup = 0, car = true,
        hostage_unlocked = true, version = variant}
end

-- Deliberately dynamic at the host boundary. Some tests send malformed rows.
type Run = {
    now: number, case: any, cast: {any}, frame: any, first: string,
    byId: {[string]: any}, made: {[string]: boolean}, cleaned: {[string]: boolean},
    bursts: {[string]: number}, spent: {[string]: number}, firing: {[string]: number},
    seen: {[string]: boolean}, lastSign: {[string]: number}, ticks: number,
}

local function start(call: string, variant: string?, roll: any, capacity: number?): Run
    T.wait(0)
    local r: Run = {
        now = 0, case = nil, cast = {}, first = "", byId = {}, made = {}, cleaned = {},
        bursts = {}, spent = {}, firing = {}, seen = {}, lastSign = {}, ticks = 0,
        frame = {arrived = true, backup = 0, officer_down = false, people = {},
            player = {alive = true, left = false, on_duty = true, gun_drawn = false,
                shooting = false, cover = false, arrival_speed = 0, siren = false}},
    }
    local random = if type(roll) == "function" then roll else function() return roll end
    local engine = Armed.new(function() return r.now end, random)
    local f = facts(call, variant)
    f.capacity = capacity or 7
    local c, why = engine.begin(call, f)
    assert(c, why)
    r.case, r.cast = c, c.cast()
    local suspects, others = 0, 0
    for _, p in r.cast do
        assert(type(p.id) == "string" and not r.byId[p.id])
        assert(p.adult == true and p.temper == nil and p.plan == nil)
        r.byId[p.id] = p
        if p.role == "suspect" then suspects += 1 else others += 1 end
        r.frame.people[p.id] = {exists = true, alive = true, down = false, distance = 8,
            sees_player = true, in_car = false, cuffed = false, shooting = false, visible = true,
            weapon_visible = p.weapon ~= "none"}
    end
    r.first = r.cast[1].id
    assert(suspects <= 4 and others <= 3 and #r.cast > 0 and #r.cast <= f.capacity)
    return r
end

local function find(out: {any}, kind: string, id: string?): any
    for _, a in out do
        if a.kind == kind and (id == nil or a.person_id == id) then return a end
    end
    return nil
end

local function checkActions(r: Run, out: {any})
    local givingUp: {[string]: boolean}, attacking: {[string]: boolean} = {}, {}
    for _, a in out do
        local kind, id = a.kind, a.person_id
        assert(actionSet[kind], "unknown action " .. tostring(kind))
        r.seen[kind] = true
        assert(a.temper == nil and a.plan == nil and a.version == nil and a.role == nil)
        if kind == "say" then
            assert(type(a.text) == "string" and #a.text > 0)
            assert(not string.find(a.text, "[:{}]"), a.text)
        end
        if id == nil then
            assert(kind == "say")
            continue
        end
        assert(r.byId[id], "action for an unknown person")
        assert(not r.cleaned[id], "work requested after cleanup")
        local row, actor = r.frame.people[id], r.byId[id]
        if kind == "remove" or kind == "release" then
            assert(r.made[id], "cleanup of an actor that was never made")
            r.cleaned[id], r.firing[id] = true, nil
        elseif kind == "hold_hostage" or kind == "release_hostage" then
            assert(actor.role == "suspect" and r.byId[a.partner_id].role == "hostage")
        elseif kind == "stop_shooting" then
            r.firing[id] = nil
        elseif kind == "say" and a.speaker == "sign" then
            r.lastSign[id] = r.now
        elseif kind == "hands_up" or kind == "kneel" or kind == "drop_weapon" then
            givingUp[id] = true
        elseif kind == "aim" or kind == "shoot" or kind == "threaten" then
            assert(actor.role == "suspect" and row.alive and row.exists and not row.down and not row.cuffed)
            assert(a.target_id == nil or a.target_id == "player" or a.target_id == "officer")
            attacking[id] = true
            if kind == "aim" or kind == "shoot" then
                assert(actor.weapon == "handgun" or actor.weapon == "long_gun")
                if a.target_id == "officer" then
                    assert(row.sees_officer and not r.frame.officer_down)
                else
                    assert(row.sees_player and not r.frame.player.down and r.frame.player.alive)
                end
            end
            if kind == "shoot" then
                local duration = a.duration
                assert(type(duration) == "number" and duration > 0 and duration <= limits.burst_s)
                assert(r.firing[id] == nil or r.firing[id] <= r.now)
                r.firing[id] = r.now + duration
                r.bursts[id] = (r.bursts[id] or 0) + 1
                r.spent[id] = (r.spent[id] or 0) + duration
                assert(r.bursts[id] <= limits.max_bursts and r.spent[id] <= limits.max_fire_s + 0.00001)
                local active = 0
                for _, untilTime in r.firing do
                    if untilTime > r.now then active += 1 end
                end
                assert(active <= 2, "more than two live shooting orders")
            end
        end
    end
    for id in givingUp do assert(not attacking[id], "simultaneous surrender and attack") end
end

local function step(r: Run, dt: number): {any}
    r.now += dt
    r.ticks += 1
    if r.ticks % 6 == 0 then T.wait(0) end
    for id, person in r.frame.people do
        if person.exists then r.made[id] = true end
    end
    local out = r.case.tick(r.frame)
    checkActions(r, out)
    return out
end

local function reply(r: Run, a: any, what: string): boolean
    local accepted = r.case.report(a.person_id, a.token, what)
    if accepted then
        assert(not r.case.report(a.person_id, a.token, what), "duplicate report")
        assert(not r.case.report(a.person_id, a.token, "dead"), "stale token changed a result")
    end
    return accepted
end

local function acknowledge(r: Run, out: {any})
    for _, a in out do
        if a.person_id and a.kind ~= "remove" and a.kind ~= "release" then
            reply(r, a, "done")
        end
    end
end

local function finish(r: Run): any
    local result = r.case.result()
    assert(result and type(result.outcome) == "string" and #result.people == #r.cast, "missing result")
    assert(result.points == nil and result.verdict == nil and result.charges == nil)
    local ids: {[string]: boolean} = {}
    for _, person in result.people do
        assert(r.byId[person.id] and not ids[person.id])
        ids[person.id] = true
        assert(person.temper == nil and person.charges == nil)
        local last = -1
        for _, conduct in person.conduct do
            assert(type(conduct.kind) == "string" and conduct.at >= 0 and conduct.at >= last)
            assert(conduct.offense_id == nil and conduct.conviction == nil)
            last = conduct.at
        end
    end
    for id in r.made do assert(r.cleaned[id], "no cleanup for " .. id) end
    assert(next(r.firing) == nil)
    assert(#r.case.tick(r.frame) == 0 and #r.case.close() == 0)
    return result
end

local function drain(r: Run): any
    if r.case.result() == nil then step(r, limits.case_s + 1) end
    return finish(r)
end

local function outcome(result: any, id: string): any
    for _, p in result.people do if p.id == id then return p end end
    error("missing person " .. id)
end

local function conduct(result: any, id: string, kind: string): any
    for _, row in outcome(result, id).conduct do
        if row.kind == kind then return row end
    end
    return nil
end

local function interrupt(r: Run, how: string)
    if how == "left" then r.frame.player.left = true
    elseif how == "death" then r.frame.player.alive = false
    elseif how == "off_duty" then r.frame.player.on_duty = false
    else error("unknown interruption") end
    step(r, 0.1)
    T.equal(finish(r).outcome, how)
end

T.test("armed: refuse invalid facts, bad sources, locked hostages and places outside the call", function()
    T.wait(0)
    local e = Armed.new(function() return 0 end, seeded(11))
    local function refused(call: string, f: any)
        local c, why = e.begin(call, f)
        T.equal(c, nil)
        T.truthy(type(why) == "string" and #why > 0)
    end
    for _, bad in {false, "bad", {}, {capacity = 2}} do refused(ROBBERY, bad) end
    refused("lfr.armed.unknown", facts(KNIFE))
    for key, values in {place = {"bar", 0, "unknown"}, capacity = {-1, 0, 1, 1.1, 0 / 0, math.huge, "3"},
        backup = {-1, 0.1, 0 / 0, math.huge, "1"}, car = {0}, version = {"fake", false}} do
        for _, value in values do
            local f = facts(ROBBERY)
            f[key] = value
            refused(ROBBERY, f)
        end
    end
    for _, lock in {false, "yes", 1} do
        local f = facts(HOSTAGE)
        f.hostage_unlocked = lock
        refused(HOSTAGE, f)
    end
    local f = facts(HOSTAGE)
    f.hostage_unlocked = nil
    refused(HOSTAGE, f)
    f = facts(HOSTAGE)
    f.capacity = 1
    refused(HOSTAGE, f)
    for _, value in {math.huge, 0 / 0, -1} do
        local bad = Armed.new(function() return value end, seeded(3))
        T.equal(bad.begin(KNIFE, facts(KNIFE)), nil)
    end
end)

T.test("armed: all versions trim only optional people and keep the assigned cast private", function()
    for _, call in calls do
        local minimum = if call == ROBBERY or call == HOSTAGE then 2 else 1
        for _, v in Data.calls[call].versions do
            for n = minimum, 7 do
                local r = start(call, v.id, 0.4, n)
                T.equal(#r.cast, math.min(n, #v.people))
                for i, p in r.cast do
                    T.equal(p.role, v.people[i].role)
                    T.equal(p.weapon, v.people[i].weapon)
                end
                local second = r.case.cast()
                T.equal(second, r.cast)
                if not table.isfrozen(second[1]) then second[1].role = "changed" end
                T.equal(r.case.cast()[1].role, v.people[1].role)
                T.equal(#r.case.choices(r.first), 0)
                for _, choice in choices do T.equal(r.case.choose(r.first, choice), false) end
                checkActions(r, r.case.close())
                finish(r)
            end
        end
    end
end)

T.test("armed: every version ends on custody, death, escape, timeout and all three player exits", function()
    for _, call in calls do
        for _, v in Data.calls[call].versions do
            for _, how in {"cuffed", "dead", "escaped", "timeout", "left", "death", "off_duty"} do
                local r = start(call, v.id, 0.32)
                local out = step(r, 0)
                if how == "left" or how == "death" or how == "off_duty" then
                    interrupt(r, how)
                elseif how == "timeout" or v.mode == "fireworks" then
                    local result = drain(r)
                    T.equal(result.outcome, if v.mode == "fireworks" then "harmless" else "timeout")
                    if v.mode == "fireworks" then
                        for _, p in result.people do
                            T.equal(p.status, "never_threat")
                            T.equal(#p.conduct, 0)
                        end
                    end
                else
                    for _, p in r.cast do
                        if p.role ~= "suspect" then continue end
                        local row = r.frame.people[p.id]
                        if how == "dead" then row.alive = false
                        elseif how == "cuffed" then row.cuffed = true
                        else
                            local escaped = false
                            for _, a in out do
                                if a.person_id == p.id and reply(r, a, "escaped") then escaped = true; break end
                            end
                            assert(escaped, "no action to report escape for " .. v.id)
                        end
                    end
                    step(r, 0.1)
                    local result = finish(r)
                    T.equal(result.outcome, how)
                    for _, p in r.cast do
                        if p.role == "suspect" then T.equal(outcome(result, p.id).status, how) end
                    end
                end
            end
        end
    end
end)

T.test("armed: without a car no robbery asks anyone to use one", function()
    local now = 0
    local e = Armed.new(function() return now end, seeded(2759))
    for _ = 1, 15 do
        T.wait(0)
        local f = facts(ROBBERY)
        f.car = false
        local c = assert(e.begin(ROBBERY, f))
        local frame: any = {arrived = true, player = {alive = true, left = false, on_duty = true, gun_drawn = false,
            shooting = false, cover = false, arrival_speed = 0, siren = false}, people = {}}
        for _, p in c.cast() do
            frame.people[p.id] = {exists = true, alive = true, down = false, distance = 10,
                sees_player = true, in_car = false, cuffed = false, shooting = false, visible = true}
        end
        for i = 1, 50 do
            if i % 5 == 0 then T.wait(0) end
            now += 4
            local out = c.tick(frame)
            assert(not find(out, "run_to_car"))
            if c.result() ~= nil then break end
        end
        T.truthy(c.result())
    end
end)

T.test("armed: only created actors receive cleanup even across a death or an incomplete arrival", function()
    local r = start(ROBBERY, version(ROBBERY, "car"), 0.5)
    r.frame.arrived, r.frame.people = false, {}
    step(r, 0)
    interrupt(r, "off_duty")
    T.equal(next(r.cleaned), nil)
    local s = start(ROBBERY, version(ROBBERY, "car"), 0.5)
    local missing = s.cast[2].id
    s.frame.people[missing].exists = false
    step(s, 0)
    interrupt(s, "death")
    T.equal(s.cleaned[missing], nil)
end)

T.test("armed: duplicate, cross-person, malformed and late reports leave fresh work intact", function()
    local r = start(SHOTS, version(SHOTS, "gunfire"), 0.999)
    local first = assert(find(step(r, 0), "stand", r.first))
    local c = r.case
    T.equal(c.report("unknown", first.token, "done"), false)
    T.equal(c.report(r.cast[2].id, first.token, "dead"), false)
    T.equal(c.report(r.first, first.token, "unknown"), false)
    for _, token in {-1, 0 / 0, math.huge, "1", first.token + 1000} do
        T.equal(c.report(r.first, token, "done"), false)
    end
    T.truthy(reply(r, first, "done"))
    local nextAction, last = nil, nil
    for i = 1, 35 do
        local out = step(r, 1)
        for _, a in out do
            if a.kind == "aim" then T.truthy(reply(r, a, "done")) end
            if a.person_id == r.first and not nextAction then nextAction = a end
            if a.person_id == r.first and a.kind == "shoot" then last = a end
        end
        if last then break end
    end
    assert(nextAction and last)
    T.equal(c.report(r.first, nextAction.token, "dead"), false)
    T.truthy(reply(r, last, "done"))
    drain(r)
    T.equal(c.report(r.first, first.token, "done"), false)
    T.equal(c.report(r.first, last.token, "escaped"), false)
end)

T.test("armed: elapsed clocks, malformed telemetry and stale controls close safely", function()
    local badFrames: {any} = {
        function(r: Run) r.frame.people[r.first].distance = 0 / 0 end,
        function(r: Run) r.frame.people[r.first].distance = -10 end,
        function(r: Run) r.frame.people[r.first].shooting = 1 end,
        function(r: Run) r.frame.people[r.first].visible = "yes" end,
        function(r: Run) r.frame.people[r.first] = nil end,
        function(r: Run) r.frame.people.wrong = {} end,
        function(r: Run) r.frame.player.arrival_speed = math.huge end,
        function(r: Run) r.frame.player.aiming_at = "stranger" end,
        function(r: Run) r.frame.player.shots = {"stranger"} end,
        function(r: Run) r.frame.player.shots = table.create(65, r.first) end,
        function(r: Run) r.frame.backup = -1 end,
        function(r: Run) r.now = 1 end,
        function(r: Run) r.now = math.huge end,
        function(r: Run) r.now = 0 / 0 end,
    }
    for _, damage in badFrames do
        local r = start(KNIFE, version(KNIFE, "knife"), 0.2)
        step(r, 3)
        damage(r)
        local out = r.case.tick(r.frame)
        checkActions(r, out)
        finish(r)
        for _, choice in choices do T.equal(r.case.choose(r.first, choice), false) end
        T.equal(#r.case.choices(r.first), 0)
    end
end)

-- A deterministic approach to a state. Replaying from the beginning gives each
-- interruption an independent, genuinely reachable state and fresh action tokens.
type Path = {call: string, mode: string, roll: number, setup: string?}
local paths: {Path} = {
    {call = SHOTS, mode = "dispute", roll = 0.999},
    {call = SHOTS, mode = "dispute", roll = 0.999, setup = "blocked"},
    {call = SHOTS, mode = "dispute", roll = 0},
    {call = SHOTS, mode = "dispute", roll = 0.82},
    {call = SHOTS, mode = "dispute", roll = 0.65},
    {call = ROBBERY, mode = "foot", roll = 0.4},
    {call = ROBBERY, mode = "car", roll = 0.5},
    {call = HOSTAGE, mode = "hostage", roll = 0.8},
    {call = KNIFE, mode = "knife", roll = 0.5, setup = "down"},
    {call = KNIFE, mode = "knife", roll = 0.5, setup = "waiting"},
}

local function openPath(path: Path): Run
    local r = start(path.call, version(path.call, path.mode), path.roll)
    if path.setup == "blocked" then r.frame.people[r.first].sees_player = false end
    if path.setup == "waiting" then r.frame.arrived = false end
    return r
end

local function advance(r: Run, path: Path, index: number): {any}
    if path.setup == "down" and index == 2 then r.frame.people[r.first].down = true end
    return step(r, if index == 1 then 0 else 1)
end

type Trace = {path: Path, index: number, id: string}
local function replay(trace: Trace): (Run, {any})
    local r, out = openPath(trace.path), {}
    for i = 1, trace.index do
        out = advance(r, trace.path, i)
        if i < trace.index then acknowledge(r, out) end
    end
    return r, out
end

local function discover(): ({[string]: Trace}, {[string]: Trace})
    local states, work = {}, {}
    for _, path in paths do
        local r = openPath(path)
        for index = 1, 70 do
            local out = advance(r, path, index)
            if r.case.result() then break end
            for _, p in r.cast do
                local state = r.case.status(p.id)
                if state and not states[state] then states[state] = {path = path, index = index, id = p.id} end
            end
            for _, a in out do
                if a.person_id and not work[a.kind] then work[a.kind] = {path = path, index = index, id = a.person_id} end
            end
            acknowledge(r, out)
        end
        drain(r)
    end
    return states, work
end

T.test("armed: only the reviewed running variants can taunt after flight begins", function()
    -- Pin the reviewed catalog slots. A translation or reorder needs review.
    T.equal(Data.tempers.guarded.lines.running[4], "Think you can catch me?")
    T.equal(Data.tempers.volatile.lines.running[4], "You'll have to catch me!")
    for _, scene in {
        {name = "counter", group = "guarded", base = 45},
        {name = "getaway", group = "volatile", base = 15},
        {name = "doorway", group = "uneasy", base = 15},
    } do
        local lines = Data.tempers[scene.group].lines.running
        for index, caption in lines do
            -- The cue before the decision consumes one line from the same offset.
            local offset = scene.base + (index - 2) % #lines
            local r = start(ROBBERY, scene.name, (offset + 0.25) / 120, 2)
            local out = step(r, 0)
            acknowledge(r, out)
            if scene.name == "counter" then
                out = step(r, limits.decision_s)
                acknowledge(r, out)
            end
            local sign = assert(find(out, "say", r.first))
            T.equal(sign.speaker, "sign")
            T.equal(sign.reply, nil)
            local _, by = r.case.status(r.first)
            local run = step(r, by - r.now)
            T.truthy(find(run, if scene.name == "getaway" then "run_to_car" else "run", r.first))
            local line = assert(find(run, "say", r.first))
            T.equal(line.text, caption)
            T.equal(line.reply, if scene.group ~= "uneasy" and index == 4 then "taunt" else nil)
            drain(r)
        end
    end
end)

T.test("armed: a visible runner stays in play, with real loss of sight and the case deadline still decisive", function()
    local trace = assert(discover().running)
    for _, ending in { "lost", "time" } do
        local r, out = replay(trace)
        acknowledge(r, out)
        local id = trace.id
        local row = r.frame.people[id]
        row.visible, row.distance, row.in_car = true, 14, false
        local _, due = r.case.status(id)
        assert(due)
        step(r, due - r.now + 0.1)
        local phase, extended = r.case.status(id)
        T.equal(phase, "running")
        assert(extended and extended > due and extended <= limits.case_s)
        if ending == "lost" then
            row.visible = false
            step(r, extended - r.now + 0.1)
            T.equal(outcome(drain(r), id).status, "escaped")
        else
            step(r, limits.case_s + 1)
            T.truthy(r.case.result())
            finish(r)
        end
    end
end)

T.test("armed: every live state handles a disappearance, all exits and its individual deadline", function()
    local states = discover()
    for _, state in {"waiting", "ready", "sign", "threatening", "aiming", "shooting", "pause", "cover",
        "running", "car", "hiding", "complying", "surrendered", "holding", "releasing", "down", "safe"} do
        local trace = assert(states[state], "could not reach " .. state)
        for _, change in {"gone", "left", "death", "off_duty", "timeout"} do
            local r = replay(trace)
            local id = trace.id
            local before, deadline = r.case.status(id)
            T.equal(before, state)
            if change == "gone" then
                r.frame.people[id].exists = false
                local out = step(r, 0.25)
                T.equal(find(out, "shoot", id), nil)
                T.equal(find(out, "aim", id), nil)
                drain(r)
            elseif change == "timeout" then
                assert(type(deadline) == "number" and deadline >= r.now and deadline <= limits.case_s,
                    "missing or unbounded deadline for " .. state)
                step(r, deadline - r.now + 0.01)
                if not r.case.result() then
                    local nextState, nextDeadline = r.case.status(id)
                    assert(nextState ~= before or (nextDeadline and nextDeadline > deadline), "stuck in " .. state)
                end
                drain(r)
            else
                interrupt(r, change)
            end
        end
    end
end)

T.test("armed: every person action tolerates a failed request and stale retries", function()
    local _, work = discover()
    for _, kind in actions do
        if kind == "release" or kind == "remove" then continue end
        local trace = assert(work[kind], "missing action " .. kind)
        for _, what in {"failed", "no_path", "no_cover"} do
            local r, out = replay(trace)
            local a = assert(find(out, kind, trace.id))
            local accepted = reply(r, a, what)
            if what == "failed" then assert(accepted, "not reportable " .. kind) end
            local after = step(r, 0.1)
            if accepted then T.equal(r.case.report(trace.id, a.token, "done"), false) end
            for _, pending in after do
                if pending.person_id then reply(r, pending, "failed") end
            end
            drain(r)
        end
    end
end)

T.test("armed: speech and signs identify a cue without revealing a temper, outcome or hidden assignment", function()
    local draws = 0
    local function chooseNumber(): number draws += 1; return 0.999 end
    local r = start(SHOTS, version(SHOTS, "dispute"), chooseNumber)
    local atBegin = draws
    r.frame.arrived = false
    local travelling = r.frame.people
    r.frame.people = {}
    step(r, 0)
    local update = step(r, 7)
    for _, a in update do T.equal(a.kind, "say") end
    r.frame.arrived, r.frame.people = true, travelling
    local out = step(r, 0.1)
    T.truthy(find(out, "stand", r.first))
    local stage, deadline = r.case.status(r.first)
    T.equal(stage, "ready")
    for _ = 1, 10 do
        T.equal(#step(r, 0), 0)
        T.equal(r.case.status(r.first), stage)
        r.case.choices(r.first)
    end
    out = step(r, deadline - r.now)
    T.equal(r.case.status(r.first), "sign")
    local cue = r.lastSign[r.first]
    T.equal(cue, r.now)
    local _, when = r.case.status(r.first)
    T.truthy(when - cue >= 2 and when - cue <= 5)
    T.equal(find(step(r, when - r.now - 0.01), "aim"), nil)
    T.truthy(find(step(r, when - r.now), "aim", r.first))
    T.equal(draws, atBegin)
    drain(r)
end)

T.test("armed: all choices are gated, rechecked and offered in suitable situations", function()
    local offered: {[string]: boolean} = {}
    for _, call in calls do
        for _, v in Data.calls[call].versions do
            for _, units in {0, 2} do
                for _, requested in choices do
                    local r = start(call, v.id, 0.2)
                    r.frame.backup = units
                    r.frame.player.cover = units > 0
                    step(r, 0)
                    local picked = nil
                    for _, p in r.cast do
                        local list = r.case.choices(p.id)
                        for _, option in list do
                            assert(choiceSet[option])
                            if option == "ask_witness" then assert(p.role ~= "suspect") end
                            if option == "order_assault" then assert(units > 0) end
                            if option == "offer_deal" then assert(call == HOSTAGE) end
                        end
                        if not table.find(list, requested) then
                            T.equal(r.case.choose(p.id, requested), false)
                        elseif not picked then
                            picked = p.id
                        end
                    end
                    T.equal(r.case.choose("missing", requested), false)
                    T.equal(r.case.choose(r.first, "wrong"), false)
                    if picked then
                        T.truthy(r.case.choose(picked, requested))
                        offered[requested] = true
                        T.equal(r.case.choose(picked, requested), false)
                        local out = step(r, 0.1)
                        local line = false
                        for _, a in out do
                            if a.kind == "say" and table.find(Data.officer[requested], a.text) then
                                T.equal(a.choice, requested)
                                line = true
                            end
                        end
                        assert(line, "missing officer line for " .. requested)
                    end
                    checkActions(r, r.case.close())
                    finish(r)
                end
            end
        end
    end
    for _, choice in choices do assert(offered[choice], "choice never offered " .. choice) end
end)

T.test("armed: negotiation changes the response while a stale request cannot change a cuffed person", function()
    local r = start(KNIFE, version(KNIFE, "knife"), 0)
    step(r, 0)
    T.truthy(r.case.choose(r.first, "talk"))
    r.frame.people[r.first].cuffed = true
    local out = step(r, 0.05)
    T.equal(find(out, "threaten"), nil)
    T.equal(find(out, "run"), nil)
    T.equal(outcome(finish(r), r.first).status, "cuffed")
    local s = start(KNIFE, version(KNIFE, "knife"), 0)
    step(s, 0)
    T.truthy(s.case.choose(s.first, "calm"))
    local dropped = false
    for _ = 1, 12 do
        local actionsNow = step(s, 1)
        if find(actionsNow, "drop_weapon", s.first) then
            dropped = true
            acknowledge(s, actionsNow)
            break
        end
        acknowledge(s, actionsNow)
    end
    T.truthy(dropped)
    s.frame.people[s.first].cuffed = true
    step(s, 0.1)
    T.equal(outcome(finish(s), s.first).status, "cuffed")
end)

T.test("armed: shots are recorded individually with the threat at that instant and only seen conduct survives", function()
    local r = start(ROBBERY, version(ROBBERY, "inside"), 0.9)
    local p, clerk = r.first, r.cast[2].id
    local thief, player = r.frame.people[p], r.frame.player
    step(r, 0)
    thief.visible, thief.took_property, thief.aiming = false, true, true
    player.shots = {p, clerk, "none", p}
    step(r, 0.25)
    thief.aiming, thief.visible = false, true
    player.shots, player.shooting, player.aiming_at = nil, true, p
    step(r, 0.25)
    thief.attacking = true
    step(r, 0.25)
    thief.attacking, thief.shooting = false, true
    step(r, 0.25)
    thief.shooting, thief.aiming, thief.took_property = false, true, false
    step(r, 0.25)
    thief.cuffed = true
    step(r, 0.25)
    local result = finish(r)
    local expected = {true, false, false, true, false, true, true, true, false}
    T.equal(#result.force, #expected)
    for i, flag in expected do
        local shot = result.force[i]
        T.equal(shot.threat, flag)
        T.equal(shot.person_id, if i == 2 then clerk elseif i == 3 then nil else p)
        T.equal(shot.at, if i <= 4 then 0.25 else (i - 3) / 4)
        T.equal(shot.points, nil)
        T.equal(shot.verdict, nil)
    end
    T.equal(conduct(result, p, "took_property").at, 0.5)
    T.equal(conduct(result, p, "attacked_officer").at, 0.75)
    T.equal(conduct(result, p, "fired_weapon").at, 1)
    T.equal(conduct(result, p, "aimed_at_officer").at, 1.25)
    local count = 0
    for _, entry in outcome(result, p).conduct do if entry.kind == "took_property" then count += 1 end end
    T.equal(count, 1)
    result.force[1].threat = false
    table.clear(outcome(result, p).conduct)
    local again = r.case.result()
    T.truthy(again.force[1].threat and conduct(again, p, "took_property"))
end)

T.test("armed: hidden activity and requests are not observations", function()
    local r = start(SHOTS, version(SHOTS, "dispute"), 0.999)
    local suspect = r.frame.people[r.first]
    suspect.visible = false
    suspect.aiming, suspect.threatening = true, true
    for _ = 1, 45 do
        if r.case.result() then break end
        local out = step(r, 1)
        acknowledge(r, out)
    end
    local result = drain(r)
    T.equal(#outcome(result, r.first).conduct, 0)
    T.equal(#result.force, 0)
end)

T.test("armed: one gives up while others shoot, never more than two, and no shot after loss of sight", function()
    local draw = 0
    local r = start(SHOTS, version(SHOTS, "gunfire"), function()
        draw += 1
        return if draw == 1 then 0 else 0.999
    end)
    local simultaneous, shot, sightLost = false, nil, false
    for _ = 1, 60 do
        if r.case.result() then break end
        local out = step(r, 0.5)
        if shot and not sightLost then
            T.truthy(find(out, "stop_shooting", shot))
            sightLost = true
        end
        acknowledge(r, out)
        local a = find(out, "shoot")
        if a and not shot then
            shot = a.person_id
            local state = r.case.status(r.first)
            simultaneous = state == "surrendered" or state == "complying"
            r.frame.people[shot].sees_player = false
            r.frame.people[r.first].cuffed = true
        end
        T.equal(find(out, "shoot", r.first), nil)
    end
    T.truthy(simultaneous and sightLost)
    T.equal(outcome(drain(r), r.first).status, "cuffed")
end)

T.test("armed: shooting cycles pause and expire, and nobody can aim at a downed player or officer", function()
    for _, mode in {"player", "officer", "neither"} do
        local r = start(SHOTS, version(SHOTS, "dispute"), 0.999)
        r.frame.backup = 1
        r.frame.people[r.first].sees_officer = true
        r.frame.player.down = mode ~= "player"
        r.frame.officer_down = mode ~= "officer"
        local previous, started = nil, 0
        for _ = 1, 150 do
            local out = step(r, 0.5)
            acknowledge(r, out)
            for _, a in out do
                if a.kind == "shoot" then
                    T.equal(a.target_id, mode)
                    if previous then T.truthy(r.now >= previous + limits.pause_s) end
                    previous = r.now + a.duration
                    started += 1
                end
            end
            if r.case.result() then break end
        end
        if mode == "neither" then T.equal(started, 0) else T.truthy(started > 0) end
        drain(r)
    end
end)

T.test("armed: one signed second attempt after dropping the weapon, never after cuffs", function()
    for _, cuff in {false, true} do
        local r = start(SHOTS, version(SHOTS, "dispute"), 0)
        local dropped, attempts, warning = false, 0, nil
        for _ = 1, 100 do
            if r.case.result() then break end
            local out = step(r, 0.5)
            acknowledge(r, out)
            if find(out, "drop_weapon", r.first) then
                T.equal(dropped, false)
                dropped = true
                r.frame.people[r.first].weapon_visible = false
                r.frame.people[r.first].dropped_weapon = true
            elseif dropped then
                if r.case.status(r.first) == "surrendered" and cuff then r.frame.people[r.first].cuffed = true end
                for _, a in out do
                    if a.person_id ~= r.first then continue end
                    assert(a.kind ~= "aim" and a.kind ~= "shoot")
                    if a.speaker == "sign" then warning = r.now end
                    if a.kind == "run" then
                        assert(warning and r.now - warning >= 2 and r.now - warning <= 5)
                        attempts += 1
                    end
                end
            end
        end
        T.truthy(dropped)
        T.equal(attempts, if cuff then 0 else 1)
        drain(r)
    end
end)

T.test("armed: every patience limit releases the hostage and never directs aggression at a civilian", function()
    for _, v in Data.calls[HOSTAGE].versions do
        for _, roll in {0, 0.6, 0.999} do
            local r = start(HOSTAGE, v.id, roll)
            local startOut = step(r, 0)
            T.truthy(find(startOut, "hold_hostage"))
            local before, deadline = r.case.status(r.first)
            T.equal(before, "holding")
            T.equal(deadline, v.patience_s)
            acknowledge(r, startOut)
            local releases = 0
            for _ = 1, v.patience_s + 14 do
                if r.case.result() then break end
                local out = step(r, 1)
                for _, a in out do
                    if a.kind == "release_hostage" then releases += 1 end
                    if a.kind == "shoot" or a.kind == "aim" or a.kind == "run" then T.equal(releases, 1) end
                end
                acknowledge(r, out)
            end
            T.equal(releases, 1)
            drain(r)
        end
    end
end)

T.test("armed: unconfirmed or failed hostage release cannot lead to a follow-up attack", function()
    for _, mode in {"failed", "silent"} do
        local r = start(HOSTAGE, version(HOSTAGE, "hostage"), 0.999)
        local release = nil
        for i = 1, 75 do
            local out = step(r, if i == 1 then 0 else 1)
            assert(not find(out, "shoot") and not find(out, "aim") and not find(out, "run"))
            release = find(out, "release_hostage")
            if release then break end
            acknowledge(r, out)
        end
        assert(release)
        T.equal(r.case.status(r.first), "releasing")
        if mode == "failed" then T.truthy(reply(r, release, mode)) end
        local out = step(r, limits.report_s + 0.1)
        T.equal(find(out, "aim"), nil)
        T.equal(find(out, "shoot"), nil)
        T.equal(find(out, "run"), nil)
        T.equal(r.case.report(r.first, release.token, "done"), false)
        T.equal(outcome(finish(r), r.first).status, "unresolved")
    end
end)

T.test("armed: closing immediately after a custody or medical report honors the transfer", function()
    for _, report in {"cuffed", "dead", "down"} do
        local r = start(KNIFE, version(KNIFE, "knife"), 0.999)
        local a = assert(find(step(r, 0), "stand", r.first))
        T.truthy(reply(r, a, report))
        local out = r.case.close()
        checkActions(r, out)
        T.truthy(find(out, "release", r.first))
        T.equal(find(out, "remove", r.first), nil)
        local person = outcome(finish(r), r.first)
        if report ~= "down" then T.equal(person.status, report) end
    end
end)

T.test("armed: witnesses describe the actual cast, confirmed departure and harmless explanation", function()
    local function answer(r: Run, id: string): string
        assert(r.case.choose(id, "ask_witness"))
        local response = find(step(r, 0.1), "say", id)
        assert(response and response.speaker == "person")
        return response.text
    end
    local function includes(text: string, candidates: {string}): boolean
        for _, line in candidates do if string.find(text, line, 1, true) then return true end end
        return false
    end
    for _, n in {2, 4} do
        local r = start(ROBBERY, version(ROBBERY, "car"), 0.4, n)
        step(r, 0)
        local clerk = r.cast[2].id
        local before = answer(r, clerk)
        T.truthy(string.find(before, tostring(n - 1), 1, true))
        T.truthy(includes(before, Data.witness_facts.armed))
        T.equal(includes(before, Data.directions), false)
        local _, deadline = r.case.status(r.first)
        local run = assert(find(step(r, deadline - r.now), "run_to_car", r.first))
        T.truthy(reply(r, run, "done"))
        local after = answer(r, clerk)
        T.truthy(string.find(after, run.direction, 1, true))
        drain(r)
    end
    local fireworks = start(SHOTS, version(SHOTS, "fireworks"), 0.8, 1)
    step(fireworks, 0)
    local text = answer(fireworks, fireworks.first)
    T.truthy(includes(text, Data.witness_facts.harmless))
    T.equal(includes(text, Data.witness_facts.armed), false)
    T.equal(finish(fireworks).outcome, "harmless")
end)

T.test("armed: frozen clock and invalid randomness cannot prolong a call", function()
    T.wait(0)
    for _, n in {1, -1, 0 / 0, math.huge, "1"} do
        local e = Armed.new(function() return 1 end, function() return n :: any end)
        local c, reason = e.begin(SHOTS, facts(SHOTS))
        T.equal(c, nil)
        T.equal(reason, "invalid_random")
    end
    local r = start(KNIFE, version(KNIFE, "knife"), 0)
    for _ = 1, 605 do
        step(r, 0)
        if r.case.result() then break end
    end
    T.equal(finish(r).outcome, "stalled_clock")
end)

T.test("armed: a player's choices respond to distance, pressure, backup and repetition without another draw", function()
    local Intent = require("lfr/armed/intent")
    local r = start(SHOTS, version(SHOTS, "dispute"), 0.1)
    local f = facts(SHOTS, version(SHOTS, "dispute"))
    local plan = assert(Intent.plan(SHOTS, f, seeded(8)))
    local suspect, frame = plan.cast[1], r.frame
    local origin = frame.people[r.first]
    for _, change in {"distance", "gun_drawn", "aim", "siren", "backup", "speed", "previous", "cover"} do
        T.wait(0)
        local different = 0
        for i = 1, 100 do
            suspect.rolls[1] = (i - 0.5) / 100
            local normal = Intent.decide(suspect, 1, frame, 0, "order_drop_weapon", 0, false, true)
            local units, attempts = 0, 0
            if change == "distance" then origin.distance = 1
            elseif change == "gun_drawn" then frame.player.gun_drawn = true
            elseif change == "aim" then frame.player.aiming_at = r.first
            elseif change == "siren" then frame.player.siren = true
            elseif change == "backup" then units = 2
            elseif change == "speed" then frame.player.arrival_speed = 24
            elseif change == "previous" then attempts = 2
            else frame.player.cover = true end
            if normal ~= Intent.decide(suspect, 1, frame, units, "order_drop_weapon", attempts, false, true) then
                different += 1
            end
            origin.distance = 8
            frame.player.gun_drawn, frame.player.aiming_at, frame.player.siren = false, nil, false
            frame.player.arrival_speed, frame.player.cover = 0, false
        end
        assert(different > 0, "no effect from " .. change)
    end
    checkActions(r, r.case.close())
    finish(r)
end)

T.test("armed: a thousand independent seeded scenes never hang, overrun shooting limits or leak anyone", function()
    -- A longer surrender in one run must not change all the later scenarios.
    local scenes = seeded(72981)
    local combinations: {[string]: boolean} = {}
    local rounds, forceCount, failures, noReports = 0, 0, 0, 0
    local replies = {"done", "done", "done", "failed", "no_path", "no_cover", "down", "cuffed", "gone", "dead", "escaped"}
    for run = 1, 1000 do
        local random = seeded(1 + math.floor(scenes() * 2147483646))
        local call = calls[1 + math.floor(random() * #calls)]
        local versions = Data.calls[call].versions
        local v = versions[1 + math.floor(random() * #versions)]
        local minimum = if call == ROBBERY or call == HOSTAGE then 2 else 1
        local capacity = minimum + math.floor(random() * (8 - minimum))
        local r = start(call, v.id, seeded(1009 * run + 47), capacity)
        local f, player = r.frame, r.frame.player
        combinations[call .. "." .. v.id] = true
        local silent = run % 4 == 0
        if silent then noReports += 1 end
        local expectedShots = 0
        for turn = 1, 95 do
            local dt = if turn == 1 then 0 else 1 + math.floor(random() * 5)
            f.backup = math.floor(random() * 3)
            f.officer_down = random() < 0.1
            player.cover, player.gun_drawn = random() < 0.5, random() < 0.6
            player.siren, player.arrival_speed = random() < 0.25, random() * 28
            player.aiming_at = if player.gun_drawn then r.cast[1 + math.floor(random() * #r.cast)].id else nil
            player.shooting = player.gun_drawn and random() < 0.2
            player.down = random() < 0.04
            for id, row in f.people do
                row.distance, row.visible = random() * 38, random() < 0.7
                row.sees_player, row.sees_officer = random() < 0.8, f.backup > 0 and random() < 0.5
                -- Like the two hosts: some runs have direct animation readback,
                -- others depend on a timely acknowledgement of the aim order.
                if run % 3 == 0 then
                    row.aiming = r.case.status(id) == "aiming" and row.weapon_visible and row.alive and row.exists and not row.down
                end
                row.shooting = r.firing[id] ~= nil and r.firing[id] > r.now + dt and row.exists and row.alive and not row.down
                if turn >= 2 and not silent then
                    local loss = random()
                    if loss < 0.01 then row.exists = false
                    elseif loss < 0.02 then row.alive = false
                    elseif loss < 0.03 then row.down = true
                    elseif loss < 0.05 and r.byId[id].role == "suspect" then row.cuffed = true end
                end
            end
            if turn == 6 and not silent then
                if run % 17 == 0 then player.left = true
                elseif run % 19 == 0 then player.alive = false
                elseif run % 23 == 0 then player.on_duty = false end
            end
            if player.shooting then expectedShots += 1 end
            local out = step(r, dt)
            if r.case.result() then break end
            assert(r.now < limits.case_s, "overdue scene in run " .. run)
            if not silent then
                for _, a in out do
                    if not a.person_id or random() < 0.18 then continue end
                    local response = replies[1 + math.floor(random() * #replies)]
                    if reply(r, a, response) then
                        local row = f.people[a.person_id]
                        if response == "failed" or response == "no_path" or response == "no_cover" then failures += 1
                        elseif response == "down" then row.down = true
                        elseif response == "dead" then row.alive = false
                        elseif response == "gone" or response == "escaped" then row.exists = false
                        elseif response == "cuffed" then row.cuffed = true
                        elseif response == "done" and a.kind == "drop_weapon" then
                            row.weapon_visible, row.dropped_weapon = false, true
                        elseif response == "done" and a.kind == "run_to_car" then row.in_car = true end
                    end
                end
                if random() < 0.5 then
                    local target = r.cast[1 + math.floor(random() * #r.cast)].id
                    local available = r.case.choices(target)
                    if #available > 0 then r.case.choose(target, available[1 + math.floor(random() * #available)]) end
                end
            end
        end
        local result = finish(r)
        T.equal(#result.force, expectedShots)
        forceCount += #result.force
        for _, count in r.bursts do rounds += count end
    end
    T.equal(noReports, 250)
    T.truthy(rounds > 0, "no burst exercised in the randomized patrols")
    T.truthy(forceCount > 0, "no player use of force recorded")
    T.truthy(failures > 0, "no refused tasks exercised")
    for _, call in calls do
        for _, v in Data.calls[call].versions do T.truthy(combinations[call .. "." .. v.id]) end
    end
end)

T.test("armed: documented store example goes from dispatch to a confirmed arrest", function()
    T.wait(0)
    local seconds = 0
    local engine = Armed.new(function() return seconds end, function() return 0.05 end)
    local case, reason = engine.begin("lfr.armed.store_robbery", {
        place = "gas_station", capacity = 2, backup = 1, car = false,
        hostage_unlocked = false, version = "counter",
    })
    assert(case, reason)
    local cast = case.cast()
    local suspect = cast[1].id
    local frame: Armed.Frame = {
        arrived = false, backup = 1, officer_down = false, people = {},
        player = {alive = true, on_duty = true, left = false, gun_drawn = false,
            shooting = false, cover = true, arrival_speed = 4, siren = false},
    }
    local cleaned = 0
    local function step(t: number)
        seconds = t
        local actions, errorReason = case.tick(frame)
        assert(not errorReason, errorReason)
        for _, a in actions do
            local id = a.person_id
            if a.kind == "release" or a.kind == "remove" then
                cleaned += 1
            elseif id then
                -- The stand-in host succeeds. A real host waits for confirmation.
                if a.kind == "drop_weapon" then
                    frame.people[id].weapon_visible = false
                    frame.people[id].dropped_weapon = true
                end
                case.report(id, a.token, "done")
            end
        end
    end
    step(0)
    step(7)
    frame.arrived = true
    for _, actor in cast do
        frame.people[actor.id] = {
            exists = true, alive = true, down = false, cuffed = false, in_car = false,
            shooting = false, distance = 8, visible = true, sees_player = true,
            weapon_visible = actor.id == suspect, took_property = actor.id == suspect,
        }
    end
    step(8)
    assert(table.find(case.choices(suspect), "order_drop_weapon"))
    assert(case.choose(suspect, "order_drop_weapon"))
    step(9)
    step(11)
    step(15)
    assert(case.status(suspect) == "surrendered")
    frame.people[suspect].cuffed = true
    step(16)
    local result = assert(case.result())
    assert(result.outcome == "cuffed" and cleaned == 2)
    assert(#case.close() == 0)
end)

T.test("armed: no attack without a confirmed aim or after a contrary reading", function()
    for _, how in {"silent", "negative", "stray"} do
        local r = start(SHOTS, version(SHOTS, "dispute"), 0.999)
        step(r, 0)
        step(r, limits.decision_s)
        local _, cue = r.case.status(r.first)
        local aim = assert(find(step(r, cue - r.now), "aim", r.first))
        local row = r.frame.people[r.first]
        if how ~= "silent" then T.truthy(reply(r, aim, "done")) end
        if how == "negative" then row.aiming = false end
        if how == "stray" then row.shooting = true end
        local batch = step(r, limits.aim_s)
        T.equal(find(batch, "shoot"), nil)
        if how == "stray" then
            local stop = assert(find(batch, "stop_shooting"))
            T.truthy(reply(r, stop, "done"))
            T.equal(find(step(r, 0), "stop_shooting"), nil)
        end
        drain(r)
    end
end)

T.test("armed: a missing or down partner prevents a hold and invalidates queued negotiation", function()
    for _, onArrival in {true, false} do
        for _, field in {"down", "exists"} do
            local r = start(HOSTAGE, "standoff", 0.999)
            local partner = r.cast[2].id
            if not onArrival then
                local initial = step(r, 0)
                assert(find(initial, "hold_hostage") and not find(initial, "stand", partner))
                acknowledge(r, initial)
                T.truthy(r.case.choose(r.first, "offer_deal"))
            end
            r.frame.people[partner][field] = field == "down"
            local out = step(r, 0.1)
            T.equal(find(out, "hold_hostage"), nil)
            for _, a in out do assert(a.speaker ~= "officer") end
            T.equal(r.case.choose(r.first, "offer_deal"), false)
            drain(r)
        end
    end
end)

T.test("armed: terminal reports precede despawn and a downed person passes to medical care", function()
    for _, how in {"dead", "cuffed", "down"} do
        local r = start(KNIFE, "alone", 0.25)
        local first = assert(find(step(r, 0), "stand", r.first))
        local row = r.frame.people[r.first]
        if how == "down" then
            row.down = true
            step(r, 0.1)
        else
            T.truthy(reply(r, first, how))
            row.exists = false
        end
        local out = step(r, limits.down_s + 0.1)
        T.truthy(find(out, "release", r.first))
        T.equal(outcome(finish(r), r.first).status, if how == "down" then "unresolved" else how)
    end
end)

T.test("armed: mixed outcomes keep every confirmed disposition for each multi-suspect version", function()
    for _, call in calls do
        for _, v in Data.calls[call].versions do
            local suspects = 0
            for _, actor in v.people do if actor.role == "suspect" then suspects += 1 end end
            if suspects < 2 then continue end
            local r = start(call, v.id, 0.4)
            step(r, 0)
            local n = 0
            local expected = {}
            for _, actor in r.cast do
                if actor.role ~= "suspect" then continue end
                n += 1
                local row = r.frame.people[actor.id]
                if n == 1 then
                    row.cuffed, expected[actor.id] = true, "cuffed"
                elseif n == 2 then
                    row.exists, expected[actor.id] = false, "escaped"
                else
                    row.alive, expected[actor.id] = false, "dead"
                end
            end
            step(r, 0.1)
            local result = finish(r)
            T.equal(result.outcome, "mixed")
            for id, status in expected do T.equal(outcome(result, id).status, status) end
        end
    end
end)

T.test("armed: contradictory fire readings never give a civilian suspect tasks or another escape", function()
    for _, civilian in {true, false} do
        local r = start(SHOTS, "dispute", 0)
        step(r, 0)
        local id = if civilian then r.cast[2].id else r.first
        local row = r.frame.people[id]
        if not civilian then
            step(r, limits.decision_s)
            local drop = assert(find(step(r, limits.sign_min_s), "drop_weapon", id))
            T.truthy(reply(r, drop, "done"))
            step(r, limits.report_s)
            T.equal(r.case.status(id), "surrendered")
        end
        row.shooting = true
        local out = step(r, 0.1)
        T.truthy(find(out, "stop_shooting", id))
        T.equal(r.case.status(id), "ended")
        T.equal(#r.case.choices(id), 0)
        row.shooting = false
        T.equal(find(step(r, limits.wait_s), "run", id), nil)
        drain(r)
    end
end)

T.test("armed: a delayed hostage tick renews the cue before moving either person", function()
    local r = start(HOSTAGE, "short_fuse", 0.999)
    acknowledge(r, step(r, 0))
    local _, patience = r.case.status(r.first)
    acknowledge(r, step(r, patience))
    local late = step(r, limits.sign_max_s + 1)
    T.equal(find(late, "release_hostage"), nil)
    T.equal(r.lastSign[r.first], r.now)
    local _, due = r.case.status(r.first)
    assert(due - r.now >= 2 and due - r.now <= 5)
    T.truthy(find(step(r, due - r.now), "release_hostage", r.first))
    drain(r)
end)
