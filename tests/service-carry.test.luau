--!nonstrict
-- Casualty transfer at a turned ambulance. The two simulated wrists come
-- down to the person, then rise. Attachment confirmation can lag or fail.
local T = require("vise_test")
local Work = require("lfr/services/work")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")

local A, B, VAN, PERSON, OTHER = T.handle(91), T.handle(92), T.handle(93), T.handle(94), T.handle(95)
local NIL = string.rep("\0", 16)
local PICK, MOVE, PUT = vise.joaat("pickup_ped1"), vise.joaat("move"), vise.joaat("putdown_ped1")
local actors, host, tick = {}, {}, 0

local function actor(x, y, z, model)
    return { x = x, y = y, z = z, h = math.pi / 2, model = model }
end

local function world(o, x, y, z)
    local c, s = math.cos(o.h), math.sin(o.h)
    return o.x + c * x - s * y, o.y + s * x + c * y, o.z + z
end

local function local_at(o, x, y, z)
    local c, s = math.cos(o.h), math.sin(o.h)
    return (x-o.x)*c + (y-o.y)*s, (y-o.y)*c - (x-o.x)*s, z-o.z
end

local function pos(h)
    local o = actors[h]
    if o.parent then return world(actors[o.parent], o.off[1], o.off[2], o.off[3]) end
    return o.x, o.y, o.z
end

local function setup(ems)
    Settings.set("service_animation", true)
    host = { t = 0, ems = ems, held = {}, count = 0, calls = 0, released = 0, detached = 0,
        slips = 0, door = false, seat = 0, shut = 0, jump = 0, slide = 0, peak = 3.2 }
    actors = {
        [A] = actor(0.56, -0.54, 4, "0xAA"), [B] = actor(2.2, 1.35, 4, "0xBB"),
        [PERSON] = actor(0, 0, 3.2, "0xCE"), [VAN] = actor(-10, 0, 4, "0xD0"),
        [OTHER] = actor(1, 1, 4, "0xAB"),
    }
    local r = { service = if ems then "ems" else "coroner", taken = { car = VAN, car_model = actors[VAN].model },
        crew = if ems then { B, A } else { A, B }, load = {}, models = {}, exits = {} }
    local w = Work.new(r, PERSON, { x = 0, y = 0, z = 3.2 })
    -- Treatment and the initial examination are covered by service-motion.
    w.step, w.time, w.round = if ems then "look" else "examine", 8, 3
    return w
end

Native.position = pos
Native.exists = function(h) return actors[h] ~= nil end
Native.model = function(h) return actors[h].model end
Native.is_dead = function(h) return (h == PERSON and not host.ems) or actors[h].dead == true end
Native.vehicle = function(h) return actors[h].car end
Native.let_go = function(h) T.equal(h, PERSON); host.released += 1 end
Native.delete = function() T.fail("never delete a person") end
Native.place = function() T.fail("no coordinate warp for the crew or casualty") end
Walking.to = function(h, x, y, z, speed)
    T.truthy(h == A or h == B)
    actors[h].walks = (actors[h].walks or 0) + 1
    actors[h].walk = { x = x, y = y, speed = speed }
    if h == B and actors[h].clip == MOVE and (host.drops or 0) > 0 then
        host.drops -= 1
        actors[h].clip = nil
    end
    return true
end

