--!nonstrict
-- Making way for the siren, with a stand-in for the game: cars that drive where they are sent, at the speed they are told.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local GameUI = require("game_ui")
local Yield = require("lfr/stop/yield")
local Stop = require("lfr/stop/stop")
local Chase = require("lfr/stop/chase")

local ME, MINE = T.handle(1), T.handle(2)
local things, calls, refuse, side = {}, {}, {}, nil
local function count(name, of)
    local n = 0
    for _, c in calls do if c[1] == name and (of == nil or c[2] == of) then n += 1 end end
    return n
end

Native.exists = function(h) return things[h] ~= nil end
Native.is_dead = function(h) return things[h].dead == true end
Native.model = function(h) return things[h] and things[h].model end
Native.driver = function(h) return things[h] and things[h].driver end
Native.vehicle = function(h) return things[h] and things[h].seat end
Native.position = function(h)
    local o = things[h]
    if o == nil then return nil, nil, nil end
    if o.seat then o = things[o.seat] end
    return o.x, o.y, o.z or 0
end
Native.let_go = function(h) things[h].mission = false; table.insert(calls, { "let_go", h }) end
Nearby.vehicles = function() local list = {} for h, o in things do if o.fx then table.insert(list, h) end end return list end
Native.call = function(name, _, ...)
    local a = { ... }
    table.insert(calls, { name, ... })
    if refuse[name] then return false end
    local o = things[a[1]]
    if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, o.fx, o.fy, 0
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, o.v
    elseif name == "PED::_IS_PED_A_COP" then return true, o.cop == true
    elseif name == "ENTITY::IS_ENTITY_A_MISSION_ENTITY" then return true, o.mission == true
    elseif name == "VEHICLE::IS_THIS_MODEL_A_BICYCLE" then return true, false
    elseif name == "VEHICLE::IS_THIS_MODEL_A_CAR" then return true, a[1] ~= "0x7A"
    elseif name == "VEHICLE::IS_THIS_MODEL_A_BIKE" then return true, false
    elseif name == "VEHICLE::IS_VEHICLE_STOPPED_AT_TRAFFIC_LIGHTS" then return true, o.red == true
    elseif name == "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE" then return true, 0
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD" or name == "PATH::IS_POINT_ON_ROAD" then return true, true
    elseif name == "MISC::IS_POSITION_OCCUPIED" then return true, false
    elseif name == "PATH::GET_POSITION_BY_SIDE_OF_ROAD" then
        if side == nil then return true, false end
        buffer.writef32(a[5], 0, side); buffer.writef32(a[5], 4, a[2]); buffer.writef32(a[5], 8, a[3])
        return true, true
    elseif name == "ENTITY::SET_ENTITY_AS_MISSION_ENTITY" then o.mission = true
    elseif name == "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS" then o.blocked = a[2]
    elseif name == "VEHICLE::SET_VEHICLE_HANDBRAKE" then o.brake = a[2]
    elseif name == "TASK::TASK_VEHICLE_DRIVE_TO_COORD" then things[a[2]].task = { x = a[3], y = a[4], v = a[6] }
    elseif name == "TASK::SET_DRIVE_TASK_CRUISE_SPEED" then things[o.seat].task.v = a[2]
    elseif name == "TASK::TASK_VEHICLE_DRIVE_WANDER" then things[a[2]].task = "wander" end
    return true, nil
end
GameUI.blip = function() return 1 end
GameUI.remove_blip = function() return true end

local function drive(o, dt)
    if o.brake then o.v = 0; return end
    if type(o.task) == "table" then
        local dx, dy = o.task.x - o.x, o.task.y - o.y
        local d = math.sqrt(dx * dx + dy * dy)
        o.v = if d < 1 then 0 else o.task.v
        if d > 0.01 then o.x += dx / d * o.v * dt; o.y += dy / d * o.v * dt end
        return
    elseif o.task == "wander" and not o.brake then
        o.v = 12
    end
    o.x += o.fx * o.v * dt; o.y += o.fy * o.v * dt
end
local function run(s, each)
    for i = 1, math.ceil(s / 0.05) do
        if i % 10 == 0 then T.wait(0) end
        State.now.clock += 0.05
        for _, o in things do if o.fx then drive(o, 0.05) end end
        if each then each() end
        Yield.tick(0.05); Stop.tick(0.05)
    end
end
local function car(n, x, y, v)
    local h, d = T.handle(n), T.handle(n + 1)
    things[h] = { x = x, y = y, fx = 0, fy = 1, v = v, model = "0xE", driver = d }
    things[d] = { model = "0xD", seat = h }
    return h, d
