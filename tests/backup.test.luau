--!nonstrict
-- Backup in a stand-in for the game: units that are made in the air, drive to you, get stuck, get killed, and always go back.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Keys = require("lfr/data/keys")
local Officers = require("lfr/data/backup_officers")
local OfficerAgency = require("lfr/data/officer_agencies")
local Agencies = require("lfr/data/agencies")
local Garage = require("lfr/duty/garage")
local Places = require("lfr/duty/places")
local Parts = require("lfr/world/car_parts")
local Driving = require("lfr/stop/driving")
local GameUI = require("game_ui")
local Roads = require("lfr/backup/roads")
local Backup = require("lfr/backup/backup")

local ME, MINE = T.handle(1), T.handle(2)
local EMPTY = string.rep("\0", 16)
local now = State.now
local STEP = 0.05
local world, things, blips, told, spoken, stages, orders
local made = 0

local function reset()
    world = { x = 0, y = 0, z = 4, dead = false, car = nil, speed = 0, no_car = false, no_ped = false, busy = 0, no_road = false,
        solid = true, wall = false, refuses_out = false, seen = false, loads = true, no_seat = false, coming = {}, coming_at = 0, vy = 0, swallows = 0 }
    things, blips, told, spoken, stages, orders = {}, {}, {}, {}, {}, 0
    -- your patrol car stands at the road, facing north
    things[MINE] = { kind = "car", x = 2, y = 5, z = 4, h = 0, model = "0x1", speed = 0 }
end
reset()

Native.exists = function(h) return h == ME or things[h] ~= nil end
Native.delete = function(h) things[h] = nil end
Native.is_dead = function(h) return if h == ME then world.dead else things[h] ~= nil and things[h].dead == true end
Native.model = function(h)
    if world.unreadable == h and world.misses > 0 then
        world.misses -= 1
        return nil
    end
    return things[h] and things[h].model
end
Native.vehicle = function(h) return if h == ME then world.car else things[h] and things[h].car end
Native.driver = function(h)
    if world.missed_seat == h then world.missed_seat = nil; return nil end
    for ped, o in things do if o.car == h then return ped end end
    return nil
end
Native.position = function(h)
    if world.no_position == h then return nil, nil, nil end
    if h == ME then return world.x, world.y, world.z end
    local o = things[h]
    if o == nil then return nil, nil, nil end
    if o.car ~= nil then o = things[o.car] end
    return o.x, o.y, o.z
end
Native.place = function(h, x, y, z)
    local o = things[h]
    if world.flee ~= nil and o.ours then world.relocated = true end
    o.x, o.y, o.z = x, y, z
end
Native.freeze = function(h, on) things[h].frozen = on end
Native.let_go = function(h) if things[h] ~= nil then things[h].ours = false end end
local function near(kind)
    local out = {}
    for h, o in things do
        local x, y = Native.position(h)
        if o.kind == kind and (x - world.x) ^ 2 + (y - world.y) ^ 2 < 50 ^ 2 then table.insert(out, h) end
    end
    return out
end
Nearby.people = function() return near("ped") end
Nearby.vehicles = function() return near("car") end
Parts.all = function() return {} end
Parts.livery = function() return nil end
Parts.missing_lights = function() return {} end

