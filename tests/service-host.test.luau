--!nonstrict
-- The services in a stand-in for the game: a tow truck, medics, firefighters, the coroner, a helicopter, a roadblock and a tire strip.
local T = require("vise_test")
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Parts = require("lfr/world/car_parts")
local Units = require("lfr/data/service_units")
local Driving = require("lfr/stop/driving")
local Roads = require("lfr/backup/roads")
local GameUI = require("game_ui")
local Motion = require("lfr/services/motion")
local Roadwork = require("lfr/services/roadwork")
local Settings = require("lfr/core/settings")
local Host = require("lfr/services/host")
local Pickup = require("lfr/services/pickup")
local Backup = require("lfr/backup/backup")

local ME, MINE = T.handle(1), T.handle(2)
local STRIP = "0x4CBAC5C3F119EDA8"
local now = State.now
local STEP = 0.05
local world, things, told, spoken, blips
local made = 0

local function reset()
    world = { clips = {}, loaded = {}, playing = {}, lights = {}, x = 0, y = 0, z = 4, dead = false, wall = false, hopeless = false, blocked = false, bridge = false, no_attach = false, shy = false, stands = nil, no_roads = 0, made = {}, freeway = nil, sweeps = {} }
    things, told, spoken, blips = {}, {}, {}, {}
    things[MINE] = { kind = 1, x = 2, y = -12, z = 4, h = 0, model = "0x1", speed = 0 }
end
reset()

-- Keep the last transfer milestone in assertion failures, with the precise
-- stage and measured spacing when a crew stops short.
local info = Log.info
Log.info = function(line)
    if string.match(line, "^services: ems ") or string.match(line, "^services: coroner ") then
        if string.find(line, " transfer", 1, true) or string.find(line, " crew ", 1, true) then world.transfer = line end
    end
    info(line)
end

local function handle() made += 1 return T.handle(100 + made) end
local function add(kind, x, y, more)
    local h = handle()
    local o = { kind = kind, x = x, y = y, z = 4, h = 0, model = if kind == 2 then "0x22" else "0x33", speed = 0, health = 100 }
    for k, v in more or {} do o[k] = v end
    things[h] = o
    return h, o
end
local function at(h)
    if h == ME then return world.x, world.y, world.z end
    local o = things[h]
    if o == nil then return nil, nil, nil end
    if o.fixed then return o.fixed.x, o.fixed.y, o.fixed.z end
    if o.on ~= nil and (o.kind == 2 or o.kind == 1) and o.offset ~= nil then
        local x, y, z = at(o.on)
        return x + o.offset.x, y + o.offset.y, z + o.offset.z
    end
    if o.on ~= nil then return at(o.on) end
    if o.car ~= nil and things[o.car] ~= nil then return at(o.car) end
    return o.x, o.y, o.z
end
Native.exists = function(h) return h == ME or things[h] ~= nil end
Native.delete = function(h) things[h] = nil end
Native.is_dead = function(h) return if h == ME then world.dead else things[h] ~= nil and (things[h].dead == true or things[h].dying == true) end
Native.model = function(h)
    if h == world.blind then return nil end
    return things[h] and things[h].model
end
Native.vehicle = function(h) return if h == ME then world.car else things[h] and things[h].car end
Native.in_seat = function(h, seat)
    for ped, o in things do if o.car == h and (o.seat or -1) == seat then return ped end end
    return nil
end
Native.driver = function(h) return Native.in_seat(h, -1) end
Native.position = function(h)
    if world.no_position and world.no_position == h then return nil, nil, nil end
    local x, y, z = at(h)
    local o = things[h]
    if world.late_strip and o and o.model == STRIP and o.hidden == false and not o.answered then
        o.answered = true
        world.late_reads = (world.late_reads or 0) + 1
        return x, y, 26 -- the first read of each section still gives its height before reveal
    end
    return x, y, z
end
Native.place = function(h, x, y, z)
    local o = things[h]
    if o.model == Units.helicopter.model and z > 55 then
        world.launches = (world.launches or 0) + 1
        if world.ignore_air then return end
    end
    if o.hidden and o.kind == 1 then
        if world.gear_fault == "side" then x += 0.30 end
        if world.gear_fault == "gap" then x -= 0.09 end
    end
    if world.track_move and (o.model == Units.fire.model or o == world.transport) and o.goal ~= nil then
        world.moved_at = now.clock
        world.move_from, world.move_to = math.sqrt(o.x ^ 2 + o.y ^ 2), math.sqrt(x ^ 2 + y ^ 2)
        if world.refuse_move then return end
    end
    o.x, o.y, o.z = x, y, z
end
Native.freeze = function(h, on) things[h].frozen = on end
Native.let_go = function(h)
    local o = things[h]
    if o ~= nil then o.ours, o.released = false, (o.released or 0) + 1 end
end
local function near(kind)
    local out = {}
    for h, o in things do
        local x, y = at(h)
        if o.kind == kind and not (kind == 2 and o.fallen) and not (world.shy and kind == 2 and (o.car ~= nil or (o.born or 0) > now.clock - 0.3)) and (x - world.x) ^ 2 + (y - world.y) ^ 2 < 50 ^ 2 then table.insert(out, h) end
    end
    return out
end
Nearby.people = function() return near(2) end
Nearby.vehicles = function() return near(1) end
Parts.all = function() return {} end
Parts.livery = function() return nil end
Parts.missing_lights = function() return {} end
Parts.is_emergency = function() return false end
Parts.add = function(car, part) local o = things[car]; o.parts = o.parts or {}; table.insert(o.parts, part) end

local function create(kind, a)
    made += 1
    world.made[a[1]] = (world.made[a[1]] or 0) + 1
    things[T.handle(100 + made)] = { kind = kind, x = a[2], y = a[3], z = a[4], h = 0, model = a[1], speed = 0, health = 100, born = now.clock }
    return true, 1
