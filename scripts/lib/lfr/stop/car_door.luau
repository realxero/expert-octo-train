--!strict
-- Your part when a prisoner goes into the car.
--
--   seats -> holds -> over        behind the driver's side, like the game's own officers (stop/seating)
--   steps -> opens -> holds -> over     at the other door, or when that did not work
--
-- The plainer way: you step aside at the door, it opens, and you keep a hand on their arm while they climb in by themselves.
-- Until 2026-12-28 you opened the door by getting in there, as the game does it. But the game chose the front door, sat you
-- down, and shut the door again as you got out (seen in game). Whatever does not work, the door still opens and the prisoner
-- still gets in (stop/custody). The log has lines with "arrest:".
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")
local Cuffing = require("lfr/stop/cuffing")
local Driving = require("lfr/stop/driving")
local Seating = require("lfr/stop/seating")

local CarDoor = {}

local SHUT_RATIO = 0.1
local STEP_S, THERE_M = 4, 0.5 -- as long as you may take to step aside, and near enough
local OPEN_S = 0.8
local ASIDE_M, GAP_M, WAIT_BACK_M = 1.1, 0.68, 1.45 -- spacing behind the door and between the two actors
local WALK = 1.0

export type Spot = { x: number, y: number } -- seen by the car: right and ahead

export type CarDoor = {
    me: string,
    ped: string,
    car: string,
    model: string?,
    seat: number,
    door: number,
    intent: Cuffing.Intent,
    spot: Spot,
    step: string,
    time: number,
    seating: Seating.Seating?,
    held: boolean,
}

local function go(d: CarDoor, step: string)
    d.step, d.time = step, 0
end

-- False when the car has no such door. For the prisoner alone too, when you sit at the wheel.
function CarDoor.open(car: string, door: number): boolean
    local ok, there = Native.call("VEHICLE::_DOES_VEHICLE_HAVE_DOOR", "h,i32->b", car, door)
    return ok and there == true and Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", car, door, false, false)
end

-- A moment after CarDoor.open. In the game on 2026-12-27 a back door told to swing open stayed shut, so then it is opened at once.
function CarDoor.ensure(car: string, door: number)
    local ok, ratio = Native.call("VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO", "h,i32->f32", car, door)
    if not ok or type(ratio) ~= "number" then
        return
    end
    Log.info(string.format("arrest: door %d is %.2f open%s", door, ratio, if ratio < SHUT_RATIO then ", opened at once" else ""))
    if ratio < SHUT_RATIO then
        Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", car, door, false, true)
    end
end

-- The hold clip uses the right arm on either side of the car. At the
-- driver's door the officer therefore stands farther out than the prisoner.
local function aside(d: CarDoor): number
    return if d.spot.x < 0 then d.spot.x - GAP_M else d.spot.x
end

local function step_aside(d: CarDoor)
    go(d, "steps")
    local x = aside(d)
    Walking.to_side(d.ped, d.car, x + GAP_M, d.spot.y - WAIT_BACK_M, WALK, STEP_S)
    if not Walking.to_side(d.me, d.car, x, d.spot.y - ASIDE_M, WALK, STEP_S) then
        d.time = STEP_S -- no need to wait out a refused walk
    end
end

local function within_reach(d: CarDoor): boolean
    local x, y, z = Native.position(d.me)
    local u, v, w = Native.position(d.ped)
    if x == nil or y == nil or z == nil or u == nil or v == nil or w == nil then return false end
    return math.abs(z - w) < 0.5 and (x - u)^2 + (y - v)^2 < 1.1^2
end

function CarDoor.begin(me: string, ped: string, car: string, seat: number, door: number, spot: Spot): CarDoor
    Cuffing.put_weapon_away(me)
    local d: CarDoor = { me = me, ped = ped, car = car, door = door, spot = spot, step = "seats", time = 0,
        model = Native.model(car), seat = seat, intent = Cuffing.intent(),
        seating = Seating.begin(me, ped, car, seat, door), held = false }
    if d.seating == nil then
        step_aside(d)
    end
    return d
end

-- While this is so, the prisoner in the seat is not the end of it: you still shut the door.
function CarDoor.busy(d: CarDoor): boolean
    return d.step == "seats"
end

