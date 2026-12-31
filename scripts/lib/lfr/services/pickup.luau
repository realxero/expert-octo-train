--!strict
-- An escort comes to a cuffed person, asks the player for custody, walks
-- them to a verified empty rear seat and returns to the front. Until all
-- three people are seated in the same car the original arrest stays open.
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Officers = require("lfr/data/backup_officers")
local Garage = require("lfr/duty/garage")
local Places = require("lfr/duty/places")
local Icons = require("lfr/world/icons")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")
local Driving = require("lfr/stop/driving")
local Prompt = require("lfr/stop/prompt")
local CarDoor = require("lfr/stop/car_door")
local WalkIn = require("lfr/stop/walk_in")
local Ride = require("lfr/services/ride")
local Motion = require("lfr/services/motion")

local Pickup = { name = "pickup" }
local t, shared = Text.t, State.now
type Job = {
    marker: number?, mark: number,
    source: Driving.Taken, ride: Ride.Ride, stage: string, time: number, age: number, again: number,
    escort: string?, model: string?, seat: number, door: number?, pressed: boolean, ready: number,
    motion: Motion.Group, prompt: Prompt.Prompt, released: boolean, leaving: boolean,
    x: number?, y: number?, station: { x: number, y: number, z: number }?,
}

local candidate: Driving.Taken? = nil
local current: Job? = nil
local requested: Driving.Taken? = nil
local cancel = false
local running = false

local function tell(id: string)
    Events.emit("notice", { topic = "pickup", id = id, slow = true })
end

local function distance(a: string, b: string): number
    local x, y, z = Native.position(a)
    local u, v, w = Native.position(b)
    if x == nil or y == nil or z == nil or u == nil or v == nil or w == nil then return math.huge end
    return math.sqrt((x - u)^2 + (y - v)^2 + (z - w)^2)
end

local function change(j: Job, stage: string)
    Log.info(string.format("services: transport %s -> %s after %.1fs", j.stage, stage, j.age))
    Prompt.drop(j.prompt)
    j.stage, j.time, j.again, j.pressed = stage, 0, 0, false
end

local function same_car(taken: Driving.Taken): boolean
    return not taken.left and Native.exists(taken.car) and Native.model(taken.car) == taken.car_model
end

local function helper(j: Job): string?
    local h = j.escort
    return if h ~= nil and j.model ~= nil and Native.exists(h) and Native.model(h) == j.model
        and not Native.is_dead(h) and h ~= shared.player.ped then h else nil
end

local function shut(j: Job)
    local car, door = j.ride.taken, j.door
    if car ~= nil and door ~= nil and same_car(car) then
        Native.call("VEHICLE::SET_VEHICLE_DOOR_SHUT", "h,i32,b->", car.car, door, false)
    end
    j.door = nil
end

local function aboard(j: Job, t: Driving.Taken, escort: string): boolean
    return Native.driver(t.car) == t.driver and Native.in_seat(t.car, 0) == escort
        and Native.in_seat(t.car, j.seat) == j.source.driver and Native.vehicle(j.source.driver) == t.car
end

-- The handoff has been recorded. Let a transported prisoner enter a station
-- normally if the unit stays near the player. Otherwise relinquish it with the crew.
local function finish(j: Job)
    if j.released then return end
    j.released = true
    Icons.remove(j.marker)
    j.marker = nil
    Prompt.drop(j.prompt)
    Motion.stop(j.motion)
    shut(j)
    local unit = j.ride.taken
    local escort = helper(j)
    if escort ~= nil then
        Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", escort, false)
        Native.call("PED::SET_PED_KEEP_TASK", "h,b->", escort, false)
    elseif j.escort ~= nil then
        if #j.ride.crew >= 2 then table.remove(j.ride.crew, 2) end
    end
    if unit ~= nil and not same_car(unit) then
        Driving.give_back(unit)
        if escort ~= nil then Native.let_go(escort) end
    else
        Ride.drop(j.ride)
    end
    if current == j then current = nil end
    cancel = false
end

