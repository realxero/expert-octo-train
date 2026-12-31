--!strict
-- Works somebody else's car: to the side of the road, held there, and back into the traffic. For the traffic stop, and for
-- those who make way for the siren (stop/yield).
-- The method, the numbers and the game functions are from Leonida Dispatch by Fritix, where they worked in the game.
--
-- While it is ours the car and its driver are mission entities: otherwise the traffic takes the driver back or removes the
-- car. So every car taken here must go through Driving.release or Driving.give_back.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Roadside = require("lfr/stop/roadside")

local Driving = {}

local OBEY_TRAFFIC = 786603 -- the driving style
-- VISE v1.2.2, ped-flags-anims-tasks-1.0.2.1.md, driving flags. The
-- game's ordinary traffic mask stops for cars, pedestrians and lights,
-- allows changing lanes, and leaves shortcuts off.
local TRAFFIC = 0x00104083
local MISS_M = 1.0 -- maximum lateral error at the curb
local PROBE_S, SETTLE_S = 0.25, 0.35
local RETRIES = 7
local SLOW_AFTER_S, SLOW_AFTER_TRIES = 8, 3
local SLOW_MPS, SHORT_M = 4, 8
local FINAL_S, EXTRA_TRIES = 16, 3
local SLOW_SWEEPS: { Roadside.Sweep } = { "short", "wide" }
local FINAL_SWEEPS: { Roadside.Sweep } = { "between", "wide", "short" }
local NEAREST_M, FURTHEST_M = 12, 48 -- furthest full 8 m step in the local road search
local BRAKE = 4 -- m/s squared, the same comfortable braking used by stop/yield
local ARRIVED_M = 4.0
local PULL_MPS, ON_MPS = 8.0, 12.0
local DRIVE_S = 8
local LOOK_S = 0.5
local GAP_S, GAP_MIN_MPS = 3, 4.5 -- one brief reduction per search, only in moving traffic
local ROLLS_ON_S, RED_S = 40, 60 -- so long it may drive on to find a place, and wait at a red light on the way
local LATE_S, NEAR_M = 25, 6 -- who is not there in time gets so long while they come closer, or stand in traffic further off than this
local STRAIGHT = 0.995 -- cosine, from one look to the next
local STILL_MPS = 1.0
local LOCK_S = 1.5
local WAIT, FOR_GOOD = 1, -1 -- what a driver does at the wheel, and for how long. From viDuty (GPL-3.0)
local STEERING = 0x74D5E091 -- the name of that input, read by VISE
local WATCH_S = 4 -- so long the log looks at the steering after that
local ROLL_S, ROLL_TRIES, ROLLING_MPS = 2.5, 4, 2.0

-- x, y: where it was when it got the order. spot: where it is to stand.
type Pull = {
    x: number, y: number, fx: number, fy: number, spot: Roadside.Spot,
    limit: number, far: number, since: number, probe: number,
    tolerance: number, stopped: number, missing: number, held: boolean,
    inline: boolean?, -- already beside a continuous curb, no steering task
}
-- It drives on until there is a place. rolls, red: for how long already.
-- fx, fy: where it pointed at the last look. why: what was in the way then.
type Seek = {
    look: number, rolls: number, red: number, fx: number, fy: number, why: string, report: number,
    lead: Roadside.Lead?, tried_gap: boolean, easing: number, sweep: number,
}

-- How far the driver steered since they were told to wait, for the log.
type Wheel = { time: number, low: number, high: number }

export type Taken = {
    car: string,
    driver: string,
    car_model: string,
    driver_model: string,
    pull: Pull?,
    seek: Seek?,
    retries: number,
    total: number, -- since it was taken
    slow: boolean?, final: number?, -- reduced-speed search and start of the last pass
    steered: boolean, -- the driver took the order to drive to the side
    braked: boolean,
    halted: boolean?, -- LFR sent a halt command on this car
    timer: number,
    waits: boolean, -- the driver was told to do nothing
    wheel: Wheel?,
    window: boolean, -- the driver's window is down
    left: boolean, -- the car alone went back to the game: it is not ours any more
    who: string, -- whom it was taken for: "stop" or "yield"
}

