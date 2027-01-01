--!strict
-- An escort comes to a cuffed person, asks the player for custody, walks
-- them to a verified empty rear seat and returns to the front. Until all
-- three people are seated in the same car the original arrest stays open.
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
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
local Cuffing = require("lfr/stop/cuffing")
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
    route: { CarDoor.Spot }, at: number, guide: number, grip: number, holding: boolean, observed: boolean,
    checked: boolean, seated: boolean,
    replacement: (() -> Ride.Ride)?, announced: boolean,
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

-- The existing one-arm overlay and rear-door references in stop/cuffing
-- and stop/custody follow Florinida FR by ItsMK1 (GPL-3.0). Use only the
-- escort's arm. The player's input and the prisoner's cuffs belong to Custody.
local HOLD_DICT = vise.joaat("gameplay@grapple@unarmed@arrest@combat")
local HOLD_CLIP = vise.joaat("stand_arrest_v1_att")

local function release_arm(j: Job)
    if not j.holding then return end
    local officer = helper(j)
    if officer ~= nil then Cuffing.let_go(officer) end
    j.holding, j.grip = false, 0
end

local function guide_arm(j: Job, escort: string, ped: string)
    if not Settings.get("service_animation") or Native.vehicle(escort) ~= nil or Native.vehicle(ped) ~= nil then
        release_arm(j)
        return
    end
    local x, y, z = Native.position(ped)
    if x == nil or y == nil or z == nil then
        release_arm(j)
        return
    end
    local ok, right, ahead, up = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", escort, x, y, z)
    if not ok or type(right) ~= "number" or type(ahead) ~= "number" or type(up) ~= "number"
        or not Cuffing.beside(escort, ped, right, ahead, up, nil, nil) then
        release_arm(j)
        return
    end
    if j.grip > 0 then return end
    j.grip = 0.6
    if j.holding then
        local read, on = Native.call("ENTITY::IS_ENTITY_PLAYING_ANIM", "h,u32,u32,i32->b", escort, HOLD_DICT, HOLD_CLIP, 1)
        if not read then return end
        if on == true then
            if not j.observed then
                Log.info(string.format("services: transport escort arm playing at %.2f right %.2f ahead", right, ahead))
                j.observed = true
            end
            return
        end
    end
    -- Readback can lag the first request. A refused retry must not
    -- discard our obligation to stop that indefinite arm overlay.
    if Cuffing.hold(escort) then j.holding = true end
end

local function shut(j: Job)
    local car, door = j.ride.taken, j.door
    if car ~= nil and door ~= nil and same_car(car) then
        Native.call("VEHICLE::SET_VEHICLE_DOOR_SHUT", "h,i32,b->", car.car, door, false)
    end
    j.door = nil
end

