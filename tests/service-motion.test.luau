--!nonstrict
-- Delayed clip, prop and particle requests around a small simulated scene.
local T = require("vise_test")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")
local Motion = require("lfr/services/motion")
local Work = require("lfr/services/work")
local Settings = require("lfr/core/settings")
local Log = require("lfr/core/log")

local LEAD, HELP, VAN, SUBJECT = T.handle(10), T.handle(11), T.handle(12), T.handle(13)
local PARKED, OTHER = T.handle(14), T.handle(15)
local BIKE = "0xB1CE"
local DT = 0.1
local actors, host
local frames = 0
Log.info = function(line)
    if host and host.notes then table.insert(host.notes, line) end
end

local function model(name)
    return "0x" .. string.upper(string.sub(vise.mm3_64(name), 3))
end

local function entity(id, tag, x, y, z)
    actors[id] = { model = tag, x = x, y = y, z = z or 4, heading = 0, clips = {} }
    return actors[id]
end

local function scene(service, bike)
    actors = {}
    host = { time = 0, loaded = {}, playing = {}, props = {}, deleted = 0, stopped = 0,
        fx = {}, jets = 0, stops = 0, requests = 0, drops = 0, fire = true, created = 0, exits = 0 }
    Settings.set("service_animation", true)
    entity(LEAD, "0x11", 0, -0.85)
    entity(HELP, "0x11", 0.2, -5)
    host.tow = service == "tow"
    -- Tow fixtures put a full-length truck ahead of the operator and load.
    entity(VAN, "0x12", if host.tow then 0.25 else 4, if host.tow then 11.5 else 4)
    local who = entity(SUBJECT, if bike then BIKE else "0x13", 0, 0)
    local crew = if service == "ems" then { HELP, LEAD } elseif service == "fire" or service == "coroner" then { LEAD, HELP } else { LEAD }
    local ride = { service = service, taken = { car = VAN, car_model = actors[VAN].model }, crew = crew, load = {}, models = {}, exits = {}, task = 0 }
    local target = if service == "fire" then nil else SUBJECT
    return Work.new(ride, target, { x = 0, y = 0, z = 4 }), who
end

local function passenger(service, seat)
    local w, p = scene(service)
    local car = entity(PARKED, "0x14", 0, 0)
    p.dead, p.health, p.car, p.seat = service == "coroner", 15, PARKED, seat
    host.seat = seat
    return w, p, car
end

-- Keep attachment readback and both offset queries in the same frame,
-- including when the flatbed and load face different directions.
local function rotate(x, y, heading)
    local c, s = math.cos(heading), math.sin(heading)
    return x*c - y*s, x*s + y*c
end

local function at(h)
    local o = actors[h]
    if o == nil then return nil, nil, nil end
    if o.on ~= nil and o.carry ~= nil then
        local x, y, z = at(o.on)
        local dx, dy = rotate(o.carry.x, o.carry.y, actors[o.on].heading)
        return x + dx, y + dy, z + o.carry.z
    end
    if o.on ~= nil then return at(o.on) end
    if o.car ~= nil then return at(o.car) end
    return o.x, o.y, o.z
end

Native.position = at
Native.exists = function(h) return actors[h] ~= nil end
Native.is_dead = function(h) return actors[h].dead == true end
Native.vehicle = function(h) return actors[h].car end
Native.in_seat = function(car, seat)
    for h, o in actors do
        if o.car == car and (o.seat or -1) == seat then return h end
    end
    return nil
end
Native.model = function(h) return actors[h].model end
Native.delete = function(h)
    T.truthy(actors[h].prop)
    actors[h] = nil
    host.deleted += 1
end
Native.let_go = function(h) actors[h].released = true end

Walking.to = function(ped, x, y, z, speed)
    if host.orders then
        table.insert(host.orders, { x = x, y = y, z = z })
        if #host.orders == 1 and host.fault then return host.fault == "ignored" end
    end
    if host.blocked then return false end
    actors[ped].to = { x = x, y = y, z = z, speed = speed }
    return true
end

local function dimensions(id)
    if id == BIKE then return 0.45, 1.1 end
    return 1, if host.tow and id == "0x12" then 5 else 2.3
end

