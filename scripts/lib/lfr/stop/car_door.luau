--!strict
-- Your part when a prisoner goes into the car: you open the back door, step aside and keep a hand on their arm.
--
--   opens -> aside -> holds -> over
--
-- You open the door as the game does it when you get in there yourself, and are stopped as soon as it is open. Whatever does
-- not work, the door still opens and the prisoner still gets in (stop/custody). The log has lines with "arrest:".
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Cuffing = require("lfr/stop/cuffing")

local CarDoor = {}

local OPEN_S, OPEN_RATIO = 6, 0.5 -- walking there and opening it; then it is open far enough
local SHUT_RATIO = 0.1
local LET_GO_S = 0.5 -- the gentle way to stop getting in has this long
local ASIDE_S = 1.6
local ASIDE_M, WAIT_OUT_M, WAIT_BACK_M = 1.1, 0.7, 1.7 -- where you stand then, and where the prisoner waits: from the door to the back
local WALK = 1.0

export type Spot = { x: number, y: number } -- seen by the car: right and ahead

export type CarDoor = {
    me: string,
    ped: string,
    car: string,
    seat: number,
    door: number,
    spot: Spot,
    step: string,
    time: number,
    forced: boolean,
    held: boolean,
}

local function go(d: CarDoor, step: string)
    d.step, d.time = step, 0
end

function CarDoor.walk_to(ped: string, car: string, x: number, y: number, speed: number)
    Native.call("TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY", "h,h,v3,f32,i32,f32,b,b,b,b,b->",
        ped, car, x, y, 0, speed, -1, 0.4, false, true, false, false, false)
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
    Log.info(string.format("arrest: the door is %.2f open%s", ratio, if ratio < SHUT_RATIO then ", opened at once" else ""))
    if ratio < SHUT_RATIO then
        Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", car, door, false, true)
    end
end

function CarDoor.begin(me: string, ped: string, car: string, seat: number, door: number, spot: Spot): CarDoor
    local d: CarDoor = { me = me, ped = ped, car = car, seat = seat, door = door, spot = spot, step = "opens", time = 0,
        forced = false, held = false }
    Cuffing.put_weapon_away(me)
    local out = if spot.x < 0 then -WAIT_OUT_M else WAIT_OUT_M
    CarDoor.walk_to(ped, car, spot.x + out, spot.y - WAIT_BACK_M, WALK)
    Native.call("TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", me, car, OPEN_S * 1000, seat, WALK, 1)
    return d
end

-- From any step, and more than once. The door is not shut here.
function CarDoor.stop(d: CarDoor)
    local step = d.step
    d.step = "over"
    if step == "over" or not Native.exists(d.me) or Native.is_dead(d.me) then
        return
    end
    if d.held then
        d.held = false
        Cuffing.let_go(d.me)
    end
    if step ~= "holds" or Native.vehicle(d.me) == d.car then
        Native.call("TASK::CLEAR_PED_TASKS", "h,b,b->", d.me, true, false) -- the walk or the way in
    end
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

-- Every tick. now: your ped, which the game can change. "ready" once the prisoner can get in, "off" when you cannot do it.
function CarDoor.tick(d: CarDoor, now: string?, dt: number): string?
    if d.step == "over" or now ~= d.me then
        CarDoor.stop(d)
        return "off"
    end
    d.time += dt
    local me, car = d.me, d.car
    Cuffing.hold_controls()
    Native.call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", me, d.ped, true) -- for this tick: it is narrow there
    if d.step == "opens" then
        local ok, ratio = Native.call("VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO", "h,i32->f32", car, d.door)
        local open = ok and type(ratio) == "number" and ratio >= OPEN_RATIO
        local inside = Native.in_seat(car, d.seat) == me
        if open or inside or d.time >= OPEN_S then
            Log.info(string.format("arrest: door %s after %.1f s%s", if open then "opened by you" else "not opened by you", d.time,
                if inside then ", you got in" else ""))
            Native.call("TASK::CLEAR_PED_TASKS", "h,b,b->", me, true, false)
            CarDoor.open(car, d.door) -- or it falls shut again
            go(d, "aside")
        end
    elseif d.step == "aside" then
        if not d.forced then
            if Native.vehicle(me) ~= nil then
                if d.time < LET_GO_S then
                    return nil
                end
                Log.info("arrest: still getting in, stopped the hard way")
                Native.call("TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", me, false, false)
            end
            d.forced = true
            d.time = 0
            CarDoor.walk_to(me, car, d.spot.x, d.spot.y - ASIDE_M, WALK)
        elseif d.time >= ASIDE_S then
            Native.call("TASK::CLEAR_PED_TASKS", "h,b,b->", me, true, false)
            face_door(d)
            d.held = Cuffing.hold(me)
            go(d, "holds")
            return "ready"
        end
    end
    return nil
end

return CarDoor
