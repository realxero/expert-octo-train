--!strict
-- Works somebody else's car: to the side of the road, held there, and back into the traffic. For the traffic stop, and for
-- those who make way for the siren (stop/yield).
-- The method, the numbers and the game functions are from Leonida Dispatch by Fritix, where they worked in the game.
--
-- While it is ours the car and its driver are mission entities: otherwise the traffic takes the driver back or removes the
-- car. So every car taken here must go through Driving.release or Driving.give_back.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local Driving = {}

local OBEY_TRAFFIC = 786603 -- the driving style
local RIGHT_M = 4.0 -- so far right of its lane it parks
local RIGHT_OK_M = 2.0 -- less than this is still in the lane: steer once more
local ARRIVED_M = 4.0
local PULL_MPS, ON_MPS = 8.0, 12.0
local DRIVE_S = 8 -- so long it may drive to the side, then it is braked
local GIVE_UP_S = 20
local STILL_MPS = 1.0
local LOCK_S = 1.5
local ROLL_S, ROLL_TRIES, ROLLING_MPS = 2.5, 4, 2.0

type Pull = { x: number, y: number, fx: number, fy: number, tx: number, ty: number, again: boolean, stay: boolean }

export type Taken = {
    car: string,
    driver: string,
    car_model: string,
    driver_model: string,
    pull: Pull?,
    steered: boolean, -- the driver took the order to drive to the side
    braked: boolean,
    timer: number,
    window: boolean, -- the driver's window is down
    left: boolean, -- the car alone went back to the game: it is not ours any more
    who: string, -- whom it was taken for: "stop" or "yield"
}

function Driving.speed(car: string): number
    local ok, v = Native.call("ENTITY::GET_ENTITY_SPEED", "h->f32", car)
    return if ok and type(v) == "number" then v else 0
end

-- Right of the heading (fx, fy) is (fy, -fx).
function Driving.spot(x: number, y: number, fx: number, fy: number, ahead: number, right: number): (number, number)
    return x + fx * ahead + fy * right, y + fy * ahead - fx * right
end

-- How far right of the line through (x, y) along (fx, fy) the point (px, py) is.
function Driving.right_of(px: number, py: number, x: number, y: number, fx: number, fy: number): number
    return (px - x) * fy - (py - y) * fx
end

-- Still the same car and the same driver? A handle can come to stand for something else after its owner is gone.
local function car_ok(t: Taken): boolean
    return not t.left and Native.exists(t.car) and Native.model(t.car) == t.car_model
end

local function driver_ok(t: Taken): boolean
    return Native.exists(t.driver) and Native.model(t.driver) == t.driver_model
end

function Driving.driver_here(t: Taken): boolean
    return driver_ok(t)
end

-- nil while all is well, else why it is over.
function Driving.lost(t: Taken): string?
    if not car_ok(t) or not driver_ok(t) then
        return "gone"
    elseif Native.is_dead(t.driver) then
        return "dead"
    elseif Native.driver(t.car) ~= t.driver then
        return "out"
    end
    return nil
end

-- The driver ignores the horn, bumps and shots, and keeps to the order.
local function obey(driver: string, on: boolean)
    Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", driver, on)
    Native.call("PED::SET_PED_KEEP_TASK", "h,b->", driver, on)
end

function Driving.handbrake(car: string, on: boolean)
    Native.call("VEHICLE::SET_VEHICLE_HANDBRAKE", "h,b->", car, on)
end

-- Not SET_VEHICLE_UNDRIVEABLE: the driver would get out and walk off.
local function lock(car: string)
    Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", car, false, true, true)
    Driving.handbrake(car, true)
end

-- It stands, for good.
function Driving.lock(t: Taken)
    lock(t.car)
end

-- Runs from you as fast as mps. Mission 8, its driving style and that it is given your car, or you on foot, are from Florinida
-- FR by ItsMK1 (GPL-3.0), where drivers fled like that in the game.
local ESCAPE, ESCAPE_STYLE = 8, 0x00100014

function Driving.flee(t: Taken, me: string, mps: number): boolean
    t.pull, t.braked = nil, false
    Driving.handbrake(t.car, false)
    Native.call("VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT", "h->", t.car)
    Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", t.car, true, true, false)
    obey(t.driver, true)
    local mine = Native.vehicle(me)
    if mine ~= nil and mine ~= t.car then
        return (Native.call("TASK::TASK_VEHICLE_MISSION", "h,h,h,i32,f32,u32,f32,f32,b->", t.driver, t.car, mine, ESCAPE, mps,
            ESCAPE_STYLE, -1.0, -1.0, true))
    end
    return (Native.call("TASK::TASK_VEHICLE_MISSION_PED_TARGET", "h,h,h,i32,f32,u32,f32,f32,b->", t.driver, t.car, me, ESCAPE, mps,
        ESCAPE_STYLE, -1.0, -1.0, true))
end

