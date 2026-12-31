--!nonstrict
-- Simulated ambient bank security. No global group changes or law mute.
local T = require("vise_test")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Bank = require("lfr/armed/bank")
local me, guard, other, witness, subject, shopper, second = T.handle(1), T.handle(2), T.handle(3), T.handle(4), T.handle(5), T.handle(6), T.handle(7)
local model = "0x7A0560E1931C1ECE"
local row, reports, refusal, ambient
local function reset()
    row = {
        [me] = { group = 1, model = "patrol" }, [second] = { group = 8, model = "second" },
        [guard] = { model = model, group = 2 },
        [other] = { model = "0x19C1DCF503E4D576", group = 3, blocked = true },
        [witness] = { model = model, group = 4 }, [subject] = { model = model, group = 5 },
        [shopper] = { model = "civilian", group = 6 },
    }
    reports, refusal, ambient = {}, false, {}
    return Bank.new()
end
Nearby.people = function() return { me, guard, other, witness, subject, shopper } end
Native.exists = function(h)
    local p = row[h]
    if p and p.miss_exists then p.miss_exists = nil; return false end
    return p ~= nil
end
Native.model = function(h)
    local p = row[h]
    if (p.misses or 0) > 0 then
        p.misses -= 1
        return nil
    end
    return p.model
end
Native.position = function(h) return row[h].x or 10, 0, row[h].z or 0 end
Native.vehicle = function(h) return row[h].vehicle end
Native.is_dead = function(h) return row[h].dead end
Native.call = function(name, sig, h, b)
    local p = row[h]
    if name == "LAW::_SET_ALL_PEDS_IGNORE_PED_CRIMES" then
        T.equal(sig, "h,b->")
        if refusal then return false end
        table.insert(reports, { h, b })
    elseif name == "LAW::_SUPPRESS_LAW_REACTIONS_TO_PED" then
        T.truthy(h == me or h == second)
        T.equal(sig, "h,b->")
        if refusal then return false end
        p.reactions = b
    elseif name == "LAW::ARE_WITNESSES_ACTIVE" then
        T.truthy(h == me or h == second)
        T.equal(sig, "h->b")
        p.probes = (p.probes or 0) + 1
        return true, p.witnesses == true
    elseif name == "PED::IS_PED_SHOOTING" then return true, p.shooting == true
    elseif name == "LAW::_SUPPRESS_WITNESS_REPORTS_FOR_PED" then
        T.equal(sig, "h,b->")
        T.truthy(h == me or h == second or h == subject)
        if refusal then return false end
        table.insert(ambient, { h, b })
        p.muted = b
    elseif name == "PED::GET_PED_RELATIONSHIP_GROUP_HASH" then
        if p.miss_group then p.miss_group = nil; return false end
        return true, p.group
    elseif name == "PED::SET_PED_RELATIONSHIP_GROUP_HASH" then
        if p.refuse then return false end
        if not p.ignored then p.group = b end
    elseif name == "PED::_GET_BLOCKING_OF_NON_TEMPORARY_EVENTS" then return true, p.blocked == true
    elseif name == "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS" then
        if not p.ignored then p.blocked = b end
    elseif name == "PED::_IS_PED_TARGETTING_ENTITY" then return true, p.aim == b
    elseif name == "PED::GET_CURRENT_TARGET_FOR_PED" then return true, p.target
    elseif name == "PED::IS_PED_IN_COMBAT" then return true, p.combat == b
    elseif name == "TASK::CLEAR_PED_TASKS_IMMEDIATELY" then p.clears = (p.clears or 0) + 1
    elseif name == "TASK::TASK_STAND_STILL" then p.held = b
    else error(name) end
    return true
end
local function update(s, actor)
    Bank.tick(s, actor or me, 0, 0, subject, witness, 0.3, model)
end