Native.call = function(name, _, ...)
    local a = { ... }
    local o = things[a[1]]
    if name == "STREAMING::HAS_MODEL_LOADED" then return true, world.loads
    elseif name == "VISE::_CREATE_VEHICLE" or name == "VISE::_CREATE_PED" then
        if world.busy > 0 then world.busy -= 1 return true, 0 end
        local car = name == "VISE::_CREATE_VEHICLE"
        if world.swallows > 0 and not car then world.swallows -= 1 return true, 1 end
        if not (if car then world.no_car else world.no_ped) then
            made += 1
            local where = if world.late ~= nil then world.coming else things -- late: the game takes its time
            if world.late ~= nil then world.coming_at = now.clock + world.late end
            where[T.handle(100 + made)] = { kind = if car then "car" else "ped", x = a[2], y = a[3], z = a[4], h = 0, model = a[1], speed = 0 }
        end
        return true, 1
    elseif name == "VEHICLE::GET_CLOSEST_VEHICLE" then
        for h, o in things do
            if o.kind == "car" and o.model == a[5] and (o.x - a[1]) ^ 2 + (o.y - a[2]) ^ 2 + (o.z - a[3]) ^ 2 <= a[4] ^ 2 then return true, h end
        end
        return true, nil
    elseif name == "PED::GET_CLOSEST_PED" then
        for h, o in things do
            if o.kind == "ped" and o.car == nil and (o.x - a[1]) ^ 2 + (o.y - a[2]) ^ 2 + (o.z - a[3]) ^ 2 <= a[4] ^ 2 then
                buffer.writestring(a[7], 0, h)
                return true, true
            end
        end
        return true, false
    elseif name == "VEHICLE::GET_PED_IN_VEHICLE_SEAT" then
        T.equal(a[2], -1)
        if world.seat_fault == "driver" then return false end
        if world.seat_fault == "malformed" then return true, nil end
        return true, Native.driver(a[1]) or EMPTY
    elseif name == "PED::GET_VEHICLE_PED_IS_USING" then
        if world.seat_fault == "vehicle" then return false end
        return true, Native.vehicle(a[1]) or EMPTY
    elseif name == "VEHICLE::IS_VEHICLE_SEAT_FREE" then
        T.equal(a[2], -1)
        if world.seat_fault == "free" then return false end
        if world.seat_fault == "reserved" then return true, false end
        return true, Native.driver(a[1]) == nil
    elseif name == "PED::SET_PED_INTO_VEHICLE" then
        if world.watch == a[2] then
            world.forced_in = (world.forced_in or 0) + 1
            if world.warp == "refused" then return false end
            if world.warp == "ignored" then return true, nil end
        end
        if not world.no_seat then o.car, o.entering = a[2], nil end
    elseif name == "PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING" then -- one long road to the north, at x = 0
        if world.no_road then return true, false end
        buffer.writef32(a[4], 0, 0); buffer.writef32(a[4], 4, a[2]); buffer.writef32(a[4], 8, world.road_z or 4)
        buffer.writef32(a[5], 0, 0)
        return true, true
    elseif name == "PATH::GET_POSITION_BY_SIDE_OF_ROAD" then
        buffer.writef32(a[5], 0, a[1] + 3); buffer.writef32(a[5], 4, a[2]); buffer.writef32(a[5], 8, a[3])
        return true, true
    elseif name == "CAMERA::IS_SPHERE_VISIBLE" then return true, world.seen
    elseif name == "MISC::IS_POSITION_OCCUPIED" then return true, false
    elseif name == "ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY" then return true, world.solid
    elseif name == "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD" then return true, false
    elseif name == "ENTITY::SET_ENTITY_HEADING" then o.h = a[2]
    elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, -math.sin(o.h), math.cos(o.h), 0
    elseif name == "ENTITY::GET_ENTITY_SPEED" then
        if o.unreadable_speed then return false end
        return true, if a[1] == world.car then world.speed else o.speed
    elseif name == "ENTITY::SET_ENTITY_AS_MISSION_ENTITY" then o.ours = true
    elseif name == "VEHICLE::GET_VEHICLE_ESTIMATED_MAX_SPEED" then return true, world.top
    elseif name == "TASK::SET_TASK_VEHICLE_CHASE_IDEAL_PURSUIT_DISTANCE" then o.gap = a[2]
    elseif name == "TASK::TASK_VEHICLE_CHASE" then
        if world.no_chase then
            world.rejected = (world.rejected or 0) + 1
            return false
        end
        local patrol, suspect = things[o.car], things[things[a[2]].car]
        world.chases = (world.chases or 0) + 1
        if world.ignore_chase then return true end
        if world.flee ~= nil and patrol.routes and o.gap and suspect.y - patrol.y <= o.gap + 40 then
            patrol.rejoined = true
        end
        patrol.goal, o.chases = suspect, a[2]
    elseif name == "TASK::TASK_VEHICLE_DRIVE_TO_COORD" then
        if world.flee ~= nil and now.stop.chase == "vehicle" then
            local patrol = things[a[2]]
            patrol.routes = (patrol.routes or 0) + 1
            patrol.fastest = math.max(patrol.fastest or 0, a[6])
            patrol.target = a[4]
            T.equal(a[9], 0x00104003)
            T.equal(a[5], 4)
            T.truthy(a[4] < world.flee.y)
            if world.refuse_route then return false end
        end
        o.chases = nil
        orders += 1
        things[a[2]].goal = { x = a[3], y = a[4], v = a[6] }
    elseif name == "VEHICLE::BRING_VEHICLE_TO_HALT" then
        o.goal = nil
        o.speed = if world.no_stop == "moving" then 12 else 0
        o.unreadable_speed = world.no_stop == "missing"
        world.stops = (world.stops or 0) + 1
    elseif name == "TASK::TASK_VEHICLE_DRIVE_WANDER" then things[a[2]].goal = nil; things[a[2]].speed = 12; o.wanders = true
    elseif name == "TASK::TASK_LEAVE_ANY_VEHICLE" then
        if not world.refuses_out then local c = things[o.car]; o.x, o.y, o.z, o.car = c.x + 2, c.y, c.z, nil end
    elseif name == "PED::_WARP_PED_OUT_OF_VEHICLE" then
        world.forced_out = (world.forced_out or 0) + 1
        if world.warp == "refused" then return false end
        if world.warp == "ignored" then return true, nil end
        local c = things[o.car]
        o.x, o.y, o.z, o.car = c.x + 2, c.y, c.z, nil
    elseif name == "TASK::TASK_STAND_STILL" then
        if world.refuse_hold then return false end
        if not world.ignore_hold then o.to, o.holding = nil, true end
    elseif name == "TASK::CLEAR_PED_TASKS" then
        if world.refuse_clear then return false end
        o.to, o.holding, o.entering = nil, false, nil
    elseif name == "TASK::TASK_GO_TO_ENTITY" then o.to, o.stops = a[2], a[4]
    elseif name == "TASK::TASK_TURN_PED_TO_FACE_ENTITY" then o.faces = a[2]
    elseif name == "TASK::TASK_ENTER_VEHICLE" then
        world.entries = (world.entries or 0) + 1
        if world.stall_entry then o.entering = a[2] else o.car, o.to = a[2], nil end
    elseif name == "VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS" then o.muted = a[2]
    elseif name == "VEHICLE::_SET_VEHICLE_SPECIAL_LIGHTS" then o.lights = a[2]
    elseif name == "VEHICLE::IS_VEHICLE_SIREN_ON" then return true, o.lights == true
    elseif name == "VEHICLE::SET_VEHICLE_HANDBRAKE" then
        if world.no_stop and world.stops and a[2] then world.unsafe_brake = true end
        o.brake = a[2]
    elseif name == "MAP::SET_BLIP_COORDS" then T.truthy(blips[a[1]]) end
    return true, nil
end
GameUI.map = { sprite = function() return 1 end, style = function() return 1 end }
GameUI.blip = function() table.insert(blips, true) return #blips end
GameUI.remove_blip = function(id) blips[id] = false return true end
Events.on("notice", function(e) table.insert(told, e.id) end)
Events.on("speech", function(e) table.insert(spoken, e.body) end)
Events.on("backup.stage", function(e) table.insert(stages, e.stage or "none") end)

local function move()
    for h, o in things do
        local g, s, x, y = nil, 0, nil, nil
        if o.kind == "car" and o.goal ~= nil and not world.wall then
            g, s = o.goal, o.goal.v or 20
        elseif o.kind == "ped" and o.to ~= nil and o.car == nil then
            x, y = Native.position(o.to)
            if x ~= nil and (x - o.x) ^ 2 + (y - o.y) ^ 2 > o.stops ^ 2 then g, s = { x = x, y = y }, 2 end
        end
        if o.kind == "car" and g ~= nil and world.stops_at ~= nil and h ~= MINE
            and (o.x - world.x) ^ 2 + (o.y - world.y) ^ 2 < world.stops_at ^ 2 then g, s = nil, 0 end
        if o.kind == "ped" and world.no_way then g = nil end
        if o.kind == "car" and o.goal ~= nil then o.speed = s end
        if g ~= nil then
            local d = math.sqrt((g.x - o.x) ^ 2 + (g.y - o.y) ^ 2)
            local step = math.min(d, s * STEP)
            if d > 0 then o.x += (g.x - o.x) / d * step; o.y += (g.y - o.y) / d * step end
        end
    end
end
-- run_until calls run(0.1) repeatedly. Count across those calls as well as longer runs.
local frames = 0
local function run(s)
    for _ = 1, math.ceil(s / STEP) do
        now.clock += STEP
        world.y += world.vy * STEP
        if world.flee ~= nil then
            world.flee.y += world.flee.speed * STEP
            things[MINE].y = world.y
        end
        if world.coming_at <= now.clock then
            for h, o in world.coming do things[h] = o end
            table.clear(world.coming)
        end
        move()
        Driving.tick(STEP)
        Backup.tick(STEP)
        frames += 1
        if frames % (if now.backup.units > 2 then 4 else 20) == 0 then T.wait(0) end
    end
end
local function run_until(what, most)
    local t = 0
    while not what() do
        if t > most then error("it did not happen in " .. most .. " s, stage " .. tostring(now.backup.stage)) end
        run(0.1); t += 0.1
    end