-- Missing telemetry is never evidence of a stationary car.
function Driving.measured(entity: string): number?
    local ok, v = Native.call("ENTITY::GET_ENTITY_SPEED", "h->f32", entity)
    return if ok and type(v) == "number" and v >= 0 and v < math.huge then v else nil
end

function Driving.speed(car: string): number
    return Driving.measured(car) or 0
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

-- Without this they still have the order to drive, and turn the wheel of a car that stands.
local function settle(t: Taken)
    if t.waits or not driver_ok(t) or Native.driver(t.car) ~= t.driver then
        return
    end
    t.waits = Native.call("TASK::TASK_VEHICLE_TEMP_ACTION", "h,h,i32,i32->", t.driver, t.car, WAIT, FOR_GOOD)
    t.wheel = if t.waits then { time = 0, low = math.huge, high = -math.huge } else nil
    Log.info("stop: driver told to wait at the wheel: " .. tostring(t.waits))
end

-- That order has no end, so it is taken back before the next one: a driver who still waits does not drive.
local function wake(t: Taken)
    if t.waits then
        t.waits = false
        Native.call("TASK::CLEAR_PED_TASKS", "h,b->", t.driver, true)
    end
end

-- Reads the steering for the log. Only with the driver in the seat: some cars without one have no controls to read.
local function watch_wheel(t: Taken, dt: number)
    local w = t.wheel
    if w == nil then
        return
    elseif not car_ok(t) or Native.driver(t.car) ~= t.driver then
        t.wheel = nil
        return
    end
    w.time += dt
    local out = buffer.create(16)
    local ok, there = Native.call("VEHICLE::_TRY_GET_VEHICLE_CONTROL_INPUT_VALUE", "h,u64,buf->b", t.car, STEERING, out)
    if not ok or there ~= true then
        t.wheel = nil
        return
    end
    local v = buffer.readf32(out, 0)
    if w.time > 1 then -- they may still straighten it
        w.low, w.high = math.min(w.low, v), math.max(w.high, v)
    end
    if w.time >= WATCH_S then
        t.wheel = nil
        Log.info(string.format("stop: steering between %.2f and %.2f while it stands", w.low, w.high))
    end
end

-- Not SET_VEHICLE_UNDRIVEABLE: the driver would get out and walk off.
local function lock(car: string)
    Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", car, false, true, true)
    Driving.handbrake(car, true)
end

-- It stands, for good.
function Driving.lock(t: Taken)
    lock(t.car)
    settle(t)
end

-- Runs from you as fast as mps. Mission 8, its driving style and that it is given your car, or you on foot, are from Florinida
-- FR by ItsMK1 (GPL-3.0), where drivers fled like that in the game.
local ESCAPE, ESCAPE_STYLE = 8, 0x00100014

function Driving.flee(t: Taken, me: string, mps: number): boolean
    wake(t)
    t.pull, t.seek, t.braked = nil, nil, false
    Driving.handbrake(t.car, false)
    if Native.call("VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT", "h->", t.car) then t.halted = false end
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

local function halt(t: Taken, distance: number): boolean
    if Native.call("VEHICLE::BRING_VEHICLE_TO_HALT", "h,f32,i32,b,b->", t.car, distance, 5, false, false) then
        t.halted = true
        return true
    end
    return false
end

-- Releasing the handbrake alone does not withdraw a separate order to stop.
local function clear_halt(t: Taken)
    if t.halted and Native.call("VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT", "h->", t.car) then
        t.halted = false
    end
end

-- Brakes from whatever speed, within a length that fits it.
function Driving.halt(t: Taken)
    halt(t, math.clamp(Driving.speed(t.car) * 1.6, 5, 45))