-- Brakes from whatever speed, within a length that fits it.
function Driving.halt(t: Taken)
    Native.call("VEHICLE::BRING_VEHICLE_TO_HALT", "h,f32,i32,b,b->", t.car, math.clamp(Driving.speed(t.car) * 1.6, 5, 45), 5, false, false)
end

local function brake(t: Taken)
    t.braked = true
    Native.call("VEHICLE::BRING_VEHICLE_TO_HALT", "h,f32,i32,b,b->", t.car, 10.0, 5, false, false)
    Driving.handbrake(t.car, true)
end

-- Sends the driver to that point.
function Driving.go(t: Taken, x: number, y: number, z: number, mps: number): boolean
    return (Native.call("TASK::TASK_VEHICLE_DRIVE_TO_COORD", "h,h,v3,f32,i32,u64,i32,f32,f32->", t.driver, t.car, x, y, z,
        mps, 1, 0, OBEY_TRAFFIC, 2.5, 12.0))
end

-- A little ahead and to the right of the lane. The second time only what is still missing to the right.
-- Measured along the heading at the start, so a bend skews it.
local function steer(t: Taken): boolean
    local x, y, z = Native.position(t.car)
    if x == nil or y == nil or z == nil then
        return false
    end
    local v = Driving.speed(t.car)
    local ahead, right = math.clamp(v * 2, 12, 30), RIGHT_M
    local p = t.pull
    if p == nil then
        local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", t.car)
        if not ok or type(fx) ~= "number" or type(fy) ~= "number" then
            return false
        end
        -- one that stands already is not pushed any further over
        p = { x = x, y = y, fx = fx, fy = fy, tx = x, ty = y, again = false, stay = v < ROLLING_MPS }
        t.pull = p
    else
        ahead, right = 10, math.clamp(RIGHT_M - Driving.right_of(x, y, p.x, p.y, p.fx, p.fy), 0, RIGHT_M)
    end
    local at = p :: Pull
    at.tx, at.ty = Driving.spot(x, y, at.fx, at.fy, ahead, right)
    return Driving.go(t, at.tx, at.ty, z, PULL_MPS)
end

-- Takes a car out of the traffic. It gets no order yet.
function Driving.claim(car: string, driver: string, who: string): Taken?
    local car_model, driver_model = Native.model(car), Native.model(driver)
    if car_model == nil or driver_model == nil then
        return nil
    end
    local t: Taken = { car = car, driver = driver, car_model = car_model, driver_model = driver_model, pull = nil,
        steered = false, braked = false, timer = 0, window = false, left = false, who = who }
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", car, true, true)
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", driver, true, true)
    obey(driver, true)
    return t
end

-- Takes a car for the traffic stop and sends it to the side.
function Driving.take(car: string, driver: string): Taken?
    local t = Driving.claim(car, driver, "stop")
    if t == nil then
        return nil
    end
    t.steered = steer(t)
    Log.info(string.format("stop: taken at %.1f m/s, driver sent to the side: %s", Driving.speed(car), tostring(t.steered)))
    return t
end

-- Every tick until it says "parked", or "failed" when the car would not stop.
function Driving.pull_over(t: Taken, dt: number): string?
    t.timer += dt
    local v = Driving.speed(t.car)
    local x, y = Native.position(t.car)
    local p = t.pull
    local parked = false
    if t.steered and p ~= nil and x ~= nil and y ~= nil and t.timer < DRIVE_S then
        -- one that stands early waits at a light or in a queue
        local left = (p.tx - x) * p.fx + (p.ty - y) * p.fy
        parked = t.timer > 2.5 and v < STILL_MPS and left <= ARRIVED_M
    else
        if not t.braked and v >= STILL_MPS then
            Log.info(string.format("stop: still %.1f m/s after %.0f s, braking it", v, t.timer))
            brake(t)
        end
        parked = v < STILL_MPS
        if not parked and t.timer > GIVE_UP_S then
            return "failed"
        end
    end
    if not parked then
        return nil
    end
    if p ~= nil and x ~= nil and y ~= nil then
        local right = Driving.right_of(x, y, p.x, p.y, p.fx, p.fy)
        Log.info(string.format("stop: stands %.1f m to the right after %.0f s%s", right, t.timer, if p.again then ", second try" else ""))
        if t.steered and right < RIGHT_OK_M and not p.stay and not p.again then
            p.again = true
            Driving.handbrake(t.car, false)
            if steer(t) then
                t.braked, t.timer = false, 0
                return nil
            end
        end
    end
    lock(t.car)
    t.timer = 0
    return "parked"
end

-- The driver's window, down for the talk and up again before it drives on. 0 is the front left one in the GTA games before.
local DRIVER_WINDOW = 0

function Driving.window(t: Taken, down: boolean)
    if t.window == down or not car_ok(t) then
        return
    end
    t.window = down
    local ok, bike = Native.call("VEHICLE::IS_THIS_MODEL_A_BIKE", "u64->b", t.car_model)
    if ok and bike == true then
        return
    end
    local done = Native.call(if down then "VEHICLE::ROLL_DOWN_WINDOW" else "VEHICLE::ROLL_UP_WINDOW", "h,i32->", t.car, DRIVER_WINDOW)
    Log.info(string.format("stop: driver's window %s: %s", if down then "down" else "up", tostring(done)))