T.test("bank: ready before shooting, a guard attacking the robber keeps their task", function()
    local s = reset()
    row[me].x = 120
    update(s)
    T.equal(#reports, 0)
    row[me].x = 49
    update(s)
    T.equal(reports[1][1], me)
    T.equal(reports[1][2], true)
    T.equal(row[guard].blocked, true)
    T.equal(row[guard].group, 1)
    T.equal(row[other].group, 1)
    row[guard].aim = me
    row[other].target, row[other].combat = subject, me
    row[shopper].target, row[subject].target, row[witness].target = me, me, me
    update(s)
    T.equal(row[guard].clears, 1)
    for _, h in { other, shopper, witness, subject } do T.equal(row[h].clears, nil) end
    T.equal(row[witness].group, 4)
    T.equal(row[subject].group, 5)
    T.equal(row[shopper].group, 6)
    row[me].x = 65
    update(s)
    T.equal(row[other].blocked, true)
    T.equal(row[guard].blocked, false)
    T.equal(row[guard].group, 2)
    T.equal(row[other].group, 3)
    Bank.stop(s)
    T.equal(#reports, 2)
    T.equal(reports[2][2], false)
end)

T.test("bank: replacement body, reassigned guard and recycled handle", function()
    local s = reset()
    update(s)
    update(s, second)
    T.equal(#reports, 3)
    T.equal(reports[2][1], me)
    T.equal(reports[2][2], false)
    T.equal(reports[3][1], second)
    T.equal(row[guard].group, 8)
    row[guard] = { model = "reused", group = 91 }
    row[other].group = 45
    Bank.stop(s)
    Bank.stop(s)
    T.equal(row[guard].group, 91)
    T.equal(row[guard].blocked, nil)
    T.equal(row[other].group, 45)
    T.equal(#reports, 4)
    T.equal(reports[4][2], false)
end)

T.test("bank: refused report flag, late guard, another floor and interrupted combat", function()
    local s = reset()
    refusal = true
    row[guard].x, row[other].z = 44, 20
    update(s)
    T.equal(row[guard].group, 2)
    T.equal(row[other].group, 3)
    row[guard].x, row[guard].combat = 5, me
    update(s)
    T.equal(row[guard].clears, 1)
    row[guard].dead = true
    update(s)
    T.equal(row[guard].group, 2)
    T.equal(row[guard].clears, 1)
    Bank.stop(s)
    T.equal(#reports, 0)
end)

T.test("bank: duplicate reports are scoped to the responding officer and the verified suspect", function()
    local s = reset()
    update(s)
    T.equal(#ambient, 2)
    T.equal(row[me].muted, true); T.equal(row[subject].muted, true)
    T.equal(row[witness].muted, nil); T.equal(row[shopper].muted, nil)
    T.equal(row[guard].muted, nil); T.equal(row[other].muted, nil)
    row[subject].x = 66
    update(s)
    T.equal(row[subject].muted, false); T.equal(row[me].muted, true)
    row[subject].x = 15
    update(s)
    T.equal(row[subject].muted, true)
    row[me].dead = true
    update(s)
    T.equal(row[me].muted, false); T.equal(row[subject].muted, false)
    T.equal(row[guard].group, 2)
    local count = #ambient
    Bank.stop(s)
    T.equal(#ambient, count)
end)

T.test("bank: neither a reused handle nor a refused request can take ownership of a report flag", function()
    local s = reset()
    refusal = true
    update(s)
    refusal = false
    Bank.stop(s)
    T.equal(#ambient, 0)
    update(s)
    row[subject] = { model = "new actor", group = 47 }
    update(s)
    row[me] = { model = "new body", group = 40 }
    Bank.stop(s)
    T.equal(row[subject].muted, nil); T.equal(row[me].muted, nil)
    T.equal(#ambient, 2)
    T.equal(#reports, 1)
end)

T.test("bank: one lost guard reading preserves original ownership and a recycled ID stays untouched", function()
    local s = reset()
    update(s)
    row[guard].misses, row[guard].target = 1, me
    row[subject].misses = 1
    update(s)
    T.equal(row[guard].clears, nil)
    T.equal(row[subject].muted, true)
    update(s)
    T.equal(row[guard].clears, 1)
    row[other] = { model = "somebody else", group = 75, target = me }
    update(s)
    row[guard].misses, row[subject].misses, row[me].misses = 1, 1, 1
    Bank.stop(s)
    T.equal(row[guard].group, 2)
    T.equal(row[guard].blocked, false)
    T.equal(row[subject].muted, false)
    T.equal(row[me].reactions, false)
    T.equal(row[other].clears, nil)
    T.equal(row[other].blocked, nil)
    T.equal(row[other].group, 75)
end)

T.test("bank: a guard resumes hostility while a colleague still engages the robber", function()
    local s = reset()
    row[guard].ignored, row[other].refuse = true, true
    update(s)
    T.equal(row[guard].group, 2)
    T.equal(row[other].group, 3)
    row[guard].ignored, row[other].refuse = false, false
    row[guard].target = me
    row[other].combat, row[other].aim, row[other].target = me, me, subject
    update(s)
    T.equal(row[guard].group, 1)
    T.equal(row[other].group, 1)
    T.equal(row[guard].blocked, true)
    T.equal(row[guard].clears, 1)
    row[guard].blocked, row[guard].group, row[other].group = false, 2, 77
    Bank.tick(s, me, 0, 0, subject, witness, 0.02, model)
    T.equal(row[guard].clears, 1)
    update(s)
    T.equal(row[guard].blocked, true)
    T.equal(row[guard].group, 1)
    T.equal(row[guard].clears, 2)
    T.equal(row[guard].held, 900)
    T.equal(row[other].clears, nil)
    T.equal(row[other].group, 77)
    row[guard].target = subject
    update(s)
    T.equal(row[guard].clears, 2)
    Bank.stop(s)
    T.equal(row[guard].group, 2)
    T.equal(row[other].group, 77)
end)

T.test("bank: cover beyond the bank door stays inside the active firing perimeter", function()
    local s = reset()
    row[subject].x, row[me].x = 41, 7
    update(s)
    T.equal(row[subject].muted, true)
    T.equal(row[me].reactions, true)
    T.equal(row[subject].reactions, nil)
    T.equal(row[witness].muted, nil)
    row[me].x = -6
    update(s)
    T.equal(row[subject].muted, false)
    row[subject].x, row[me].x = 61, 44
    update(s)
    T.equal(row[subject].muted, false)
    Bank.stop(s)
    T.equal(row[me].reactions, false)
end)

T.test("bank: lethal shot on the closing tick does not immediately release hostile security", function()
    for _, first in { me, subject } do
        local s = reset()
        update(s)
        T.equal(Bank.handoff(s, 0, 0, "medical"), nil)
        row[first].shooting, row[me].witnesses = true, true
        update(s)
        T.equal(row[me].probes, 1)
        T.equal(Bank.handoff(s, 0, 0, "failed"), nil)
        local a = Bank.handoff(s, 0, 0, if first == me then "medical" else "lost")
        T.truthy(a ~= nil)
        T.equal(row[subject].muted, false)
        row[guard].target = me
        T.equal(Bank.finish(a, me, 0.5), true)
        T.equal(row[guard].clears, 1)
        T.equal(row[me].muted, true)
        row[guard].target = nil
        T.equal(Bank.finish(a, me, 3.05), false)
        T.equal(row[me].probes, 2)
        T.equal(row[me].muted, false)
        T.equal(row[me].reactions, false)
        T.equal(row[guard].group, 2)
        T.equal(row[guard].blocked, false)
    end
end)

T.test("bank: leaving, cancelling, death and body changes end the handoff immediately", function()
    for _, why in { "leave", "cancel", "death", "swap" } do
        local s = reset()
        row[me].shooting = true
        update(s)
        local a = Bank.handoff(s, 0, 0, "medical")
        if why == "leave" then row[me].x = 65 end
        if why == "death" then row[me].dead = true end
        local next_body = if why == "cancel" then nil elseif why == "swap" then second else me
        T.equal(Bank.finish(a, next_body, 0.03), false)
        T.equal(row[me].muted, false)
        T.equal(row[me].reactions, false)
        T.equal(row[guard].blocked, false)
        T.equal(row[second].muted, nil)
    end
end)

T.test("bank: a guard first visible on the last shot is included before the handoff", function()
    for _, shooter in { me, subject } do
        local s = reset()
        row[guard].x = 44
        update(s)
        T.equal(row[guard].group, 2)
        row[guard].x, row[guard].target, row[shooter].shooting = 6, me, true
        Bank.tick(s, me, 0, 0, subject, witness, 0.016, model)
        local a = Bank.handoff(s, 0, 0, "medical")
        T.truthy(a)
        T.equal(row[guard].clears, 1)
        T.equal(row[guard].group, 1)
        T.equal(Bank.finish(a, nil, 0.016), false)
        T.equal(row[guard].group, 2)
        T.equal(row[guard].blocked, false)
    end
end)

T.test("bank: reassigned security keeps its new task and group through cleanup", function()
    local s = reset()
    update(s)
    row[guard].group, row[guard].target = 91, me
    Bank.tick(s, me, 0, 0, subject, witness, 0.02, model)
    update(s)
    Bank.stop(s)
    T.equal(row[guard].clears, nil)
    T.equal(row[guard].group, 91)
    T.equal(row[guard].blocked, false) -- release only the event block LFR set
    T.equal(row[other].blocked, true)
end)

T.test("bank: one failed existence or group query cannot strand a borrowed guard", function()
    for _, when in { "active", "cleanup", "group" } do
        local s = reset()
        update(s)
        if when == "active" then row[guard].miss_exists = true; update(s); update(s)
        elseif when == "cleanup" then row[guard].miss_exists = true
        else row[guard].miss_group = true end
        Bank.stop(s)
        T.equal(row[guard].group, 2)
        T.equal(row[guard].blocked, false)
    end
end)
