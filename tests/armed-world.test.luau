--!nonstrict
-- Moving-car, shot and disarm readback. All entities are simulated.
local T = require("vise_test")
local Events = require("lfr/core/events")
local Data = require("lfr/armed/data")
local State = require("lfr/core/state")
local Native = require("lfr/world/native")
local Person = require("lfr/stop/person")
local Plates = require("lfr/stop/plates")
local Chase = require("lfr/stop/chase")
local Kit = require("lfr/armed/kit")
local Cues = require("lfr/armed/cues")
local Drive = require("lfr/armed/drive")
local Foot = require("lfr/armed/foot")
local Hands = require("lfr/stop/hands")
local Motion = require("lfr/armed/motion")
local Casework = require("lfr/armed/casework")
local GameUI = require("game_ui")

local me, ped, witness, car, cop = T.handle(1), T.handle(2), T.handle(3), T.handle(4), T.handle(5)
local world
local function reset()
    T.wait(0)
    State.now.player.ped, State.now.duty.on, State.now.player.visible = me, true, true
    State.now.lights.flashing, State.now.stop.chase, State.now.backup.officers = true, nil, {}
    world = { [me] = { 0, 12, 0 }, [ped] = { 0, 0, 0 }, [witness] = { 5, 1, 0 },
        [car] = { 0, 0, 0 }, [cop] = { 5, -1, 0 }, speed = 5, in_hand = true, aimed = true, sent = 0,
        attacks = 0, clear = 0, given = 0, driven = 0, driver = nil, moving = false, weapon = 0x5875B5DC }
    return Cues.new("test")
end

Native.exists = function(h) return world[h] ~= nil end
Native.position = function(h) return table.unpack(world[h]) end
Native.is_dead = function(h) return world.dead == h end
Native.model = function(h) return if h == car then world.model or "car" else "actor" end
Native.vehicle = function(h) return if h == ped and world.driver == ped then car else nil end
Native.driver = function(h) return if h == car then world.driver else nil end
Native.call = function(name, _, ...)
    local a = { ... }
    local h = a[1]
    if name == "TASK::TASK_ENTER_VEHICLE" then
        if not world.entry_failed then world.driver = ped end
    elseif name == "TASK::TASK_VEHICLE_DRIVE_WANDER" then world.moving = true
    elseif name == "TASK::TASK_FLEE_PED" then
        T.equal(h, ped)
        world.flee = (world.flee or 0) + 1
        return not world.refused
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return true, not world.blocked
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, if h == car and world.moving then world.speed else 0
    elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, 0, 1, 0
    elseif name == "VEHICLE::IS_VEHICLE_DRIVEABLE" then return true, true
    elseif name == "VEHICLE::GET_VEHICLE_ENGINE_HEALTH" then return true, 1
    elseif name == "PED::_IS_PED_AIMING" then return true, world.aimed
    elseif name == "PED::IS_PED_RAGDOLL" then return true, world.down == h
    elseif name == "PED::IS_PED_SHOOTING" then return true, (h == ped and world.shooting == true) or (h == me and world.trigger == true)
    elseif name == "PLAYER::IS_PLAYER_FREE_AIMING_AT_ENTITY" then return true, world.target == a[2]
    elseif name == "TASK::TASK_STAND_STILL" then
        T.truthy(h ~= world.down and h ~= world.dead)
        world.stands = (world.stands or 0) + 1
    elseif name == "TASK::TASK_VEHICLE_SHOOT_AT_PED" then
        T.equal(h, ped); T.equal(a[2], me)
        world.sent += 1
    elseif name == "TASK::TASK_COMBAT_PED" then
        T.equal(h, ped); T.equal(a[2], me); T.truthy(a[5] <= 1500)
        T.truthy(world.down == nil and world.dead == nil)
        world.attacks += 1
    elseif name == "TASK::CLEAR_PED_TASKS" then world.clear += 1
    elseif name == "TASK::TASK_VEHICLE_MISSION_PED_TARGET" then world.driven += 1; world.speed = a[5]
    elseif name == "WEAPON::_GET_CURRENT_PED_WEAPON_GUID" then return true, world.in_hand
    elseif name == "WEAPON::_GET_WEAPONTYPE_OF_PED_WEAPON_GUID" then return true, world.weapon
    elseif name == "WEAPON::HAS_PED_GOT_WEAPON" then return true, world.in_hand
    elseif name == "VISE::_GIVE_ITEM_TO_PED" then world.given += 1; return true, 1
    elseif name == "ENTITY::IS_ENTITY_PLAYING_ANIM" then return true, not world.clip_failed
    elseif name == "STREAMING::DOES_ANIM_DICT_EXIST" or name == "STREAMING::HAS_ANIM_DICT_LOADED" then return true, true
    elseif name == "MISC::GET_HEADING_FROM_VECTOR_2D" then return true, 0 end
    return true, nil