Native.call = function(name, sig, ...)
    local a = { ... }
    local h, o = a[1], actors[a[1]]
    if name == "VEHICLE::GET_VEHICLE_MODEL_NUMBER_OF_SEATS" then return true, if h == BIKE then 2 else 5 end
    if name == "VEHICLE::IS_THIS_MODEL_A_CAR" then return true, h ~= BIKE end
    if name == "VEHICLE::IS_THIS_MODEL_A_BIKE" then return true, h == BIKE end
    if name == "VEHICLE::IS_THIS_MODEL_A_BICYCLE" then return true, false end
    if name == "VEHICLE::GET_PED_IN_VEHICLE_SEAT" then
        if h == PARKED and host.miss == "occupant" then return false end
        if h == PARKED and a[2] == host.seat and host.ghost and host.time < host.ghost then return true, SUBJECT end
        return true, Native.in_seat(h, a[2]) or string.rep("\0", 16)
    elseif name == "PED::GET_VEHICLE_PED_IS_USING" then
        if h == SUBJECT and host.miss == "vehicle" then return false end
        return true, Native.vehicle(h) or string.rep("\0", 16)
    elseif name == "PED::GET_SEAT_PED_IS_USING" then
        T.equal(sig, "h->i32")
        if host.miss == "index" then return false end
        return true, o.seat or -1
    elseif name == "VEHICLE::IS_VEHICLE_SEAT_FREE" then
        if h == PARKED and (host.miss == "vacancy" or (host.delay and host.time < host.delay)) then return false end
        return true, Native.in_seat(h, a[2]) == nil
    elseif name == "PED::_WARP_PED_OUT_OF_VEHICLE" then
        T.equal(sig, "h->")
        T.equal(h, SUBJECT)
        T.truthy(o.dead and o.car == PARKED and Native.in_seat(PARKED, host.seat) == SUBJECT)
        host.exits += 1
        T.equal(host.exits, 1)
        if host.exit == "refused" then return false end
        if host.exit == "ignored" then return true end
        host.leave = host.time + (if host.exit == "late" then 0.5 else 0)
        host.ghost, host.delay = host.leave + 0.3, host.leave + 0.6
        host.where = actors[LEAD].x
    elseif name == "PED::IS_PED_MALE" then return true, o.female ~= true
    elseif name == "STREAMING::DOES_ANIM_DICT_EXIST" then return true, not host.unavailable and host.missing ~= h
    elseif name == "STREAMING::REQUEST_ANIM_DICT" then
        T.equal(host.loaded[h], nil)
        local tow = vise.joaat("gameplay@interaction_prop@ambient@lever_tow_truck@default@stand@right_side@rh@mid")
        host.loaded[h] = host.time + (if h == tow then 0.85 else 0.15)
    elseif name == "STREAMING::HAS_ANIM_DICT_LOADED" then return true, host.time >= host.loaded[h]
    elseif name == "STREAMING::REMOVE_ANIM_DICT" then
        T.truthy(host.loaded[h] ~= nil)
        host.loaded[h] = nil
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then
        T.truthy(h == LEAD or h == HELP)
        local b = a[2]
        local dict, clip = buffer.readu32(b, 8), buffer.readu32(b, 12)
        T.truthy(host.loaded[dict] <= host.time and buffer.readi32(b, 0x28) > 0)
        if clip == vise.joaat("rf_base") then
            T.equal(buffer.readu32(b, 0x38), 1)
            T.equal(buffer.readu32(b, 0x1C), 0)
        elseif clip == vise.joaat("move") then
            T.equal(buffer.readu32(b, 0x1C), 0x16F1D420)
            T.equal(buffer.readu32(b, 0x40), 1)
            T.equal(buffer.readu32(b, 0x38), 49)
        end
        table.insert(o.clips, clip)
        if host.drop_first then
            host.drop_first = false
        else
            host.playing[h] = { dict = dict, clip = clip, at = host.time + 0.12, ms = buffer.readi32(b, 0x28) }
        end
    elseif name == "ENTITY::IS_ENTITY_PLAYING_ANIM" then
        local play = host.playing[h]
        return true, play ~= nil and host.time >= play.at and play.dict == a[2] and play.clip == a[3]
    elseif name == "TASK::STOP_ANIM_TASK" then
        local play = host.playing[h]
        if play ~= nil then
            T.equal(play.dict, a[2])
            T.equal(play.clip, a[3])
            host.playing[h] = nil
        end
        host.stopped += 1
    elseif name == "STREAMING::HAS_MODEL_LOADED" then return true, true
    elseif name == "VISE::_CREATE_OBJECT" then
        host.created += 1
        local id = T.handle(600 + host.created)
        entity(id, h, a[2], a[3], a[4]).prop = true
        host.props[h] = (host.props[h] or 0) + 1
        return true, 1
    elseif name == "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" then
        for id, v in actors do
            if v.prop and v.on == nil and v.model == a[5] and (v.x - a[1]) ^ 2 + (v.y - a[2]) ^ 2 < a[4] ^ 2 then
                return true, id
            end
        end
        return true, nil
    elseif name == "VEHICLE::_DOES_VEHICLE_HAVE_DOOR" then return true, h == VAN and a[2] == 5
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_OPEN" then o.open = a[2]
    elseif name == "VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO" then return true, if o.open == a[2] then 1 else 0
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_SHUT" then o.open = nil
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then
        if h == PARKED then host.bone = a[2] end
        return true, 2
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" and h == PARKED and host.hinge then
        return true, host.hinge.x, host.hinge.y, 4
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then
        if h == SUBJECT then return true, at(h) end
        if h == LEAD or h == HELP then
            local x, c, s = if h == LEAD then 0.18 else -0.18, math.cos(o.heading), math.sin(o.heading)
            return true, o.x + x * c - 0.52 * s, o.y + x * s + 0.52 * c, o.z
        end
        return false
    elseif name == "ENTITY::ATTACH_ENTITY_TO_ENTITY" then
        if o.prop then host.prop_orders = (host.prop_orders or 0) + 1 end
        if o.prop and host.loose then return true end
        if host.tow and h == SUBJECT then
            o.carry = { x = a[4], y = a[5], z = a[6] }
            host.pitch = math.max(host.pitch or 0, math.abs(a[7]))
        end
        if h == SUBJECT and (o.dead or o.down) then
            o.carry = { x = a[4], y = a[5], z = a[6] }
            T.equal(o.car, nil)
            T.truthy(host.delay == nil or host.time >= host.delay)
        end
        if h == SUBJECT and o.dead and a[2] == VAN then
            local p, v = actors[LEAD], actors[VAN]
            T.truthy(p.y < v.y - 2.3)
            T.equal(v.open, 5)
            T.truthy(actors[HELP].y < v.y - 2.3)
            host.loaded_body = host.time
        end
        o.on, o.attached_at = a[2], if o.prop then host.time + 0.22 else host.time
    elseif name == "ENTITY::DETACH_ENTITY" then
        o.x, o.y, o.z = at(h)
        o.on = nil
    elseif name == "ENTITY::IS_ENTITY_AN_OBJECT" then return true, o.prop == true
    elseif name == "ENTITY::IS_ENTITY_ATTACHED" then return true, o.on ~= nil
    elseif name == "ENTITY::GET_ENTITY_ATTACHED_TO" then return true, o.on
    elseif name == "ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY" then
        return true, o.on == a[2] and host.time >= o.attached_at
    elseif name == "TASK::TASK_STAND_STILL" then
        o.to = nil
        o.stands = (o.stands or 0) + 1
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, o.speed or 0
    elseif name == "MISC::GET_HEADING_FROM_VECTOR_2D" then return true, math.atan2(-a[1], a[2])
    elseif name == "ENTITY::SET_ENTITY_HEADING" then
        local delta = a[2] - o.heading
        o.turns = (o.turns or 0) + 1
        o.max_turn = math.max(o.max_turn or 0, math.abs(math.atan2(math.sin(delta), math.cos(delta))))
        if not o.stiff then o.heading = a[2] end
    elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, -math.sin(o.heading), math.cos(o.heading), 0
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then
        local dx, dy = rotate(a[2], a[3], o.heading)
        return true, o.x + dx, o.y + dy, o.z + a[4]
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS" then
        local dx, dy = rotate(a[2] - o.x, a[3] - o.y, -o.heading)
        return true, dx, dy, a[4] - o.z
    elseif name == "MISC::IS_POSITION_OCCUPIED" then return true, host.in_path == true
    elseif name == "MISC::GET_MODEL_DIMENSIONS" then
        local width, length = dimensions(a[1])
        for i, x in { width, length, 1 } do
            buffer.writef32(a[2], 4 * (i - 1), -x)
            buffer.writef32(a[3], 4 * (i - 1), x)
        end
    elseif name == "SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE" then return false
    elseif name == "ENTITY::IS_ENTITY_DEAD" then return true, o.dead == true
    elseif name == "PED::IS_PED_FATALLY_INJURED" then return true, o.down == true
    elseif name == "PED::IS_PED_RAGDOLL" then return true, false
    elseif name == "ENTITY::GET_ENTITY_HEALTH" then return true, o.health
    elseif name == "ENTITY::GET_ENTITY_MAX_HEALTH" then
        T.equal(sig, "h->i32")
        T.equal(#a, 1)
        return true, 100
    elseif name == "PED::REVIVE_INJURED_PED" then o.down = false
    elseif name == "ENTITY::SET_ENTITY_HEALTH" then o.health = a[2]
    elseif name == "STREAMING::HAS_NAMED_PTFX_ASSET_LOADED" then
        T.equal(h, vise.joaat("ent_core"))
        return true, host.borrowed or (host.asset ~= nil and host.time >= host.asset)
    elseif name == "STREAMING::REQUEST_NAMED_PTFX_ASSET" then
        host.asset, host.requests = host.time + 0.3, host.requests + 1
    elseif name == "STREAMING::REMOVE_NAMED_PTFX_ASSET" then
        T.equal(next(host.fx), nil)
        host.drops += 1
        host.asset = nil
    elseif name == "GRAPHICS::USE_PARTICLE_FX_ASSET" then T.equal(h, vise.joaat("ent_core"))
    elseif name == "GRAPHICS::_START_PTFX_LOOPED_ON_ENTITY" then
        local prop = actors[a[2]]
        T.equal(h, vise.joaat("ent_anm_tool_hose_driveway"))
        T.truthy(prop.on ~= nil and prop.attached_at <= host.time)
        if host.refuse then return false end
        host.jets += 1
        host.fx[host.jets] = host.time + 0.1
        return true, host.jets
    elseif name == "GRAPHICS::DOES_PARTICLE_FX_LOOPED_EXIST" then return true, not host.no_fx and host.time >= host.fx[h]
    elseif name == "GRAPHICS::STOP_PARTICLE_FX_LOOPED" then
        T.truthy(host.fx[h] ~= nil)
        host.stops += 1
    elseif name == "GRAPHICS::REMOVE_PARTICLE_FX" then host.fx[h] = nil
    elseif name == "FIRE::IS_ENTITY_ON_FIRE" then return true, o.burning == true
    elseif name == "FIRE::STOP_ENTITY_FIRE" then
        T.equal(sig, "h,b,b->")
        T.equal(#a, 3)
        T.truthy(a[2] and a[3])
        o.burning = false
    elseif name == "FIRE::STOP_FIRE_IN_RANGE" then host.fire = false
    elseif name == "FIRE::GET_NUMBER_OF_FIRES_IN_RANGE" then return true, if host.fire then 1 else 0
    end
    return true, nil
end

-- Reject a step through either parked vehicle, including a little room
-- for the worker's body. The movement stub otherwise ignores obstacles.
local function collision(x, y)
    for _, h in { VAN, SUBJECT } do
        local o = actors[h]
        local w, l = dimensions(o.model)
        local c, s, dx, dy = math.cos(o.heading), math.sin(o.heading), x - o.x, y - o.y
        if math.abs(dx*c + dy*s) < w + 0.27 and math.abs(dy*c - dx*s) < l + 0.27 then return true end
    end
    return false
end

local function step()
    frames += 1
    if frames % 12 == 0 then T.wait(1) end
    host.time += DT
    if host.leave and host.time >= host.leave then
        local p = actors[SUBJECT]
        p.x = if host.seat == -1 or host.seat == 1 then -1.45 else 1.45
        p.y = if host.seat < 1 then 0.3 else -0.7
        p.car, p.seat, host.leave = nil, nil, nil
    end
    for _, o in actors do
        if o.to == nil or o.stuck then continue end
        local dx, dy = o.to.x - o.x, o.to.y - o.y
        local d = math.sqrt(dx * dx + dy * dy)
        if d < 0.01 then o.to = nil continue end
        local scale = math.min(1, o.to.speed * DT / d)
        if host.orders and collision(o.x + dx * scale, o.y + dy * scale) then
            host.collision = true
            continue
        end
        o.x += dx * scale
        o.y += dy * scale
    end
end

local function drive(w, seconds, until_step)
    for _ = 1, math.floor(seconds / DT) do
        step()
        local result = Work.tick(w, DT)
        if result ~= nil then return result end
        if w.step == until_step then return nil end
    end
    return nil
end

local function clean()
    T.equal(host.created, host.deleted)
    T.equal(next(host.loaded), nil)
    T.equal(next(host.playing), nil)
    T.equal(next(host.fx), nil)
    T.equal(host.drops, host.requests)
end

local function played(actor, label)
    return table.find(actors[actor].clips, vise.joaat(label)) ~= nil
end

T.test("medics work from separate places and the second medic prepares the kit", function()
    local w, p = scene("ems")
    p.health, p.down = 20, true
    T.equal(drive(w, 40), "treated")
    T.equal(p.health, 100)
    T.truthy(played(LEAD, "enter_front_rf") and played(LEAD, "exit_front") and played(LEAD, "revive"))
    T.truthy(played(HELP, "combat_2h"))
    T.equal(host.props[model("prop_am_com_bag_firstaid_01a")], 1)
    T.truthy(math.abs(actors[HELP].x - actors[LEAD].x) > 0.9)
    clean()
end)

T.test("a moved patient interrupts work instead of receiving remote treatment", function()
    local w, p = scene("ems")
    p.health, p.down = 20, true
    drive(w, 4)
    T.equal(w.step, "treat")
    p.x = 22
    drive(w, 12)
    T.equal(w.step, "walk")
    T.equal(p.health, 20)
    T.equal(p.down, true)
    Work.stop(w)
    clean()
end)

T.test("medic turns before reaching, then leaves the whole kneeling sequence alone", function()
    local w, p = scene("ems")
    p.health, p.down = 20, true
    local medic = actors[LEAD]
    medic.heading = math.pi
    drive(w, 3)
    T.truthy(played(LEAD, "enter_front_rf"))
    T.truthy(medic.turns > 1 and medic.max_turn < 0.4)
    T.near(medic.heading, 0, 0.06)
    local turns = medic.turns
    T.equal(drive(w, 35), "treated")
    T.equal(medic.turns, turns)
    T.truthy(played(LEAD, "idle_d") and played(LEAD, "exit_front") and played(LEAD, "revive"))
    clean()
end)

T.test("a worker who cannot turn skips the gesture without blocking scene work", function()
    local w, p = scene("ems")
    p.health, p.down = 20, true
    local medic = actors[LEAD]
    medic.heading, medic.stiff = math.pi, true
    drive(w, 3)
    T.truthy(medic.turns > 0 and medic.turns <= 16)
    T.equal(drive(w, 35), "treated")
    T.equal(#medic.clips, 0)
    T.truthy(medic.turns <= 45) -- 1.5s to turn initially, 2.8s on reassessment
    clean()
end)

T.test("a missing entry and a dropped first clip do not skip the whole treatment", function()
    local w, p = scene("ems")
    p.health, p.down = 10, true
    host.missing = vise.joaat("ambient@scenarios@kneel@inspect@ground@male_a@average@stand_enter")
    host.drop_first = true
    T.equal(drive(w, 35), "treated")
    T.equal(played(LEAD, "enter_front_rf"), false)
    T.equal(actors[LEAD].clips[1], vise.joaat("idle_d"))
    T.equal(actors[LEAD].clips[2], vise.joaat("idle_d"))
    T.truthy(played(LEAD, "revive"))
    clean()
end)

T.test("coroner photographs and examines on the ground, carries to the rear and loads", function()
    local w, p = scene("coroner")
    p.dead = true
    T.equal(drive(w, 65), "work_finished")
    T.truthy(played(LEAD, "idle_b") and played(LEAD, "pickup_ped1") and played(LEAD, "move"))
    T.truthy(played(LEAD, "putdown_ped1") and host.loaded_body ~= nil)
    T.truthy(played(HELP, "pickup_ped1") and played(HELP, "move") and played(HELP, "putdown_ped1"))
    T.equal(actors[VAN].open, nil)
    T.equal(host.props[model("prop_am_camera_digital_01a")], 1)
    T.equal(p.on, VAN)
    clean()
end)

T.test("a seated coroner case waits for the person, seat and vacancy reads before lifting", function()
    local w, p, car = passenger("coroner", 1)
    actors[LEAD].x = 1.65 -- start on the wrong side
    host.hinge, host.exit = { x = -1.05, y = -0.25 }, "late"
    drive(w, 40, "exit")
    T.equal(w.step, "exit")
    T.equal(host.bone, vise.joaat("door_dside_r"))
    T.truthy(host.where < -1 and #w.seat.route == 3)
    T.truthy(played(LEAD, "idle_a") and played(LEAD, "idle_f"))
    T.equal(host.exits, 1)
    T.equal(p.car, PARKED)
    drive(w, 0.9)
    T.equal(p.car, nil)
    T.equal(w.step, "exit")
    T.equal(p.on, nil)
    T.equal(played(LEAD, "pickup_ped1"), false)
    T.equal(drive(w, 45), "work_finished")
    T.truthy(played(LEAD, "pickup_ped1") and played(LEAD, "move") and played(LEAD, "putdown_ped1"))
    T.equal(p.on, VAN)
    T.equal(Native.in_seat(PARKED, 1), nil)
    T.truthy(car.x == 0 and car.y == 0 and car.on == nil)
    clean()
end)

T.test("a refused or silently ignored passenger exit is never retried or treated as a pickup", function()
    for _, mode in { "refused", "ignored" } do
        local w, p = passenger("coroner", 2)
        host.exit = mode
        T.equal(drive(w, 40), "crew_lost")
        T.equal(host.exits, 1)
        T.equal(p.car, PARKED)
        T.equal(p.on, nil)
        T.equal(#w.ride.load, 0)
        T.equal(played(LEAD, "pickup_ped1"), false)
        clean()
    end
end)

T.test("the coroner never infers an empty seat from an unreadable handle or vacancy", function()
    for _, read in { "vehicle", "index", "occupant", "vacancy" } do
        local w, p = passenger("coroner", -1)
        host.miss = read
        T.equal(drive(w, 40), "target_gone")
        T.equal(host.exits, if read == "vacancy" then 1 else 0)
        T.equal(p.on, nil)
        T.equal(#w.ride.load, 0)
        T.equal(played(LEAD, "move"), false)
        clean()
    end
end)

T.test("a changed vehicle or new occupant stops the examination and never ejects a replacement", function()
    for _, change in { "car", "occupant", "during_lift" } do
        local w, p, car = passenger("coroner", 0)
        local stage = if change == "during_lift" then "lift" else "examine"
        drive(w, 40, stage)
        T.equal(w.step, stage)
        if change == "car" then
            car.model = "0x99"
        else
            p.car, p.seat = nil, nil
            local newcomer = entity(OTHER, "0x15", 0, 0)
            newcomer.car, newcomer.seat = PARKED, 0
        end
        T.equal(drive(w, 0.5), "target_gone")
        T.equal(host.exits, if change == "during_lift" then 1 else 0)
        if change ~= "car" then T.equal(Native.in_seat(PARKED, 0), OTHER) end
        T.equal(p.on, nil)
        T.equal(#w.ride.load, 0)
        clean()
    end
end)

T.test("turning off service clips still requires a confirmed exit before a carry", function()
    local w, p = passenger("coroner", 1)
    Settings.set("service_animation", false)
    actors[LEAD].x = -1.5
    host.exit = "late"
    drive(w, 20, "carry")
    Settings.set("service_animation", true)
    T.equal(w.step, "carry")
    T.equal(host.exits, 1)
    T.equal(p.car, nil)
    T.equal(p.on, LEAD)
    T.equal(#actors[LEAD].clips, 0)
    Work.stop(w)
    T.equal(p.on, nil)
    clean()
end)

T.test("EMS treats a verified passenger at the correct door without transferring them", function()
    local w, p = passenger("ems", 0)
    host.hinge = { x = 1.05, y = 0.85 }
    host.miss = "occupant"
    drive(w, 0.6)
    T.equal(w.step, "out")
    host.miss = nil
    T.equal(drive(w, 45), "treated")
    T.equal(host.bone, vise.joaat("door_pside_f"))
    T.truthy(actors[LEAD].x > 1)
    T.equal(host.exits, 0)
    T.equal(p.health, 100)
    T.equal(p.car, PARKED)
    T.equal(#w.ride.load, 0)
    clean()
end)

T.test("a lost seat read, replacement patient or moving vehicle blocks seated treatment", function()
    for _, fault in { "occupant", "vehicle", "replaced", "moving" } do
        local w, p, car = passenger("ems", -1)
        p.down = true
        drive(w, 12, "treat")
        T.equal(w.step, "treat")
        if fault == "replaced" then
            p.car, p.seat = nil, nil
            local newcomer = entity(OTHER, "0x15", 0, 0)
            newcomer.car, newcomer.seat, newcomer.health = PARKED, -1, 60
        elseif fault == "moving" then
            car.speed = 3
        else
            host.miss = fault
        end
        T.equal(drive(w, 5), "target_gone")
        T.equal(host.exits, 0)
        T.equal(p.health, 15)
        T.equal(p.down, true)
        if fault == "replaced" then
            T.equal(actors[OTHER].health, 60)
            T.equal(Native.in_seat(PARKED, -1), OTHER)
        end
        clean()
    end
end)

T.test("both workers stop at the carry limit if they cannot round the van corner", function()
    local w, p = scene("coroner")
    p.dead = true
    -- Force a route around the side and accept every task without moving.
    actors[VAN].x, actors[VAN].y = 9, -2
    drive(w, 45, "carry")
    T.equal(w.step, "carry")
    T.truthy(w.transfer ~= nil and #w.transfer.route >= 2)
    actors[LEAD].stuck, actors[HELP].stuck = true, true
    drive(w, 44)
    T.equal(w.step, "carry")
    T.truthy(played(LEAD, "move") and host.playing[LEAD] ~= nil)
    T.equal(p.on, LEAD)
    T.equal(drive(w, 1.5), "crew_lost")
    T.equal(p.on, nil)
    T.equal(p.released, true)
    T.equal(#w.ride.load, 0)
    T.equal(host.loaded_body, nil)
    clean()
end)

T.test("dismissal during loading detaches the body and releases it just once", function()
    local w, p = scene("coroner")
    p.dead = true
    drive(w, 65, "load")
    T.equal(w.step, "load")
    drive(w, 0.8)
    T.equal(p.on, LEAD)
    Work.stop(w)
    Work.stop(w)
    T.equal(p.on, nil)
    T.equal(p.released, true)
    T.equal(#w.ride.load, 0)
    clean()
end)

T.test("tow operator works at the edge then reaches for the controls before the pull", function()
    local w, p = scene("tow")
    actors[LEAD].y = -3.65
    drive(w, 10, "hook")
    T.equal(w.step, "hook")
    T.truthy(math.abs(actors[LEAD].y + 2.98) < 0.35)
    drive(w, 35, "winch")
    T.equal(w.step, "winch")
    T.truthy(played(LEAD, "base") and played(LEAD, "exit_front"))
    drive(w, 1.3)
    T.truthy(played(LEAD, "rf_enter"))
    T.equal(played(LEAD, "rf_base"), false)
    T.equal(p.on, nil)
    T.equal(drive(w, 20), "work_finished")
    T.truthy(played(LEAD, "rf_base"))
    T.truthy(host.pitch > 0.1 and host.pitch < 0.55)
    T.equal(p.on, VAN)
    Work.stop(w)
    T.equal(p.on, VAN)
    T.equal(#w.ride.load, 1)
    clean()
end)

T.test("tow: walk round a car or motorcycle and the flatbed at the operator's ground height", function()
    for _, bike in { false, true } do
        local w, load = scene("tow", bike)
        local truck, worker = actors[VAN], actors[LEAD]
        local angle = if bike then -0.5 else 0.6
        truck.heading, load.heading = angle, angle + 0.16
        truck.x, truck.y = -11.5*math.sin(angle), 11.5*math.cos(angle)
        local back = if bike then 1.78 else 2.98
        worker.x, worker.y, worker.z = back*math.sin(load.heading), -back*math.cos(load.heading), 3.65
        drive(w, 3, "hook")
        T.equal(w.step, "hook")
        host.orders, host.notes = {}, {}
        T.equal(drive(w, 52), "work_finished", table.concat(host.notes, " | "))
        T.truthy(#host.orders >= 3 and not host.collision)
        for _, order in host.orders do T.equal(order.z, worker.z) end
        T.truthy(math.sqrt((worker.x - w.focus.x)^2 + (worker.y - w.focus.y)^2) < 0.85, "stopped while still approaching the lever")
        T.truthy(played(LEAD, "rf_base"))
        T.equal(load.on, VAN)
        clean()
    end
end)

T.test("tow: clear the corner beside a motorcycle before turning past the flatbed", function()
    local w, bike = scene("tow", true)
    actors[VAN].x, actors[VAN].y, actors[LEAD].y = 0, 8.8, 1.78
    drive(w, 3, "hook")
    T.equal(w.step, "hook")
    host.orders = {}
    T.equal(drive(w, 45), "work_finished")
    T.truthy(not host.collision)
    T.equal(bike.on, VAN)
    clean()
end)

T.test("tow: adapt the route when a control walk is refused or silently dropped", function()
    for _, fault in { "refused", "ignored" } do
        local w, load = scene("tow")
        actors[LEAD].y = 2.98
        drive(w, 3, "hook")
        T.equal(w.step, "hook")
        host.orders, host.fault = {}, fault
        T.equal(drive(w, 50), "work_finished")
        local a, b = host.orders[1], host.orders[2]
        T.truthy(b ~= nil and (a.x - b.x)^2 + (a.y - b.y)^2 > 0.2^2, fault)
        T.truthy(not host.collision and played(LEAD, "rf_base"))
        T.equal(load.on, VAN)
        clean()
    end
end)

T.test("an unreachable car or blocked final alignment cannot start the hook", function()
    for _, x in { 20, 3.8 } do
        local w, p = scene("tow")
        local worker = actors[LEAD]
        worker.x, worker.y, worker.stuck = x, 0, true
        T.equal(drive(w, 47), "crew_lost")
        T.equal(#worker.clips, 0)
        T.equal(p.on, nil)
        T.equal(p.released, nil)
        T.equal(#w.ride.load, 0)
        clean()
    end
end)

T.test("tow lever cycles in one bounded task after the operator takes hold", function()
    scene("tow")
    local group = {}
    T.truthy(Motion.start(group, LEAD, "hook", 0.18))
    for _ = 1, math.ceil(13 / DT) do
        step()
        Motion.tick(group, DT)
    end
    T.equal(actors[LEAD].clips, { vise.joaat("rf_enter"), vise.joaat("rf_base") })
    T.truthy(Motion.active(group, LEAD, "rf_base"))
    T.equal(host.playing[LEAD].ms, 45000)
    Motion.stop(group)
    clean()
end)

T.test("neither a refused walk nor an accepted stall at the flatbed starts a remote pull", function()
    for _, refused in { false, true } do
        local w, p = scene("tow")
        local worker = actors[LEAD]
        worker.y = -3
        drive(w, 3, "hook")
        T.equal(w.step, "hook")
        worker.stuck, host.blocked, host.notes = true, refused, {}
        drive(w, 18, "controls")
        T.equal(w.step, "controls")
        T.equal(drive(w, 17), "crew_lost")
        local notes = table.concat(host.notes, ", ")
        T.truthy(string.find(notes, if refused then "walk refused" else "walk stalled", 1, true))
        T.truthy(string.find(notes, "operator out of reach during controls", 1, true))
        T.truthy(played(LEAD, "base"))
        T.equal(played(LEAD, "rf_enter"), false)
        T.equal(p.on, nil)
        T.equal(p.released, nil)
        T.equal(#w.ride.load, 0)
        clean()
    end
end)

T.test("an imperfect stance still works within reach of the actual lever", function()
    local w, p = scene("tow")
    local worker = actors[LEAD]
    worker.y = -3
    drive(w, 25, "controls")
    T.equal(w.step, "controls")
    T.truthy(w.goal ~= nil and worker.to.y < actors[VAN].y - 2.3)
    worker.x, worker.y, worker.stuck = w.controls.x, w.controls.y + 1, true
    drive(w, 7)
    T.equal(w.step, "controls")
    T.equal(drive(w, 20), "work_finished")
    T.truthy(played(LEAD, "rf_enter") and played(LEAD, "rf_base"))
    T.equal(p.on, VAN)
    clean()
end)

T.test("a person or car in the winch path stops the pull until it clears", function()
    for _, clears in { true, false } do
        local w, p = scene("tow")
        actors[LEAD].y = -3.65
        drive(w, 45, "winch")
        host.in_path = true
        drive(w, 3)
        T.equal(p.on, nil)
        host.in_path = not clears
        T.equal(drive(w, 19), if clears then "work_finished" else "crew_lost")
        T.equal(p.on, if clears then VAN else nil)
        clean()
    end
end)

T.test("moving the operator or flatbed during the lever animation releases the pending tow", function()
    for _, id in { LEAD, VAN } do
        local w, p = scene("tow")
        actors[LEAD].y = -3
        drive(w, 45, "winch")
        drive(w, 1.3)
        T.truthy(played(LEAD, "rf_enter"))
        actors[id].x += 10
        T.equal(drive(w, 0.3), "crew_lost")
        T.equal(p.on, nil)
        T.equal(p.released, true)
        T.equal(#w.ride.load, 0)
        clean()
    end
end)

T.test("the animation switch keeps a close manual tow but never bypasses a blocked approach", function()
    for _, blocked in { false, true } do
        local w, p = scene("tow")
        Settings.set("service_animation", false)
        actors[LEAD].y = if blocked then -22 else -3.6
        local result = drive(w, 47)
        Settings.set("service_animation", true)
        T.equal(result, if blocked then "crew_lost" else "work_finished")
        T.equal(p.on, if blocked then nil else VAN)
        T.equal(#actors[LEAD].clips, 0)
        clean()
    end
end)

T.test("firefighters spread out and both spray until the fire is clear", function()
    local w = scene("fire")
    T.equal(drive(w, 40), "work_finished")
    local l, h = actors[LEAD], actors[HELP]
    T.truthy((l.x - h.x) ^ 2 + (l.y - h.y) ^ 2 > 2)
    T.equal(l.stands, 1)
    T.equal(h.stands, 1)
    T.equal(host.fire, false)
    T.equal(host.jets, 2)
    T.equal(host.stops, 2)
    T.equal(host.requests, 1)
    T.truthy(played(LEAD, "idle_a") and played(HELP, "idle_f"))
    clean()
end)

T.test("repeated hose passes retain one nozzle each and leave borrowed water assets alone", function()
    scene("fire")
    host.borrowed = true
    local a, b = {}, {}
    Motion.start(a, LEAD, "spray", 0)
    Motion.start(b, HELP, "cover", 0)
    for _ = 1, 126 do
        step()
        Motion.tick(a, DT)
        Motion.tick(b, DT)
    end
    T.truthy(#actors[LEAD].clips > 1 and #actors[HELP].clips > 1)
    T.equal(host.jets, 2)
    T.equal(host.created, 2)
    T.equal(host.requests, 0)
    Motion.stop(a)
    T.truthy(next(host.fx) ~= nil and next(host.loaded) ~= nil)
    Motion.stop(b)
    clean()
end)

T.test("without hose animations the crew still stands facing the fire", function()
    for _, missing in { false, true } do
        local w = scene("fire")
        if missing then host.unavailable = true else Settings.set("service_animation", false) end
        T.equal(drive(w, 40), "work_finished")
        for _, h in { LEAD, HELP } do
            local o = actors[h]
            T.equal(o.stands, 1)
            T.equal(#o.clips, 0)
            T.near(o.heading, math.atan2(o.x, -o.y), 0.01)
        end
        T.equal(host.fire, false)
        clean()
        Settings.set("service_animation", true)
    end
end)

T.test("a dropped nozzle can be regripped once within reach, with no water during the gap", function()
    for _, nearby in { true, false } do
        scene("fire")
        local group = {}
        Motion.start(group, LEAD, "spray", 0)
        local function play(n)
            for _ = 1, n do step(); Motion.tick(group, DT) end
        end
        play(20)
        T.equal(host.jets, 1)
        local prop = actors[group[1].prop.made]
        local lead = actors[LEAD]
        prop.on = nil
        prop.x, prop.y, prop.z = lead.x + (if nearby then 0.18 else 2), lead.y + 0.52, lead.z
        play(3)
        T.equal(next(host.fx), nil)
        T.equal(host.prop_orders, if nearby then 2 else 1)
        play(11)
        T.equal(host.jets, if nearby then 2 else 1)
        if nearby then
            T.equal(prop.on, LEAD)
            prop.on = nil
            play(9)
            T.equal(host.prop_orders, 2)
        end
        T.equal(host.created, 1)
        Motion.stop(group)
        clean()
    end
end)

T.test("a loose nozzle, a refused effect, or a missing effect handle cannot stall fire service", function()
    for _, mode in { "loose", "refuse", "no_fx" } do
        local w = scene("fire")
        host[mode] = true
        T.equal(drive(w, 45), "work_finished")
        T.equal(host.fire, false)
        if mode == "loose" then T.equal(host.requests, 0) end
        if mode ~= "no_fx" then T.equal(host.jets, 0) end
        clean()
    end
end)

T.test("a recycled actor handle is never tasked again", function()
    scene("fire")
    local a = {}
    Motion.start(a, LEAD, "spray", 0)
    for _ = 1, 20 do step(); Motion.tick(a, DT) end
    T.equal(host.jets, 1)
    actors[LEAD].model = "0x999"
    host.playing[LEAD] = nil
    Motion.tick(a, DT)
    T.equal(host.stopped, 0)
    T.equal(#a, 0)
    clean()
end)

T.test("turning service animation off keeps the clinical result and sends no clips", function()
    local w, p = scene("ems")
    p.health, p.down = 20, true
    Settings.set("service_animation", false)
    T.equal(drive(w, 15), "treated")
    Settings.set("service_animation", true)
    T.equal(#actors[LEAD].clips, 0)
    T.equal(host.created, 0)
    clean()
end)

T.test("a vehicle still on fire needs the entity call with both flags", function()
    local w, p = scene("fire")
    w.target, w.model, p.burning = SUBJECT, p.model, true
    T.equal(drive(w, 45), "work_finished")
    T.equal(p.burning, false)
    T.equal(host.fire, false)
    clean()
end)

T.test("a firefighter knocked away loses only their own nozzle", function()
    local w = scene("fire")
    drive(w, 30, "spray")
    drive(w, 3.7)
    T.equal(host.jets, 2)
    actors[HELP].x, host.blocked = 60, true
    drive(w, 0.2)
    T.equal(host.stops, 1)
    T.equal(host.deleted, 1)
    T.truthy(next(host.fx) ~= nil)
    T.equal(drive(w, 12), "work_finished")
    clean()
end)

T.test("a crew model change cancels work before a replacement can act", function()
    local w, p = scene("ems")
    p.health, p.down = 10, true
    drive(w, 3)
    actors[LEAD].model = "0x999"
    host.playing[LEAD] = nil
    T.equal(drive(w, 0.5), "crew_lost")
    T.equal(p.health, 10)
    T.equal(played(LEAD, "revive"), false)
    clean()
end)

T.test("a vehicle leaving the scene interrupts treatment or a pending tow", function()
    for _, service in { "ems", "tow" } do
        local w, p = scene(service)
        local vehicle = if service == "ems" then actors[VAN] else p
        if service == "ems" then p.car = VAN else actors[LEAD].y = -3 end
        p.health = 10
        drive(w, 2)
        vehicle.speed = 4
        T.equal(drive(w, 0.3), "target_gone")
        T.equal(p.health, 10)
        T.equal(p.on, nil)
        clean()
    end
end)

T.test("cancelling the lever never detaches an unrelated attachment", function()
    local w, p = scene("tow")
    actors[LEAD].y = -3.65
    drive(w, 45, "winch")
    T.equal(w.step, "winch")
    T.equal(#w.ride.load, 1)
    T.equal(p.on, nil)
    p.on, p.attached_at = HELP, host.time
    Work.stop(w)
    T.equal(p.on, HELP)
    T.equal(#w.ride.load, 0)
    clean()
end)

T.test("a lost winch connection cannot pull the car back off another owner", function()
    local w, p = scene("tow")
    actors[LEAD].y = -3.65
    drive(w, 45, "winch")
    for _ = 1, 35 do
        step()
        Work.tick(w, DT)
        if p.on ~= nil then break end
    end
    T.equal(p.on, VAN)
    p.on = HELP
    T.equal(drive(w, 0.3), "crew_lost")
    T.equal(p.on, HELP)
    T.equal(#w.ride.load, 0)
    clean()
end)

T.test("a body disappearing during carry leaves no stale handle for the van to release", function()
    local w, p = scene("coroner")
    p.dead = true
    drive(w, 45, "carry")
    drive(w, 0.8)
    T.equal(p.on, LEAD)
    T.equal(#w.ride.load, 1)
    actors[SUBJECT] = nil
    T.equal(drive(w, 0.3), "target_gone")
    T.equal(#w.ride.load, 0)
    clean()
end)

T.test("losing the ride interrupts both sprays and releases shared equipment", function()
    local w = scene("fire")
    drive(w, 30, "spray")
    drive(w, 3.7)
    T.equal(host.jets, 2)
    w.ride.taken = nil
    T.equal(drive(w, 0.3), "crew_lost")
    T.equal(host.stops, 2)
    clean()
end)

T.test("transport officers use their own inspection clip and duration through handover", function()
    scene("ems")
    actors[HELP].female = true
    local group = {}
    T.truthy(Motion.start(group, HELP, "reassess", 0.25))
    T.truthy(Motion.start(group, LEAD, "reassess", 0.25))
    for _ = 1, 11 do
        step()
        Motion.tick(group, DT)
    end
    local a, b = host.playing[HELP], host.playing[LEAD]
    T.equal(a.dict, vise.joaat("ambient@scenarios@stand@inspect@female_a@average@base"))
    T.equal(a.clip, vise.joaat("base"))
    T.equal(a.ms, 4000)
    T.equal(b.dict, vise.joaat("ambient@scenarios@stand@inspect@male_a@average@idles@idle_med"))
    T.equal(b.clip, vise.joaat("idle_d"))
    T.equal(b.ms, 3333)
    Motion.stop(group)
    clean()
end)