end

-- A driver still rolling after a halt order can let off the accelerator.
-- Never lock the wheels or kill the engine to manufacture a surrender.
function Driving.coast(t: Taken)
    if Driving.lost(t) == nil then settle(t) end
end

-- Sends the driver to that point.
function Driving.go(t: Taken, x: number, y: number, z: number, mps: number): boolean
    wake(t)
    local p = t.pull
    if t.who == "stop" and p ~= nil then
        -- The old 2.5 m stopping radius let the task finish in the lane.
        -- Start the diagonal early enough to reach the bay at a shallow angle.
        local shift = Driving.right_of(x, y, p.x, p.y, p.fx, p.fy)
        local start = if t.slow then SHORT_M else 14
        local straight = math.clamp(shift / 0.28, start, math.max(start, p.far + 2))
        return (Native.call("TASK::TASK_VEHICLE_DRIVE_TO_COORD", "h,h,v3,f32,i32,u64,i32,f32,f32->", t.driver, t.car, x, y, z,
            mps, 0, 0, TRAFFIC, if t.slow then 0.65 else 1.0, straight))
    end
    return (Native.call("TASK::TASK_VEHICLE_DRIVE_TO_COORD", "h,h,v3,f32,i32,u64,i32,f32,f32->", t.driver, t.car, x, y, z,
        mps, 1, 0, OBEY_TRAFFIC, 2.5, 12.0))
end

local function wander(t: Taken, mps: number): boolean
    wake(t)
    local style = if t.seek ~= nil and t.who == "stop" then TRAFFIC else OBEY_TRAFFIC
    return (Native.call("TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", t.driver, t.car, mps, style, false))
end

local function plan(x: number, y: number, fx: number, fy: number, spot: Roadside.Spot, held: boolean): Pull
    local far = math.sqrt((spot.x - x) ^ 2 + (spot.y - y) ^ 2)
    local right = Driving.right_of(spot.x, spot.y, x, y, fx, fy)
    return { x = x, y = y, fx = fx, fy = fy, spot = spot, limit = math.max(DRIVE_S, far / PULL_MPS * 1.5 + 3),
        far = far, since = 0, probe = PROBE_S, stopped = 0, missing = 0,
        tolerance = math.clamp(right * 0.4, 0.4, MISS_M), held = held }
end

-- A driver already making way for our siren has a checked target and may
-- even be held there by our own handbrake. Keep that task and recheck the
-- approach straight away. A stale bay goes through the normal retry path.
function Driving.from_yield(t: Taken, x: number, y: number, fx: number, fy: number, spot: Roadside.Spot, held: boolean): Taken?
    if t.who ~= "yield" or Driving.lost(t) ~= nil then return nil end
    local p = plan(x, y, fx, fy, spot, held)
    p.probe = 0
    t.who, t.pull, t.steered = "stop", p, true
    Log.info("stop: rechecking the siren bay, brake " .. tostring(held))
    return t
end

local function pace(t: Taken): number
    return if t.slow then SLOW_MPS else PULL_MPS
end

-- A driver can be following the curb already, with no room for another
-- diagonal ahead. Brake along that edge and confirm the real resting
-- position through the same checks as an ordinary pull-over.
local function brake_alongside(t: Taken, x: number, y: number, z: number, fx: number, fy: number, speed: number): boolean
    if not (speed >= 0.5 and speed <= SLOW_MPS + 0.5) or Driving.lost(t) ~= nil then return false end
    local distance = math.max(1, speed * 0.5 + speed * speed / (2 * BRAKE))
    local bay = Roadside.along_edge(t.car, x, y, z, fx, fy, distance)
    if bay == nil or not halt(t, distance) then return false end
    local p = plan(x, y, fx, fy, bay, false)
    p.inline, p.probe, p.limit = true, 0, 4
    t.pull, t.seek, t.timer, t.braked = p, nil, 0, true
    Log.info(string.format("stop: curb brake at %.1f m/s, %.1f m ahead after %.1f s", speed, distance, t.total))
    return true