local function stop_task(j: Job)
    local s, unit = j.source, j.ride.taken
    if not Driving.driver_here(s) or Native.is_dead(s.driver) or s.driver == shared.player.ped then return end
    if j.leaving then
        Native.let_go(s.driver)
    elseif unit ~= nil and same_car(unit) and Native.vehicle(s.driver) == unit.car then
        -- Bookings are never inferred from a seat task. On refusal the officer
        -- still has the original prisoner. Use the existing stuck-prisoner exit.
        if Driving.speed(unit.car) < 1 then
            Native.call("PED::_WARP_PED_OUT_OF_VEHICLE", "h->", s.driver)
        end
    elseif Native.vehicle(s.driver) == nil and (j.stage == "walk" or j.stage == "seat") then
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", s.driver, -1)
    end
end

local function end_request(j: Job, id: string?)
    stop_task(j)
    finish(j)
    if id ~= nil then
        Log.info("services: transport " .. id)
        tell(id)
    end
end

function Pickup.bind(taken: Driving.Taken?)
    if candidate == taken then return end
    local j = current
    if j ~= nil and not j.leaving and j.source ~= taken then end_request(j, nil) end
    candidate, requested = taken, nil
end

function Pickup.active(): boolean
    local j = current
    return j ~= nil and not j.leaving
end

function Pickup.available(): boolean
    return running and candidate ~= nil and shared.duty.on and shared.custody.on and not shared.stop.acting
        and shared.stop.chase == nil and (current == nil or Pickup.active())
end

