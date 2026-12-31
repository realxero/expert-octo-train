--!nonstrict
-- Simulated ambient bank security. No global group changes or law mute.
local T = require("vise_test")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Bank = require("lfr/armed/bank")
local me, guard, other, witness, subject, shopper, second = T.handle(1), T.handle(2), T.handle(3), T.handle(4), T.handle(5), T.handle(6), T.handle(7)
local model = "0x7A0560E1931C1ECE"
local row, reports, refusal
local function reset()
    row = {
        [me] = { group = 1 }, [second] = { group = 8 },
        [guard] = { model = model, group = 2 },
        [other] = { model = "0x19C1DCF503E4D576", group = 3, blocked = true },
        [witness] = { model = model, group = 4 }, [subject] = { model = model, group = 5 },
        [shopper] = { model = "civilian", group = 6 },
    }
    reports, refusal = {}, false
    return Bank.new()
end
Nearby.people = function() return { me, guard, other, witness, subject, shopper } end
Native.exists = function(h) return row[h] ~= nil end
Native.model = function(h) return row[h].model end
Native.position = function(h) return row[h].x or 10, 0, row[h].z or 0 end
Native.vehicle = function(h) return row[h].vehicle end
Native.is_dead = function(h) return row[h].dead end
Native.call = function(name, sig, h, b)
    local p = row[h]
    if name == "LAW::_SET_ALL_PEDS_IGNORE_PED_CRIMES" then
        T.equal(sig, "h,b->")
        if refusal then return false end
        table.insert(reports, { h, b })
    elseif name == "PED::GET_PED_RELATIONSHIP_GROUP_HASH" then return true, p.group
    elseif name == "PED::SET_PED_RELATIONSHIP_GROUP_HASH" then p.group = b
    elseif name == "PED::_GET_BLOCKING_OF_NON_TEMPORARY_EVENTS" then return true, p.blocked == true
    elseif name == "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS" then p.blocked = b
    elseif name == "PED::_IS_PED_TARGETTING_ENTITY" then return true, p.aim == b
    elseif name == "PED::GET_CURRENT_TARGET_FOR_PED" then return true, p.target
    elseif name == "PED::IS_PED_IN_COMBAT" then return true, p.combat == b
    elseif name == "TASK::CLEAR_PED_TASKS_IMMEDIATELY" then p.clears = (p.clears or 0) + 1
    else error(name) end
    return true
end
local function update(s, actor)
    Bank.tick(s, actor or me, 0, 0, subject, witness, 0.3)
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