end
Native.call = function(name, _, ...)
    local a = { ... }
    local o = things[a[1]]
    if name == "STREAMING::DOES_ANIM_DICT_EXIST" then return true, world.anim ~= "missing"
    elseif name == "STREAMING::REQUEST_ANIM_DICT" then world.loaded[a[1]] = now.clock
    elseif name == "STREAMING::HAS_ANIM_DICT_LOADED" then
        return true, world.anim ~= "timeout" and now.clock - world.loaded[a[1]] >= 0.1
    elseif name == "STREAMING::REMOVE_ANIM_DICT" then world.loaded[a[1]] = nil
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then
        if world.anim == "refused" then return false end
        local dict, clip = buffer.readu32(a[2], 8), buffer.readu32(a[2], 12)
        T.truthy(o ~= nil and o.kind == 2 and o.car == nil)
        T.truthy(buffer.readi32(a[2], 0x28) > 0)
        world.clips[clip] = a[1]
        world.playing[a[1]] = { dict, clip, now.clock }
    elseif name == "ENTITY::IS_ENTITY_PLAYING_ANIM" then
        local p = world.playing[a[1]]
        return true, world.anim ~= "dropped" and p ~= nil and p[1] == a[2] and p[2] == a[3]
    elseif name == "TASK::STOP_ANIM_TASK" then
        local p = world.playing[a[1]]
        if p ~= nil and p[1] == a[2] and p[2] == a[3] then world.playing[a[1]] = nil end
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then
        if a[2] == vise.joaat("SKEL_R_Hand") then return true, 11 end
        if a[2] == vise.joaat("SKEL_L_Hand") then return true, 12 end
        if a[2] == vise.joaat("SKEL_Pelvis") then return true, 13 end
        return true, 4
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then
        if a[2] == 13 then return true, at(a[1]) end
        if a[2] == 11 or a[2] == 12 then
            local x, c, s = if a[2] == 11 then 0.18 else -0.18, math.cos(o.h), math.sin(o.h)
            local z = o.z
            local playing = world.playing[a[1]]
            if playing and playing[2] == vise.joaat("pickup_ped1") then
                -- The crew got out at vehicle height. Their hands go down to
                -- the road and rise over the course of the pickup.
                local f = math.clamp((now.clock - playing[3] - 0.85) / 1.65, 0, 1)
                z = 3.92 + (o.z - 3.92) * f
            end
            return true, o.x + x * c - 0.52 * s, o.y + x * s + 0.52 * c, z
        end
        return false
    elseif name == "VEHICLE::_DOES_VEHICLE_HAVE_DOOR" then return true, a[2] == 5
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_OPEN" then o.open = a[2]
    elseif name == "VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO" then return true, if o.open == a[2] then 1 else 0
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_SHUT" then o.open = nil
    elseif name == "TASK::TASK_LOOK_AT_ENTITY" then o.look = a[2]
    elseif name == "VEHICLE::_SET_VEHICLE_SPECIAL_LIGHTS" and a[2] then table.insert(world.lights, now.clock)
    elseif name == "STREAMING::HAS_MODEL_LOADED" then return true, true
    elseif name == "VISE::_CREATE_VEHICLE" then return create(1, a)
    elseif name == "VISE::_CREATE_PED" then return create(2, a)
    elseif name == "VISE::_CREATE_OBJECT" then return create(3, a)
    elseif name == "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" then
        for h, o in things do
            if o.kind == 3 and not o.frozen and (o.x - a[1]) ^ 2 + (o.y - a[2]) ^ 2 + (o.z - a[3]) ^ 2 < a[4] ^ 2 then return true, h end
        end
        return true, nil
    elseif name == "VEHICLE::GET_CLOSEST_VEHICLE" then return true, nil
    elseif name == "PED::GET_CLOSEST_PED" then -- it also gives those who sit in a car
        for h, one in things do
            if world.shy and one.kind == 2 and one.car ~= nil and one.car ~= MINE then
                buffer.writestring(a[7], 0, h)
                return true, true
            end
        end
        return true, false
    elseif name == "MISC::GET_MODEL_DIMENSIONS" then
        local w, l = 1, 2.3
        if a[1] == "0xB1CE" then
            if world.size_pending then return false end
            w, l = 0.45, 1.1
        end
        if a[1] == Units.tow.model then l = 5 elseif a[1] == "0xB16" then l = 6 elseif a[1] == STRIP then w, l = 1.5, 0.3 end
        if a[1] == STRIP and world.strip_y then w, l = l, w end
        for i, v in { -w, -l, -0.6 } do buffer.writef32(a[2], (i - 1) * 4, v) end
        for i, v in { w, l, 1 } do buffer.writef32(a[3], (i - 1) * 4, v) end
    elseif name == "VEHICLE::IS_THIS_MODEL_A_CAR" then return true, a[1] ~= "0xB1CE" and a[1] ~= "0xC1CE"
    elseif name == "VEHICLE::IS_THIS_MODEL_A_BIKE" then return true, a[1] == "0xB1CE" or a[1] == "0xC1CE"
    elseif name == "VEHICLE::IS_THIS_MODEL_A_BICYCLE" then return true, a[1] == "0xC1CE"
    elseif name == "VEHICLE::GET_VEHICLE_MODEL_NUMBER_OF_SEATS" then return true, if a[1] == "0xB1CE" then 2 else 5
    elseif name == "VEHICLE::GET_PED_IN_VEHICLE_SEAT" then
        if o and o.model == "0xB1CE" and a[2] > 0 then return false end
        if world.watch == a[1] and world.missed == a[2] then return false end
        return true, Native.in_seat(a[1], a[2]) or string.rep("\0", 16)
    elseif name == "PED::GET_VEHICLE_PED_IS_USING" then return true, Native.vehicle(a[1]) or string.rep("\0", 16)
    elseif name == "PED::GET_SEAT_PED_IS_USING" then return true, o.seat or -1
    elseif name == "PED::_WARP_PED_OUT_OF_VEHICLE" then
        local seat = o.seat or -1
        T.truthy(o.dead and o.car ~= nil and Native.in_seat(o.car, seat) == a[1])
        local x, y, z = at(o.car)
        o.x, o.y, o.z = x + (if seat == -1 or seat == 1 then -1.45 else 1.45), y + (if seat < 1 then 0.3 else -0.7), z
        o.car, o.seat = nil, nil
    elseif name == "VEHICLE::IS_VEHICLE_SEAT_FREE" then
        if world.watch == a[1] and world.unknown == a[2] then return false end
        return true, Native.in_seat(a[1], a[2]) == nil
    elseif name == "PED::SET_PED_INTO_VEHICLE" then
        if world.watch == a[2] then
            world.forced = (world.forced or 0) + 1
            if world.warp == "refused" then return false end
            if world.warp == "ignored" then return true, nil end
        end
        if not (world.refuse_patient and a[1] == world.refuse_patient) then o.car, o.seat, o.pending = a[2], a[3], nil end
    elseif name == "PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING" then
        if world.short_street and math.abs(a[1]) < 4 and a[2] < -65 and a[2] > -80 then return true, false end
        if world.deck and math.abs(a[1]) < 6 then
            buffer.writef32(a[4], 0, 0); buffer.writef32(a[4], 4, a[2]); buffer.writef32(a[4], 8, 13)
            return true, true
        end
        if world.freeway ~= nil and math.abs(a[1] - world.freeway) < 40 and a[3] == 4 then -- it runs next to the road, the other way
            buffer.writef32(a[4], 0, world.freeway); buffer.writef32(a[4], 4, a[2]); buffer.writef32(a[4], 8, 4)
            buffer.writef32(a[5], 0, world.freeway_heading)
            return true, true
        end
        -- one long road to the north, at x = 0
        if world.no_roads > 0 then world.no_roads -= 1 return true, false end
        buffer.writef32(a[4], 0, 0); buffer.writef32(a[4], 4, a[2]); buffer.writef32(a[4], 8, 4); buffer.writef32(a[5], 0, 0)
        return true, true
    elseif name == "PATH::GET_POSITION_BY_SIDE_OF_ROAD" then
        buffer.writef32(a[5], 0, a[1] + 3); buffer.writef32(a[5], 4, a[2]); buffer.writef32(a[5], 8, a[3])
        return true, true
    elseif name == "PATH::GET_VEHICLE_NODE_PROPERTIES" then
        if world.crossing then buffer.writeu32(a[5], 0, 0x80); return true, true end
        if world.freeway == nil then return true, false end
        buffer.writeu32(a[5], 0, if math.abs(a[1] - world.freeway) < 10 then 0x40 else 0)
        return true, true
    elseif name == "SHAPETEST::START_SHAPE_TEST_CAPSULE" then
        table.insert(world.sweeps, { x = a[1], y1 = math.min(a[2], a[5]), y2 = math.max(a[2], a[5]), r = a[7], asked = 0 })
        return true, 1000 + #world.sweeps
    elseif name == "SHAPETEST::GET_SHAPE_TEST_RESULT" and a[1] > 1000 then
        local s = world.sweeps[a[1] - 1000]
        s.asked += 1
        if s.asked == 1 then return true, 1 end
        for h, one in things do
            if not world.no_hits and one.kind == 2 and one.car == nil and math.abs(one.x - s.x) <= s.r and one.y >= s.y1 - s.r and one.y <= s.y2 + s.r then
                buffer.writeu8(a[2], 0, 1)
                buffer.writestring(a[5], 0, h)
            end
        end
        return true, 2
    elseif name == "ENTITY::IS_ENTITY_A_PED" then return true, o ~= nil and o.kind == 2
    elseif name == "PATH::IS_POINT_ON_ROAD" then return true, math.abs(a[1]) <= (world.road_half or 7)
    elseif name == "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD" then
        if world.streams and a[2] > things[world.streams].y + 66 then return true, false end
        buffer.writef32(a[4], 0, if world.bridge and math.abs(a[1]) > 10 then -20 else 4)
        return true, true
    elseif name == "CAMERA::IS_SPHERE_VISIBLE" then return true, world.visible == true
    elseif name == "MISC::IS_POSITION_OCCUPIED" then
        if world.unknown_traffic then return false end
        if world.busy_curb and a[4] == 3.5 then return true, world.busy_curb(a[2]) end
        return true, world.traffic == true
    elseif name == "ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY" then return true, true
    elseif name == "MISC::GET_HEADING_FROM_VECTOR_2D" then return true, math.atan2(-a[1], a[2])
    elseif name == "ENTITY::SET_ENTITY_HEADING" then
        if o.hidden then
            world.placing = true
            if world.gear_fault == "refuse turn" then return false end
            if world.gear_fault == "ignore turn" then return true, nil end
        end
        o.h = a[2]
    elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then
        if a[1] == ME then return true, 0, 1, 0 end
        return true, -math.sin(o.h), math.cos(o.h), 0
    elseif name == "ENTITY::GET_ENTITY_SPEED" then
        if world.no_speed and a[1] == world.no_speed then return false end
        return true, if o ~= nil then o.speed else 0
    elseif name == "ENTITY::SET_ENTITY_AS_MISSION_ENTITY" then o.ours = true
    elseif name == "ENTITY::SET_ENTITY_VISIBLE" then
        if o.hidden and a[2] then
            if world.gear_fault == "refuse reveal" then return false end
            if world.gear_fault == "stay hidden" then return true, nil end
        end
        o.hidden = not a[2]
    elseif name == "ENTITY::IS_ENTITY_VISIBLE" then return true, o ~= nil and not o.hidden
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS" then
        return true, a[2] - o.x, a[3] - o.y, a[4] - o.z -- all of it points north here
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then return true, a[2] + o.x, a[3] + o.y, a[4] + o.z
    elseif name == "SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE" then
        world.ray = { x = a[1], y = a[2] }
        return true, 1
    elseif name == "SHAPETEST::GET_SHAPE_TEST_RESULT" then
        local truck = nil
        for h, o in things do if o.model == Units.tow.model then truck = h end end
        buffer.writeu8(a[2], 0, 1)
        for i, v in { world.ray.x, world.ray.y, things[truck].z + 0.7 } do buffer.writef32(a[3], (i - 1) * 4, v) end
        buffer.writestring(a[5], 0, truck)
        return true, 2
    elseif name == "ENTITY::ATTACH_ENTITY_TO_ENTITY" then
        if not world.no_attach then
            o.on = a[2]
            if not world.stale_offset or o.offset == nil then o.offset = { x = a[4], y = a[5], z = a[6] } end
            if o.kind == 1 then o.max_pitch = math.max(o.max_pitch or 0, math.abs(a[7])) end
        end
    elseif name == "ENTITY::IS_ENTITY_ATTACHED" then return true, o.on ~= nil
    elseif name == "ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY" then return true, o.on == a[2]
    elseif name == "ENTITY::GET_ENTITY_ATTACHED_TO" then return true, o.on
    elseif name == "ENTITY::DETACH_ENTITY" then o.x, o.y, o.z = at(a[1]); o.on = nil
    elseif name == "ENTITY::IS_ENTITY_DEAD" then return true, o ~= nil and o.dead == true
    elseif name == "ENTITY::GET_ENTITY_HEALTH" then return true, if o ~= nil then o.health else 100
    elseif name == "ENTITY::GET_ENTITY_MAX_HEALTH" then return true, 100
    elseif name == "ENTITY::SET_ENTITY_HEALTH" then
        if world.no_heal then return world.no_heal == "ignored" end
        o.health = a[2]
    elseif name == "PED::IS_PED_FATALLY_INJURED" then return true, o ~= nil and o.down == true
    elseif name == "PED::IS_PED_RAGDOLL" then return true, false
    elseif name == "PED::REVIVE_INJURED_PED" then if not world.hopeless then o.down, o.dying = false, false end
    elseif name == "FIRE::GET_NUMBER_OF_FIRES_IN_RANGE" then return true, if world.fire then 3 else 0
    elseif name == "FIRE::GET_CLOSEST_FIRE_POS" then
        buffer.writef32(a[1], 0, 6); buffer.writef32(a[1], 4, 12); buffer.writef32(a[1], 8, 4)
        return true, true
    elseif name == "FIRE::STOP_FIRE_IN_RANGE" then world.fire = false
    elseif name == "FIRE::IS_ENTITY_ON_FIRE" then return true, o ~= nil and o.burns == true
    elseif name == "TASK::TASK_HELI_CHASE" then
        world.air_orders = (world.air_orders or 0) + 1
        if world.refuse_air then world.refuse_air = false return false end
        o.flies, o.offset = a[2], { a[3], a[4], a[5] }
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return true, not world.blocked
    elseif name == "TASK::TASK_VEHICLE_DRIVE_TO_COORD" then
        if world.reject_drive then
            world.reject_drive = false
            world.rejected = now.clock
            return false
        end
        things[a[2]].goal = { x = a[3], y = a[4], v = a[6] }
        if world.joint then
            for other in world.joint do
                if other ~= a[2] and things[other] and things[other].ours and not things[other].driving then
                    local q = things[other].goal or things[other]
                    T.truthy((q.x-a[3])^2 + (q.y-a[4])^2 >= 8^2, "two response vehicles sharing an active stop")
                end
            end
            world.joint[a[2]] = true
        end
    elseif name == "VEHICLE::SET_VEHICLE_HANDBRAKE" then o.brakes = (o.brakes or 0) + 1
    elseif name == "VEHICLE::BRING_VEHICLE_TO_HALT" then -- it rolls on for that long
        o.halts = (o.halts or 0) + 1
        if o.goal ~= nil then
            local d = math.sqrt((o.goal.x - o.x) ^ 2 + (o.goal.y - o.y) ^ 2)
            local s = math.min(1, a[2] / math.max(d, 0.01))
            o.x += (o.goal.x - o.x) * s; o.y += (o.goal.y - o.y) * s
        end
        o.goal = nil; o.speed = 0
        if world.cut_speed then world.no_speed = a[1] end
    elseif name == "TASK::TASK_VEHICLE_DRIVE_WANDER" then
        local car = things[a[2]]
        car.orders = (car.orders or 0) + 1
        if world.departure == "refuse" or (world.departure == "late" and car.orders == 1) then return false end
        car.driving = true
        if world.departure == "stall" or world.departure == "spin" then
            car.speed = if world.departure == "spin" then 12 else 0
        else
            car.goal = { x = 0, y = 5000, v = 12 }
        end
    elseif name == "TASK::TASK_LEAVE_ANY_VEHICLE" then
        world.exits = (world.exits or 0) + 1
        local c = things[o.car]
        o.x, o.y, o.z, o.car = c.x + (if world.split and o.seat == 0 then -2 else 2), c.y, c.z, nil
    elseif name == "TASK::TASK_GO_TO_ENTITY" then o.to, o.stops, o.point = a[2], a[4], nil
    elseif name == "TASK::TASK_GO_STRAIGHT_TO_COORD" then
        local coords = buffer.create(8)
        buffer.writeu32(coords, 0, tonumber(string.sub(a[2], 11), 16))
        buffer.writeu32(coords, 4, tonumber(string.sub(a[2], 3, 10), 16))
        o.to, o.point, o.stops = nil, { x = buffer.readf32(coords, 0), y = buffer.readf32(coords, 4) }, 1
    elseif name == "TASK::TASK_STAND_STILL" then o.point, o.to = nil, nil
    elseif name == "TASK::TASK_ENTER_VEHICLE" then
        world.entries = (world.entries or 0) + 1
        if world.stall == a[4] then o.pending = a[2]
        else o.car, o.seat, o.to = a[2], if world.wrong == a[4] then 2 else a[4], nil end
    elseif name == "TASK::CLEAR_PED_TASKS" then o.pending, o.to, o.point = nil, nil, nil
    elseif name == "VEHICLE::SET_VEHICLE_TYRE_BURST" then o.flat = (o.flat or 0) + 1
    elseif name == "VEHICLE::IS_VEHICLE_TYRE_BURST" then return true, o.flat ~= nil
    end
    return true, nil