local function begin(taken: Driving.Taken, me: string): Job?
    if not Pickup.available() or Native.vehicle(taken.driver) ~= nil or Native.vehicle(me) ~= nil
        or distance(me, taken.driver) > 8 or not Driving.driver_here(taken) or Native.is_dead(taken.driver) then return nil end
    local agency = shared.duty.agency or "vcpd"
    local pool = Officers[agency] or Officers.vcpd
    local choice = Garage.chosen(agency)
    local function aim(): Ride.Goal?
        if not Driving.driver_here(taken) then return nil end
        local x, y, z = Native.position(taken.driver)
        if x == nil or y == nil or z == nil then return nil end
        return Ride.beside(x, y, z)
    end
    if aim() == nil then return nil end
    local second = pool[math.random(#pool)]
    local ride = Ride.patrol(choice, { pool[math.random(#pool)], second }, aim)
    local j: Job = { source = taken, ride = ride, stage = "request", time = 0, age = 0, again = 0,
        mark = 0, seat = 1, pressed = false, ready = 0, motion = {}, prompt = Prompt.new(), released = false, leaving = false }
    Native.call("TASK::TASK_STAND_STILL", "h,i32->", taken.driver, -1)
    Log.info(string.format("services: requested transport at %.2fs", shared.clock))
    tell("pickup.requested")
    return j
end

local function free(car: string, seat: number): boolean
    local ok, empty = Native.call("VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", car, seat)
    return ok and empty == true and Native.in_seat(car, seat) == nil
end

local function approach(j: Job, me: string, dt: number): string?
    local result = Ride.tick(j.ride, me, dt)
    if result == "spawned" then
        local h = j.ride.crew[2]
        if h == nil or h == me or not Native.exists(h) then return "failed" end
        j.escort, j.model = h, Native.model(h)
        if j.model == nil then return "failed" end
        change(j, "drive")
        tell("pickup.driving")
    elseif result == "arrived" then
        local t = j.ride.taken
        if t == nil or helper(j) == nil or distance(t.car, j.source.driver) > 38 then return "failed" end
        if free(t.car, 2) then j.seat = 2 elseif free(t.car, 1) then j.seat = 1 else return "failed" end
        change(j, "meet")
        Log.info(string.format("services: transport reports arrived: ok after %.2fs", j.age))
        tell("pickup.arrived")
    elseif result ~= nil or j.age > 65 then return "failed" end
    return nil
end

local function meet(j: Job, me: string, escort: string, dt: number): string?
    if j.time > 40 then return "failed" end
    if not Ride.get_out(j.ride, escort, dt) then return nil end
    local ped = j.source.driver
    if distance(escort, ped) > 2.8 then
        if j.again <= 0 then
            Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", escort, ped, 5000, 1.55, 1.85)
            j.again = 3
        end
        return nil
    end
    Native.call("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", escort, ped, 1200, 0, 0, 0)
    change(j, "handover")
    Motion.start(j.motion, escort, "check", 1.2)
    tell("pickup.ready")
    return nil
end

local function handover(j: Job, me: string, escort: string, dt: number): string?
    if j.time > 60 then return "failed" end
    local ped = j.source.driver
    if distance(escort, ped) > 3.2 or Native.vehicle(escort) ~= nil then
        Motion.stop(j.motion)
        change(j, "meet")
        return nil
    end
    Motion.tick(j.motion, dt)
    local ok, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", escort, ped, true, false)
    if distance(me, ped) > 4 or Native.vehicle(me) ~= nil or not ok or clear ~= true then
        j.pressed = false
        Prompt.drop(j.prompt)
        return nil
    end
    if j.pressed then
        Motion.stop(j.motion)
        change(j, "walk")
        return nil
    end
    Prompt.offer(j.prompt, escort, t("pickup.confirm"), dt, function()
        if current == j and j.stage == "handover" and j.prompt.handle ~= nil then j.pressed = true end
    end)
    return nil
end

local function walk(j: Job, t: Driving.Taken, escort: string): string?
    local ped, car = j.source.driver, t.car
    if j.time > 38 or not free(car, j.seat) or Native.vehicle(ped) ~= nil then return "failed" end
    local side = if j.seat == 2 then 1 else -1
    local ok, x, y, z = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", car, 1.85 * side, -1.1, 0)
    local px, py, pz = Native.position(ped)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number"
        or px == nil or py == nil or pz == nil then return "failed" end
    if (x - px)^2 + (y - py)^2 + (z - pz)^2 <= 2.3^2 and distance(escort, ped) <= 3.6 then
        local door = if j.seat == 2 then 3 else 1
        if CarDoor.open(car, door) then j.door = door end
        change(j, "seat")
    elseif j.again <= 0 then
        Walking.to_side(ped, car, 1.85 * side, -1.1, 1.3, 6)
        Walking.to_side(escort, car, 2.3 * side, -2.7, 1.6, 6)
        j.again = 3
    end
    return nil
end

local function seat(j: Job, t: Driving.Taken, escort: string, dt: number): string?
    local car, ped = t.car, j.source.driver
    if j.time > 20 then return "failed" end
    local back, front = Native.in_seat(car, j.seat), Native.in_seat(car, 0)
    if (back ~= nil and back ~= ped) or (front ~= nil and front ~= escort) then return "failed" end
    if back == ped and Native.vehicle(ped) == car then
        shut(j)
        if aboard(j, t, escort) then
            j.ready += dt
            if j.ready >= 0.7 then
                local x, y = Native.position(car)
                if x == nil or y == nil then return "failed" end
                local station = Places.nearest(x, y)
                if station == nil then return "failed" end
                j.station = { x = station.x, y = station.y, z = station.z }
                j.x, j.y = x, y
                Driving.handbrake(car, false)
                Native.call("VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT", "h->", car)
                if not Driving.go(t, station.x, station.y, station.z, 14) then return "failed" end
                change(j, "depart")
            end
        elseif j.again <= 0 then
            j.ready = 0
            Native.call("TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", escort, car, 8000, 0, 1.5, 1)
            j.again = 6
        end
    else
        j.ready = 0
        if j.again <= 0 and Native.vehicle(ped) == nil and free(car, j.seat) then
            Native.call("TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", ped, car, 8000, j.seat, 1, 1)
            j.again = 5
        end
    end
    return nil
end

local function advance(j: Job, me: string, dt: number): string?
    j.age += dt
    j.time += dt
    j.again -= dt
    if j.stage == "request" or j.stage == "drive" then return approach(j, me, dt) end
    local u, escort = j.ride.taken, helper(j)
    if u == nil or escort == nil or Driving.lost(u) ~= nil then return "failed" end
    if j.stage == "depart" then
        if not aboard(j, u, escort) then return "failed" end
        local x, y = Native.position(u.car)
        if x == nil or y == nil or j.x == nil or j.y == nil then return "failed" end
        -- Both a task acknowledgement and real movement are required.
        if (x - j.x)^2 + (y - j.y)^2 >= 2^2 and Driving.speed(u.car) > 0.5 then
            j.leaving = true
            change(j, "station")
            return "transferred"
        end
        if j.time > 10 and Driving.speed(u.car) < 1 then return "failed" end
        if j.time > 12 then Driving.halt(u) end
        return nil
    end
    if Driving.speed(u.car) >= 1 or j.age > 170 then return "failed" end
    if j.stage == "meet" then return meet(j, me, escort, dt) end
    if j.stage == "handover" then return handover(j, me, escort, dt) end
    if j.stage == "walk" then return walk(j, u, escort) end
    if j.stage == "seat" then return seat(j, u, escort, dt) end
    return "failed"
end

function Pickup.moving(source: Driving.Taken): boolean
    local j = current
    return j ~= nil and j.source == source and j.stage == "depart" and not j.leaving
end

-- Custody retains all authority to complete the arrest and file the case.
-- The pickup only returns "transferred" once, after it has taken the actor.
function Pickup.advance(source: Driving.Taken, me: string, dt: number): string?
    local j = current
    if j == nil and requested == source then
        requested = nil
        j = begin(source, me)
        if j == nil then
            tell("pickup.unavailable")
            return nil
        end
        current, cancel = j, false
    end
    if j == nil or j.source ~= source or j.leaving then return nil end
    if cancel and j.stage ~= "depart" then
        end_request(j, "pickup.cancelled")
        return "resume"
    end
    local result = advance(j, me, dt)
    if result == "failed" then
        end_request(j, "pickup.failed")
        return "resume"
    end
    return result or "wait"
end

local function request()
    if not Pickup.available() then return end
    if current ~= nil then
        cancel = not current.leaving and current.stage ~= "depart"
    else
        requested = candidate
    end
end

function Pickup.stop(_why: string)
    running, candidate, requested = false, nil, nil
    if current ~= nil then end_request(current, nil) end
end

function Pickup.start()
    running = true
    Events.on("pickup.request", request)
    Events.on("services.dismiss", function()
        requested = nil
        if Pickup.active() then cancel = true end
    end)
    Events.on("module.failed", function(name: any)
        if name == Pickup.name or name == "stop" then Pickup.stop("failed") end
    end)
end

-- The officer is free for another incident as soon as the car moves. Keep
-- watching this transfer only while its exact crew and prisoner are streamed.
function Pickup.tick(dt: number)
    local j = current
    if j == nil then return end
    if not shared.duty.on or shared.player.ped == nil then
        end_request(j, nil)
        return
    end
    if not j.leaving then
        j.mark -= dt
        if j.mark <= 0 then
            j.mark = 0.5
            local car = j.ride.taken
            if car ~= nil and same_car(car) then
                local x, y, z = Native.position(car.car)
                if x ~= nil and y ~= nil and z ~= nil then
                    j.marker = Icons.follow(j.marker, "transport", 1, x, y, z, t("pickup.title"))
                    return
                end
            end
            Icons.remove(j.marker)
            j.marker = nil
        end
        return
    end
    if j.marker ~= nil then Icons.remove(j.marker); j.marker = nil end
    j.time += dt
    j.again -= dt
    if j.again > 0 then return end
    j.again = 0.5
    local s, u, station = j.source, j.ride.taken, j.station
    if u == nil or not same_car(u) or not Driving.driver_here(s) or station == nil or not Driving.driver_here(u)
        or Native.is_dead(s.driver) or Native.is_dead(u.driver) then
        end_request(j, nil)
        return
    end
    local x, y = Native.position(u.car)
    if x == nil or y == nil then
        end_request(j, nil)
        return
    end
    if j.time > 180 then
        end_request(j, nil)
        return
    end
    if j.stage == "unload" then
        if Native.vehicle(s.driver) == nil then
            if not WalkIn.begin(s.driver, s.driver_model) then Native.delete(s.driver) end
            finish(j)
        elseif j.time > 12 then end_request(j, nil) end
    elseif (x - station.x)^2 + (y - station.y)^2 <= 38^2 then
        if Driving.speed(u.car) >= 1 then
            Driving.halt(u)
        else
            Driving.handbrake(u.car, true)
            Native.call("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", s.driver, 0, 0)
            change(j, "unload")
        end
    elseif distance(u.car, shared.player.ped) > 100 or j.time > 140 then
        end_request(j, nil)
    end
end

return Pickup