-- From any step, and more than once. The door is not shut here.
function CarDoor.stop(d: CarDoor)
    local step, seating = d.step, d.seating
    d.step, d.seating = "over", nil
    if seating ~= nil then
        Seating.stop(seating)
    end
    if step == "over" or not Native.exists(d.me) or Native.is_dead(d.me) then
        return
    end
    if d.held then
        d.held = false
        Cuffing.let_go(d.me)
    end
    if (step == "steps" or step == "opens") and Native.vehicle(d.me) == nil then
        Native.call("TASK::CLEAR_PED_TASKS", "h,b->", d.me, true) -- the walk
    end
end

local function off_place(d: CarDoor): number
    local x, y = Native.position(d.me)
    local ok, u, v = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", d.car, aside(d), d.spot.y - ASIDE_M, 0)
    if x == nil or y == nil or not ok or type(u) ~= "number" or type(v) ~= "number" then
        return math.huge
    end
    return math.sqrt((u - x) ^ 2 + (v - y) ^ 2)
end

-- Turns you to where the prisoner gets in.
local function face_door(d: CarDoor)
    local x, y = Native.position(d.me)
    local ok, u, v = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", d.car, d.spot.x, d.spot.y, 0)
    if x == nil or y == nil or not ok or type(u) ~= "number" or type(v) ~= "number" then
        return
    end
    local known, heading = Native.call("MISC::GET_HEADING_FROM_VECTOR_2D", "f32,f32->f32", u - x, v - y) -- in the game's own unit
    if known and type(heading) == "number" then
        Native.call("TASK::TASK_ACHIEVE_HEADING", "h,f32,i32->", d.me, heading, 600)
    end
end

-- Every tick. now: your ped, which the game can change. "plays" when the clips take over the prisoner, "ready" once they can get
-- in by themselves, "off" when you cannot do it.
function CarDoor.tick(d: CarDoor, now: string?, dt: number): string?
    if d.step == "over" or not Native.exists(d.car) or Native.model(d.car) ~= d.model then
        CarDoor.stop(d)
        return "off"
    end
    if d.step == "done" then
        -- No more controls or walk tasks while custody reads the seat.
        if Native.in_seat(d.car, d.seat) == d.ped then
            d.time = 0
            return nil
        end
        d.time += dt
        return if d.time >= 0.4 then "off" else nil
    end
    if now ~= d.me or Native.vehicle(d.me) ~= nil or (Driving.measured(d.car) or math.huge) >= 1
        or Cuffing.leaving(d.intent, dt) then
        CarDoor.stop(d)
        if Native.in_seat(d.car, d.seat) == d.ped then
            go(d, "done")
            return nil
        end
        return "off"
    end
    d.time += dt
    local me = d.me
    if d.step == "holds" and (d.time > 1.2 or Native.in_seat(d.car, d.seat) == d.ped) then
        if d.held then
            Cuffing.let_go(me)
            d.held = false
        end
        return nil
    end
    Cuffing.hold_controls()
    Native.call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", me, d.ped, true) -- for this tick: it is narrow there
    if d.step == "seats" then
        local result = if d.seating ~= nil then Seating.tick(d.seating, dt) else "off"
        if result == "lost" then
            CarDoor.stop(d)
            return "off"
        elseif result == "seated" or result == "off" then
            d.seating = nil
            local occupant = Native.in_seat(d.car, d.seat)
            if occupant == d.ped then
                go(d, "done") -- an interrupted door close is still a real seat
            elseif occupant ~= nil or Native.vehicle(d.ped) ~= nil or result == "seated" then
                CarDoor.stop(d)
                return "off"
            else
                step_aside(d)
            end
        end
        return if result == "plays" then "plays" else nil
    elseif d.step == "steps" then
        local off = off_place(d)
        if off <= THERE_M or d.time >= STEP_S then
            Log.info(string.format("arrest: %.1f m from your place at the door after %.1f s", off, d.time))
            Native.call("TASK::CLEAR_PED_TASKS", "h,b->", me, true)
            face_door(d)
            CarDoor.open(d.car, d.door)
            go(d, "opens")
        end
    elseif d.step == "opens" and d.time >= OPEN_S then
        d.held = within_reach(d) and Cuffing.hold(me)
        go(d, "holds")
        return "ready"
    end
    return nil
end

return CarDoor