local function aboard(j: Job, t: Driving.Taken, escort: string): boolean
    return Native.driver(t.car) == t.driver and Native.in_seat(t.car, 0) == escort and Native.vehicle(escort) == t.car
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
    release_arm(j)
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
        if (Driving.measured(unit.car) or math.huge) < 1 and Native.seat_state(unit.car, s.driver, j.seat) == "seated" then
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
    local function dispatch(): Ride.Ride
        local fresh = Ride.patrol(choice, { pool[math.random(#pool)], second }, aim)
        fresh.subject = taken.driver
        return fresh
    end
    local ride = dispatch()
    local j: Job = { source = taken, ride = ride, stage = "request", time = 0, age = 0, again = 0,
        replacement = dispatch, announced = false,
        mark = 0, seat = 1, pressed = false, ready = 0, motion = {}, prompt = Prompt.new(), released = false, leaving = false,
        route = {}, at = 1, guide = 0, grip = 0, holding = false, observed = false, checked = false, seated = false }
    Native.call("TASK::TASK_STAND_STILL", "h,i32->", taken.driver, -1)
    Log.info(string.format("services: requested transport at %.2fs", shared.clock))
    tell("pickup.requested")
    return j
end

local function free(car: string, seat: number): boolean
    local ok, empty = Native.call("VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", car, seat)
    return ok and empty == true and Native.in_seat(car, seat) == nil
end

local function relative(car: string, ped: string): (number?, number?)
    local x, y, z = Native.position(ped)
    if x == nil or y == nil or z == nil then return nil, nil end
    local ok, a, b = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", car, x, y, z)
    if not ok or type(a) ~= "number" or type(b) ~= "number" then return nil, nil end
    return a, b
end

-- Use the door hinge when present, retaining the known patrol-car fallback.
local function beside(car: string, side: number): CarDoor.Spot
    local name = if side > 0 then "door_pside_r" else "door_dside_r"
    local read, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", car, vise.joaat(name))
    if read and type(bone) == "number" and bone > 0 then
        local pos, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", car, bone)
        if pos and type(x) == "number" and type(y) == "number" and type(z) == "number" then
            local ok, a, b = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", car, x, y, z)
            if ok and type(a) == "number" and type(b) == "number" and a * side >= 0.4 and a * side <= 1.7 and math.abs(b) < 2.5 then
                return { x = a + side * 0.8, y = b - 0.5 }
            end
        end
    end
    return { x = 1.85 * side, y = -1.1 }
end

local function plan(j: Job, t: Driving.Taken): boolean
    local x, y = relative(t.car, j.source.driver)
    local near = if x ~= nil and x < 0 then 1 else 2
    if free(t.car, near) then j.seat = near elseif free(t.car, 3 - near) then j.seat = 3 - near else return false end
    local side = if j.seat == 2 then 1 else -1
    local target = beside(t.car, side)
    if x ~= nil and y ~= nil and x * side < -0.3 then
        -- The near seat is full. Two separate legs avoid a straight walk
        -- across the cabin to the opposite rear door.
        local lo, hi = buffer.create(32), buffer.create(32)
        if not Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", t.car_model, lo, hi) then return false end
        local rear = buffer.readf32(lo, 4)
        if not (rear <= -1 and rear > -6) then return false end
        if y > rear - 0.5 then table.insert(j.route, { x = -target.x, y = rear - 1.2 }) end
        table.insert(j.route, { x = target.x, y = rear - 1.2 })
    end
    table.insert(j.route, target)
    return true
end

-- Only while the prisoner is still with us, before an escort steps out.
-- One replacement shares the original deadline and makes no duplicate call.
local function recover(j: Job, why: string): string?
    Log.info(string.format("services: transport approach failed: %s after %.1fs", why, j.age))
    local dispatch = j.replacement
    if dispatch == nil or j.age > 44 or j.stage ~= "drive" then return "failed" end
    j.replacement = nil
    Icons.remove(j.marker)
    j.marker, j.mark = nil, 0
    Ride.drop(j.ride)
    j.ride, j.escort, j.model = dispatch(), nil, nil
    change(j, "request")
    return nil
end

local function approach(j: Job, me: string, dt: number): string?
    local result = Ride.tick(j.ride, me, dt)
    if result == "spawned" then
        local h = j.ride.crew[2]
        if h == nil or h == me or not Native.exists(h) then return "failed" end
        j.escort, j.model = h, Native.model(h) or (j.ride.spec and j.ride.spec.crew[2])
        if j.model == nil then return "failed" end
        change(j, "drive")
    elseif result == "moving" and j.stage == "drive" and j.age <= 65 then
        if j.replacement ~= nil and not j.announced then
            j.announced = true
            tell("pickup.driving")
        end
    elseif result == "arrived" then
        local t = j.ride.taken
        if t == nil or helper(j) == nil then return recover(j, "crew") end
        local gap = distance(t.car, j.source.driver)
        if gap > 38 then return recover(j, string.format("out of reach %.1fm", gap)) end
        if not plan(j, t) then
            Log.info(string.format("services: transport approach failed: no passenger route after %.1fs", j.age))
            return "failed"
        end
        change(j, "meet")
        Log.info(string.format("services: transport reports arrived: ok after %.2fs", j.age))
        tell("pickup.arrived")
    elseif result == "blocked" or result == "crew_lost" then
        return recover(j, result)
    elseif result ~= nil or j.age > 65 then
        Log.info(string.format("services: transport approach ended: %s after %.1fs", result or "timeout", j.age))
        return "failed"
    end
    return nil
end

local function meet(j: Job, me: string, escort: string, dt: number): string?
    if j.time > 40 then return "failed" end
    if not Ride.get_out(j.ride, escort, dt) then return nil end
    local ped = j.source.driver
    if distance(escort, ped) > (if j.time < 12 then 1.8 else 2.5) then
        if j.again <= 0 then
            Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", escort, ped, 5000, 1.25, 1.85)
            j.again = 3
        end
        return nil
    end
    local x, y, z = Native.position(ped)
    if x == nil or y == nil or z == nil then return "failed" end
    change(j, "handover")
    if not Motion.start(j.motion, escort, "reassess", 0.25, { x = x, y = y, z = z }) then
        Native.call("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", escort, ped, 1200, 0, 0, 0)
    end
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
    if j.time > 38 or not free(car, j.seat) or Native.vehicle(ped) ~= nil or Native.vehicle(escort) ~= nil then
        return "failed"
    end
    local spot = j.route[j.at]
    local ok, x, y, z = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", car, spot.x, spot.y, 0)
    local px, py, pz = Native.position(ped)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number"
        or px == nil or py == nil or pz == nil then return "failed" end
    local dx, dy = x - px, y - py
    local d, gap = math.sqrt(dx * dx + dy * dy), distance(escort, ped)
    local side = if spot.x < 0 then -1 else 1
    if d <= 0.85 and math.abs(z - pz) <= 1.55 and gap <= 1.6 then
        release_arm(j)
        if j.at < #j.route then
            j.at += 1
            j.again, j.guide = 0, 0
            return nil
        end
        local door = if j.seat == 2 then 3 else 1
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", escort, 1200)
        Native.call("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", escort, ped, 600, 0, 0, 0)
        if CarDoor.open(car, door) then j.door = door end
        Log.info(string.format("services: transport at rear door %d, %.2fm off, escort %.2fm away", door, d, gap))
        change(j, "seat")
        return nil
    end
    guide_arm(j, escort, ped)
    if j.again <= 0 and d > 0.85 then
        if gap > 3.5 then
            Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, 1600)
            j.again = 1.5
        else
            Walking.to_side(ped, car, spot.x, spot.y, 1.3, 6)
            j.again = 3
        end
    end
    if j.guide <= 0 then
        if d <= 2.2 then
            -- Leave room for the door to swing away from both people.
            Walking.to_side(escort, car, spot.x + 0.22 * side, spot.y - 0.85, 1.5, 4)
            j.guide = 1.5
        else
            -- Follow the actual prisoner, just to their left so the right
            -- hand can reach. A lagging escort catches up before resuming.
            local fx, fy = dx / d, dy / d
            local pace = if gap > 1.6 then 1.95 else 1.3
            if not Walking.to(escort, px + 0.95 * fx - 0.62 * fy, py + 0.95 * fy + 0.62 * fx, pz, pace, 2) then
                Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", escort, ped, 2000, 0.85, pace)
            end
            j.guide = 0.8
        end
    end
    return nil
end

local function seat(j: Job, t: Driving.Taken, escort: string, dt: number): string?
    local car, ped = t.car, j.source.driver
    if j.time > 20 then return "failed" end
    local back, front = Native.in_seat(car, j.seat), Native.in_seat(car, 0)
    if (back ~= nil and back ~= ped) or (front ~= nil and front ~= escort) then return "failed" end
    if back == ped and Native.vehicle(ped) == car then
        if not j.seated then
            j.seated, j.again = true, 0
            release_arm(j)
            shut(j)
        end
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
        else
            j.ready = 0
            if j.again <= 0 and Native.seat_state(car, escort, 0) == "outside" then
                Native.call("TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", escort, car, 8000, 0, 1.5, 1)
                j.again = 6
            end
        end
    else
        j.ready = 0
        if j.seated then return "failed" end
        if not j.checked then
            if j.time < 0.8 then return nil end
            if j.door ~= nil then CarDoor.ensure(car, j.door) end
            j.checked = true
        end
        if j.again <= 0 and Native.seat_state(car, ped, j.seat) == "outside" then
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
    j.guide -= dt
    j.grip -= dt
    if not Driving.driver_here(j.source) or j.source.driver == me or Native.is_dead(j.source.driver) then return "failed" end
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
    if (Driving.measured(u.car) or math.huge) >= 1 or j.age > 170 then return "failed" end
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
