--!nonstrict
-- No game, no native seats. This fixture can acknowledge a task while refusing to move.
local T = require("vise_test")
local State = require("lfr/core/state")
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
Native.vehicle = function(h) return if rider(h) ~= nil then car else nil end
Native.position = function(h) return w[h].x, 0, 3 end
Native.let_go = function(h) w[h].released = true end
Native.call = function(name, _, ...)
    local a = { ... }
    local h = a[1]
    if name == "VEHICLE::IS_VEHICLE_SEAT_FREE" then return true, not w.full and w.seats[a[2]] == nil
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, if h == car and w.progress then 3 else 0
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then return true, w[h].x + a[2], 0, 3
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return true, not w.blocked
    elseif name == "TASK::TASK_GO_TO_ENTITY" then w[h].x = w[a[2]].x + 1
    elseif name == "TASK::TASK_LEAVE_ANY_VEHICLE" or name == "PED::_WARP_PED_OUT_OF_VEHICLE" then
        local seat = rider(h)
        if seat ~= nil then w.seats[seat] = nil end
    elseif name == "TASK::TASK_ENTER_VEHICLE" then
        if not w.refused then w.seats[a[4]] = h end
    elseif name == "TASK::TASK_VEHICLE_DRIVE_TO_COORD" then w.drive = true
    elseif name == "VEHICLE::_DOES_VEHICLE_HAVE_DOOR" then return true, true
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then w.animation = true
    elseif name == "STREAMING::DOES_ANIM_DICT_EXIST" or name == "STREAMING::HAS_ANIM_DICT_LOADED" then return true, true
    elseif name == "TASK::UNCUFF_PED" then w.uncuffed = true
    elseif name == "ENTITY::IS_ENTITY_PLAYING_ANIM" then return true, true end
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
Walking.to_side = function(h, _, side) w[h].x = w[car].x + side return true end
Garage.chosen = function() return { id = "marked", model = "car", name = "patrol car" } end
Stations.nearest = function() return { x = 1000, y = 0, z = 3 }, 1000 end
Ride.beside = function() return { x = 14, y = 0, z = 3, heading = 0 } end
Ride.patrol = function(choice, crew, aim)
    T.equal(#crew, 2)
    T.equal(choice.id, "marked")
    T.truthy(aim())
    return { step = "making", task = 0, crew = { driver, escort } }
end
Ride.tick = function(r)
    if w.unreachable then return "blocked" end
    if r.step == "making" then
        r.taken = Driving.claim(car, driver, "transport")
        r.step = "en_route"
        return "spawned"
    end
    r.step = "there"
    return "arrived"
end
Ride.drop = function() w.drops += 1 end
Events.on("notice", function(e) if w then w.told[e.id] = true end end)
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
        drops = 0, seats = { [-1] = driver, [0] = escort }, told = {} }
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