end
local function units(kind)
    local out = {}
    for h, o in things do if h ~= MINE and o.kind == kind then table.insert(out, { h = h, o = o }) end end
    return out
end
local function marks() local n = 0 for _, b in blips do if b then n += 1 end end return n end
local function was(id) return table.find(told, id) ~= nil end
local function stage(s) return function() return now.backup.stage == s end end
-- nothing of ours is left: no marker, no car or officer that the game may not take back
local function clean()
    T.equal(now.backup.stage, nil); T.equal(now.backup.units, 0); T.equal(marks(), 0)
    for h, o in things do T.truthy(h == MINE or not o.ours) end
end
local function fresh()
    Backup.stop("reload"); Driving.stop()
    reset()
    now.player.ped, now.player.visible = ME, true
    now.duty.on, now.duty.agency, now.kit.car = true, "vcpd", MINE
    now.stop.driver, now.stop.chase, now.call.with = nil, nil, nil
    now.stop.driver, now.call.with, now.call.stage, now.custody.on = nil, nil, nil, false
    run(2)
    table.clear(stages)
end
local function arrived_far() -- a street 80 m from you is as close as the car gets
    fresh()
    Events.emit("backup.request")
    run_until(stage("en_route"), 20)
    world.stops_at = 80
end
local function arrived()
    fresh()
    Events.emit("backup.request")
    T.equal(now.backup.stage, "requested")
    run_until(stage("on_scene"), 60)
end

Backup.start()