end

-- Looks for a place at the side of the road and sends the driver there. False when there is none yet, and why.
local function steer(t: Taken, speed: number?): (boolean, string)
    if speed == nil then return false, "speed unknown" end
    -- Leave a second to react before slowing down. A fast car rolls with
    -- ordinary traffic first instead of cranking toward a curb it will pass.
    local room = speed + speed * speed / (2 * BRAKE)
    local short = t.slow == true and speed <= SLOW_MPS + 0.5
    local nearest = math.max(if short then SHORT_M else NEAREST_M, speed * 2, room)
    if nearest > FURTHEST_M then return false, "slowing for the shoulder" end
    local x, y, z = Native.position(t.car)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", t.car)
    if x == nil or y == nil or z == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number" then
        return false, "not known where it is"
    end
    local k = t.seek
    local straight = k ~= nil and speed >= ROLLING_MPS and k.fx * fx + k.fy * fy >= STRAIGHT
    if k ~= nil then
        k.fx, k.fy = fx, fy
    end
    if short and brake_alongside(t, x, y, z, fx, fy, speed) then return true, "" end
    local sweep: Roadside.Sweep? = nil
    if short and k ~= nil then
        -- Keep the long approach for a wide road. The final pass starts
        -- midway between the previous probes so a small opening can be found.
        local pattern = if t.final ~= nil then FINAL_SWEEPS else SLOW_SWEEPS
        sweep = pattern[k.sweep % #pattern + 1]
        k.sweep += 1
    end
    local spot, why, lead = Roadside.look(t.car, x, y, z, fx, fy, nearest, straight, sweep)
    if spot == nil then
        if k ~= nil then k.lead = lead end
        return false, why
    end
    local right = Driving.right_of(spot.x, spot.y, x, y, fx, fy)
    t.pull = plan(x, y, fx, fy, spot, false)
    t.seek, t.timer, t.braked = nil, 0, false
    t.steered = Driving.go(t, spot.x, spot.y, spot.z, pace(t))
    Log.info(string.format("stop: bay %s, %.1f m ahead, %.1f m right, attempt %d at %.1f s, task %s",
        why, spot.ahead, right, t.retries + 1, t.total, tostring(t.steered)))
    return true, ""
end

local function final_pass(t: Taken, why: string)
    if t.final ~= nil then return end
    t.final, t.slow = t.total, true
    Log.info(string.format("stop: final shoulder search after %.1f s, %d retries, %s", t.total, t.retries, why))
end

-- Nowhere to stand here: it drives on slowly, and stops where it can.
local function seek(t: Taken, why: string)
    t.pull, t.seek = nil, { look = LOOK_S, rolls = 0, red = 0, fx = 0, fy = 0, why = why, report = 2,
        lead = nil, tried_gap = false, easing = 0, sweep = 0 }
    if t.retries >= SLOW_AFTER_TRIES then t.slow = true end
    t.steered = wander(t, pace(t))
    Log.info(string.format("stop: no place here (%s), it drives on first: %s", why, tostring(t.steered)))
end

-- Takes a car out of the traffic. It gets no order yet.
function Driving.claim(car: string, driver: string, who: string): Taken?
    local car_model, driver_model = Native.model(car), Native.model(driver)
    if car_model == nil or driver_model == nil then
        return nil
    end
    local t: Taken = { car = car, driver = driver, car_model = car_model, driver_model = driver_model, pull = nil,
        seek = nil, retries = 0, total = 0, steered = false, braked = false, timer = 0, waits = false, wheel = nil, window = false, left = false, who = who }
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", car, true, true)
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", driver, true, true)
    obey(driver, true)
    return t
end

-- A call can transfer an already claimed pedestrian into the normal custody flow.
-- left keeps every vehicle operation off the empty handle.
function Driving.on_foot(driver: string): Taken?
    local model = Native.model(driver)
    if model == nil or not Native.exists(driver) or Native.is_dead(driver) or Native.vehicle(driver) ~= nil then return nil end
    return { car = string.rep("\0", 16), driver = driver, car_model = "", driver_model = model, pull = nil,
        seek = nil, retries = 0, total = 0, steered = false, braked = false, timer = 0, waits = false,
        wheel = nil, window = false, left = true, who = "call" }
end

-- Use the same roadside checks for a traffic stop and a call car already in our care.
function Driving.approach(t: Taken): Taken?
    if Driving.lost(t) ~= nil then return nil end
    local car = t.car
    t.who = "stop"
    local v = Driving.measured(car)
    local speed = if v ~= nil then string.format("%.1f m/s", v) else "unknown speed"
    Log.info("stop: taken at " .. speed .. (if Roadside.at_red(car) then ", at a red light" else ""))
    local there, why = steer(t, v)
    if not there then
        seek(t, why)
    end
    return t
end

function Driving.take(car: string, driver: string): Taken?
    local t = Driving.claim(car, driver, "stop")
    return if t ~= nil then Driving.approach(t) else nil
end

local function in_crossing(t: Taken): boolean
    local x, y, z = Native.position(t.car)
    return x ~= nil and y ~= nil and z ~= nil and Roadside.crossing(x, y, z)
end

-- A driver keeping pace with the car ahead can have every diagonal blocked
-- for the whole street. Let the leader pull ahead. It must have actually
-- advanced between two blocked searches, not just have a speed reading.
-- Never order either car to stop or presume the next path will be clear.
local function open_gap(t: Taken, k: Seek, previous: Roadside.Lead?, speed: number?)
    local lead = k.lead
    if k.tried_gap or previous == nil or lead == nil or previous.car ~= lead.car
        or speed == nil or speed < GAP_MIN_MPS or speed > PULL_MPS + 1 then return end
    local advance = (lead.x - previous.x) * k.fx + (lead.y - previous.y) * k.fy
    if not (advance >= 1.5 and advance <= 12) or not Native.exists(lead.car) then return end
    local pace = Driving.measured(lead.car)
    if pace == nil or pace < GAP_MIN_MPS then return end
    local lower = math.clamp(math.min(speed, pace) - 3, 3, 5)
    k.tried_gap = true
    local ok = Native.call("TASK::SET_DRIVE_TASK_CRUISE_SPEED", "h,f32->", t.driver, lower)
    if ok then k.easing = GAP_S end
    Log.info(string.format("stop: opening a gap at %.1f m/s behind %.1f, cruise %.1f: %s", speed, pace, lower, tostring(ok)))
end

-- It drives on, and a place is looked for on the way. True on timeout. A traffic queue is never a parking place.
local function seeking(t: Taken, k: Seek, dt: number): boolean
    local red = Roadside.at_red(t.car)
    if red then
        k.red += dt
    else
        k.rolls += dt
    end
    if not red and not t.slow and k.rolls >= SLOW_AFTER_S then
        t.slow, k.easing = true, 0
        if not Native.call("TASK::SET_DRIVE_TASK_CRUISE_SPEED", "h,f32->", t.driver, SLOW_MPS) then
            t.steered = wander(t, SLOW_MPS)
            if not t.steered then return true end
        end
        Log.info(string.format("stop: slower shoulder search after %.1f s", t.total))
    end
    if k.rolls >= ROLLS_ON_S and t.final == nil then
        final_pass(t, k.why)
        k.look, k.sweep = 0, 0
    end
    if k.easing > 0 then
        k.easing -= dt
        if k.easing <= 0 and not Native.call("TASK::SET_DRIVE_TASK_CRUISE_SPEED", "h,f32->", t.driver, PULL_MPS) then
            t.steered = wander(t, PULL_MPS)
            if not t.steered then return true end
        end
    end
    k.look -= dt
    k.report -= dt
    if k.look <= 0 then
        k.look = LOOK_S
        local previous = k.lead
        k.lead = nil
        local speed = Driving.measured(t.car)
        local there, why = steer(t, speed)
        if there then return false end -- the new task sets its own ordinary approach speed
        if red or t.slow then k.lead = nil else open_gap(t, k, previous, speed) end
        if k.report <= 0 and why ~= k.why then
            k.why, k.report = why, 2
            Log.info(string.format("stop: still seeking after %.1f s, %s", t.total, why))
        end
    end
    local final = t.final
    return k.red >= RED_S or (final ~= nil and t.total - final >= FINAL_S)
end

-- Drives on because there is nowhere to stand, for a while now?
function Driving.seeks(t: Taken): boolean
    return t.seek ~= nil and t.total > 3
end

-- Not there in time, but it comes closer or stands in the traffic: it gets longer.
local function on_the_way(t: Taken, p: Pull, x: number, y: number, v: number, dt: number): boolean
    local far = math.sqrt((p.spot.x - x) ^ 2 + (p.spot.y - y) ^ 2)
    p.since += dt
    if far <= p.far - 1 then
        p.far, p.since = far, 0
    elseif v < STILL_MPS then
        p.since = 0
    end
    return t.timer < p.limit or (t.timer < LATE_S and (if v < STILL_MPS then far > NEAR_M else p.since < 2))
end

-- Replace an unsafe target with ordinary low-speed traffic AI before looking again.
local function reconsider(t: Taken, why: string): string?
    t.retries += 1
    if t.retries >= RETRIES then final_pass(t, why) end
    local final = t.final
    if t.retries > RETRIES + EXTRA_TRIES or (final ~= nil and t.total - final >= FINAL_S) then
        Log.info(string.format("stop: releasing after %d retries in %.1f s, %s", t.retries, t.total, why))
        return "failed"
    end
    clear_halt(t)
    Driving.handbrake(t.car, false)
    seek(t, why)
    return if t.steered then nil else "failed"
end

function Driving.pull_over(t: Taken, dt: number): string?
    t.timer += dt
    t.total += dt
    if not t.steered or t.total > RED_S + ROLLS_ON_S + FINAL_S then return "failed" end
    local k, p = t.seek, t.pull
    if k ~= nil then
        if seeking(t, k, dt) then
            Log.info(string.format("stop: no shoulder in %.1f s, last reason %s", t.total, k.why))
            return "failed"
        end
        return nil
    end
    local x, y, z = Native.position(t.car)
    if p == nil or x == nil or y == nil or z == nil then return "failed" end
    local v = Driving.measured(t.car)
    if v == nil then
        p.missing += dt
        p.stopped = 0
        if p.missing >= 1 then return reconsider(t, "speed unknown") end
        return nil
    end
    p.missing = 0
    local s = p.spot
    local left = (s.x - x) * s.fx + (s.y - y) * s.fy
    local sideways = math.abs(Driving.right_of(s.x, s.y, x, y, s.fx, s.fy))
    if v > PULL_MPS and left + ARRIVED_M < v * v / (2 * BRAKE) then
        return reconsider(t, string.format("too fast for bay, %.1f m/s, %.1f m left", v, left))
    end
    local near = math.abs(left) <= ARRIVED_M or (p.inline == true and left > 0 and left <= s.ahead + 0.15)
    if p.held and (not near or sideways > p.tolerance or v > STILL_MPS or (t.timer >= 1 and v >= 0.5)
        or math.abs(z - s.z) > 2) then
        return reconsider(t, "displaced from the siren bay")
    end
    p.stopped = if near and v < 0.5 then p.stopped + dt else 0
    p.probe -= dt
    local coasting = not t.braked and left <= 0.55 and left >= -1 and sideways <= math.min(0.55, p.tolerance)
        and v > STILL_MPS and v <= 4.5 and math.abs(z - s.z) <= 2
    if p.probe <= 0 or p.stopped >= SETTLE_S or coasting then
        -- The braking path is short. Recheck it at 10 Hz even if the
        -- original target and the current position are almost identical.
        p.probe = if p.inline then 0.1 else PROBE_S
        local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", t.car)
        if not ok or type(fx) ~= "number" or type(fy) ~= "number" then
            return reconsider(t, "heading unknown")
        end
        local alignment = fx * s.fx + fy * s.fy
        if not (alignment >= (if p.held then 0.96 else 0.88)) or left < -ARRIVED_M
            or (sideways > p.tolerance and sideways > left * 0.45) then
            return reconsider(t, string.format("missed approach, %.1f ahead and %.1f across", left, sideways))
        end
        local blocked = Roadside.recheck(t.car, x, y, z, s, fx, fy, near)
        if blocked ~= nil then return reconsider(t, blocked) end
        if near and (in_crossing(t) or Roadside.at_red(t.car)) then
            return reconsider(t, "at a junction")
        end
        if (p.held or p.stopped >= SETTLE_S) and not Roadside.supported(t.car, x, y, s.z, fx, fy) then
            return reconsider(t, "wheels off the shoulder")
        end
        if p.inline and (alignment < 0.985 or Roadside.along_edge(t.car, x, y, z, fx, fy, math.max(left, 0)) == nil) then
            return reconsider(t, "curb changed during brake")
        end
        if p.stopped >= SETTLE_S then
            if sideways > p.tolerance or alignment < 0.96 or math.abs(z - s.z) > 2 then
                return reconsider(t, "not parallel at the shoulder")
            end
            Log.info(string.format("stop: parked after %.1f s, %.1f m off, %d retries", t.total, sideways, t.retries))
            Driving.lock(t)
            if t.slow then Log.info(if p.inline then "stop: recovery parked by curb brake" else "stop: recovery parked in bay") end
            t.seek, t.timer = nil, 0
            return "parked"
        end
        -- Usually the task slows itself. If the car is rolling past the
        -- goal already parallel to the curb, help it stop there. Confirm
        -- the measured stop on subsequent ticks before locking the car.
        if coasting and alignment >= 0.98 then
            t.braked = true
            halt(t, math.clamp(v * 0.5, 1, 2))
            Log.info(string.format("stop: shoulder coast %.1f m/s, brake %s", v, tostring(t.halted == true)))
        end
        if p.stopped == 0 and not p.held and not t.halted then
            Native.call("TASK::SET_DRIVE_TASK_CRUISE_SPEED", "h,f32->", t.driver,
                math.clamp(math.sqrt(6 * math.max(0, left - 1)), 1.5, pace(t)))
        end
    end
    -- A driver delayed by traffic may already be past the approach timer.
    -- Let a measured stop finish the brief standstill check before retrying.
    if p.stopped == 0 and not on_the_way(t, p, x, y, v, dt) then
        return reconsider(t, "no progress to the shoulder")
    end
    return nil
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
    watch_wheel(t, dt)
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
    clear_halt(t)
    obey(t.driver, false)
    Driving.handbrake(t.car, false)
    Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", t.car, true, true, false)
    wander(t, ON_MPS)
    Native.call("PED::SET_PED_KEEP_TASK", "h,b->", t.driver, true)
end

-- Both belong to the game again, now. Only what is still what we took is touched.
function Driving.give_back(t: Taken)
    if car_ok(t) then
        clear_halt(t)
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
        clear_halt(t)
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
            -- A refused reading cannot justify repeating an order on a moving car.
            local v = if lost then nil else Driving.measured(l.taken.car)
            if v == nil or v >= ROLLING_MPS or l.tries >= ROLL_TRIES then
                local reading = if v == nil then "speed unknown" else string.format("%.1f m/s", v)
                Log.info(string.format("%s: car handed back, %s after %d more tries", l.taken.who, reading, l.tries))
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