end
local function siren(on) State.now.lights.siren, State.now.lights.flashing = on, on end
local function world(v)
    State.now.duty.on = true
    Stop.stop("reload"); Yield.stop("reload"); Events.emit("duty.changed", { on = false })
    table.clear(things); table.clear(calls); table.clear(refuse)
    side = 3.5
    things[ME] = { model = "0xA", seat = MINE }
    things[MINE] = { x = 0, y = 0, fx = 0, fy = 1, v = v or 25, model = "0xC", driver = ME }
    State.now.player.ped, State.now.player.visible = ME, true
    State.now.lights.car = MINE
    siren(true)
end
local function clean(h)
    local d = things[h].driver
    T.equal(things[h].mission, false); T.equal(things[d].mission, false)
    T.equal(things[d].blocked, false); T.equal(things[h].brake, false)
end
Chase.random = function() return 0.999 end -- nobody runs here, see chase.test
local stage = nil
Events.on("stop.stage", function(value) stage = value end)
Yield.start(); Stop.start()

T.test("in the way: ahead, on your side of the road and going your way", function()
    T.truthy(Yield.in_way(0, 30, 0, 0, 1, 1))
    T.truthy(Yield.in_way(7, 30, 0, 0, 1, 1), "the lane to the right")
    T.equal(Yield.in_way(-6, 20, 0, 0, 1, 1), false) -- further left: it would cross in front of you
    T.equal(Yield.in_way(0, 30, 0, 0, 1, -1), false) -- comes towards you
    T.equal(Yield.in_way(0, -10, 0, 0, 1, 1), false)
    T.equal(Yield.in_way(0, 100, 0, 0, 1, 1), false)
    T.equal(Yield.in_way(0, 30, 9, 0, 1, 1), false)
    T.truthy(Yield.in_way(30, -2, 0, 1, 0, 1), "right is right, whichever way you face")
    T.equal(Yield.in_way(20, 6, 0, 1, 0, 1), false)
end)

T.test("a car slows down evenly, stands to the right, and drives on after you passed", function()
    world(14); local h, d = car(3, 0, 50, 15)
    local stood, before, hardest, step = nil, 15, 0, 0
    run(8, function()
        step += 1 -- over half a second: the pace is only set four times in one
        if step % 10 == 0 and stood == nil and things[h].v > 3 then
            hardest = math.max(hardest, (before - things[h].v) / 0.5); before = things[h].v
        end
        if things[h].brake and stood == nil then stood = things[h].x end
    end)
    T.truthy(stood and stood > 2.5, "to the right")
    T.truthy(hardest > 1 and hardest < 7, "no sudden stop: " .. hardest) -- m/s²
    T.equal(count("VEHICLE::BRING_VEHICLE_TO_HALT"), 0)
    T.equal(count("TASK::TASK_VEHICLE_DRIVE_TO_COORD", d), 1)
    run(5); T.truthy(things[h].v > 2); clean(h)
    T.equal(count("let_go", h), 1); T.equal(count("let_go", d), 1)
end)

T.test("one that the game has stopped already moves over as well", function()
    world(10); local h = car(3, 0, 60, 0); run(4); T.truthy(things[h].x > 2.5)
    run(12); clean(h)
end)

T.test("the side of the road is used where it makes sense", function()
    world(20); side = 5; local h = car(3, 0, 50, 10); run(0.5); T.equal(things[h].task.x, 5)
    for _, wrong in { -5, 20 } do
        world(20); side = wrong; h = car(3, 0, 50, 10); run(0.5); T.equal(count("TASK::TASK_VEHICLE_DRIVE_TO_COORD"), 0)
    end
end)

T.test("only with lights and siren, on duty, at the wheel, moving, and when the setting is on", function()
    local function nobody(change)
        world(20); local h = car(3, 0, 40, 10); change(h); run(1)
        T.equal(count("ENTITY::SET_ENTITY_AS_MISSION_ENTITY"), 0)
    end
    nobody(function() siren(false) end)
    nobody(function() State.now.lights.siren = false end)
    nobody(function() State.now.duty.on = false end)
    nobody(function() State.now.lights.car = T.handle(9) end)
    nobody(function() things[MINE].driver = nil end)
    nobody(function(h) things[things[h].driver].cop = true end)
    nobody(function(h) things[h].mission = true end)
    nobody(function(h) things[h].red = true end)
    nobody(function(h) things[h].model = "0x7A" end) -- a train
    nobody(function(h) things[h].v = 40 end) -- gets away by itself
    Settings.set("yield", false); nobody(function() end); Settings.set("yield", true)
end)

T.test("you stand at a scene: nobody makes way, and who did drives on", function()
    world(20); local h = car(3, 0, 60, 5); run(1); T.equal(things[h].mission, true)
    things[MINE].v = 0; run(12); clean(h)
    table.clear(calls); car(5, 0, things[MINE].y + 30, 5); run(3)
    T.equal(count("ENTITY::SET_ENTITY_AS_MISSION_ENTITY"), 0)
end)