Native.call = function(name, _, ...)
    local a = { ... }
    local h, o = a[1], actors[a[1]]
    if name == "ENTITY::IS_ENTITY_DEAD" then
        if host.blind then return false end
        return true, Native.is_dead(h)
    elseif name == "PED::IS_PED_FATALLY_INJURED" then return true, h == PERSON
    elseif name == "PED::IS_PED_RAGDOLL" then return true, o.fell == true
    elseif name == "ENTITY::GET_ENTITY_HEALTH" then return true, 20
    elseif name == "ENTITY::GET_ENTITY_MAX_HEALTH" then return true, 100
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, o.speed or 0
    elseif name == "PED::GET_VEHICLE_PED_IS_USING" then return true, o.car or NIL
    elseif name == "VEHICLE::GET_PED_IN_VEHICLE_SEAT" then
        return true, if host.occupied then OTHER elseif actors[PERSON].car then PERSON else NIL
    elseif name == "VEHICLE::IS_VEHICLE_SEAT_FREE" then return true, not host.occupied
    elseif name == "VEHICLE::_DOES_VEHICLE_HAVE_DOOR" then return true, a[2] == 5
    elseif name == "VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO" then
        return true, if host.door and host.t >= (host.swing or 0) then 0.72 else 0
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_OPEN" then
        T.equal(h, VAN); T.equal(a[2], 5)
        if not host.jammed then host.door, host.swing = true, host.t + 0.32 end
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_SHUT" then
        T.equal(h, VAN); host.door = false; host.shut += 1
    elseif name == "MISC::GET_MODEL_DIMENSIONS" then
        for i, d in { 1, 2.45, 0.6 } do
            buffer.writef32(a[2], (i-1)*4, -d)
            buffer.writef32(a[3], (i-1)*4, d)
        end
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS" then return true, local_at(o, a[2], a[3], a[4])
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then return true, world(o, a[2], a[3], a[4])
    elseif name == "MISC::GET_HEADING_FROM_VECTOR_2D" then return true, math.atan2(-a[1], a[2])
    elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, -math.sin(o.h), math.cos(o.h), 0
    elseif name == "ENTITY::SET_ENTITY_HEADING" then
        if not o.clip then
            local change = a[2] - o.h
            local arc = math.abs(math.atan2(math.sin(change), math.cos(change)))
            host.sweep = math.max(host.sweep or 0, arc)
            if host.held_turn == h then return true end
        end
        if o.clip == MOVE then
            host.turns = (host.turns or 0) + 1
            local delta = a[2] - o.h
            T.truthy(math.abs(math.atan2(math.sin(delta), math.cos(delta))) <= 0.121)
        end
        if not host.stuck_turn or o.clip ~= MOVE then o.h = a[2] end
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then
        if a[2] == vise.joaat("SKEL_Pelvis") then return true, 10 end
        if a[2] == vise.joaat("SKEL_L_Hand") then return true, 11 end
        if a[2] == vise.joaat("SKEL_R_Hand") then return true, 12 end
        return false
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then
        if h == PERSON then return true, pos(h) end
        if host.unread == h then return false end
        local z = if h == host.miss then 1 else 0.04
        if o.clip == PICK and h ~= host.miss then z = -0.87 + 0.91 * math.clamp((host.t - o.began - 0.85) / 1.65, 0, 1) end
        return true, world(o, if a[2] == 11 then -0.15 else 0.15, 0.5, z)
    elseif name == "STREAMING::DOES_ANIM_DICT_EXIST" then return true, true
    elseif name == "STREAMING::REQUEST_ANIM_DICT" then host.held[h] = true
    elseif name == "STREAMING::HAS_ANIM_DICT_LOADED" then return true, host.held[h]
    elseif name == "STREAMING::REMOVE_ANIM_DICT" then host.held[h] = nil
    elseif name == "TASK::TASK_STAND_STILL" then o.walk = nil
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then
        T.truthy(h == A or h == B)
        local id = buffer.readu32(a[2], 12)
        if id == MOVE and h == B then host.overlays = (host.overlays or 0) + 1 end
        if id == host.refused and h == B then return false end
        if id ~= host.ignored or h ~= B then o.clip, o.began = id, host.t end
    elseif name == "TASK::STOP_ANIM_TASK" then if o.clip == a[3] then o.clip = nil end
    elseif name == "ENTITY::IS_ENTITY_PLAYING_ANIM" then return true, o.clip == a[3] and not host.lost_pose
    elseif name == "ENTITY::IS_ENTITY_ATTACHED" then return true, o.parent ~= nil
    elseif name == "ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY" then
        if host.opaque then return false end
        return true, o.parent == a[2] and host.t >= (o.late or 0)
    elseif name == "ENTITY::GET_ENTITY_ATTACHED_TO" then return true, o.parent or NIL
    elseif name == "ENTITY::SET_ENTITY_AS_MISSION_ENTITY" then
        T.equal(h, PERSON); host.count += 1
    elseif name == "ENTITY::ATTACH_ENTITY_TO_ENTITY" then
        T.equal(h, PERSON)
        T.truthy(a[2] == A or a[2] == VAN)
        local x, y, z = pos(h)
        if a[2] == VAN then
            T.truthy(host.door and host.t >= (host.swing or 0))
            T.truthy(actors[A].x < -6 and actors[B].x < -6)
            host.slide += 1
        elseif host.calls == 0 then
            T.equal(actors[A].clip, PICK); T.equal(actors[B].clip, PICK)
            T.truthy(math.abs(actors[B].y - actors[A].y) <= 1.5)
            o.late = host.t + (host.lag or 0)
        end
        host.calls += 1
        if host.refuse_attach then return false end
        if host.drop_attach then return true end
        o.parent, o.off = a[2], { a[4], a[5], a[6] }
        local u, v, w = pos(h)
        host.jump = math.max(host.jump, math.sqrt((u-x)^2 + (v-y)^2 + (w-z)^2))
        if a[2] == A then host.peak = math.max(host.peak, w) end
    elseif name == "ENTITY::DETACH_ENTITY" then
        T.equal(h, PERSON); T.truthy(o.parent == A or o.parent == VAN)
        o.x, o.y, o.z = pos(h)
        o.parent = nil
        host.detached += 1
    elseif name == "PED::SET_PED_INTO_VEHICLE" then
        T.equal(h, PERSON); T.equal(a[2], VAN); T.equal(a[3], 1)
        T.truthy(o.parent == nil and not host.occupied and host.door)
        T.truthy(o.x < -8 and host.slide >= 10)
        host.seat += 1
        if not host.ignore_seat then o.car = VAN end
    elseif name == "ENTITY::SET_ENTITY_COORDS_NO_OFFSET" then T.fail("no coordinate warp")
    end
    return true, nil