T.test("backup: the lists fit together", function()
    for id, models in Officers do
        T.truthy(Agencies.get(id) ~= nil)
        T.truthy(#models > 0)
        for _, model in models do T.equal(OfficerAgency[model], id) end
    end
    for _, k in Keys do if k.id == "backup" then T.equal(k.ready, true) end end
end)

T.test("backup: comes with lights and siren, stands by without the siren, and leaves", function()
    fresh()
    Events.emit("key.backup")
    T.equal(now.backup.stage, "requested")
    T.equal(#spoken, 1)
    run_until(stage("en_route"), 20)
    local car, cop = units("car")[1], units("ped")[1]
    T.equal(#units("car"), 1); T.equal(#units("ped"), 1)
    T.truthy(math.sqrt(car.o.x ^ 2 + car.o.y ^ 2) >= 65)
    T.equal(car.o.frozen, false); T.equal(car.o.lights, true); T.equal(car.o.muted, false)
    T.truthy(was("backup.en_route") or was("backup.en_route.other"))
    run(1)
    T.equal(marks(), 1)
    run_until(stage("on_scene"), 60)
    T.equal(marks(), 0)
    T.equal(car.o.muted, true); T.equal(car.o.lights, true); T.equal(car.o.brake, true)
    T.truthy((car.o.x - 2) ^ 2 + (car.o.y - 5) ^ 2 > 4 ^ 2) -- not into your car
    run(20)
    T.equal(cop.o.car, nil)
    T.truthy((cop.o.x - world.x) ^ 2 + (cop.o.y - world.y) ^ 2 < 5 ^ 2)
    T.equal(cop.o.faces, ME)
    now.stop.driver = MINE -- stands in for whoever is stopped
    run(4)
    T.equal(cop.o.faces, MINE)
    local officer = OfficerAgency[cop.o.model]
    T.truthy(officer ~= nil)
    table.clear(told)
    Events.emit("backup.dismiss")
    T.equal(now.backup.stage, nil)
    run(60)
    T.equal(cop.o.car, car.h); T.equal(cop.o.wanders, true)
    T.equal(car.o.lights, false); T.equal(car.o.brake, false)
    T.equal(table.concat(stages, " "), "requested en_route on_scene none")
    clean()
end)

T.test("backup: the closest department first, then another one, with distinct parking positions", function()
    fresh()
    local list = Backup.departments(world.x, world.y)
    T.truthy(#list >= 2)
    T.truthy(table.find(list, "vcpd") <= 2)
    T.equal(Backup.request(), true)
    T.equal(Backup.request(), false)
    run(1.6)
    run_until(stage("on_scene"), 60)
    T.equal(Backup.request(), true)
    T.equal(now.backup.units, 2)
    run_until(function() local n = 0 for _, u in units("ped") do if u.o.car == nil then n += 1 end end return n == 2 end, 80)
    local cops, cars = units("ped"), units("car")
    T.truthy(OfficerAgency[cops[1].o.model] ~= OfficerAgency[cops[2].o.model])
    T.truthy((cars[1].o.x - cars[2].o.x) ^ 2 + (cars[1].o.y - cars[2].o.y) ^ 2 > 5 ^ 2)
    run(2)
    Events.emit("backup.dismiss")
    run(60)
    clean()
end)

T.test("backup: out of its area the local department comes first, your own second", function()
    local tried = 0
    for _, p in Places.list do
        if p.agency ~= "vcpd" and p.agency ~= "uscg" and Officers[p.agency] ~= nil and select(2, Garage.chosen(p.agency)) then
            fresh()
            local list = Backup.departments(p.x, p.y)
            T.equal(list[1], p.agency); T.truthy(table.find(list, "vcpd") <= 2)
            T.equal(table.find(list, "uscg"), nil)
            tried += 1
        end
    end
    T.truthy(tried > 0)
end)

T.test("backup: the game is slow, or does not make one", function()
    fresh()
    world.busy = 20
    Backup.request()
    run_until(stage("en_route"), 30)
    for _, wrong in { "no_car", "no_ped", "no_road", "no_seat" } do
        fresh()
        world[wrong] = true
        Backup.request()
        run(40)
        T.equal(#units("car"), 0); T.equal(#units("ped"), 0)
        T.equal(#spoken, 2) -- asked, and nobody is free
        clean()
    end
    for _, wrong in { "solid", "loads" } do
        fresh()
        world[wrong] = false
        Backup.request()
        run(40)
        T.equal(#units("car"), 0); T.equal(#units("ped"), 0)
        clean()
    end
end)

T.test("backup: comes while you drive fast, though the game takes its time to make it", function()
    for _, late in { 0.5, 1.5, 2.5, 4 } do
        fresh()
        world.car, world.speed, world.vy, world.late = MINE, 25, 25, late
        Backup.request()
        run_until(function() return now.backup.stage == "en_route" end, 40)
        local car = units("car")
        T.equal(#car, 1); T.equal(#units("ped"), 1)
        T.truthy(math.sqrt((car[1].o.x - world.x) ^ 2 + (car[1].o.y - world.y) ^ 2) >= 45) -- not put down next to you
    end
end)

T.test("backup: asks again when the game loses the officer, and gives up after three times", function()
    fresh()
    world.swallows = 2
    Backup.request()
    run_until(stage("en_route"), 40)
    fresh()
    world.swallows = 3
    Backup.request()
    run(40)
    T.equal(#units("car"), 0)
    clean()
end)

T.test("backup: in sight only when there is no other place", function()
    fresh()
    world.seen = true
    local s = Roads.search(0, 0, 4)
    while not Roads.step(s, ME) do end
    T.truthy(#s.found > 0 and s.found[1].cost >= 400)
    for _, f in s.found do T.truthy(f.spot.x ^ 2 + f.spot.y ^ 2 >= 70 ^ 2) end
end)

T.test("backup: follows you while you drive, and is no trouble when it cannot get through", function()
    fresh()
    Backup.request()
    run_until(stage("en_route"), 20)
    world.car, world.speed = MINE, 15
    local before = orders
    for _ = 1, 100 do world.y += 1.5; things[MINE].y = world.y; run(0.1) end
    T.truthy(orders > before and orders - before < 8)
    T.equal(now.backup.stage, "en_route")
    world.speed, world.car = 0, nil
    run_until(stage("on_scene"), 60)
    -- a wall far from you
    fresh()
    Backup.request()
    run_until(stage("en_route"), 20)
    -- A same-street start may now be within walking distance. Put this wall beyond 120 m.
    units("car")[1].o.y = world.y - 160
    world.wall = true
    run_until(function() return was("backup.blocked") end, 100)
    world.wall = false
    run(20)
    clean()
end)

T.test("backup: an unconfirmed stop cannot engage the handbrake or start an exit", function()
    for _, mode in { "missing", "moving" } do
        fresh()
        world.no_stop = mode
        Backup.request()
        run_until(stage("en_route"), 20)
        local car, cop = units("car")[1], units("ped")[1]
        run_until(function() return was("backup.blocked") end, 60)
        T.truthy(world.stops ~= nil and world.stops >= 2)
        T.equal(world.unsafe_brake, nil)
        T.equal(world.forced_out, nil)
        T.equal(cop.o.car, car.h)
        T.equal(table.find(stages, "on_scene"), nil)
        clean()
    end
end)

T.test("backup: an officer who does not get out is put out", function()
    fresh()
    world.refuses_out = true
    Backup.request()
    run_until(stage("on_scene"), 90)
end)

T.test("backup: refused and silently ignored exits free their slot after one fallback", function()
    for _, mode in { "refused", "ignored" } do
        fresh()
        world.refuses_out, world.warp = true, mode
        Backup.request()
        run_until(stage("en_route"), 20)
        local car, cop = units("car")[1], units("ped")[1]
        run_until(function() return was("backup.blocked") end, 60)
        T.equal(world.forced_out, 1)
        T.equal(table.find(stages, "on_scene"), nil)
        T.equal(cop.o.car, car.h)
        T.equal(car.o.lights, false)
        T.equal(car.o.brake, false)
        clean()
    end
end)

T.test("backup: the officer dies, or the car is gone", function()
    for _, what in { "dead", "car" } do
        for _, at in { "en_route", "on_scene" } do
            fresh()
            Backup.request()
            run_until(stage(at), 60)
            local cop, car = units("ped")[1], units("car")[1]
            if what == "dead" then cop.o.dead = true else cop.o.car = nil; things[car.h] = nil end
            run(1)
            T.truthy(was("backup.lost"))
            clean()
        end
    end
end)

T.test("backup: you drive off, you die, or your shift ends", function()
    arrived()
    world.y = 400
    run(15)
    T.truthy(was("backup.left"))
    run(60)
    clean()
    arrived()
    world.dead = true
    run(60)
    clean()
    arrived()
    now.duty.on = false
    Events.emit("duty.changed", { on = false })
    run(60)
    clean()
    T.equal(Backup.request(), false)
    T.truthy(was("car.off_duty"))
end)

T.test("backup: sent away at every step", function()
    for wait = 0, 30, 1.5 do
        fresh()
        Backup.request()
        run(wait)
        Events.emit("backup.dismiss")
        T.equal(now.backup.stage, nil)
        run(60)
        clean()
        if #units("ped") > 0 then T.equal(units("ped")[1].o.wanders, true) end
        table.clear(told)
        Events.emit("backup.dismiss")
        T.truthy(was("backup.none"))
    end
end)

T.test("backup: a reload at every step leaves nothing behind", function()
    for wait = 0, 30, 1.5 do
        fresh()
        Backup.request()
        run(wait)
        Backup.stop("reload")
        clean()
    end
end)

-- Somebody who runs from you, 60 m up the road, in a car or on foot.
local THEIRS, RUNNER = T.handle(50), T.handle(51)
local function runs(how)
    things[THEIRS] = { kind = "other", x = 0, y = 60, z = 4, h = 0, model = "0x9", speed = 0 }
    things[RUNNER] = { kind = "other", x = 5, y = 60, z = 4, h = 0, model = "0x8", car = if how == "vehicle" then THEIRS else nil }
    now.stop.driver, now.stop.chase = RUNNER, how
end
local function over() now.stop.chase, now.stop.driver = nil, nil end

-- Normal chase AI in this fixture does 20 m/s. The suspect and player
-- travel separately from the assigned cars. Keep moving them between all
-- orders, including refusals, so a stale coordinate can never catch up.
local function moving(pace)
    fresh()
    Backup.request()
    run_until(stage("en_route"), 20)
    runs("vehicle")
    world.flee, world.car, world.speed, world.vy = things[THEIRS], MINE, pace, pace
    world.flee.speed = pace
    local car = units("car")[1].o
    car.y = -100
    return car, units("ped")[1].o
end

T.test("chase: six moving units close real gaps, resume individual distances and retain their map shields", function()
    fresh()
    runs("vehicle")
    world.top = 42
    Backup.full()
    run_until(function()
        local count = 0
        for _, cop in units("ped") do
            if cop.o.chases == RUNNER and cop.o.gap then count += 1 end
        end
        return count == 6
    end, 100)
    world.flee, world.car, world.speed, world.vy = things[THEIRS], MINE, 26, 26
    world.flee.speed = 26
    for _, cop in units("ped") do
        local car = things[cop.o.car]
        car.y = -cop.o.gap * 1.8
    end
    run(26)
    T.equal(marks(), 6)
    T.equal(now.backup.units, 6)
    T.equal(#units("car"), 6)
    T.equal(world.relocated, nil)
    local gaps = {}
    for _, cop in units("ped") do
        local o = cop.o
        local car = things[o.car]
        T.truthy(car.rejoined and car.routes > 1 and car.routes <= 27)
        T.truthy(car.fastest > 26 and car.fastest <= 42)
        T.truthy(world.flee.y - car.y <= o.gap + 65)
        T.truthy(car.lights and not car.muted)
        T.truthy(o.gap >= 15 and not gaps[o.gap])
        gaps[o.gap] = true
    end
    Backup.dismiss()
    over()
    run(5)
    clean()
end)

T.test("chase: refusal tracks the fleeing driver even when the player is parked", function()
    local car, cop = moving(25)
    world.car, world.speed, world.vy = nil, 0, 0
    world.no_chase, world.top = true, 32
    run(3)
    T.equal(world.rejected, 1)
    T.truthy(car.target > 60 and car.routes >= 2 and car.routes <= 3)
    T.truthy(car.fastest > 25 and car.fastest <= world.top)
    T.equal(world.stops, nil)
    world.no_chase = false
    run_until(function() return cop.chases == RUNNER end, 4)
    T.equal(cop.gap, 15)
    T.equal(world.relocated, nil)
    -- A foot pursuit replaces the road target, without waiting out an old refusal.
    local prior = orders
    now.stop.chase, things[RUNNER].car = "foot", nil
    run(0.5)
    T.truthy(orders > prior)
    T.equal(cop.chases, nil)
    Backup.stop("reload")
    clean()
end)

T.test("chase: an ignored order with an elevated road recovers when the street is readable", function()
    local car, cop = moving(24)
    world.ignore_chase, world.road_z = true, 17
    run(3)
    T.equal(world.chases, 1)
    T.equal(car.routes, nil)
    world.road_z = 4
    run(1.2)
    T.truthy(car.routes and car.routes <= 2)
    T.truthy(car.fastest > 24 and car.fastest <= 38)
    world.ignore_chase = false
    run_until(function() return car.rejoined == true end, 25)
    T.equal(cop.chases, RUNNER)
    T.equal(world.relocated, nil)
    Backup.stop("reload")
    clean()
end)

T.test("chase: missing telemetry, a changed wheel and a refused road task cannot trigger unsafe catch-up", function()
    local car, cop = moving(22)
    things[RUNNER].car = nil
    run(1)
    things[RUNNER].car, world.flee.unreadable_speed = THEIRS, true
    run(1)
    T.equal(world.chases, nil)
    T.equal(car.routes, nil)
    world.flee.unreadable_speed = nil
    run(0.6)
    T.equal(cop.chases, RUNNER)
    world.refuse_route = true
    run(4)
    T.truthy(car.routes and car.routes <= 4)
    T.equal(cop.chases, RUNNER)
    world.refuse_route = false
    run_until(function() return car.rejoined == true end, 25)
    T.equal(world.relocated, nil)
    Backup.stop("reload")
    clean()
end)

T.test("chase: a blocked response is bounded even when both driving requests are refused", function()
    local car = moving(8)
    world.no_chase, world.refuse_route = true, true
    run_until(function() return was("backup.blocked") end, 33)
    T.truthy(world.rejected >= 2 and world.rejected <= 7)
    T.truthy(car.routes >= 2 and car.routes <= 32)
    T.equal(world.relocated, nil)
    T.equal(world.forced_out, nil)
    run(5)
    clean()
end)

T.test("chase: a fleeing suspect interrupts an unconfirmed officer exit", function()
    fresh()
    world.refuses_out = true
    Backup.request()
    run_until(function()
        local car = units("car")[1]
        return car ~= nil and car.o.brake and car.o.muted
    end, 30)
    run(1)
    runs("vehicle")
    run(1)
    local cop, car = units("ped")[1].o, units("car")[1].o
    T.equal(cop.chases, RUNNER)
    T.equal(car.brake, false)
    T.equal(car.muted, false)
    T.equal(world.entries, nil)
    T.equal(world.forced_out, nil)
    Backup.stop("reload")
    clean()
end)

T.test("chase: a unit on its way goes after the car that runs, and comes to you when it is over", function()
    fresh(); Events.emit("backup.request"); run_until(stage("en_route"), 20)
    runs("vehicle"); run(4)
    local cop, car = units("ped")[1].o, units("car")[1].o
    T.equal(cop.chases, RUNNER); T.equal(world.chases, 1)
    run(10); T.equal(now.backup.stage, "en_route"); T.equal(car.muted, false)
    world.wall = true; car.speed = 0; car.goal = nil; run(6); T.truthy(world.chases >= 2) -- stuck: told again
    world.wall = false; run(260); T.equal(now.backup.stage, "en_route") -- as long as it takes
    over(); run_until(stage("on_scene"), 60); T.equal(cop.chases, nil)
    Backup.dismiss(); run(40); clean()
end)

T.test("chase: an officer who stands there gets back in for it, with the siren on again", function()
    arrived(); local cop, car = units("ped")[1].o, units("car")[1].o
    T.equal(car.muted, true); T.equal(#now.backup.officers, 1)
    runs("vehicle"); run(2)
    T.truthy(cop.car); T.equal(cop.chases, RUNNER); T.equal(car.muted, false); T.equal(car.brake, false)
    T.equal(#now.backup.officers, 0); T.equal(now.backup.stage, "en_route")
    over(); run_until(stage("on_scene"), 60)
end)

T.test("chase: forced re-entry needs readback, and a failed attempt frees the slot", function()
    for _, mode in { "ignored", "refused", "works" } do
        arrived()
        local car, cop = units("car")[1], units("ped")[1]
        world.watch, world.stall_entry, world.warp = car.h, true, mode
        runs("vehicle")
        run_until(function() return world.forced_in ~= nil end, 15)
        T.equal(cop.o.chases, nil)
        T.truthy(world.entries > 0 and world.entries <= 3)
        run(3)
        T.equal(world.forced_in, 1)
        if mode == "works" then
            T.equal(cop.o.car, car.h)
            T.equal(cop.o.chases, RUNNER)
            T.equal(was("backup.blocked"), false)
            Backup.dismiss()
            run(5)
        else
            T.truthy(was("backup.blocked"))
            T.equal(cop.o.car, nil)
            T.equal(cop.o.entering, nil)
            T.equal(world.chases, nil)
            T.equal(car.o.lights, false)
            T.equal(car.o.brake, false)
        end
        clean()
    end
end)

T.test("chase: a missing handle or failed seat check is never evidence of a free seat", function()
    for _, reason in { "driver", "vehicle", "malformed", "free", "reserved" } do
        arrived()
        world.watch, world.seat_fault = units("car")[1].h, reason
        runs("vehicle")
        run(16)
        T.equal(world.entries, nil)
        T.equal(world.forced_in, nil)
        T.truthy(was("backup.blocked"))
        clean()
    end
end)

T.test("chase: a transient seat failure recovers, a different car is never taken", function()
    arrived()
    local car, cop = units("car")[1], units("ped")[1]
    world.watch, world.seat_fault = car.h, "driver"
    runs("vehicle")
    run(1)
    T.equal(world.entries, nil)
    world.seat_fault = nil
    run(2)
    T.equal(cop.o.chases, RUNNER)
    T.equal(world.forced_in, nil)
    arrived()
    car, cop = units("car")[1], units("ped")[1]
    world.watch, cop.o.car = car.h, MINE
    runs("vehicle")
    run(2)
    T.equal(cop.o.car, MINE)
    T.equal(world.entries, nil)
    T.equal(world.forced_in, nil)
    T.equal(world.forced_out, nil)
    clean()
end)

T.test("backup: a driver taking the wheel cancels pending boarding during pursuit and dismissal", function()
    for _, chase in { true, false } do
        arrived()
        local car, cop = units("car")[1], units("ped")[1]
        cop.o.x, cop.o.y = car.o.x + 1, car.o.y
        world.watch, world.stall_entry = car.h, true
        if chase then runs("vehicle") else Backup.dismiss() end
        run_until(function() return cop.o.entering == car.h end, 2)
        local stranger = { kind = "other", model = "0xFF", car = car.h }
        things[T.handle(66)] = stranger
        run(20)
        T.equal(world.entries, 1)
        T.equal(world.forced_in, nil)
        T.equal(cop.o.entering, nil)
        T.equal(cop.o.car, nil)
        T.equal(stranger.car, car.h)
        T.equal(stranger.wanders, nil)
        T.equal(stranger.holding, nil)
        T.equal(stranger.ours, nil)
        clean()
    end
end)

T.test("chase: on foot the officer runs after them, and stands by you again after it", function()
    arrived(); local cop = units("ped")[1].o
    runs("foot"); run(2); T.equal(cop.to, RUNNER)
    run(40); T.truthy(math.abs(cop.y - 60) < 3); T.equal(now.backup.stage, "on_scene")
    over(); run(5); T.equal(cop.to, ME)
end)

T.test("chase: a refused order still has a road response, and sending them away works in every step", function()
    fresh(); world.no_chase = true; runs("vehicle"); Events.emit("backup.request"); run_until(stage("en_route"), 20); run(3)
    T.truthy(orders > 0); T.equal(units("ped")[1].o.chases, nil)
    T.equal(world.rejected, 1)
    world.no_chase = false
    run_until(function() return units("ped")[1].o.chases == RUNNER end, 15)
    for _, how in { "vehicle", "foot" } do
        for _, wait in { 0.3, 5 } do
            arrived(); runs(how); run(wait); Backup.dismiss(); over(); run(45); clean()
        end
    end
    arrived(); runs("vehicle"); run(0.3); Backup.stop("reload"); clean()
end)

T.test("backup: goes back by itself once it is over and you sit in your car, and not before", function()
    for _, what in { "stop", "custody", "call" } do
        arrived()
        if what == "stop" then now.stop.driver = MINE elseif what == "custody" then now.custody.on = true else now.call.stage = "on_scene" end
        run(2)
        world.car = MINE -- to look something up
        run(10)
        T.equal(now.backup.stage, "on_scene")
        world.car = nil
        now.stop.driver, now.custody.on, now.call.stage = nil, false, nil
        run(10)
        T.equal(now.backup.stage, "on_scene") -- you are still on foot
        world.car = MINE
        run(4)
        T.truthy(was("backup.done"))
        run(60)
        clean()
    end
end)

T.test("backup: turns back on its way when it is over before it is there", function()
    fresh()
    now.stop.driver = MINE
    Backup.request()
    run_until(stage("en_route"), 20)
    world.wall = true
    run(1)
    now.stop.driver, world.car = nil, MINE
    run(4)
    T.truthy(was("backup.done"))
    world.wall = false
    run(20)
    clean()
end)

T.test("backup: does not stand in front of your car, but stays with a stopped driver", function()
    for _, what in { "nothing", "custody", "stop" } do
        arrived()
        run(5)
        local cop, car = units("ped")[1], units("car")[1]
        cop.o.x, cop.o.y = 2, 9 -- ahead of your car
        if what ~= "nothing" then now.stop.driver = MINE end
        now.custody.on = what == "custody"
        world.car = MINE
        run(20)
        T.equal(now.backup.stage, "on_scene") -- nothing is over yet
        T.equal(cop.o.to == car.h, what ~= "stop")
        if what ~= "stop" then T.truthy((cop.o.x - car.o.x) ^ 2 + (cop.o.y - car.o.y) ^ 2 <= 5.1 ^ 2) end
        world.car = nil
        run(20)
        T.truthy((cop.o.x - world.x) ^ 2 + (cop.o.y - world.y) ^ 2 < 7 ^ 2)
    end
end)

T.test("backup: where the car cannot get to you the officer walks the rest", function()
    arrived_far()
    run_until(function() return was("backup.walks") end, 30)
    T.equal(now.backup.stage, "en_route") -- nobody says they are with you
    run(1)
    T.equal(marks(), 1)
    run_until(stage("on_scene"), 60)
    local cop = units("ped")[1].o
    T.truthy((cop.x - world.x) ^ 2 + (cop.y - world.y) ^ 2 <= 8 ^ 2)
    run(1)
    T.equal(marks(), 0)
    Events.emit("backup.dismiss")
    run(60)
    clean()
    -- no way on foot either
    arrived_far()
    world.no_way = true
    run_until(function() return was("backup.waits") end, 60)
    local n = 0
    run(40)
    for _, id in told do if id == "backup.waits" then n += 1 end end
    T.equal(n, 1); T.equal(marks(), 1); T.equal(now.backup.stage, "en_route")
    Events.emit("backup.dismiss")
    world.no_way = false
    run(60)
    clean()
end)

local function order(token, name)
    Events.emit("backup.command", { token = token, order = name })
end

T.test("backup: reported response times include the wait for a second slot to start", function()
    fresh()
    local Log = require("lfr/core/log")
    local saved, times = Log.info, {}
    Log.info = function(line)
        local slot, event, elapsed = string.match(line, "^backup: unit (%d) ([a-z_]+) token %d+ after (%d+%.%d) s$")
        if slot and (event == "en_route" or event == "on_scene") then
            times[slot .. event] = tonumber(elapsed)
        end
        saved(line)
    end
    local start = now.clock
    Events.emit("backup.full")
    run_until(function() return #now.backup.officers == 6 end, 150)
    Log.info = saved
    local last = 0
    for i = 1, 6 do
        local sent, arrived = times[i .. "en_route"], times[i .. "on_scene"]
        T.truthy(sent and arrived and sent > last and arrived > sent)
        T.truthy(arrived <= now.clock - start + 0.1)
        last = sent
    end
    Backup.dismiss()
    run(65)
    clean()
end)

T.test("backup: six independent slots, once per wave, a seventh refused and a gap filled safely", function()
    fresh()
    Events.emit("backup.full")
    T.equal(Backup.MAX, 6)
    T.equal(now.backup.units, 6)
    T.equal(#spoken, 1)
    T.equal(#units("car"), 0)
    T.truthy(was("backup.wave"))
    local tokens = {}
    for i = 1, 6 do
        local u = Backup.view(i)
        T.truthy(u and not u.ready and not tokens[u.token])
        tokens[u.token] = true
    end
    T.equal(Backup.request(), false)
    T.truthy(was("backup.max"))
    run_until(function() return #now.backup.officers == 6 end, 150)
    T.equal(#units("car"), 6)
    T.equal(#units("ped"), 6)
    local parked = units("car")
    for i, car in parked do
        for j = 1, i - 1 do
            local other = parked[j].o
            T.truthy((car.o.x - other.x)^2 + (car.o.y - other.y)^2 > 5^2,
                string.format("units at %.1f,%.1f and %.1f,%.1f", car.o.x, car.o.y, other.x, other.y))
        end
    end
    T.equal(#spoken, 3)
    local sixth, third = Backup.view(6), Backup.view(3)
    order(sixth.token, "hold")
    T.truthy(Backup.view(6).held)
    order(third.token, "dismiss")
    T.equal(Backup.view(3), nil)
    T.equal(now.backup.units, 5)
    T.truthy(Backup.request())
    T.truthy(Backup.view(3).token ~= third.token)
    order(third.token, "dismiss")
    T.equal(now.backup.units, 6)
    T.equal(Backup.view(6).token, sixth.token)
    T.truthy(Backup.view(6).held)
    Backup.dismiss()
    run(65)
    clean()
end)

T.test("backup: one key request followed by all remaining units, cancelled before creation", function()
    fresh()
    Events.emit("key.backup")
    local first = Backup.view(1)
    Events.emit("backup.full")
    T.equal(now.backup.units, 6)
    T.equal(first.token, Backup.view(1).token)
    order(Backup.view(2).token, "dismiss")
    T.equal(now.backup.units, 5)
    Backup.dismiss()
    run(3)
    T.equal(#units("car"), 0)
    clean()
end)

T.test("backup: end a chase or cancel an accepted call before the six cars are made", function()
    for _, why in { "pursuit", "call" } do
        fresh()
        world.car, world.loads = MINE, false
        if why == "pursuit" then runs("vehicle") else now.call.stage = "en_route" end
        T.truthy(Backup.full())
        if why == "pursuit" then run(0.25) end
        over()
        now.call.stage, world.loads = nil, true
        run(1)
        T.equal(now.backup.units, 6)
        T.equal(#units("car"), 0)
        run(3.5)
        clean()
        T.equal(#units("car"), 0)
        T.equal(#spoken, 1)
        local n = 0
        for _, id in told do if id == "backup.finished" then n += 1 end end
        T.equal(n, 1)
    end
end)

T.test("backup: a brief gap before custody preserves the pending response", function()
    fresh()
    world.car, world.loads = MINE, false
    runs("vehicle")
    T.truthy(Backup.full())
    over()
    run(1)
    now.custody.on, world.loads = true, true
    run_until(stage("en_route"), 20)
    T.equal(now.backup.units, 6)
    T.equal(was("backup.finished"), false)
    Backup.dismiss()
    run(5)
    clean()
end)

T.test("backup: six pursuit cars receive distinct following distances and leave on duty end", function()
    fresh()
    runs("vehicle")
    T.truthy(Backup.full())
    run_until(function()
        local n = 0
        for _, u in units("ped") do if u.o.chases == RUNNER and u.o.gap then n += 1 end end
        return n == 6
    end, 100)
    local gaps = {}
    for _, u in units("ped") do
        T.truthy(u.o.gap >= 15 and not gaps[u.o.gap])
        gaps[u.o.gap] = true
    end
    T.equal(#units("car"), 6)
    run(0.6)
    T.equal(marks(), 6)
    now.duty.on = false
    Events.emit("duty.changed", { on = false })
    over()
    run(5)
    clean()
end)

T.test("backup: hold a post during a chase, then regroup on foot", function()
    T.wait(0)
    arrived()
    T.wait(0)
    local cop = units("ped")[1].o
    local first = Backup.view(1)
    T.truthy(first.ready); T.equal(first.held, false)
    T.equal(first.stage, "on_scene"); T.equal(Backup.view(2), nil)
    local x, y = cop.x, cop.y
    order(first.token, "hold")
    T.truthy(cop.holding); T.truthy(Backup.view(1).held)
    T.equal(#now.backup.officers, 0)
    runs("foot"); run(4)
    runs("vehicle"); run(4)
    T.equal(cop.car, nil); T.equal(cop.to, nil)
    T.equal(cop.x, x); T.equal(cop.y, y); T.equal(marks(), 1)
    over()
    world.car = MINE
    run(45)
    T.equal(now.backup.units, 1)
    world.car, world.y = nil, y + 30
    order(first.token, "regroup")
    run(1)
    T.equal(Backup.view(1).held, false); T.equal(cop.holding, false)
    T.equal(#now.backup.officers, 1); T.equal(cop.to, ME)
    T.equal(marks(), 0)
    run(20)
    T.truthy(math.abs(cop.y - world.y) < 5)
    Backup.dismiss(); run(60); clean()
end)

T.test("backup: dismiss one patrol without changing the other, never retarget a stale command", function()
    T.wait(0)
    arrived()
    T.wait(0)
    local first = Backup.view(1)
    T.truthy(Backup.request())
    local second = Backup.view(2)
    T.equal(second.stage, "requested"); T.equal(second.ready, false)
    order(second.token, "hold")
    T.equal(Backup.view(2).held, false)
    for _ = 1, 60 do
        T.wait(0)
        run(1)
        if Backup.view(2).ready then break end
    end
    T.truthy(Backup.view(2).ready)
    order(second.token, "hold")
    order(first.token, "dismiss")
    T.equal(now.backup.units, 1); T.equal(Backup.view(1), nil)
    T.truthy(Backup.view(2).held); T.equal(Backup.view(2).token, second.token)
    run(40)
    T.truthy(Backup.request())
    local nextUnit = Backup.view(1)
    T.truthy(nextUnit.token ~= first.token)
    order(first.token, "dismiss")
    order(second.token, "go")
    Events.emit("backup.command", nil)
    T.equal(now.backup.units, 2); T.truthy(Backup.view(2).held)
    order(nextUnit.token, "dismiss") -- still loading
    T.equal(Backup.view(1), nil)
    order(second.token, "dismiss")
    run(60); clean()
end)

T.test("backup: a refused hold or regroup does not claim success, and a broken hold is reported", function()
    T.wait(0)
    arrived()
    T.wait(0)
    local token = Backup.view(1).token
    world.refuse_hold = true
    order(token, "hold")
    T.truthy(was("backup.order_failed")); T.equal(Backup.view(1).held, false)
    world.refuse_hold = false
    order(token, "hold")
    world.refuse_clear = true
    order(token, "regroup")
    T.truthy(Backup.view(1).held)
    world.refuse_clear = false
    order(token, "regroup")
    world.y = 30
    run(1)
    world.ignore_hold = true
    table.clear(told)
    order(token, "hold")
    run(4)
    T.truthy(was("backup.order_failed")); T.equal(Backup.view(1).held, false)
    Backup.stop("reload"); clean()
end)

T.test("backup: hold releases on distance, removal and loss without touching replacements", function()
    for _, reason in { "away", "reload", "car", "officer", "off_duty" } do
        T.wait(0)
        arrived()
        T.wait(0)
        local cop, car = units("ped")[1].o, units("car")[1].o
        local token = Backup.view(1).token
        order(token, "hold")
        run(1)
        if reason == "away" then
            world.y = 400; run(60)
        elseif reason == "reload" then
            Backup.stop("reload")
        elseif reason == "car" then
            car.model, car.ours = "another car", false
            run(1)
            T.truthy(car.lights); T.truthy(car.brake)
        elseif reason == "officer" then
            cop.model, cop.ours = "another officer", false
            run(1)
            T.truthy(cop.holding) -- no task was cleared on the replacement
        else
            now.duty.on = false
            Events.emit("duty.changed", { on = false })
            run(60)
        end
        if reason ~= "officer" then T.equal(cop.holding, false) end
        T.equal(Backup.view(1), nil)
        clean()
        T.wait(0)
    end
end)

T.test("backup: recheck one unreadable model at 38 seconds without losing a verified unit", function()
    T.wait(0)
    arrived()
    local first = Backup.view(1)
    local cop, car = units("ped")[1], units("car")[1]
    order(first.token, "hold")
    run(37.95)
    for _, h in { car.h, cop.h } do
        world.unreadable, world.misses = h, 1
        run(0.05)
        T.equal(world.misses, 0)
        T.truthy(Backup.view(1).held)
        T.equal(Backup.view(1).token, first.token)
        T.truthy(cop.o.ours and car.o.ours and cop.o.holding)
        T.equal(was("backup.lost"), false)
    end
    run(5)
    -- With two failed reads there is no further order. The cleanup reads verify the originals.
    world.unreadable, world.misses = cop.h, 2
    run(1)
    T.truthy(was("backup.lost"))
    T.equal(cop.o.holding, false)
    clean()
end)

T.test("backup: a missed seat read needs both an occupied car and a confirmed driver", function()
    T.wait(0)
    fresh()
    Backup.request()
    run_until(stage("en_route"), 20)
    local car, cop = units("car")[1], units("ped")[1]
    world.missed_seat = car.h
    run(0.05)
    T.equal(world.missed_seat, nil)
    T.equal(now.backup.stage, "en_route")
    T.equal(was("backup.lost"), false)
    cop.o.car = nil
    run(0.05)
    T.truthy(was("backup.lost"))
    clean()
end)

T.test("backup: missing positions are never proof that you drove off", function()
    for _, hold in { false, true } do
        T.wait(0)
        arrived()
        local first, cop = Backup.view(1), units("ped")[1]
        if hold then order(first.token, "hold") end
        world.no_position = ME
        run(40)
        T.equal(was("backup.left"), false)
        T.equal(Backup.view(1).token, first.token)
        T.equal(Backup.view(1).held, hold)
        world.no_position = nil
        world.car, world.y = MINE, 400
        run(8)
        world.no_position = cop.h
        run(3)
        world.no_position = nil
        run(8)
        T.equal(now.backup.units, 1)
        run(3)
        T.truthy(was("backup.left"))
        run(60)
        clean()
    end
end)

T.test("backup: a chase breaks the drive-off countdown", function()
    T.wait(0)
    arrived()
    world.y = 400
    run(8)
    runs("foot")
    run(5)
    over()
    run(8)
    T.equal(now.backup.units, 1)
    T.equal(was("backup.left"), false)
    run(3)
    T.truthy(was("backup.left"))
    run(60)
    clean()
end)

T.test("backup: regroup after a completed call does not dismiss the officer on a stale timer", function()
    T.wait(0)
    arrived()
    local token = Backup.view(1).token
    now.call.stage = "on_scene"
    run(1)
    now.call.stage, world.car = nil, MINE
    run(2)
    order(token, "hold")
    run(40)
    order(token, "regroup")
    run(5)
    T.equal(was("backup.done"), false)
    T.equal(Backup.view(1).token, token)
    now.call.stage = "on_scene"
    run(1)
    now.call.stage = nil
    run(4)
    T.truthy(was("backup.done"))
    run(60)
    clean()
end)

T.test("backup: without a stop nobody speaks of one", function()
    local heard = 0
    for i = 1, 60 do
        fresh()
        T.wait(1)
        now.stop.driver = if i > 30 then MINE else nil
        Backup.request()
        T.equal(string.find(spoken[1], "\n", 1, true) ~= nil, true) -- you and dispatch
        if string.find(spoken[1], "this stop", 1, true) then T.truthy(i > 30); heard += 1 end
    end
    T.truthy(heard > 0)
end)

T.test("backup: when the traffic stop's part fails, everything goes back and nobody is sent any more", function()
    arrived()
    Events.emit("module.failed", "stop")
    clean()
    run(2)
    T.equal(Backup.request(), false)
    clean()
end)

T.test("arrival reservations: an ambulance and six patrol cars share a curb with separate spaces", function()
    fresh()
    local cars = {}
    local spots = {}
    for i = 1, 7 do
        local h = T.handle(860 + i)
        cars[i] = h
        local preferred = Roads.scene(0, 0, 4, nil, if i == 2 then 1 else math.max(0, i - 2))
        local got = Roads.reserve(h, preferred, false)
        T.truthy(got ~= nil)
        for _, s in spots do T.truthy((got.x - s.x)^2 + (got.y - s.y)^2 >= 8^2) end
        table.insert(spots, got)
    end
    local car, first = cars[1], spots[1]
    T.equal(Roads.reserve(car, first, false), first)
    Roads.release(car)
    T.equal(Roads.reserve(car, first, false), first)
    for _, h in cars do Roads.release(h) end
    T.equal(Roads.reserve(cars[2], first, false), first)
    world.no_road = true
    T.equal(Roads.reserve(car, first, false), nil)
    world.no_road = false
    local tow = Roads.reserve(car, first, true)
    T.truthy(tow ~= nil and tow.y > first.y)
    Roads.release(car)
    Roads.release(cars[2])
    clean()
end)
