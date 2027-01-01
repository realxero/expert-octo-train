--!nonstrict
-- No game, no native seats. This fixture can acknowledge a task while refusing to move.
local T = require("vise_test")
local State = require("lfr/core/state")
local Settings = require("lfr/core/settings")
local Events = require("lfr/core/events")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")
local Driving = require("lfr/stop/driving")
local Custody = require("lfr/stop/custody")
local Ride = require("lfr/services/ride")
local Pickup = require("lfr/services/pickup")
local Stations = require("lfr/duty/places")
local Garage = require("lfr/duty/garage")
local GameUI = require("game_ui")

local me, ped, driver, escort, car = T.handle(1), T.handle(2), T.handle(3), T.handle(4), T.handle(5)
local now = State.now
local w, prompt, c
local function rider(h)
    for seat, person in w.seats do if person == h then return seat end end
    return nil
end
Native.exists = function(h) return w[h] ~= nil end
Native.model = function(h) return w[h] and w[h].model end
Native.is_dead = function(h) return w.dead == h end
Native.driver = function() return w.seats[-1] end
Native.in_seat = function(_, seat) return w.seats[seat] end
Native.vehicle = function(h)
    if h == escort and w.mismatch then return nil end
    return if rider(h) ~= nil then car else nil
end
Native.position = function(h) return w[h].x, w[h].y or 0, 3 end
Native.let_go = function(h) w[h].released = true end
Native.call = function(name, _, ...)
    local a = { ... }
    local h = a[1]
    if name == "VEHICLE::GET_PED_IN_VEHICLE_SEAT" then
        if w.deny_front and a[2] == 0 then return false end
        return true, w.seats[a[2]] or string.rep("\0", 16)
    elseif name == "PED::GET_VEHICLE_PED_IS_USING" then return true, Native.vehicle(h) or string.rep("\0", 16)
    elseif name == "VEHICLE::IS_VEHICLE_SEAT_FREE" then return true, not w.full and w.seats[a[2]] == nil
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, if h == car and w.progress then 3 else 0
    elseif name == "MISC::GET_HEADING_FROM_VECTOR_2D" then return true, math.atan2(-a[1], a[2])
    elseif name == "ENTITY::SET_ENTITY_HEADING" then w[h].heading = a[2]
    elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then
        if w.unread == h then return false end
        local angle = if w.reversed == h then math.pi else w[h].heading or 0
        return true, -math.sin(angle), math.cos(angle), 0
    elseif name == "PED::IS_PED_RAGDOLL" then return true, w.fallen == h
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then
        return true, w[h].x + a[2], if w.geometry then a[3] else 0, 3
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS" and w.geometry then
        return true, a[2] - w[h].x, a[3] - (w[h].y or 0), a[4] - 3
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" and w.geometry then
        w.side = if a[2] == vise.joaat("door_dside_r") then -1 else 1
        return true, 14
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" and w.geometry then
        return true, w[car].x + 1.22 * w.side, -0.73, 3
    elseif name == "MISC::GET_MODEL_DIMENSIONS" then
        buffer.writef32(a[2], 4, -2.3)
        buffer.writef32(a[3], 4, 2.3)
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return true, not w.blocked
    elseif name == "TASK::TASK_GO_TO_ENTITY" then w[h].x = w[a[2]].x + 1
    elseif name == "TASK::TASK_LEAVE_ANY_VEHICLE" or name == "PED::_WARP_PED_OUT_OF_VEHICLE" then
        local seat = rider(h)
        if seat ~= nil then w.seats[seat] = nil end
    elseif name == "TASK::TASK_ENTER_VEHICLE" then
        if h == ped then w.entered = now.clock else w.escort_entry = true end
        if not w.refused then w.seats[a[4]] = h end
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_OPEN" then
        w.door = a[2]
        if a[4] then w.forced = true else w.opened = now.clock end
    elseif name == "VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO" then
        return true, if w.stiff then 0 else 0.8
    elseif name == "TASK::TASK_VEHICLE_DRIVE_TO_COORD" then w.drive = true
    elseif name == "VEHICLE::_DOES_VEHICLE_HAVE_DOOR" then return true, true
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then
        w.animation = true
        if buffer.readu32(a[2], 12) == vise.joaat("stand_arrest_v1_att") then
            T.equal(h, escort)
            T.equal(buffer.readu32(a[2], 0x1C), 0x72BC0F25)
            if w.refuse_arm then w.arm_retry = true return false end
            w.arm = true
        end
    elseif name == "TASK::STOP_ANIM_TASK" and a[3] == vise.joaat("stand_arrest_v1_att") then
        T.equal(h, escort)
        T.equal(w[h].model, "officer")
        w.arm = false
    elseif name == "STREAMING::DOES_ANIM_DICT_EXIST" or name == "STREAMING::HAS_ANIM_DICT_LOADED" then return true, true
    elseif name == "TASK::UNCUFF_PED" then w.uncuffed = true
    elseif name == "ENTITY::IS_ENTITY_PLAYING_ANIM" then
        if a[3] == vise.joaat("stand_arrest_v1_att") and w.refuse_arm then return true, false end
        return true, true
    end
    return true, nil