end
local loaded_icons = {}
GameUI.map = { sprite = function(_, opts) loaded_icons[opts.image] = true; return 1 end, style = function() return 1 end }
GameUI.blip = function() table.insert(blips, true) return #blips end
GameUI.remove_blip = function(id) blips[id] = false return true end
Events.on("notice", function(e) table.insert(told, e.id) end)
Events.on("speech", function(e)
    table.insert(spoken, e.body)
    if e.radio ~= nil then
        world.radio = world.radio or {}
        for _, tag in e.radio do table.insert(world.radio, tag) end
    end
end)

local function step_to(o, gx, gy, mps)
    local d = math.sqrt((gx - o.x) ^ 2 + (gy - o.y) ^ 2)
    local s = math.min(d, mps * STEP)
    if d > 0 then o.x += (gx - o.x) / d * s; o.y += (gy - o.y) / d * s end
end
local function move()
    for h, o in things do
        if o.kind == 1 and o.goal ~= nil and world.stands ~= nil and o.y ~= nil and world.stands(o) then o.speed = 0
        elseif o.kind == 1 and o.goal ~= nil and not world.wall then
            o.speed = o.goal.v
            step_to(o, o.goal.x, o.goal.y, o.goal.v)
        elseif o.kind == 2 and o.car == nil then
            if o.to ~= nil then
                local x, y = at(o.to)
                if x ~= nil and (x - o.x) ^ 2 + (y - o.y) ^ 2 > o.stops ^ 2 then step_to(o, x, y, 2) end
            elseif o.point ~= nil then step_to(o, o.point.x, o.point.y, 2) end
        elseif o.kind == 2 and o.flies ~= nil and not things[o.car].frozen and not world.grounded and (not world.hold_first or world.launches > 1) then
            local x, y, z = at(o.flies)
            local heli = things[o.car]
            step_to(heli, x + o.offset[1], y + o.offset[2], 40)
            heli.z = z + o.offset[3]
        end
    end
end
local ticks = 0
local function run(s)
    for _ = 1, math.ceil(s / STEP) do
        now.clock += STEP
        move()
        Driving.tick(STEP)
        if world.joint then Backup.tick(STEP) end
        Host.tick(STEP)
        ticks += 1
        if ticks % (if world.joint then 2 else 20) == 0 then T.wait(1) end
    end
end
local function run_until(what, most)
    local s = 0
    while not what() do
        if s > most then error("it did not happen in " .. most .. " s") end
        run(0.1); s += 0.1
    end
end
local function of(model)
    for h, o in things do if o.model == model then return h, o end end
    return nil, nil
end
local function count(model) local n = 0 for _, o in things do if o.model == model then n += 1 end end return n end
local function stage(service, id) return function() return Host.stage(service) == id end end
local function over() return not Host.busy() end
local function was(id) return table.find(told, id) ~= nil end
local function heard(part) return string.find(table.concat(spoken, "\n"), part, 1, true) ~= nil end
-- nobody of ours is left that the game may not take back, and no marker
local function clean()
    T.equal(next(world.loaded), nil)
    T.equal(next(world.playing), nil)
    for h, o in things do T.truthy(h == MINE or not o.ours) end
    for _, b in blips do T.equal(b, false) end
end
local function fresh()
    Host.stop("reload"); Driving.stop()
    reset()
    now.player.ped, now.player.visible = ME, true
    now.duty.on, now.duty.agency, now.kit.car = true, "vcpd", MINE
    now.stop.driver, now.stop.chase, now.custody.on, now.custody.car, now.stop.patient = nil, nil, false, nil, nil
    now.backup.units, now.backup.stage = 0, nil
    now.clock += 100
end
local function ask(service) Events.emit("services.request", service) end
local function runs()
    local car = add(1, 0, 30, { speed = 20, goal = { x = 0, y = 9000, v = 20 } })
    local ped = add(2, 0, 30, { car = car, seat = -1 })
    now.stop.driver, now.stop.chase = ped, "vehicle"
    return car, ped
end

Host.start()