end

-- Every tick while it stands: the driver would start the engine and leave.
function Driving.hold(t: Taken, dt: number)
    t.timer += dt
    if t.timer >= LOCK_S then
        t.timer = 0
        lock(t.car)
    end
end

-- Cars on their way back into the traffic: they used to stay parked now and then, so each is watched until it rolls.
-- walks: the driver is on the way back to the car. warped: they did not get there and were put in it.
local leaving: { { taken: Taken, wait: number, tries: number, walks: boolean, warped: boolean } } = {}
local WALK_S, SEATED_S = 15, 1

local function drive_on(t: Taken)
    obey(t.driver, false)
    Driving.handbrake(t.car, false)
    Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", t.car, true, true, false)
    Native.call("TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", t.driver, t.car, ON_MPS, OBEY_TRAFFIC, false)
    Native.call("PED::SET_PED_KEEP_TASK", "h,b->", t.driver, true)
end

-- Both belong to the game again, now. Only what is still what we took is touched.
function Driving.give_back(t: Taken)
    if car_ok(t) then
        Driving.handbrake(t.car, false)
        Native.let_go(t.car)
    end
    if driver_ok(t) then
        if not Native.is_dead(t.driver) then
            Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", t.driver, false)
        end
        Native.let_go(t.driver)
    end
end

-- Sends the driver on. `now`: there will be no more ticks to watch it.
function Driving.release(t: Taken, now: boolean?)
    Driving.window(t, false)
    if Driving.lost(t) == nil then
        drive_on(t)
        if not now then
            table.insert(leaving, { taken = t, wait = ROLL_S, tries = 0, walks = false, warped = false })
            return
        end
    end
    Driving.give_back(t)
end

-- The car alone goes back to the game: its driver comes with you.
function Driving.leave_car(t: Taken)
    Driving.window(t, false)
    if car_ok(t) then
        Driving.handbrake(t.car, false)
        Native.let_go(t.car)
    end
    t.left = true
end

function Driving.near_car(t: Taken, m: number): boolean
    if not car_ok(t) or not driver_ok(t) then
        return false
    end
    local x, y, z = Native.position(t.car)
    local u, v, w = Native.position(t.driver)
    return x ~= nil and y ~= nil and z ~= nil and u ~= nil and v ~= nil and w ~= nil
        and (x - u) ^ 2 + (y - v) ^ 2 + (z - w) ^ 2 <= m * m
end

-- The driver, who got out, gets in again and drives on.
function Driving.walk_back(t: Taken)
    Driving.window(t, false)
    Native.call("TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", t.driver, t.car, WALK_S * 1000, -1, 1.0, 1)
    table.insert(leaving, { taken = t, wait = WALK_S, tries = 0, walks = true, warped = false })
end

function Driving.tick(dt: number)
    for i = #leaving, 1, -1 do
        local l = leaving[i]
        l.wait -= dt
        if l.walks then
            local taken = l.taken
            if not car_ok(taken) or not driver_ok(taken) or Native.is_dead(taken.driver) then
                table.remove(leaving, i)
                Driving.give_back(taken)
                continue
            end
            local at_wheel = Native.driver(taken.car)
            if at_wheel == taken.driver then
                l.walks, l.wait = false, ROLL_S
                drive_on(taken)
            elseif l.wait <= 0 and not l.warped and at_wheel == nil then
                l.warped, l.wait = true, SEATED_S
                Native.call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", taken.driver, taken.car, -1)
            elseif l.wait <= 0 then
                table.remove(leaving, i)
                Driving.give_back(taken)
            end
        elseif l.wait <= 0 then
            local lost = Driving.lost(l.taken) ~= nil
            local v = if lost then 0 else Driving.speed(l.taken.car)
            if lost or v >= ROLLING_MPS or l.tries >= ROLL_TRIES then
                Log.info(string.format("%s: car handed back at %.1f m/s after %d more tries", l.taken.who, v, l.tries))
                table.remove(leaving, i)
                Driving.give_back(l.taken)
            else
                l.tries += 1
                l.wait = ROLL_S
                drive_on(l.taken)
            end
        end
    end
end

-- On its way back after making way for the siren?
function Driving.leaves_yield(car: string): boolean
    for _, l in leaving do
        if l.taken.car == car and l.taken.who == "yield" then
            return true
        end
    end
    return false
end

-- Somebody else took this car over: it is not watched and not handed back from here any more.
function Driving.forget(car: string)
    for i = #leaving, 1, -1 do
        if leaving[i].taken.car == car then
            table.remove(leaving, i)
        end
    end
end

-- Everything goes back at once.
function Driving.stop()
    for _, l in leaving do
        Driving.give_back(l.taken)
    end
    table.clear(leaving)
end

return Driving