end
local image
GameUI.map = { sprite = function(_, opts) image = opts.image; return 4 end, style = function() return 8 end }
GameUI.blip = function(opts) w.marker = opts.style; return 89 end
GameUI.remove_blip = function() w.marker = nil end
GameUI.prompt_on = function(h, label, _, press)
    local p = { ped = h, label = label, press = press, gone = false }
    p.exists = function() return not p.gone end
    p.remove = function() p.gone = true end
    prompt = p
    return p
end
Walking.to_side = function(h, _, side, ahead)
    if h == ped then table.insert(w.legs, { x = side, y = ahead }) end
    if not w.stalled then
        w[h].x = w[car].x + side + (if h == ped then w.off or 0 else 0)
        if w.geometry then w[h].y = ahead end
    end
    return true
end
Walking.to = function(h, x, y)
    T.equal(h, escort)
    if not w.stalled then
        w[h].x = x
        if w.geometry then w[h].y = y end
    end
    return true
end
Garage.chosen = function() return { id = "marked", model = "car", name = "patrol car" } end
Stations.nearest = function() return { x = 1000, y = 0, z = 3 }, 1000 end
Ride.beside = function() return { x = 14, y = 0, z = 3, heading = 0 } end
Ride.patrol = function(choice, crew, aim)
    T.equal(#crew, 2)
    T.equal(choice.id, "marked")
    T.truthy(aim())
    return { step = "making", task = 0, exits = {}, crew = { driver, escort } }
end
Ride.tick = function(r)
    if w.unreachable then return "blocked" end
    if r.step == "making" then
        r.taken = Driving.claim(car, driver, "transport")
        r.step = "en_route"
        return "spawned"
    end
    if w.stuck then
        w.stuck = false
        return "blocked"
    end
    if not w.just_arrive and not r.moved then
        r.moved = true
        return "moving"
    end
    r.step = "there"
    return "arrived"
end
Ride.drop = function() w.drops += 1 end
Events.on("notice", function(e)
    if w then
        w.told[e.id] = true
        if e.id == "pickup.driving" then w.driving = (w.driving or 0) + 1 end
    end
end)
Pickup.start()

local function beat(seconds)
    for i = 1, math.ceil(seconds / 0.25) do
        now.clock += 0.25
        if not w.booked then
            local result = Custody.tick(c, me, math.abs(w[me].x - w[ped].x), 0.25)
            if result == "booked" then w.booked = true; Custody.release(c) end
        end
        Pickup.tick(0.25)
        if i % 4 == 0 then T.wait(0) end
    end
end

local function start()
    T.wait(0)
    w = { [me] = { x = 1, model = "me" }, [ped] = { x = 0, model = "subject" }, [car] = { x = 14, model = "car" },
        [driver] = { x = 14, model = "driver" }, [escort] = { x = 14, model = "officer" },
        drops = 0, seats = { [-1] = driver, [0] = escort }, told = {}, legs = {} }
    now.player.ped, now.player.visible, now.duty.on, now.duty.agency = me, true, true, "vcpd"
    prompt = nil
    c = Custody.begin(Driving.on_foot(ped), "Test", { "lfr.offense.vehicle_theft" })
    T.equal(Pickup.available(), false)
    c.cuffed = true
    Custody.resume(c)
    T.equal(Pickup.available(), true)
    Events.emit("pickup.request")
end

local function handover()
    beat(4)
    T.truthy(w.told["pickup.driving"] and w.told["pickup.arrived"])
    T.truthy(w.animation)
    T.equal(image, "lfr/icons/transport.png")
    T.equal(w.marker, 8)
    T.truthy(prompt and not prompt.gone)
    T.equal(prompt.label, Text.t("pickup.confirm"))
    T.equal(prompt.ped, escort)
    prompt.press()
    -- At the start of the walk both participants face up the road.
    w[escort].heading, w[ped].heading = 0, 0
end

local function retained()
    T.truthy(not w.booked and c.cuffed and now.custody.on)
    T.equal(c.charges, { "lfr.offense.vehicle_theft" })
    T.equal(Pickup.active(), false)
    T.equal(w.drops, 1)
    T.equal(w.marker, nil)
    T.equal(Native.vehicle(ped), nil)
    Custody.release(c)
    T.equal(now.custody.on, false)
end

T.test("pickup: wait for a seated escort, rear passenger and movement, then release custody once", function()
    start()
    handover()
    beat(10)
    T.truthy(w.drive)
    T.truthy(not w.booked)
    T.equal(w.seats[0], escort)
    T.equal(w.seats[2], ped)
    T.truthy(Custody.moving(c))
    w.progress, w[car].x = true, 18
    beat(1)
    T.truthy(w.booked and c.transferred)
    T.equal(w.marker, nil)
    T.equal(now.custody.on, false)
    T.truthy(not w.uncuffed)
    T.equal(Pickup.active(), false)
    w[car].x = 130
    beat(1)
    T.equal(w.drops, 1)
    T.truthy(w[ped].released)
end)

T.test("pickup: a blocked approach never promises arrival", function()
    start(); w.unreachable = true; beat(2)
    T.truthy(w.told["pickup.failed"] and not w.told["pickup.driving"] and not w.told["pickup.arrived"])
    retained()
end)

T.test("pickup: neither arrival beside the prisoner nor a silent replacement needs a driving update", function()
    for _, stuck in {false, true} do
        start()
        w.stuck, w.just_arrive = stuck, not stuck
        beat(0.25)
        T.truthy(not w.told["pickup.driving"] and not w.told["pickup.arrived"])
        beat(4)
        T.truthy(w.told["pickup.arrived"] and not w.told["pickup.driving"])
        Events.emit("pickup.request")
        beat(1)
        T.equal(w.drops, if stuck then 2 else 1)
        T.truthy(not w.booked and now.custody.on and c.cuffed)
        Custody.release(c)
    end
end)

T.test("pickup: a stranded unit is replaced once without losing the prisoner or announcing twice", function()
    start()
    beat(0.25)
    T.truthy(not w.told["pickup.driving"])
    beat(0.25)
    T.equal(w.driving, 1)
    w.stuck = true
    beat(0.25)
    T.equal(w.drops, 1)
    T.truthy(now.custody.on and not w.told["pickup.arrived"] and not w.told["pickup.failed"])
    handover()
    T.equal(w.driving, 1)
    Events.emit("pickup.request")
    beat(1)
    T.equal(w.drops, 2)
    T.truthy(not w.booked and now.custody.on and c.cuffed)
    Custody.release(c)
end)

T.test("pickup: a full vehicle cannot collect the prisoner", function()
    start(); w.full = true; beat(2)
    T.truthy(not w.told["pickup.ready"])
    retained()
end)

T.test("pickup: callers can cancel and a late prompt cannot transfer a prisoner", function()
    start(); beat(4)
    local late = prompt.press
    Events.emit("pickup.request")
    beat(0.5)
    late()
    T.truthy(w.told["pickup.cancelled"])
    retained()
end)

T.test("pickup: a wall invalidates the pending handover", function()
    start(); handover(); w.blocked = true
    beat(2)
    T.truthy(not w.drive and Pickup.active())
    Events.emit("services.dismiss")
    beat(0.5)
    retained()
end)

T.test("pickup: a replacement officer is not the assigned escort", function()
    start(); handover(); w[escort].model = "replacement"
    beat(2)
    retained()
end)

T.test("pickup: accepting the order without seating anyone is a failed pickup", function()
    start(); handover(); w.refused = true
    beat(26)
    T.truthy(not w.drive)
    retained()
end)

T.test("pickup: a parked car that never moves returns the original prisoner", function()
    start(); handover()
    beat(24)
    T.truthy(w.drive)
    retained()
end)

T.test("pickup: use the nearby left hinge, then check a stiff door before entering", function()
    start()
    w.geometry, w.stiff = true, true
    handover()
    beat(10)
    T.truthy(w.drive)
    T.equal(w.seats[1], ped)
    T.equal(w.door, 1)
    T.truthy(w.forced and w.entered - w.opened >= 0.8)
    T.truthy(math.abs(w.legs[1].x + 2.02) < 0.01 and math.abs(w.legs[1].y + 1.23) < 0.01)
    beat(14)
    retained()
end)

T.test("pickup: a full near seat sends both people around the rear corners", function()
    start()
    w.geometry = true
    w.seats[1] = T.handle(45)
    handover()
    beat(13)
    T.truthy(w.drive)
    T.equal(w.seats[2], ped)
    T.equal(w.seats[1], T.handle(45))
    T.equal(w.door, 3)
    T.truthy(w.legs[1].x < 0 and w.legs[1].y < -3)
    T.truthy(w.legs[2].x > 0 and w.legs[2].y < -3)
    T.truthy(w.legs[3].x > 0 and w.legs[3].y > -2)
    beat(15)
    retained()
end)

T.test("pickup: a two-metre miss never opens the door from across the car", function()
    start(); handover()
    w.off = 2
    beat(7)
    T.equal(w.door, nil)
    T.equal(w.entered, nil)
    Events.emit("services.dismiss")
    beat(0.5)
    retained()
end)

T.test("pickup: the guide arm belongs to the assigned escort and only while within reach", function()
    for _, stop in { "distance", "disabled", "replacement" } do
        start()
        w.geometry, w.stalled = true, true
        handover()
        w[escort].x, w[escort].y = -0.62, -0.18
        beat(1.5)
        T.truthy(w.arm)
        if stop == "distance" then w[escort].x = -2
        elseif stop == "disabled" then Settings.set("service_animation", false)
        else w[escort].model = "replacement" end
        beat(0.5)
        Settings.set("service_animation", true)
        if stop ~= "replacement" then
            T.equal(w.arm, false)
            Events.emit("services.dismiss")
            beat(0.5)
        end
        retained()
    end
end)

T.test("pickup: the escort's vehicle and the passenger seat must agree before departure", function()
    start(); handover()
    w.mismatch = true
    beat(8)
    T.equal(w.seats[0], escort)
    T.truthy(not w.drive)
    w.mismatch = false
    beat(2)
    T.truthy(w.drive)
    beat(14)
    retained()
end)

T.test("pickup: turn, barrier, fall or excessive diagonal reach breaks contact without losing custody", function()
    for _, fault in { "wall", "turned", "unknown", "diagonal", "fallen" } do
        start()
        w.geometry, w.stalled = true, true
        handover()
        w[escort].x, w[escort].y = -0.62, -0.18
        beat(1.5)
        T.truthy(w.arm)
        if fault == "wall" then w.blocked = true
        elseif fault == "turned" then w.reversed = ped
        elseif fault == "unknown" then w.unread = escort
        elseif fault == "fallen" then w.fallen = ped
        else w[escort].x, w[escort].y = -0.9, -0.4 end
        beat(1.5)
        T.equal(w.arm, false)
        T.truthy(Pickup.active() and c.cuffed)
        Events.emit("services.dismiss")
        beat(0.5)
        retained()
    end
end)

T.test("pickup: a refused front seat read pauses escort entry without losing custody", function()
    start(); handover()
    w.deny_front = true
    beat(8)
    T.truthy(w.entered)
    T.equal(w.escort_entry, nil)
    T.truthy(not w.drive)
    w.deny_front = false
    beat(3)
    T.truthy(w.drive)
    beat(14)
    retained()
end)

T.test("pickup: a refused retry still releases the escort's first arm request", function()
    start()
    w.geometry, w.stalled = true, true
    handover()
    w[escort].x, w[escort].y = -0.62, -0.18
    beat(1.5)
    T.truthy(w.arm)
    w.refuse_arm = true
    beat(1.5)
    T.truthy(w.arm_retry)
    Events.emit("services.dismiss")
    beat(0.5)
    T.equal(w.arm, false)
    retained()
end)