T.test("services: the tow truck takes the closest empty car along", function()
    fresh()
    local empty, car = add(1, 3, 6)
    local taken = add(1, 3, 3)
    add(2, 3, 3, { car = taken, seat = -1 })
    ask("tow")
    T.equal(Host.stage("tow"), "services.stage.requesting")
    T.truthy(#spoken > 0)
    run_until(stage("tow", "services.stage.there"), 60)
    local truck, o = of(Units.tow.model)
    T.truthy(o.y > car.y + 5) -- ahead of it
    run_until(function() return car.on == truck end, 60)
    run_until(stage("tow", "services.stage.leaving"), 60)
    T.truthy(math.abs(car.offset.x) < 0.01 and math.abs(car.offset.y + 2.25) < 0.01)
    T.truthy(math.abs(car.offset.z - (0.7 + 0.6 + 0.03)) < 0.01)
    T.truthy(car.max_pitch ~= nil and car.max_pitch > 0.1 and car.max_pitch < 0.65)
    run_until(over, 60)
    local operator = world.clips[vise.joaat("rf_base")]
    T.truthy(operator ~= nil)
    T.equal(world.clips[vise.joaat("base")], operator)
    T.equal(things[empty].on, truck)
    clean()
end)

T.test("tow: a motorcycle with late dimensions uses only its two actual seats and reaches the deck", function()
    fresh()
    local h, bike = add(1, 3, 6, { model = "0xB1CE" })
    world.size_pending = true
    T.truthy(Host.request("tow"))
    T.equal(Host.stage("tow"), "services.searching")
    run(0.35)
    world.size_pending = false
    world.watch, world.missed = h, 0
    run(0.4)
    T.equal(Host.stage("tow"), "services.searching")
    T.equal(#spoken, 0)
    T.truthy(not was("services.no.verify"))
    world.missed = nil
    -- A closer car appears while waiting. Never switch the requested load.
    local _, other = add(1, -6, 0)
    run_until(function() return bike.on ~= nil end, 75)
    T.equal(other.on, nil)
    run_until(over, 80)
    T.equal(bike.on, (of(Units.tow.model)))
    T.equal(bike.released, 1)
    clean()
end)

T.test("tow: refuse unresolved seats and never pass a returning passenger or redirect a cancelled check", function()
    for _, mode in { "unreadable", "occupied", "dismissed", "replaced", "moved", "off duty", "speed" } do
        fresh()
        local h, bike = add(1, 3, 6, { model = "0xB1CE" })
        if mode == "speed" then world.no_speed = h else world.watch, world.missed = h, 0 end
        T.truthy(Host.request("tow"))
        T.truthy(Host.busy())
        T.equal(Host.stage("tow"), "services.searching")
        T.truthy(Host.request("tow") and was("services.checking"))
        if mode == "occupied" then
            world.missed = nil
            add(2, 3, 6, { car = h, seat = 0 })
        elseif mode == "dismissed" then
            Events.emit("services.dismiss")
            world.missed = nil
        elseif mode == "replaced" then
            bike.model = "0x33"
        elseif mode == "moved" then
            bike.y, world.missed = 12, nil
        elseif mode == "off duty" then
            now.duty.on, world.missed = false, nil
        end
        add(1, 3, 3)
        run(2)
        T.equal(Host.busy(), false, mode)
        T.equal(world.made[Units.tow.model], nil)
        T.equal(#spoken, 0)
        if mode == "occupied" then T.truthy(was("services.no.occupied"))
        elseif mode == "dismissed" then T.truthy(was("services.cancel_search"))
        elseif mode == "unreadable" or mode == "speed" then T.truthy(was("services.no.verify"))
        elseif mode ~= "off duty" then T.truthy(was("services.changed")) end
        clean()
    end
end)

T.test("tow: a bicycle is ineligible and a rider returning during a pull interrupts it", function()
    fresh()
    add(1, 3, 2, { model = "0xC1CE" })
    T.equal(Host.request("tow"), false)
    local h, bike = add(1, 3, 5, { model = "0xB1CE" })
    T.truthy(Host.request("tow"))
    run_until(function() return bike.on ~= nil end, 75)
    local person = add(2, 3, 5, { car = h, seat = -1 })
    run_until(over, 60)
    T.equal(bike.on, nil)
    T.equal(things[person].car, h)
    T.truthy(was("services.incomplete"))
    clean()
end)

T.test("services: no tow truck for a car with somebody in it, a big one, your own or that of a driver you stopped", function()
    fresh()
    ask("tow")
    T.truthy(was("services.no.car"))
    now.clock += 1
    local car = add(1, 3, 6)
    local driver, d = add(2, 3, 6, { car = car, seat = -1 })
    ask("tow")
    T.truthy(was("services.no.occupied"))
    now.stop.driver = driver
    ask("tow")
    d.car = nil -- out for a test
    ask("tow")
    T.equal(Host.busy(), false)
    T.equal(count(Units.tow.model), 0)
    now.custody.on = true
    ask("tow")
    T.truthy(Host.busy())
    fresh()
    add(1, 3, 6, { model = "0xB16" })
    ask("tow")
    T.equal(Host.busy(), false)
    now.duty.on = false
    ask("tow")
    T.truthy(was("car.off_duty"))
end)

T.test("tow: report a specific refusal and accept an eligible car across the street", function()
    fresh()
    local _, car = add(1, 3, 29)
    T.equal(Host.request("tow"), false)
    T.truthy(was("services.no.range"))
    car.y, car.speed = 20, 4
    T.equal(Host.request("tow"), false)
    T.truthy(was("services.no.moving"))
    car.speed = 0
    T.truthy(Host.request("tow"))
    Events.emit("services.dismiss")
    run_until(over, 20)
    clean()
end)

T.test("tow: an accepted attachment that never moved cannot complete loading", function()
    fresh()
    local _, car = add(1, 3, 6)
    world.stale_offset = true
    ask("tow")
    run_until(function() return car.on ~= nil end, 60)
    run_until(over, 60)
    T.truthy(was("services.incomplete"))
    T.equal(car.on, nil)
    clean()
end)

T.test("services: the car drives off before the truck is there, and one that does not hold is left", function()
    fresh()
    local h = add(1, 3, 6)
    ask("tow")
    run(12)
    things[h] = nil
    run_until(over, 60)
    clean()
    fresh()
    local _, car = add(1, 3, 6)
    world.no_attach = true
    ask("tow")
    run_until(over, 120)
    T.equal(car.on, nil)
    clean()
end)

T.test("services: medics treat somebody who is hurt, and leave", function()
    fresh()
    local _, ped = add(2, 5, 8, { down = true, dying = true, health = 5 })
    ask("ems")
    run_until(stage("ems", "services.stage.there"), 60)
    T.equal(count(Units.ems.crew[1]), 2)
    run_until(function() return ped.health == 100 end, 60)
    T.truthy(world.clips[vise.joaat("revive")] ~= nil)
    T.equal(ped.down, false)
    run_until(over, 60)
    T.equal(ped.car, nil)
    clean()
end)

T.test("services: who cannot be brought back is taken to the hospital, but not the one you stopped", function()
    fresh()
    local h, ped = add(2, 5, 8, { down = true, health = 5 })
    world.hopeless = true
    ask("ems")
    run_until(over, 150)
    T.equal(ped.car, (of(Units.ems.model)), world.transfer)
    T.truthy(world.clips[vise.joaat("pickup_ped1")] and world.clips[vise.joaat("putdown_ped1")])
    T.equal(things[ped.car].open, nil)
    clean()
    fresh()
    h, ped = add(2, 5, 8, { down = true, health = 5 })
    world.hopeless, now.stop.driver = true, h
    ask("ems")
    run_until(over, 150)
    T.equal(ped.car, nil)
    T.truthy(was("services.incomplete"))
    clean()
end)

T.test("services: the coroner only comes for somebody the game says is dead", function()
    fresh()
    local _, ped = add(2, 5, 8, { dying = true })
    ask("coroner")
    run(1.1)
    T.truthy(was("services.no.only_hurt"))
    ped.dead = true
    ask("coroner")
    run_until(over, 150)
    T.truthy(world.clips[vise.joaat("idle_b")] ~= nil)
    T.equal(count(Units.coroner.crew[1]), 2)
    T.equal(ped.on, (of(Units.coroner.model)), world.transfer)
    T.equal(things[ped.on].open, nil)
    clean()
end)

T.test("services: firefighters put a fire out, and the medics wait for them", function()
    fresh()
    ask("fire")
    T.truthy(was("services.no.fire"))
    world.fire = true
    local _, ped = add(2, 5, 8, { down = true, health = 5 })
    ask("ems")
    run(1.1)
    T.equal(Host.stage("ems"), "services.stage.waiting")
    ask("fire")
    run_until(function() return not world.fire end, 90)
    T.truthy(world.clips[vise.joaat("idle_a")] or world.clips[vise.joaat("idle_f")])
    T.equal(count("0x" .. string.upper(string.sub(vise.mm3_64("prop_am_ped_gardenhose_wand_anim_01a"), 3))), 0)
    run_until(function() return Host.stage("fire") == nil end, 60)
    run_until(function() return ped.health == 100 end, 120)
    run_until(over, 60)
    clean()
end)

T.test("services: the driver is not taken for the one next to them, who looks the same", function()
    for service, target in { ems = function() add(2, 5, 8, { down = true, dying = true, health = 5 }) end, fire = function() world.fire = true end } do
        fresh()
        world.shy = true
        target()
        ask(service)
        run_until(stage(service, "services.stage.there"), 40)
        T.equal(count(Units[service].model), 1)
        T.equal(count(Units[service].crew[1]), 2)
        run_until(over, 90)
        clean()
    end
end)

T.test("services: firefighters still come when the burning car is gone, or the fire went out by itself", function()
    for _, gone in { "car", "fire" } do
        fresh()
        world.fire = true
        local car = add(1, 6, 12, { burns = gone == "car" })
        ask("fire")
        run(2)
        things[car] = nil
        if gone == "fire" then world.fire = false end
        run_until(stage("fire", "services.stage.there"), 40)
        T.equal(count(Units.fire.model), 1)
        run_until(over, 90)
        clean()
    end
end)

T.test("services: a truck that does not get on is put on another road closer by", function()
    fresh()
    world.fire = true
    local from = nil
    world.stands = function(o)
        if o.model ~= Units.fire.model then return false end
        from = from or o.y
        return math.abs(o.y - from) < 1
    end
    ask("fire")
    run_until(stage("fire", "services.stage.there"), 60)
    T.equal(count(Units.fire.model), 1)
    run_until(over, 90)
    clean()
end)

T.test("services: recover a wrong turn without dropping a truck into view", function()
    for _, mode in { "hidden", "visible", "refused" } do
        fresh()
        world.fire = true
        ask("fire")
        run_until(function()
            local _, truck = of(Units.fire.model)
            return truck ~= nil and truck.goal ~= nil
        end, 20)
        local _, truck = of(Units.fire.model)
        world.track_move, world.visible, world.refuse_move = true, mode == "visible", mode == "refused"
        truck.goal = { x = 0, y = -900, v = 18 }
        run_until(stage("fire", "services.stage.there"), 45)
        if mode == "visible" then
            T.equal(world.move_from, nil)
        else
            T.truthy(world.move_to ~= nil and world.move_to < world.move_from)
        end
        T.equal(world.made[Units.fire.model], 1)
        run_until(over, 90)
        clean()
    end
end)

T.test("services: a screened approach needs a confirmed street, clear ground, an empty lane and no camera", function()
    fresh()
    local scene = { x = 0, y = 0, z = 4 }
    T.equal(#Roads.recovery(scene, ME), 0)
    world.freeway, world.freeway_heading = 145, 0
    local approaches = Roads.recovery(scene, ME)
    T.truthy(#approaches > 0)
    for _, place in approaches do
        T.truthy(place.spot.y <= -25 and place.spot.y >= -65 and place.spot.x == 0)
    end
    for _, key in { "visible", "traffic", "unknown_traffic", "crossing" } do
        world[key] = true
        T.equal(#Roads.recovery(scene, ME), 0, key)
        world[key] = nil
    end
    world.deck = true
    T.equal(#Roads.recovery(scene, ME), 0)
end)

T.test("services: favour a screened start on a short final street over an untraced ring", function()
    fresh()
    world.fire, world.freeway, world.freeway_heading, world.short_street = true, 144, 0, true
    ask("fire")
    run_until(function()
        local _, truck = of(Units.fire.model)
        return truck ~= nil and truck.goal ~= nil
    end, 20)
    local _, truck = of(Units.fire.model)
    T.truthy(truck.y < -25 and truck.y > -65, "missed the screened approach")
    run_until(over, 90)
    clean()
end)

T.test("services: a resumed approach cancels a pending road search", function()
    fresh()
    world.fire, world.freeway, world.freeway_heading = true, 144, 0
    ask("fire")
    run_until(function()
        local _, truck = of(Units.fire.model)
        return truck ~= nil and truck.goal ~= nil
    end, 20)
    local _, truck = of(Units.fire.model)
    -- A wrong turn starts a wide search. The driver gets back on course
    -- before the first road scan finishes and the scene goes out of view.
    world.visible, world.track_move, world.wall = true, true, true
    truck.y = truck.goal.y - 190
    run(0.6)
    world.visible, world.wall = false, false
    run_until(stage("fire", "services.stage.there"), 40)
    T.equal(world.move_from, nil, "moved a truck that was getting closer")
    T.equal(world.made[Units.fire.model], 1)
    run_until(over, 90)
    clean()
end)

T.test("services: a busy curb after a long drive gets its own continuous wait", function()
    fresh()
    local _, person = add(2, 3, 0, { health = 5, down = true })
    ask("ems")
    run_until(function()
        local _, truck = of(Units.ems.model)
        return truck ~= nil and truck.goal ~= nil
    end, 20)
    local _, truck = of(Units.ems.model)
    world.wall, truck.speed = true, 2
    run(8.1)
    for _, y in { 20, 0 } do
        local waits = 0
        person.y = y
        world.busy_curb = function() waits += 1 return true end
        run_until(function() return waits > 0 end, 4)
        run(4.2)
        world.busy_curb = nil
        run(0.6)
        T.equal(world.made[Units.ems.model], 1)
        T.equal(truck.goal.y, y - 9)
        T.equal(#spoken, 1, "a moving patient cannot make a stationary ambulance count as progress")
    end
    world.wall = false
    run_until(function() return person.health == 100 end, 65)
    run_until(over, 90)
    clean()
end)

T.test("services: skip the first open bay when the walk back would be too long", function()
    for _, service in { "ems", "coroner", "fire" } do
        fresh()
        local y = if service == "fire" then 12 else 0
        if service == "fire" then world.fire = true
        else add(2, 3, y, { health = 5, dead = service == "coroner", down = service == "ems" }) end
        -- The first five bays are busy. The sixth is 36 m behind the
        -- subject. The last is 18 m ahead.
        world.busy_curb = function(by) return by > y - 36 and by < y + 18 end
        ask(service)
        run_until(function()
            local _, truck = of(Units[service].model)
            return truck ~= nil and truck.goal ~= nil
        end, 20)
        local _, truck = of(Units[service].model)
        T.equal(truck.goal.y, y + 18, service)
        T.equal(#spoken, 1, "a reserved bay alone cannot confirm " .. service .. " is moving")
        Host.stop("reload")
        clean()
    end
end)

T.test("tow: a free bay 29 metres ahead is outside winch reach, wait for the nearer one", function()
    fresh()
    local _, car = add(1, 3, 6)
    world.busy_curb = function(by) return by < car.y + 29 end
    ask("tow")
    run_until(function()
        local _, truck = of(Units.tow.model)
        return truck ~= nil and truck.frozen == false
    end, 20)
    local _, truck = of(Units.tow.model)
    run(1)
    T.equal(truck.goal, nil)
    world.busy_curb, world.unknown_traffic = nil, true
    run(0.6)
    T.equal(truck.goal, nil, "a failed traffic read does not confirm a free bay")
    T.equal(#spoken, 1)
    world.unknown_traffic = nil
    run_until(function() return truck.goal ~= nil end, 3)
    T.equal(truck.goal.y, car.y + 11)
    T.equal(#spoken, 1)
    run_until(function() return #spoken == 2 end, 3)
    T.truthy(truck.speed > 0 and truck.goal ~= nil)
    run_until(over, 120)
    T.equal(world.made[Units.tow.model], 1)
    T.equal(car.on, (of(Units.tow.model)))
    clean()
end)

T.test("tow: facing backwards at the right bay is not a usable stop", function()
    fresh()
    local _, car = add(1, 3, 6)
    ask("tow")
    run_until(function()
        local _, truck = of(Units.tow.model)
        return truck ~= nil and truck.halts ~= nil
    end, 30)
    local _, truck = of(Units.tow.model)
    truck.h = math.pi
    run(0.4)
    T.truthy(Host.stage("tow") ~= "services.stage.there" and world.exits == nil)
    truck.h = 0
    run_until(over, 120)
    T.truthy(truck.halts > 1)
    T.equal(world.made[Units.tow.model], 1)
    T.equal(car.on, (of(Units.tow.model)))
    clean()
end)

T.test("services: no reachable bay still times out after bounded retries", function()
    fresh()
    local _, car = add(1, 3, 6)
    world.busy_curb = function() return true end
    ask("tow")
    run_until(over, 90)
    T.equal(world.made[Units.tow.model], 3)
    T.truthy(was("services.approach_failed"))
    T.equal(#spoken, 1, "none of three units got a drive order")
    T.truthy(world.exits == nil and car.on == nil)
    clean()
end)

T.test("services: a unit stranded 58 metres short cannot end its trip there", function()
    fresh()
    world.fire, world.freeway, world.freeway_heading = true, 144, 0
    ask("fire")
    run_until(function()
        local _, truck = of(Units.fire.model)
        return truck ~= nil and truck.goal ~= nil
    end, 20)
    local _, truck = of(Units.fire.model)
    local at = truck.goal.y
    truck.x, truck.y = 0, at - 58
    world.track_move = true
    world.stands = function(o) return o == truck and math.abs(o.y - (at - 58)) < 1 end
    local since = now.clock
    run_until(function() return world.moved_at ~= nil end, 10)
    world.wall, truck.speed = true, 7
    run(1)
    T.equal(#spoken, 1, "moving the truck out of sight is not verified driving")
    world.wall = false
    run_until(stage("fire", "services.stage.there"), 24)
    T.truthy(world.moved_at ~= nil and world.moved_at - since < 9, "the short approach should precede the grid search")
    T.truthy(world.move_to ~= nil and world.move_to < world.move_from)
    T.truthy(math.abs(truck.y - at) <= 32)
    T.equal(world.made[Units.fire.model], 1)
    run_until(over, 75)
    clean()
end)

T.test("services: refused drive and a short crew read gap recover without replacing the medics", function()
    fresh()
    local _, patient = add(2, 5, 8, { down = true, health = 5 })
    world.reject_drive = true
    ask("ems")
    run_until(function() return world.rejected ~= nil end, 20)
    T.equal(#spoken, 1)
    run_until(function()
        local _, truck = of(Units.ems.model)
        return truck ~= nil and truck.goal ~= nil
    end, 2)
    T.equal(#spoken, 1)
    run_until(function() return #spoken == 2 end, 3)
    T.equal(Host.stage("ems"), "services.stage.coming")
    run_until(stage("ems", "services.stage.there"), 32)
    world.blind = of(Units.ems.crew[1])
    run(0.8)
    T.truthy(Host.stage("ems") == "services.stage.there" and patient.health == 5)
    world.blind = nil
    run_until(function() return patient.health == 100 end, 60)
    T.equal(world.made[Units.ems.model], 1)
    run_until(over, 60)
    clean()
end)

T.test("services: with no road in the usual reach a start further away is looked for", function()
    fresh()
    add(1, 3, 6)
    ask("tow")
    run_until(function()
        local truck = of(Units.tow.model)
        return truck ~= nil and Native.driver(truck) ~= nil
    end, 10)
    world.no_roads = 50 -- each place is asked for twice
    run_until(stage("tow", "services.stage.there"), 60)
    T.equal(world.made[Units.tow.model], 1)
    run_until(over, 90)
    clean()
end)

T.test("services: who lies on the ground is found, though the game's list leaves them out", function()
    for service, more in { ems = { dying = true, down = true, health = 0 }, coroner = { dying = true, dead = true, health = 0 } } do
        fresh()
        local _, ped = add(2, 1, 1, more)
        ped.fallen = true
        ask(service)
        run(1.1)
        T.truthy(Host.stage(service) == "services.stage.requesting" or Host.stage(service) == "services.stage.coming")
        run_until(over, 150)
        T.truthy(if service == "ems" then ped.health == 100 else ped.on ~= nil, world.transfer)
        clean()
    end
    fresh()
    local _, ped = add(2, 1, 1, { dying = true, dead = true, health = 0 })
    ped.fallen = true
    ask("ems")
    run(1.1)
    T.truthy(was("services.no.only_dead"))
    T.equal(Host.busy(), false)
end)

T.test("services: the selected person gets the ambulance even when somebody else is closer", function()
    fresh()
    local _, first = add(2, 2, 1, { health = 20 })
    local _, second = add(2, -8, 6, { health = 30, fallen = true })
    add(2, 41, 0, { health = 5 })
    local Rows = require("lfr/ui/panel_rows")
    local page = Rows.pages(function() end).services_page
    Rows.act("casualties", nil)
    run(1.1)
    local options = Host.options()
    T.equal(#options, 2)
    T.truthy(string.find(options[2], "10 m left", 1, true))
    Rows.values(page, {})
    T.equal(page.rows[#page.rows].label, options[2])
    Rows.act("casualty_2", nil)
    run_until(over, 150)
    T.equal(first.health, 20)
    T.equal(second.health, 100)
    clean()
end)

T.test("services: stale selections never dispatch to a different casualty", function()
    fresh()
    local h = add(2, 2, 1, { health = 20 })
    add(2, 8, 6, { health = 30 })
    Host.search()
    run(1.1)
    local options = Host.options()
    things[h] = nil
    Host.choose(1, options)
    T.truthy(was("services.changed"))
    T.equal(Host.busy(), false)
    Host.search()
    run(1.1)
    Host.choose(1, options)
    T.equal(Host.busy(), false)
    run(21)
    T.equal(#Host.options(), 0)
end)

T.test("services: a death ending custody is still found when the ground query misses", function()
    fresh()
    local h, ped = add(2, 4, 3, { fallen = true })
    now.stop.driver, now.custody.on = h, true
    run(0.2)
    now.stop.driver, now.custody.on = nil, false
    world.no_hits, ped.dead = true, true
    ask("coroner")
    run_until(over, 150)
    T.truthy(ped.on ~= nil, world.transfer)
    clean()
end)

T.test("services: a hidden casualty across the street beats a farther visible patient", function()
    fresh()
    local _, near = add(2, -24, 8, { fallen = true, health = 25, down = true })
    local _, far = add(2, 32, 4, { health = 25, down = true })
    ask("ems")
    T.truthy(Host.busy())
    T.equal(Host.stage("ems"), "services.searching")
    ask("ems")
    T.truthy(was("services.checking"))
    run_until(over, 150)
    T.equal(near.health, 100)
    T.equal(far.health, 25)
    T.equal(#world.sweeps, 96)
    clean()
end)

local function coroner_passenger(x)
    fresh()
    local parked = add(1, x, 5)
    local moving = add(1, 5, 3, { speed = 9 })
    local _, passenger = add(2, 0, 0, { fallen = true, car = parked, seat = 1, dead = true })
    local _, other = add(2, 0, 0, { fallen = true, car = moving, dead = true })
    ask("coroner")
    run_until(over, 150)
    local examiner = world.clips[vise.joaat("idle_a")]
    T.truthy(examiner ~= nil)
    T.equal(world.clips[vise.joaat("idle_f")], examiner)
    T.equal(world.clips[vise.joaat("putdown_ped1")], examiner, world.transfer)
    T.truthy(passenger.on ~= nil, world.transfer)
    T.equal(passenger.on, (of(Units.coroner.model)))
    T.equal(passenger.car, nil)
    T.equal(Native.in_seat(parked, 1), nil)
    T.equal(other.on, nil)
    clean()
end

T.test("services: coroner finds an unlisted passenger outside tow range and ignores a moving car", function()
    coroner_passenger(27)
end)

T.test("services: a parked car in tow range still permits coroner pickup at its rear door", function()
    coroner_passenger(22)
end)

T.test("services: a refused speed or seat read pauses arrival until the crew is confirmed stopped", function()
    fresh()
    world.cut_speed = true
    add(1, 3, 6)
    ask("tow")
    run_until(function() return world.no_speed ~= nil end, 60)
    run(0.5)
    T.equal(world.exits, nil)
    T.truthy(Host.stage("tow") ~= "services.stage.there")
    world.watch, world.missed = world.no_speed, -1
    world.no_speed, world.cut_speed = nil, false
    run(0.5)
    T.equal(world.exits, nil)
    T.truthy(Host.stage("tow") ~= "services.stage.there")
    world.missed = nil
    run_until(stage("tow", "services.stage.there"), 5)
    T.equal(world.made[Units.tow.model], 1)
    Events.emit("services.dismiss")
    run_until(over, 30)
    clean()
end)

local function loading()
    fresh()
    local _, car = add(1, 3, 6)
    ask("tow")
    run_until(stage("tow", "services.stage.there"), 60)
    local truck, flatbed = of(Units.tow.model)
    local _, tow = of(Units.tow.crew[1])
    world.watch, world.stall = truck, -1
    run_until(function() return tow.pending ~= nil end, 70)
    T.equal(car.on, truck)
    return truck, flatbed, tow, car
end

T.test("services: one tow fallback, actual driver readback before departure and no stranded load", function()
    for _, response in { "refused", "ignored", "accepted" } do
        local truck, flatbed, tow, car = loading()
        world.warp = response
        run_until(function() return world.forced ~= nil end, 13)
        T.equal(flatbed.driving, nil)
        T.truthy(world.entries <= 3)
        run_until(over, 25)
        T.equal(world.forced, 1)
        T.equal(tow.pending, nil)
        T.equal(car.released, 1)
        if response == "accepted" then
            T.truthy(flatbed.driving)
            T.equal(tow.car, truck)
            T.equal(car.on, truck)
        else
            T.equal(flatbed.driving, nil)
            T.equal(car.on, nil)
            T.truthy(was("services.incomplete"))
        end
        clean()
    end
end)

T.test("services: a stranger at the wheel or an unreadable seat cancels a pending tow safely", function()
    for _, situation in { "occupied", "unreadable" } do
        local truck, flatbed, tow, car = loading()
        local other
        if situation == "occupied" then
            other = add(2, 3, 6, { car = truck, seat = -1 })
        else
            world.unknown = -1
        end
        run_until(over, 15)
        T.equal(world.forced, nil)
        T.equal(tow.pending, nil)
        T.equal(world.entries, 1)
        T.equal(flatbed.driving, nil)
        T.equal(car.on, nil)
        if other then
            T.equal(Native.driver(truck), other)
            T.equal(things[other].released, nil)
        end
        clean()
    end
end)

T.test("services: interruption during boarding releases only the still-owned crew and load", function()
    for _, replaced in { false, true } do
        local _, flatbed, tow, car = loading()
        if replaced then
            tow.model, tow.ours = "replacement", false
            car.model, car.ours, car.on = "another", false, MINE
        end
        Host.stop("reload")
        Host.stop("reload")
        T.equal(flatbed.driving, nil)
        if replaced then
            T.equal(car.on, MINE)
            T.equal(car.released, nil)
            T.equal(tow.released, nil)
            T.truthy(tow.pending)
        else
            T.equal(tow.pending, nil)
            T.equal(tow.released, 1)
            T.equal(car.on, nil)
            T.equal(car.released, 1)
        end
        clean()
    end
end)

T.test("services: the patient never replaces someone already in the ambulance", function()
    fresh()
    local _, patient = add(2, 5, 8, { down = true, health = 5 })
    world.hopeless = true
    ask("ems")
    run_until(stage("ems", "services.stage.there"), 60)
    world.watch = of(Units.ems.model)
    local rider = add(2, 5, 8, { car = world.watch, seat = 1 })
    run_until(over, 150)
    T.equal(world.forced, nil)
    T.equal(patient.car, nil)
    T.equal(Native.in_seat(world.watch, 1), rider)
    T.equal(things[rider].released, nil)
    T.truthy(was("services.incomplete"))
    clean()
end)

T.test("services: a medic in a wrong seat cannot leave with the patient or be warped twice", function()
    fresh()
    local _, patient = add(2, 5, 8, { down = true, health = 5 })
    world.hopeless, world.wrong = true, 0
    ask("ems")
    run_until(stage("ems", "services.stage.there"), 60)
    local car, ambulance = of(Units.ems.model)
    world.watch = car
    run_until(over, 150)
    T.equal(world.forced, 1, world.transfer) -- the patient only
    T.equal(patient.car, car)
    T.equal(patient.released, 1)
    T.equal(ambulance.driving, nil)
    T.truthy(was("services.incomplete"))
    clean()
end)

local function departing(service, mode)
    fresh()
    world.departure = mode
    local handle, load
    if service == "tow" then
        handle, load = add(1, 3, 6)
    elseif service == "ems" then
        world.hopeless = true
        handle, load = add(2, 5, 8, { down = true, health = 5 })
    else
        handle, load = add(2, 5, 8, { dead = true })
    end
    ask(service)
    run_until(function()
        local _, vehicle = of(Units[service].model)
        return vehicle ~= nil and vehicle.orders ~= nil
    end, 160)
    local car, vehicle = of(Units[service].model)
    T.equal(Host.stage(service), "services.stage.there", world.transfer)
    T.truthy(vehicle.ours and load.ours)
    return car, vehicle, handle, load
end

T.test("services: walking away, an accepted task and spinning wheels cannot complete a transfer", function()
    for service, mode in { tow = "stall", ems = "refuse", coroner = "spin" } do
        local car, vehicle, _, load = departing(service, mode)
        world.x = 100
        run(4)
        T.equal(Host.stage(service), "services.stage.there")
        T.truthy(vehicle.ours and load.ours)
        run_until(over, 8)
        T.equal(vehicle.orders, if mode == "spin" then 1 else 3)
        T.truthy(was("services.incomplete"))
        T.equal(load.released, 1)
        if service == "ems" then T.equal(load.car, car) else T.equal(load.on, nil) end
        clean()
    end
end)

T.test("services: a refused first departure recovers only once both the truck and its load move", function()
    local truck, vehicle, _, load = departing("tow", "late")
    run_until(function() return vehicle.orders == 2 end, 4)
    T.equal(Host.stage("tow"), "services.stage.there")
    T.truthy(vehicle.ours)
    run_until(stage("tow", "services.stage.leaving"), 2)
    T.equal(vehicle.released, 1)
    T.equal(load.on, truck)
    run_until(over, 16)
    T.equal(vehicle.orders, 2)
    T.equal(load.released, 1)
    T.equal(was("services.incomplete"), false)
    clean()
end)

T.test("services: an attached load whose position stays behind is not a confirmed departure", function()
    local _, vehicle, handle, load = departing("tow", "drive")
    local x, y, z = at(handle)
    load.fixed = { x = x, y = y, z = z }
    run(1)
    T.truthy(vehicle.y > y + 5)
    T.equal(Host.stage("tow"), "services.stage.there")
    run_until(over, 12)
    T.truthy(was("services.incomplete"))
    T.equal(load.on, nil)
    T.equal(load.released, 1)
    clean()
end)

T.test("services: a new owner of a departing vehicle or its load receives no further order", function()
    for _, changed in { "driver", "tow", "ems" } do
        local car, vehicle, _, load = departing(if changed == "ems" then "ems" else "tow", "stall")
        local brakes, halts = vehicle.brakes, vehicle.halts
        local other
        if changed == "driver" then
            things[Native.driver(car)].car = nil
            other = add(2, 3, 6, { car = car, seat = -1 })
        elseif changed == "tow" then
            load.on, load.ours = MINE, false
        else
            load.car, load.ours = MINE, false
        end
        run_until(over, 8)
        T.equal(vehicle.orders, 1)
        T.truthy(was("services.incomplete"))
        if other ~= nil then
            T.equal(Native.driver(car), other)
            T.equal(vehicle.brakes, brakes)
            T.equal(vehicle.halts, halts)
        else
            T.equal(load.released, nil)
            T.equal(load.on or load.car, MINE)
        end
        clean()
    end
end)

T.test("services: temporary loss of the departing van's speed does not strand its load", function()
    local van, vehicle, _, body = departing("coroner", "drive")
    world.no_speed = van
    run(0.75)
    T.equal(Host.stage("coroner"), "services.stage.there")
    T.truthy(vehicle.ours and body.ours)
    world.no_speed = nil
    run_until(over, 16)
    T.equal(vehicle.orders, 1)
    T.equal(body.on, van)
    T.equal(was("services.incomplete"), false)
    clean()
end)

T.test("services: a refused ambulance seat cannot count as a completed transport", function()
    fresh()
    local h, patient = add(2, 5, 8, { down = true, health = 5 })
    world.hopeless, world.refuse_patient = true, h
    ask("ems")
    run_until(over, 150)
    T.equal(patient.car, nil)
    T.truthy(was("services.incomplete"))
    clean()
end)

T.test("services: simultaneous casualty list and dispatch share a sweep and take one snapshot per tick", function()
    fresh()
    add(2, 4, 2, { health = 5, fallen = true })
    add(2, 3, 4, { health = 0, dead = true, dying = true, fallen = true })
    local Scan = require("lfr/services/scan")
    local scan, reads, maximum, total = Scan.look, 0, 0, 0
    Scan.look = function(...)
        reads += 1
        return scan(...)
    end
    Host.search()
    ask("ems")
    ask("coroner")
    for _ = 1, 60 do
        reads = 0
        run(STEP)
        maximum = math.max(maximum, reads)
        total += reads
        if Host.stage("ems") ~= "services.searching" and Host.stage("coroner") ~= "services.searching" then break end
    end
    Scan.look = scan
    T.equal(maximum, 1)
    T.equal(total, 3)
    T.equal(#Host.options(), 2)
    for _, service in { "ems", "coroner" } do
        local status = Host.stage(service)
        T.truthy(status ~= nil and status ~= "services.searching")
    end
    Host.stop("reload")
    Driving.stop()
    clean()
end)

T.test("services: dismissing a pending sweep cancels both requests", function()
    fresh()
    add(2, 4, 2, { health = 5, fallen = true })
    ask("ems")
    ask("coroner")
    run(0.1)
    Host.dismiss()
    T.truthy(was("services.cancel_search"))
    run(3)
    T.equal(Host.busy(), false)
    T.equal(count(Units.ems.model), 0)
    clean()
end)

T.test("services: a unit starts on the road that leads to you, not on a freeway next to it", function()
    for _, heading in { 0, math.pi / 2, -math.pi / 2 } do
        fresh()
        world.freeway, world.freeway_heading = 144, heading
        world.x = 14
        add(1, 3, 6)
        ask("tow")
        run_until(function()
            local truck, o = of(Units.tow.model)
            return truck ~= nil and o.goal ~= nil
        end, 20)
        local _, o = of(Units.tow.model)
        T.truthy(math.abs(o.x) < 5 and o.y < -60)
        run_until(over, 120)
        T.equal(world.made[Units.tow.model], 1)
        clean()
    end
end)

T.test("services: the tow truck still comes when you walk away from the car", function()
    fresh()
    local _, car = add(1, 3, 6)
    ask("tow")
    run(5)
    world.x = -30
    run_until(function() return car.on ~= nil end, 90)
    run_until(over, 60)
    clean()
end)

T.test("radio: speed, wrong-way travel and incomplete readings cannot confirm an approach", function()
    fresh()
    add(1, 3, 6)
    ask("tow")
    run_until(function()
        local _, o = of(Units.tow.model)
        return o ~= nil and o.goal ~= nil
    end, 20)
    local car, truck = of(Units.tow.model)
    T.equal(Host.stage("tow"), "services.stage.coming")
    world.wall, truck.speed = true, 8
    run(1)
    for _ = 1, 3 do
        step_to(truck, 2 * truck.x - truck.goal.x, 2 * truck.y - truck.goal.y, 40)
        run(0.25)
    end
    T.equal(#spoken, 1)
    -- Force exactly one advance before and after each gap. Reusing the
    -- last distance across the gap would make either look like two.
    local function gain()
        step_to(truck, truck.goal.x, truck.goal.y, 40)
        run(0.25)
    end
    for _, bad in { "no_speed", "blind", "no_position" } do
        gain()
        world[bad] = car
        gain()
        world[bad] = nil
        gain()
        T.equal(#spoken, 1)
    end
    gain()
    T.equal(#spoken, 1)
    gain()
    T.equal(#spoken, 2)
    world.wall = false
    run_until(over, 120)
    clean()
end)

T.test("radio: braking beside the target skips the approach update", function()
    fresh()
    add(1, 3, 6)
    ask("tow")
    run_until(function()
        local _, o = of(Units.tow.model)
        return o ~= nil and o.goal ~= nil
    end, 20)
    local _, truck = of(Units.tow.model)
    world.wall = true
    truck.x, truck.y, truck.speed = truck.goal.x, truck.goal.y - 6, 2
    for _ = 1, 3 do
        run(0.25)
        truck.y += 1
    end
    T.truthy(truck.halts ~= nil)
    T.equal(#spoken, 1)
    world.wall = false
    run_until(stage("tow", "services.stage.there"), 3)
    T.truthy(#spoken >= 2)
    Host.stop("reload")
    clean()
end)

T.test("radio: arrival retires an unheard en-route line and cancellation ends crew updates", function()
    fresh()
    add(1, 3, 6)
    ask("tow")
    run_until(function() return world.radio ~= nil and #world.radio >= 2 end, 30)
    local first = world.radio[#world.radio]
    T.equal(first.current, true)
    run_until(stage("tow", "services.stage.there"), 45)
    T.equal(first.current, false)
    local arrived = world.radio[#world.radio]
    T.equal(arrived.current, true)
    Events.emit("services.dismiss")
    T.equal(arrived.current, false)
    run_until(over, 45)
    clean()
end)

T.test("services: a second try says nothing, so nobody is on the way after nobody was free", function()
    fresh()
    add(1, 3, 6)
    ask("tow")
    run_until(function() return world.radio ~= nil and #world.radio == 2 end, 20)
    local previous = world.radio[2]
    T.truthy(previous.current)
    local lines = #spoken
    local truck = of(Units.tow.model)
    things[truck] = nil
    run_until(function() return world.made[Units.tow.model] == 2 end, 10)
    T.equal(previous.current, false, "do not play an unheard update for a failed crew")
    run(6)
    T.equal(#spoken, lines)
    run_until(over, 120)
end)

T.test("services: the helicopter follows whoever runs, says what it sees, and flies away", function()
    fresh()
    local car, ped = runs()
    ask("helicopter")
    run_until(stage("helicopter", "services.stage.there"), 90)
    run(3)
    local _, pilot = of(Units.helicopter.crew[1])
    T.equal(pilot.flies, ped)
    T.equal(pilot.look, ped)
    T.truthy(heard("We have a visual from up here."))
    world.blocked = true
    run(4)
    T.truthy(heard("Lost sight of them."))
    T.equal(pilot.flies, ME)
    now.stop.chase, now.stop.driver = nil, nil
    run_until(over, 40)
    clean()
    fresh()
    ask("helicopter") -- without a chase it comes to you
    run_until(stage("helicopter", "services.stage.there"), 90)
    Events.emit("services.dismiss")
    run_until(over, 40)
    clean()
end)

T.test("air: verify placement before orders and retry a refused flight or a stalled helicopter", function()
    fresh()
    world.ignore_air = true
    ask("helicopter")
    run_until(over, 40)
    T.equal(world.air_orders, nil)
    T.truthy(was("services.approach_failed"))
    clean()
    fresh()
    world.refuse_air, world.hold_first = true, true
    ask("helicopter")
    run_until(stage("helicopter", "services.stage.there"), 32)
    T.equal(world.made[Units.helicopter.model], 1)
    T.equal(world.launches, 2)
    T.truthy(world.air_orders >= 3)
    Events.emit("services.dismiss")
    run_until(over, 30)
    clean()
end)

T.test("air: no visible relocation or false arrival when every flight order stalls", function()
    fresh()
    world.grounded = true
    ask("helicopter")
    run_until(function() return world.air_orders ~= nil end, 15)
    world.visible = true
    run(12)
    T.equal(world.launches, 1)
    T.truthy(Host.stage("helicopter") ~= "services.stage.there")
    world.visible = false
    run_until(function() return was("services.approach_failed") end, 35)
    T.truthy(Host.stage("helicopter") ~= "services.stage.there")
    run_until(over, 20)
    clean()
end)

T.test("services: the strip bursts the tires of the one who runs, once, and is cleared away", function()
    fresh()
    local car = runs()
    world.x, world.y = 0, 20
    things[MINE].goal = { x = 0, y = 9000, v = 20 }
    run(1)
    ask("spike_strip")
    run_until(stage("spike_strip", "services.stage.ready"), 20)
    T.equal(count(STRIP), 3)
    local _, strip = of(STRIP)
    T.equal(strip.hidden, false)
    T.truthy(strip.y - things[car].y > 100)
    run(0.55)
    T.truthy(loaded_icons["lfr/icons/spike_strip.png"])
    run_until(function() return things[car].flat ~= nil end, 20)
    T.equal(things[car].flat, 2)
    T.equal(things[MINE].flat, nil)
    run_until(over, 40)
    run(2)
    T.equal(count(STRIP), 0)
end)

T.test("services: the roadblock leaves a gap, and none is put on a bridge or without a chase", function()
    fresh()
    ask("roadblock")
    T.truthy(was("services.no.chase"))
    local car = runs()
    run(1)
    ask("roadblock")
    local before = 0
    for _, o in things do before += if o.kind == 1 then 1 else 0 end
    T.equal(before, 2)
    run_until(stage("roadblock", "services.stage.ready"), 40)
    run(0.55)
    T.truthy(loaded_icons["lfr/icons/roadblock.png"])
    local across = {}
    for h, o in things do if o.kind == 1 and h ~= MINE and h ~= car then table.insert(across, o.x); T.equal(o.hidden, false) end end
    T.equal(#across, 2)
    T.truthy(world.lights[2] > world.lights[1])
    T.truthy(math.abs(across[1] - across[2]) >= 7.6)
    run_until(over, 60)
    T.equal(things[car].flat, nil)
    fresh()
    world.bridge = true
    runs()
    run(1)
    ask("roadblock")
    run(4)
    T.truthy(was("services.scouting"))
    T.equal(was("services.in_place"), false)
    T.equal(Host.stage("roadblock"), "services.stage.scouting")
    Events.emit("services.dismiss")
    run_until(over, 5)
    clean()
end)

T.test("a strip requested at a crossing waits through traffic then deploys on a loaded street", function()
    fresh()
    local car = runs()
    world.streams, world.crossing, world.road_half = car, true, 3
    ask("spike_strip") -- no previous chase tick and no pre-selected site
    run(2)
    T.equal(Host.stage("spike_strip"), "services.stage.scouting")
    world.crossing, world.traffic = false, true
    run(3)
    T.equal(was("services.in_place"), false)
    world.traffic, world.unknown_traffic = false, true
    run(3)
    T.equal(was("services.in_place"), false)
    world.unknown_traffic = false
    run_until(stage("spike_strip", "services.stage.ready"), 10)
    T.truthy(was("services.in_place"))
    T.equal(count(STRIP), 3)
    for _, o in things do
        if o.model == STRIP then
            T.truthy(math.abs(o.x) + 1.5 <= world.road_half)
            T.truthy(o.y > things[car].y + 20 and o.y < things[car].y + 66)
        end
    end
    run_until(function() return table.find(blips, true) ~= nil end, 1)
    world.crossing = true -- the next search point must not invalidate already placed gear
    run_until(function() return things[car].flat ~= nil end, 10)
    run_until(over, 15)
    run(2)
    T.equal(count(STRIP), 0)
    clean()
end)

T.test("a six metre street gets one marked car at a shallow angle and a full lane left open", function()
    fresh()
    local car = runs()
    world.streams, world.road_half = car, 3
    ask("roadblock")
    run_until(stage("roadblock", "services.stage.ready"), 20)
    local stood = 0
    for h, o in things do
        if o.kind == 1 and h ~= MINE and h ~= car then
            local half = math.abs(math.cos(o.h)) + 2.3 * math.abs(math.sin(o.h))
            T.truthy(o.hidden == false and math.abs(o.x) + half <= 3.001)
            T.truthy(3 + math.abs(o.x) - half >= 3.2)
            stood += 1
        end
    end
    T.equal(stood, 1)
    run_until(function() return table.find(blips, true) ~= nil end, 1)
    now.stop.chase = "foot"
    run_until(over, 5)
    run(2)
    clean()
end)

T.test("a fast chase waits for sufficient lead on a streamed six metre street and stages the lights or strip", function()
    for _, service in { "roadblock", "spike_strip" } do
        fresh()
        local car = runs()
        local runner = things[car]
        world.streams, world.road_half, world.late_strip = car, 3, service == "spike_strip"
        runner.speed, runner.goal.v = 30, 30
        ask(service)
        run(8)
        -- 66 metres at 30 m/s cannot cover 1.35 s of setup plus 1 s of safety.
        T.equal(Host.stage(service), "services.stage.scouting")
        T.truthy(not world.placing)
        runner.speed, runner.goal.v = 26, 26
        -- At 26 m/s a 2.55 s probe goes past 66 m. The shorter probe fits
        -- the whole car and its escape lane without taking away the margin.
        run_until(function() return world.placing end, 15)
        local shown = now.clock
        T.equal(was("services.in_place"), false)
        if service == "roadblock" then
            T.equal(#world.lights, 0)
        else
            run(0.15)
            local moving = false
            for _, o in things do
                if o.model == STRIP and o.x > -1.45 and o.x < -0.05 then moving = true end
            end
            T.truthy(moving)
            T.equal(runner.flat, nil)
        end
        run_until(stage(service, "services.stage.ready"), 2)
        T.truthy(was("services.in_place"))
        if service == "roadblock" then
            T.equal(#world.lights, 1)
            T.truthy(world.lights[1] - shown >= 0.10)
        else
            T.equal(world.late_reads, 3)
            T.equal(count(STRIP), 3)
            for _, o in things do
                if o.model == STRIP then T.near(o.z, 4.6, 0.01) end
            end
            run_until(function() return runner.flat ~= nil end, 4)
            T.equal(runner.flat, 2)
            T.equal(things[MINE].flat, nil)
        end
        now.stop.chase = "foot"
        run_until(over, 8)
        run(2)
        clean()
        T.wait(0)
    end
end)

T.test("a cancelled one-car deployment cannot light a removed vehicle or claim it is ready", function()
    fresh()
    runs()
    world.road_half = 3
    ask("roadblock")
    run_until(function() return world.placing end, 20)
    now.stop.chase = "foot"
    run_until(over, 5)
    run(1)
    T.equal(#world.lights, 0)
    T.equal(was("services.in_place"), false)
    clean()
end)

T.test("a roadblock does not count itself as traffic but twelve other cars still cancel it", function()
    fresh()
    local car = runs()
    local runner = things[car]
    ask("roadblock")
    run_until(stage("roadblock", "services.stage.ready"), 20)
    local first, block, n = math.huge, nil, 0
    for h, o in things do
        if o.kind == 1 and h ~= car and h ~= MINE then
            T.truthy(Roadwork.is_blocker(h))
            first, block, n = math.min(first, o.y), h, n + 1
        end
    end
    T.equal(n, 2)
    local model = things[block].model
    things[block].model = "0xBAD"
    T.equal(Roadwork.is_blocker(block), false)
    things[block].model = model
    -- Both blocking cars enter the 30 m traffic count. Other units of the
    -- same model follow the runner, clear of the equipment itself.
    runner.y, runner.speed, runner.goal.v = first - 20, 10, 10
    world.y = runner.y - 9
    for i = 1, 12 do
        local x = if i % 2 == 0 then 3 else -3
        local h = add(1, x, runner.y - 5 - 4 * math.floor((i - 1) / 2),
            { model = model, speed = 10, goal = { x = x, y = 9000, v = 10 } })
        T.equal(Roadwork.is_blocker(h), false)
        if i == 10 then
            run(0.65)
            T.equal(Host.stage("roadblock"), "services.stage.ready")
        end
    end
    run(0.65)
    T.truthy(runner.y < first)
    T.truthy(Host.stage("roadblock") ~= "services.stage.ready")
    T.equal(Roadwork.is_blocker(block), false)
    world.y -= 100
    run_until(over, 5)
    run(1)
    clean()
end)

T.test("an unconfirmed roadblock never reports ready, even when the setter says yes", function()
    for _, failure in { "refuse turn", "ignore turn", "side", "gap" } do
        fresh()
        local car = runs()
        -- A 9 cm shift inwards leaves under 3.2 m on this street.
        world.road_half, world.gear_fault = 3, failure
        ask("roadblock")
        run_until(over, 20)
        T.truthy(world.placing)
        T.equal(was("services.in_place"), false)
        for h, o in things do T.truthy(o.kind ~= 1 or h == MINE or h == car) end
        clean()
    end
end)

T.test("a refused or ignored spike reveal cannot arm invisible sections", function()
    for _, failure in { "refuse reveal", "stay hidden" } do
        fresh()
        local car = runs()
        world.gear_fault = failure
        ask("spike_strip")
        run_until(over, 20)
        T.truthy(world.placing)
        T.equal(was("services.in_place"), false)
        T.equal(things[car].flat, nil)
        T.equal(count(STRIP), 0)
        clean()
    end
end)

T.test("a strip that turns after deployment cannot burst tires between periodic checks", function()
    fresh()
    local car = runs()
    world.strip_y = true
    ask("spike_strip")
    run_until(stage("spike_strip", "services.stage.ready"), 10)
    local _, strip = of(STRIP)
    T.near(strip.h, math.pi / 2, 0.01)
    things[car].y = strip.y - 3
    run(0.05)
    strip.h = 0
    run(0.2)
    T.truthy(things[car].y > strip.y)
    T.equal(things[car].flat, nil)
    run_until(over, 5)
    run(2)
    T.equal(count(STRIP), 0)
    clean()
end)

T.test("a strip cannot hit a new driver vehicle when they switch between scene scans", function()
    fresh()
    local car, driver = runs()
    ask("spike_strip")
    run_until(stage("spike_strip", "services.stage.ready"), 10)
    local _, strip = of(STRIP)
    things[car].y = strip.y - 3
    run(0.05)
    local next_car = add(1, 0, strip.y + 1, { speed = 15 })
    things[driver].car = next_car
    run(0.15)
    T.equal(things[next_car].flat, nil)
    T.equal(things[car].flat, nil)
    run_until(over, 5)
    run(2)
    clean()
end)

T.test("service motion: two separated firefighters each return their own nozzle", function()
    fresh()
    world.fire, world.split = true, true
    local nozzle = "0x" .. string.upper(string.sub(vise.mm3_64("prop_am_ped_gardenhose_wand_anim_01a"), 3))
    ask("fire")
    run_until(function() return count(nozzle) == 2 end, 90)
    run_until(over, 90)
    T.equal(count(nozzle), 0)
    clean()
end)

T.test("service motion: missing, slow, refused and silently dropped requests release the dictionary", function()
    for _, mode in { "missing", "timeout", "refused", "dropped" } do
        fresh()
        world.anim = mode
        local group = {}
        local ped = add(2, 0, 0)
        Motion.start(group, ped, "revive", 0.1)
        for _ = 1, 40 do now.clock += STEP; Motion.tick(group, STEP) end
        T.equal(#group, 0)
        clean()
    end
end)

T.test("service motion: switching off or cancelling clears only the crew motion and nozzle", function()
    for _, how in { "setting", "dismiss", "reload" } do
        fresh()
        world.fire = true
        ask("fire")
        run_until(function() return count("0x" .. string.upper(string.sub(vise.mm3_64("prop_am_ped_gardenhose_wand_anim_01a"), 3))) > 0 end, 90)
        run(0.3)
        if how == "setting" then Settings.set("service_animation", false)
        elseif how == "dismiss" then Host.dismiss()
        else Host.stop("reload") end
        run(0.2)
        T.equal(next(world.playing), nil)
        T.equal(next(world.loaded), nil)
        T.equal(count("0x" .. string.upper(string.sub(vise.mm3_64("prop_am_ped_gardenhose_wand_anim_01a"), 3))), 0)
        if how == "setting" then
            run_until(over, 90)
            T.equal(world.fire, false)
            Settings.set("service_animation", true)
        end
    end
end)

T.test("services: sent away, off duty, dead or reloaded at any moment nothing is left behind", function()
    for _, service in { "tow", "ems", "helicopter" } do
        for _, how in { "dismiss", "duty", "dead", "reload" } do
            for _, after in { 0.5, 4, 14, 26 } do
                fresh()
                add(1, 3, 6)
                add(2, 5, 8, { down = true, health = 5 })
                ask(service)
                run(after)
                if how == "dismiss" then Events.emit("services.dismiss")
                elseif how == "duty" then now.duty.on = false
                elseif how == "dead" then world.dead = true
                else Host.stop("reload") end
                run(if how == "dismiss" then 32 else 1)
                T.equal(Host.busy(), false)
                if how ~= "reload" then Driving.stop() end
                Driving.stop()
                clean()
            end
        end
    end
end)

T.test("services: a deck overhead cannot be the destination even when it is the first map answer", function()
    fresh()
    world.deck = true
    local road = Roads.scene(2, 10, 4, nil, 1)
    T.truthy(road); T.equal(road.z, 4)
    local search = Roads.search(0, 0, 4, true, road)
    while not Roads.step(search, ME) do end
    T.truthy(#search.found > 0)
    for _, candidate in search.found do T.equal(candidate.spot.z, 4) end
end)

T.test("services: distant facing ramps never replace a surface street in a wide search", function()
    fresh()
    world.freeway, world.freeway_heading = 85, math.pi / 2
    local search = Roads.search(0, 0, 4, true, { x = 0, y = 4, z = 4 })
    while not Roads.step(search, ME) do end
    T.truthy(#search.found > 0)
    for _, candidate in search.found do T.equal(candidate.spot.x, 0) end
    T.truthy(search.found[1].spot.y < -65 and search.found[1].spot.y > -120)
    search = Roads.search(85, 0, 4, false, { x = 85, y = 4, z = 4 })
    while not Roads.step(search, ME) do end
    T.truthy(#search.found > 0)
    for _, candidate in search.found do T.equal(candidate.spot.x, 85) end
end)

T.test("services: opening the menu suggests help by distance and never changes the target", function()
    fresh()
    local h = add(2, 0, 4, { health = 15 })
    local car = add(1, 5, 0)
    local Rows = require("lfr/ui/panel_rows")
    local pages = Rows.pages(function() end)
    local facts = { vehicle = false, lights = false }
    T.wait(0)
    Rows.context(pages, facts)
    T.equal(pages.root.rows[1].id, "instant.ems")
    T.truthy(string.find(pages.root.rows[1].label, "4 m", 1, true) ~= nil)
    T.equal(pages.root.rows[2].id, "instant.tow")
    T.equal(Host.busy(), false)
    things[h] = nil
    add(2, 0, 1, { health = 20 })
    Rows.act("instant.ems", nil)
    T.truthy(was("services.changed"))
    T.equal(Host.busy(), false)
    local _, nearer = add(1, 0, 1)
    Rows.act("instant.tow", nil)
    T.equal(Host.stage("tow"), "services.stage.requesting")
    run_until(over, 150)
    T.truthy(things[car].on ~= nil)
    T.equal(nearer.on, nil)
    clean()
end)

T.test("services: expired suggestions and replacement cars are never towed", function()
    fresh()
    local _, car = add(1, 2, 4)
    local offer = Host.shortcuts()[1]
    T.equal(offer.service, "tow")
    car.model = "0x44"
    offer.dispatch()
    T.equal(Host.busy(), false)
    offer = Host.shortcuts()[1]
    now.clock += 16
    offer.dispatch()
    T.equal(Host.busy(), false)
    T.truthy(was("services.changed"))
end)

T.test("services: a conscious driver who reports symptoms can get help without reducing their health", function()
    fresh()
    local car = add(1, 1, 5)
    local h, patient = add(2, 1, 5, { car = car, seat = -1 })
    now.stop.driver, now.stop.patient = h, h
    local result = nil
    Events.on("services.treated", function(e) result = e.ped end)
    local quick = Host.shortcuts()
    T.equal(quick[1].service, "ems")
    quick[1].dispatch()
    T.equal(result, nil)
    run_until(over, 150)
    T.equal(result, h)
    T.equal(patient.health, 100)
    T.equal(patient.car, car)
    now.stop.driver, now.stop.patient = nil, nil
    clean()
end)

T.test("services: a standing patient still hurt after the attempts never counts as treated", function()
    local successes = 0
    Events.on("services.treated", function() successes += 1 end)
    for _, mode in { "ignored", "refused" } do
        fresh()
        local h, patient = add(2, 1, 5, { health = 20 })
        now.stop.driver, now.stop.patient, world.no_heal = h, h, mode
        ask("ems")
        run_until(over, 150)
        T.equal(patient.health, 20)
        T.equal(patient.car, nil)
        T.equal(successes, 0)
        T.truthy(was("services.incomplete"))
        now.stop.driver, now.stop.patient = nil, nil
        clean()
    end
end)

T.test("services: an unverified stopped car is unsafe for a tow or a seated examination", function()
    fresh()
    local car = add(1, 4, 2)
    world.no_speed = car
    ask("tow")
    T.equal(Host.stage("tow"), "services.searching")
    T.equal(#spoken, 0)
    T.equal(world.made[Units.tow.model], nil)
    local _, patient = add(2, 4, 2, { car = car, seat = -1, health = 10 })
    ask("ems")
    run(3)
    T.equal(Host.busy(), false)
    T.truthy(was("services.no.verify"))
    T.equal(world.made[Units.tow.model], nil)
    T.equal(world.made[Units.ems.model], nil)
    T.equal(patient.health, 10)
    clean()
end)

T.test("services: no treatment after a patient handle changes model", function()
    fresh()
    local _, patient = add(2, 5, 8, { down = true, health = 5 })
    ask("ems")
    run_until(function() return world.clips[vise.joaat("revive")] ~= nil end, 90)
    patient.model = "0xABC"
    run_until(over, 90)
    T.equal(patient.health, 5)
    T.equal(patient.car, nil)
    T.truthy(patient.down)
    clean()
end)

T.test("services: a newly occupied car comes off the winch and stays with the driver", function()
    fresh()
    local handle, vehicle = add(1, 2, 6)
    ask("tow")
    run_until(function() return vehicle.on ~= nil end, 90)
    local _, person = add(2, 2, 6, { car = handle, seat = -1 })
    run_until(over, 90)
    T.equal(vehicle.on, nil)
    T.equal(person.car, handle)
    T.truthy(was("services.incomplete"))
    clean()
end)

-- Run dispatch, the real vehicle maker, route recovery, braking and the
-- escort's walk together. A stall is not an arrival or a transfer of custody.
T.test("transport: recover 58 metres short without moving a visible unit or losing the prisoner", function()
    Pickup.start()
    for _, mode in { "hidden", "visible", "crowded" } do
        fresh()
        now.custody.on, now.stop.acting = true, false
        world.freeway, world.freeway_heading = 144, 0
        -- The sixth bay is 36 m back and 3 m across, beyond escort range.
        if mode == "crowded" then world.busy_curb = function(by) return by > -30 and by < 24 end end
        local ped = add(2, if mode == "crowded" then 0 else 3, 6)
        local taken = assert(Driving.on_foot(ped))
        Pickup.bind(taken)
        T.truthy(Pickup.available())
        Events.emit("pickup.request")
        local start, stalled, at = now.clock, nil, nil
        world.stands = function(o)
            if mode == "crowded" and stalled == nil then T.equal(o.goal.y, 24) end
            if stalled == nil and o.y >= o.goal.y - 58 then
                stalled, at = now.clock, o.y
                world.track_move, world.transport, world.visible = true, o, mode == "visible"
            end
            if o ~= world.transport or math.abs(o.y - at) >= 1 then return false end
            return mode ~= "visible" or now.clock - stalled < 12
        end
        local announcements = 0
        while now.clock - start < 45 and not was("pickup.ready") do
            run(STEP)
            local result = Pickup.advance(taken, ME, STEP)
            Pickup.tick(STEP)
            T.equal(result, "wait", mode .. " " .. table.concat(told, ", "))
            if at ~= nil and math.abs(world.transport.y - at) < 1 then
                T.truthy(not was("pickup.arrived") and world.exits == nil)
            end
            if ticks % 5 == 0 then T.wait(1) end
        end
        for _, id in told do if id == "pickup.driving" then announcements += 1 end end
        T.equal(announcements, 1)
        T.truthy(stalled ~= nil and was("pickup.arrived") and was("pickup.ready"), mode .. " " .. table.concat(told, ", "))
        T.equal(world.made[world.transport.model], 1)
        if mode == "visible" then
            T.equal(world.move_from, nil)
            T.truthy(now.clock - stalled >= 12)
        else
            T.truthy(world.move_to ~= nil and world.move_to < world.move_from)
        end
        T.equal(world.exits, 1)
        T.truthy(Native.vehicle(ped) == nil and Driving.driver_here(taken))
        Events.emit("pickup.request")
        T.equal(Pickup.advance(taken, ME, STEP), "resume")
        T.truthy(not Pickup.active() and now.custody.on and was("pickup.cancelled"))
        Pickup.bind(nil)
        now.custody.on = false
        clean()
    end
    Pickup.stop("reload")
end)

T.test("ground response: six patrol cars share a street with a working ambulance without sharing its bay", function()
    fresh()
    Backup.start()
    now.call.stage, now.call.with, now.kit.car = "on_scene", nil, nil
    world.joint = {}
    local _, patient = add(2, 0, 0, { down = true, dying = true, health = 5 })
    T.truthy(Backup.full())
    ask("ems")
    local elapsed, arrival = 0, nil
    while elapsed < 110 and (#now.backup.officers < 6 or patient.health < 100 or Host.busy()) do
        run(0.2)
        elapsed += 0.2
        if arrival == nil and Host.stage("ems") == "services.stage.there" then arrival = elapsed end
    end
    T.equal(now.backup.units, 6)
    T.equal(#now.backup.officers, 6)
    T.truthy(arrival ~= nil and arrival <= 45, "the ambulance should not wait behind six units")
    T.equal(patient.health, 100)
    T.truthy(world.clips[vise.joaat("revive")] ~= nil)
    T.truthy(over())
    local n = 0
    for _ in world.joint do n += 1 end
    T.equal(n, 7)
    for i = 1, 6 do T.truthy(loaded_icons["lfr/icons/unit_" .. i .. ".png"]) end
    T.truthy(loaded_icons["lfr/icons/ems.png"])
    now.call.stage = nil
    Backup.stop("reload")
    Host.stop("reload")
    Driving.stop()
    clean()
end)