end
Plates.ask = function() end
Plates.of = function() return "FIXTURE" end
GameUI.prompt_on = function(_, _, _, press)
    world.press = press
    return { exists = function() return true end, remove = function() world.press = nil end }
end

local function loadout()
    local k = Kit.new(ped, "actor", false)
    k.ready, k.requested, k.filled = true, true, true
    return k
end

local function new_run(c)
    local r = Drive.new(c, loadout(), witness, car, "car", Person.make(function() return 0.1 end))
    T.truthy(r)
    return r
end

local function advance(r, seconds)
    local event
    for i = 1, math.ceil(seconds * 10) do
        State.now.clock += 0.1
        local result = Drive.tick(r, me, 0.1)
        if result ~= nil then event = result end
        if i % 6 == 0 then T.wait(0) end
    end
    return event
end

Chase.start()
Chase.random = function() return 0.5 end

T.test("drive-by: a real moving, aiming driver, one bounded task and the same long pursuit", function()
    local c = reset()
    local r = new_run(c)
    Chase.sure = true
    advance(r, 2.9)
    T.equal(world.sent, 0)
    advance(r, 0.6)
    T.equal(world.sent, 1)
    T.equal(r.seen, false)
    world.shooting = true
    advance(r, 0.2)
    world.shooting = false
    T.equal(r.seen, true)
    T.equal(advance(r, 1.2), "pursuit")
    T.truthy(r.identified and r.heard)
    T.equal(r.taken.driver, ped); T.equal(r.taken.car, car)
    T.truthy(world.clear > 0)
    T.truthy(world.driven > 0)
    T.equal(Chase.sure, true)
    advance(r, 48)
    T.equal(r.phase, "pursuit")
    T.equal(Chase.mode(r.chase), "vehicle")
    T.equal(world.sent, 1)
    Drive.stop(r)
    T.equal(r.chase, nil)
    Chase.sure = false
end)

for _, why in { "stationary", "no aim", "obstructed", "no weapon", "witness", "officer" } do
    T.test("drive-by: no shot when " .. why, function()
        local c = reset()
        local r = new_run(c)
        if why == "stationary" then world.speed = 0
        elseif why == "no aim" then world.aimed = false
        elseif why == "no weapon" then world.in_hand = false
        elseif why == "obstructed" then world.blocked = true
        elseif why == "witness" then world[witness] = { 0, 6, 0 }
        else State.now.backup.officers = { cop }; world[cop] = { 0.4, 5, 0 } end
        advance(r, 7)
        T.equal(world.sent, 0)
        T.equal(r.seen, false)
        Drive.stop(r)
    end)
end

T.test("drive-by: delayed seating and recycled vehicle stop the scene", function()
    local c = reset()
    world.entry_failed = true
    local r = new_run(c)
    T.equal(advance(r, 14), "failed")
    T.equal(world.driven, 0)
    world.model = "replacement"
    T.equal(advance(r, 0.1), "lost")
    T.equal(world.sent, 0)
    Drive.stop(r)
end)

T.test("armed: no unconfirmed weapon removal, no repeat gift, no touch of player or wrong model", function()
    reset()
    local k = loadout()
    T.equal(Kit.drop(k, 0), nil)
    T.equal(Kit.drop(k, 1), nil)
    T.equal(Kit.drop(k, 2.1), "failed")
    T.equal(k.gone, false)
    world.in_hand = false
    local item = Kit.new(ped, "actor", false)
    for _ = 1, 12 do Kit.equip(item, 0.3) end
    T.equal(world.given, 1)
    T.equal(item.ready, false)
    T.equal(Kit.equip(Kit.new(me, "actor", false), 1), "failed")
    T.equal(Kit.equip(Kit.new(ped, "other", false), 1), "failed")
    T.equal(world.given, 1)
end)