end

local function run(w, seconds, until_step)
    for _ = 1, math.round(seconds * 10) do
        tick += 1
        if tick % 5 == 0 then T.wait(0) end
        host.t += 0.1
        for _, h in { A, B } do
            local o = actors[h]
            if not o.walk or host.stalled == h then continue end
            local goal = o.walk
            local dx, dy = goal.x-o.x, goal.y-o.y
            local d = math.sqrt(dx^2+dy^2)
            if d < 0.005 then o.walk = nil continue end
            local part = math.min(1, goal.speed*0.1/d)
            o.x, o.y = o.x + dx*part, o.y + dy*part
        end
        local result = Work.tick(w, 0.1)
        if result ~= nil then return result end
        if until_step == w.step then return nil end
    end
    return nil
end

local function clean(w)
    T.equal(actors[A].clip, nil)
    T.equal(actors[B].clip, nil)
    T.equal(next(host.held), nil)
    T.equal(host.door, false)
    T.equal(#w.ride.load, 0)
    T.equal(next(w.ride.models), nil)
end

T.test("carry: real wrists lift from the ground and ease into the rear of a turned vehicle", function()
    for _, ems in { true, false } do
        local w = setup(ems)
        host.lag = 0.4
        run(w, 12, "carry")
        T.equal(w.step, "carry")
        T.equal(actors[PERSON].parent, A)
        T.truthy(host.peak > 3.9)
        T.equal(host.seat, 0)
        T.equal(run(w, 35), if ems then "hospital" else "work_finished")
        T.truthy(host.jump <= 0.12)
        T.truthy(host.slide > 10)
        T.equal(host.seat, if ems then 1 else 0)
        T.equal(actors[PERSON].parent, if ems then nil else VAN)
        T.equal(host.shut, 1)
        T.equal(host.released, 0)
        T.equal(host.count, 1)
        T.equal(#w.ride.load, 1)
        T.equal(next(host.held), nil)
    end
end)

T.test("carry: an absent partner, missing hands or a missed reach cannot lift a casualty", function()
    for _, fault in { "stalled", "miss", "unread", "ignored" } do
        local w = setup(false)
        host[fault] = if fault == "ignored" then PICK else B
        T.equal(run(w, 30), "crew_lost", fault)
        T.equal(host.count, 0)
        T.equal(host.calls, 0)
        T.equal(actors[PERSON].z, 3.2)
        clean(w)
    end
end)

T.test("carry: the responder in place waits while the partner retries the approach", function()
    local w = setup(false)
    host.stalled = B
    run(w, 5)
    T.equal(w.step, "pair")
    T.truthy((actors[B].walks or 0) >= 2)
    T.equal(actors[A].walks or 0, 0)
    T.equal(host.count, 0)
    host.stalled = nil
    T.equal(run(w, 40), "work_finished")
    T.equal(host.count, 1)
end)

T.test("carry: short death, wrist, playback and attachment read gaps pause without losing the casualty", function()
    local w = setup(true)
    host.blind = true
    run(w, 0.6)
    host.blind = false
    run(w, 14, "carry")
    T.equal(w.step, "carry")
    run(w, 1)
    host.unread = A
    run(w, 0.25); host.unread = nil; run(w, 0.5)
    host.lost_pose = true
    run(w, 0.2); host.lost_pose = false; run(w, 0.5)
    host.opaque = true
    run(w, 0.4); host.opaque = nil
    T.equal(run(w, 36), "hospital")
    T.equal(host.count, 1); T.equal(host.seat, 1); T.equal(host.shut, 1)
end)

T.test("carry: both responders face their grip before a synchronized pickup", function()
    for _, stuck in { false, true } do
        local w = setup(false)
        actors[B].h = -math.pi / 2
        if stuck then
            host.held_turn = B
            T.equal(run(w, 8), "crew_lost")
            T.equal(host.count, 0)
            T.equal(actors[A].began, nil)
            T.equal(actors[B].began, nil)
            clean(w)
        else
            run(w, 8, "lift")
            run(w, 0.4)
            T.equal(actors[A].clip, PICK)
            T.equal(actors[B].clip, PICK)
            T.equal(actors[A].began, actors[B].began)
            T.equal(run(w, 40), "work_finished")
        end
        T.truthy(host.sweep > 0 and host.sweep < 0.4)
    end
end)

T.test("carry: a walk displacing an established overlay gets one recovery within the original deadline", function()
    for _, drops in { 1, 2 } do
        local w = setup(true)
        host.drops = drops
        T.equal(run(w, 40), if drops == 1 then "hospital" else "treatment_failed")
        T.equal(host.drops, 0)
        T.equal(host.overlays, 2)
        T.equal(host.count, 1)
        if drops == 2 then
            T.equal(host.seat, 0); T.equal(host.released, 1)
            T.equal(actors[A].walk, nil); T.equal(actors[B].walk, nil)
            clean(w)
        end
    end
end)

T.test("carry: cancellation interrupts only our remaining walk orders", function()
    local w = setup(false)
    run(w, 16, "carry")
    run(w, 0.7)
    T.truthy(actors[A].walk and actors[B].walk)
    local other = { x = 10, y = 7, speed = 2 }
    actors[B].model, actors[B].clip, actors[B].walk = "0xFF", nil, other
    Work.stop(w)
    T.equal(actors[A].walk, nil)
    T.equal(actors[B].walk, other)
    T.equal(host.released, 1)
    clean(w)
end)

T.test("carry: a sideways approach turns gradually under the walking pose before placing the load", function()
    for _, stuck in { false, true } do
        local w = setup(false)
        run(w, 16, "carry")
        T.equal(w.step, "carry")
        host.stuck_turn = stuck
        for _, h in { A, B } do actors[h].h += 0.6 end
        T.equal(run(w, 40), if stuck then "crew_lost" else "work_finished")
        T.truthy((host.turns or 0) >= 4)
        if stuck then
            T.equal(host.slide, 0)
            T.equal(actors[PERSON].parent, nil)
            clean(w)
        else
            T.equal(actors[PERSON].parent, VAN)
        end
    end
end)

T.test("carry: dropped or refused contact and a jammed rear door cannot board a patient", function()
    for _, fault in { "drop_attach", "refuse_attach", "jammed", "ignore_seat" } do
        local w = setup(true)
        host[fault] = true
        T.equal(run(w, 50), "treatment_failed", fault)
        T.equal(host.seat, if fault == "ignore_seat" then 1 else 0)
        T.equal(host.released, 1)
        T.equal(actors[PERSON].parent, nil)
        clean(w)
    end
end)

T.test("carry: a refused second worker at any phase cannot complete a transfer", function()
    for _, clip in { PICK, MOVE, PUT } do
        local w = setup(false)
        host.refused = clip
        T.equal(run(w, 40), "crew_lost")
        T.equal(host.count, if clip == PICK then 0 else 1)
        T.equal(host.released, host.count)
        T.equal(actors[PERSON].parent, nil)
        clean(w)
    end
end)

T.test("carry: a moving van, a fall or loss of the seat ends the attempt without moving a new occupant", function()
    for _, fault in { "van", "fall", "seat", "settings" } do
        local w = setup(true)
        run(w, 16, "carry")
        T.equal(w.step, "carry")
        if fault == "van" then actors[VAN].speed = 3
        elseif fault == "fall" then actors[B].fell = true
        elseif fault == "seat" then host.occupied = true
        else Settings.set("service_animation", false) end
        T.equal(run(w, 2), "treatment_failed", fault)
        Settings.set("service_animation", true)
        T.equal(host.seat, 0); T.equal(host.released, 1)
        T.equal(actors[PERSON].parent, nil)
        clean(w)
    end
end)

T.test("carry: cancellation at the rear releases the exact claim once and preserves an existing open door", function()
    for _, open in { true, false } do
        local w = setup(false)
        host.door = open
        run(w, 35, "load")
        T.equal(w.step, "load")
        run(w, 1.7)
        T.equal(actors[PERSON].parent, VAN)
        Work.stop(w); Work.stop(w)
        T.equal(actors[PERSON].parent, nil)
        T.equal(host.detached, 2); T.equal(host.released, 1)
        T.equal(host.shut, if open then 0 else 1)
        T.equal(host.door, open)
        host.door = false
        clean(w)
    end
end)

T.test("carry: a different owner or replacement handle never receives cleanup from the old crew", function()
    for _, replacement in { true, false } do
        local w = setup(false)
        run(w, 16, "carry")
        T.equal(w.step, "carry")
        if replacement then actors[PERSON].model = "0x88" else actors[PERSON].parent = OTHER end
        T.equal(run(w, 1), if replacement then "target_gone" else "crew_lost")
        T.equal(host.detached, 0)
        T.equal(host.released, 0)
        clean(w)
    end
end)