T.test("siren off, the setting off, the end of the shift, a reload: all go back", function()
    for _, ending in {
        function() siren(false) end,
        function() Settings.set("yield", false) end,
        function() State.now.duty.on = false; Events.emit("duty.changed", { on = false }) end,
        function() Yield.stop("reload"); Stop.stop("reload"); siren(false) end,
    } do
        world(20); local a, b = car(3, 0, 40, 10), car(5, 0, 60, 10); run(1)
        T.equal(things[a].mission, true); T.equal(things[b].mission, true)
        ending(); run(4); clean(a); clean(b)
        Settings.set("yield", true)
    end
end)

T.test("never more than six at once, and what is gone is not touched", function()
    world(5); for i = 0, 8 do car(3 + i * 2, 0, 12 + i * 6, 5) end
    run(2)
    local held = 0
    for _, o in things do if o.fx and o.mission then held += 1 end end
    T.equal(held, 6)
    world(20); local h, d = car(3, 0, 50, 10); run(1); things[h], things[d] = nil, nil; run(1)
    T.equal(count("let_go"), 0)
end)

T.test("a driver without an order is handed back, and not asked again at once", function()
    world(5); refuse["TASK::TASK_VEHICLE_DRIVE_TO_COORD"] = true
    local h = car(3, 0, 50, 5); run(5); clean(h)
    T.equal(count("TASK::TASK_VEHICLE_DRIVE_TO_COORD"), 1)
end)

T.test("traffic stop: takes over a car that makes way, the others drive on, and nobody else is asked", function()
    world(12); side = 4; local h, d = car(3, 0, 30, 8); local other = car(5, 0, 50, 8); run(1)
    T.equal(things[h].mission, true)
    Events.emit("key.stop"); run(1)
    T.equal(things[h].task ~= "wander", true); T.equal(things[other].task, "wander")
    T.equal(count("TASK::TASK_VEHICLE_DRIVE_TO_COORD", d), 1)
    things[MINE].v = 6; run(4); T.equal(things[h].mission, true); T.equal(count("let_go", h), 0)
    clean(other)
    Events.emit("key.stop"); run(5); clean(h); T.equal(count("let_go", d), 1)
end)

T.test("traffic stop: also one that was just sent on, and it is not handed back under it", function()
    world(12); local h = car(3, 0, 30, 0); run(1); siren(false); run(0.5)
    T.equal(things[h].task, "wander"); T.equal(things[h].mission, true)
    things[MINE].y, things[MINE].v = things[h].y - 15, 0
    Events.emit("key.stop"); run(4)
    T.equal(things[h].mission, true); T.equal(count("let_go", h), 0)
    Events.emit("key.stop"); run(5); clean(h)
end)

local function made_way()
    world(10)
    local h, d = car(3, 0, 42, 0)
    run(4)
    T.truthy(things[h].brake and things[h].x > 2.8)
    things[MINE].v, things[MINE].y = 0, things[h].y - 16
    return h, d
end

T.test("a driver held at the curb for the siren becomes a stop there without driving off first", function()
    local h, d = made_way()
    local x, y = things[h].x, things[h].y
    Events.emit("key.stop")
    T.equal(stage, "pulling_over")
    run(1)
    T.equal(stage, "parked")
    T.equal(count("TASK::TASK_VEHICLE_DRIVE_TO_COORD", d), 1)
    T.equal(count("TASK::TASK_VEHICLE_DRIVE_WANDER", d), 0)
    T.equal(count("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", h), 1)
    T.equal(things[h].x, x); T.equal(things[h].y, y)
    Events.emit("key.stop"); run(4)
    T.equal(count("let_go", h), 1); T.equal(count("let_go", d), 1); clean(h)
end)

T.test("a displaced or unsafe car held for the siren releases the old brake and searches again", function()
    for _, change in {
        function(o) o.x = 0 end,
        function(o) o.y -= 8 end,
        function(o) o.red = true end,
        function() refuse["PATH::IS_POINT_ON_ROAD"] = true end,
        function(o) o.fx, o.fy = 0.6, 0.8 end,
    } do
        local h, d = made_way()
        change(things[h])
        Events.emit("key.stop"); run(0.35)
        T.equal(stage, "pulling_over")
        T.equal(things[h].brake, false)
        T.equal(count("TASK::TASK_VEHICLE_DRIVE_WANDER", d), 1)
        Events.emit("key.stop"); run(4); clean(h)
        T.wait(0)
    end
end)

T.test("a module that is switched off lets go as well", function()
    for _, name in { "yield", "stop" } do
        world(20); local h = car(3, 0, 50, 10); run(1)
        Events.emit("module.failed", name)
        if things[h].mission ~= nil then clean(h) end
        run(1); T.equal(things[h].mission or false, false)
    end
end)