T.test("armed: court evidence follows direct observations and attributed accounts", function()
    local c = reset()
    local f = Casework.new("drive_by", c, ped, witness, nil, false)
    f.statement = true
    T.equal(Casework.proof(f), {})
    f.identified = true
    T.equal(Casework.proof(f), { "witness" })
    f.shot = true
    T.equal(Casework.proof(f), { "observation", "witness" })
    f.key, f.threat = "hostage", true
    T.equal(Casework.proof(f), {})
    f.separated = true
    T.equal(Casework.proof(f), { "witness", "observation" })
    f.key = "bank_robbery"
    T.equal(Casework.proof(f), {})
    f.checked, f.conflicting = true, true
    T.equal(Casework.proof(f), {})
    f.key = "shots_fired"
    T.equal(Casework.proof(f), { "observation" })
    f.harmless = true
    T.equal(Casework.proof(f), {})
end)

for _, refused in { false, true } do
    T.test("armed: an actual aim pose is required for a bounded combat task, refused " .. tostring(refused), function()
        local c = reset()
        world.clip_failed = refused
        Foot.random = function() return 0.999 end
        local j = Foot.new(c, "shots_fired", loadout(), witness, 0)
        T.truthy(j)
        for i = 1, 211 do
            State.now.clock += 0.1
            Foot.tick(j, me, 0.1)
            if i % 4 == 0 then T.wait(0) end
        end
        T.equal(world.attacks, if refused then 0 else 1)
        T.equal(j.saw_shot, false)
        local before = world.clear
        world.blocked = true
        T.equal(Motion.clear(ped, me, witness), false)
        Foot.tick(j, me, 0.1)
        T.truthy(not j.combat)
        T.truthy(world.clear >= before)
        Foot.stop(j)
    end)
end

-- Run real armed decisions. A short physical stumble must not become an
-- irreversible down report, a fresh burst or a free extension of a deadline.
local function scene(key, roll)
    local c = reset()
    if key == "hostage" then world[witness] = { 3, 1, 0 } end
    Foot.random = function() return roll or 0.999 end
    return assert(Foot.new(c, key or "bank_robbery", loadout(), witness, 0))
end

local function step(j, dt)
    T.wait(0)
    State.now.clock += dt
    return Foot.tick(j, me, dt)
end

T.test("armed: only a separated hostage can give thanks, and the fleeing suspect owns the taunt", function()
    local heard = {}
    Events.on("speech", function(e)
        if e.title == "test" then
            table.insert(heard, { speaker = State.now.call.with, caption = e.body, reply = e.reply, fragment = e.fragment })
        end
    end)
    local function deadline(j)
        local _, by = j.api.status("p1")
        T.equal(step(j, by - State.now.clock + 0.01), nil)
    end
    T.equal(Data.civilians.hostage[3], "I'm away from them. Thank you.")
    for index, caption in Data.civilians.hostage do
        table.clear(heard)
        local j = scene("hostage", (index - 1 + 0.25) / 120)
        step(j, 0.1)
        deadline(j)
        -- The walk was accepted. Separation still requires a later readback.
        local retreat = Motion.retreat
        Motion.retreat = function(h, from) return h == witness and from == ped end
        deadline(j)
        Motion.retreat = retreat
        T.truthy(j.release)
        step(j, 0.1)
        T.equal(#heard, 0)
        world[witness] = { 7, 1, 0 }
        step(j, 0.1)
        step(j, 0.1)
        T.truthy(j.released)
        T.equal(heard, { { speaker = witness, caption = caption, reply = if index == 3 then "thanks" else nil,
            fragment = if index == 3 then true else nil } })
        T.equal(State.now.call.with, nil)
        Foot.stop(j)
    end
    for _, refused in { false, true } do
        table.clear(heard)
        local j = scene("bank_robbery", 47.25 / 120)
        world.refused = refused
        step(j, 0.1)
        deadline(j)
        T.equal(#heard, 0)
        deadline(j)
        T.equal(world.flee, 1)
        T.equal(j.api.status("p1"), "running")
        if refused then
            T.equal(#heard, 0)
        else
            T.equal(heard, { { speaker = ped, caption = Data.tempers.guarded.lines.running[4], reply = "taunt", fragment = true } })
        end
        T.equal(State.now.call.with, nil)
        Foot.stop(j)
    end
end)

local function aiming()
    local j = scene("shots_fired")
    step(j, 0.1); step(j, 12.1); step(j, 4.1); step(j, 0.3)
    T.equal(j.api.status("p1"), "aiming")
    T.truthy(j.aim and j.aim.sent)
    return j
end

T.test("bank: a tumble closes stale orders, keeps shot evidence and resumes the same decision", function()
    local j = scene()
    step(j, 0.1)
    local phase, deadline = j.api.status("p1")
    T.equal(phase, "ready")
    local late = world.press
    T.truthy(late)
    world.down, world.trigger, world.target = ped, true, ped
    T.equal(step(j, 0.1), nil)
    T.equal(world.press, nil); T.equal(j.control.hint, nil)
    late(); T.equal(j.control.pressed, false)
    world.down, world.trigger = nil, false
    T.equal(step(j, 0.1), nil); T.equal(step(j, 0.1), nil)
    local after, by = j.api.status("p1")
    T.equal(after, phase); T.equal(by, deadline)
    T.truthy(world.press); T.equal(j.calls, 0); T.equal(world.attacks, 0)
    Foot.stop(j)
    local force = j.api.result().force
    T.equal(#force, 1); T.equal(force[1].person_id, "p1"); T.equal(force[1].threat, false)
end)

T.test("armed: a fall breaks aim, including when the old aim deadline passes", function()
    local j = aiming()
    world.down = ped
    T.equal(step(j, 0.1), nil); T.equal(j.aim, nil)
    T.equal(step(j, 0.6), nil)
    world.down = nil
    T.equal(step(j, 2.2), nil)
    T.equal(world.attacks, 0); T.equal(j.combat, false); T.equal(j.api.status("p1"), "cover")
    Foot.stop(j)
end)

T.test("armed: stop a live burst without ordering anyone upright, death overrides grace", function()
    local j = aiming()
    step(j, 2.8)
    T.truthy(j.combat); T.equal(world.attacks, 1)
    local clears, stands = world.clear, world.stands
    world.down = ped
    T.equal(step(j, 0.1), nil); T.equal(j.combat, false)
    T.equal(world.clear, clears + 1); T.equal(world.stands, stands)
    world.dead = ped
    T.equal(step(j, 0.1), "medical")
    T.equal(j.api.result().outcome, "dead")
    Foot.stop(j); Foot.stop(j)
    world.dead, world.down = nil, nil
    T.equal(step(j, 4), nil); T.equal(world.stands, stands); T.equal(world.attacks, 1)
end)

T.test("armed: a single long frame cannot prove a medical emergency, a sustained fall does", function()
    local j = scene()
    step(j, 0.1)
    world.down = ped
    T.equal(step(j, 3), nil)
    T.equal(step(j, 1.4), nil)
    T.equal(step(j, 0.2), "medical")
    T.equal(j.api.status("p1"), "down"); T.equal(world.attacks, 0)
    Foot.stop(j)
end)

T.test("armed: a down report from the decision engine already qualifies for medical care", function()
    local j = scene()
    local tick, command = j.api.tick, nil
    j.api.tick = function(frame)
        local actions, why = tick(frame)
        for _, a in actions do
            if a.person_id == "p1" and a.kind == "stand" then command = a.token end
        end
        return actions, why
    end
    step(j, 0.1)
    T.truthy(j.api.report("p1", command, "down"))
    T.equal(step(j, 0.1), "medical")
    T.equal(world.attacks, 0)
    Foot.stop(j)
end)

T.test("hostage: either fall breaks a hold without claiming a confirmed separation", function()
    for _, who in { ped, witness } do
        local j = scene("hostage")
        step(j, 0.1)
        T.truthy(j.held); T.truthy(Hands.are_up(witness))
        world.down = who
        T.equal(step(j, 0.1), nil)
        T.equal(j.held, false); T.equal(j.aim, nil); T.equal(Hands.are_up(witness), false)
        world.down = nil
        T.equal(step(j, 0.2), nil); T.equal(step(j, 0.1), nil)
        T.equal(j.held, false); T.equal(j.released, false); T.equal(world.attacks, 0)
        Foot.stop(j)
    end
end)

T.test("armed: stumbling cannot carry an incident past the case deadline", function()
    local j = scene()
    step(j, 0.1)
    world.down = ped
    T.equal(step(j, 180), "timeout")
    T.equal(world.attacks, 0); T.equal(world.press, nil)
    Foot.stop(j)
end)
