--!strict
-- One unit of the backup, from the moment it is sent until it is back in the traffic.
--
--   making -> en_route -> stopping -> getting_out -> walking -> on_scene -> returning -> gone
--                 \-------------\-------------\------------\------------------/
--
-- walking: only when the car could not get close, seen in game at a shop in a pedestrian area.
--
-- While somebody runs from you (State.now.stop.chase) it joins in: a car goes after a car, an officer who stands there gets
-- back in for it (on_scene -> boarding -> en_route), or runs after somebody on foot.
-- It drives to you, wherever you are by then. The orders to the driver, how an arriving car is braked, that a car which does
-- not get any closer but is within a walk counts as arrived, and lights without the siren at the scene are after Florinida FR
-- by ItsMK1 (GPL-3.0), and so are the orders for a chase. It leaves the way a car does that was let go (stop/driving).
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Driving = require("lfr/stop/driving")
local Maker = require("lfr/backup/maker")
local Roads = require("lfr/backup/roads")
local Native = require("lfr/world/native")

local Unit = {}

local CHECK_S, SIREN_S = 0.25, 1
local HURRY = 786468 -- the driving style: around the traffic, and not waiting at red lights
local FAST_MPS, SLOW_MPS = 20, 10
local STOP_RANGE_M = 4
local SLOW_M = 50 -- from where it stops
local MOVED_M, ORDER_S = 25, 3 -- so far you may go before it is sent on, and not more often than this
local DRIVING_MPS = 5 -- you, on the move
local BRAKE_S, BRAKE_MIN_M, BRAKE_MAX_M = 1.2, 6, 25
local NEAR_ME_M = 14
local CLOSER_M, STUCK_S, WALK_M, WALK_UP_M = 2, 12, 55, 5
local MAX_TRIES = 4
local STILL_STUCK_S, FAR_WALK_M = 6, 120 -- no closer after a second order: the officer walks this far
local ON_FOOT_M, THERE_M, NO_WAY_S = 25, 8, 20
local DONE_S = 3 -- you sit in your car and it is all over
local TOO_FAR_M, TOO_LONG_S = 600, 240
local STILL_MPS = 1
local OUT_S, OUT_AGAIN_S, HALT_AGAIN_S, HALT_MAX_S = 8, 3, 2.5, 15
local BESIDE_M, FOLLOW_M, HURRY_M, WALK_S = 3.5, 7, 15, 2.5
local LEFT_M, LEFT_S = 150, 10
local POST_M = 4 -- an accepted order to stand still may be ignored or interrupted
local AT_CAR_M, RETURN_S = 5, 30
local GAP_M = 15 -- behind the car they chase
local CHASE_AGAIN_S, CHASE_SLOW_MPS = 5, 2
local ROUTE_S, NO_GAIN_S, MISSING_S = 1, 30, 8
-- VISE 1.2.2 driving flags (MIT, NOTICE): default traffic minus StopAtLights.
-- Keep StopForCars, StopForPeds and ChangeLanes. No shortcut links.
local PURSUIT_TRAFFIC = 0x00104003
local BOARD_S, BOARD_AGAIN_S, READBACK_S = 12, 4, 1.5
local RUN, RUN_S = 3.0, 1.5

type Pursuit = {
    who: string, car: string, mode: string, time: number, order: number, route: number, log: number,
    best: number, stuck: number, limit: number,
}

export type Unit = {
    agency: Types.Agency,
    step: string,
    time: number, -- in this step
    check: number,
    maker: Maker.Maker?,
    begin: (() -> Maker.Maker)?,
    taken: Driving.Taken?, -- car and officer, once it is on the road
    place: number, -- how many others stop before it
    goal: Roads.Spot?,
    anchor: { x: number, y: number }, -- where you were when the goal was chosen
    since_order: number,
    slow: boolean,
    best: number, -- the closest it got to the goal
    stuck: number,
    tries: number,
    siren: number, -- until it is looked at again
    loud: boolean,
    task: number,
    change_at: number?, -- when entering or leaving the patrol car began
    forced: boolean, -- at most one fallback, then read it back
    looks_at: string?,
    away: number,
    pursuit: Pursuit?,
    unread: number, -- no verified target or speed
    busy: boolean, -- there was a stop, an arrest or a call while it was here or on its way
    done: number,
    post: { x: number, y: number, z: number }?, -- where the officer was asked to wait
    waits: boolean, -- the officer finds no way to you on foot
}

-- Is there anything the officer is here for?
local function business(): boolean
    local s = State.now
    return s.stop.driver ~= nil or s.custody.on or s.call.stage == "en_route" or s.call.stage == "on_scene"
end

function Unit.new(agency: Types.Agency, choice: Types.Choice, officer: string, place: number): Unit
    return { agency = agency, step = "making", time = 0, check = 0, maker = nil, taken = nil, place = place,
        begin = function() return Maker.new(choice, officer) end,
        goal = nil, anchor = { x = 0, y = 0 }, since_order = math.huge, slow = false, best = math.huge, stuck = 0, tries = 0, siren = 0,
        loud = true, task = 0, unread = 0, change_at = nil, forced = false, looks_at = nil, away = 0, pursuit = nil,
        busy = business(), done = 0, waits = false, post = nil }
end

local function go(u: Unit, step: string)
    Log.info(string.format("backup: %s %s after %.0f s", u.agency.short, step, u.time))
    u.step, u.time, u.task = step, 0, 0
    u.change_at, u.forced = nil, false
end

local function distance(a: string, b: string): number?
    local x, y, z = Native.position(a)
    local p, q, r = Native.position(b)
    if x == nil or y == nil or z == nil or p == nil or q == nil or r == nil then
        return nil
    end
    local d = math.sqrt((x - p) ^ 2 + (y - q) ^ 2 + (z - r) ^ 2)
    return if d < math.huge then d else nil
end

-- Count only continuous confirmed separation. A failed coordinate read is not a drive-off.
local function drove_off(u: Unit, far: number?, dt: number): boolean
    if far == nil then
        Log.once("backup.position", "backup: no distance reading, reset the drive-off timer")
    end
    u.away = if far ~= nil and far > LEFT_M then u.away + dt else 0
    if u.away < LEFT_S then return false end
    Log.info(string.format("backup: %s leaving %s after %.1f s beyond %d m", u.agency.short, u.step, u.away, LEFT_M))
    return true
end

-- Light bar and siren as the game's own police use them.
local function signal(car: string, on: boolean, loud: boolean)
    Native.call("VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS", "h,b->", car, not on or not loud)
    Native.call("VEHICLE::_SET_VEHICLE_AI_CAN_USE_SIREN", "h,b->", car, on)
    Native.call("VEHICLE::_SET_VEHICLE_SPECIAL_LIGHTS", "h,b->", car, on)
end

Unit.signal = signal

local function keep_signal(u: Unit, car: string, dt: number)
    u.siren -= dt
    if u.siren > 0 then
        return
    end
    u.siren = SIREN_S
    local ok, lit = Native.call("VEHICLE::IS_VEHICLE_SIREN_ON", "h->b", car)
    if not ok or lit ~= true then
        signal(car, true, u.loud)
    end
end

-- How fast you drive, 0 on foot.
local function my_speed(me: string): number
    local mine = Native.vehicle(me)
    return if mine ~= nil then Driving.speed(mine) else 0
end

local function order(u: Unit, t: Driving.Taken, goal: Roads.Spot)
    u.since_order = 0
    Native.call("VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT", "h->", t.car)
    Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", t.car, true, true, false)
    Native.call("TASK::TASK_VEHICLE_DRIVE_TO_COORD", "h,h,v3,f32,i32,u64,i32,f32,f32->", t.driver, t.car, goal.x, goal.y, goal.z,
        if u.slow then SLOW_MPS else FAST_MPS, 1, 0, HURRY, STOP_RANGE_M, 0.0)
end

-- Where to, now. While you drive it is simply sent after you.
local function choose_goal(u: Unit, t: Driving.Taken, me: string, mine: number)
    local x, y, z = Native.position(me)
    if x == nil or y == nil or z == nil then
        return
    end
    local goal: Roads.Spot? = Roads.scene(x, y, z, if mine < DRIVING_MPS then State.now.kit.car else nil, u.place)
    if mine < DRIVING_MPS then
        if goal ~= nil then goal = Roads.reserve(t.car, goal, false) end
    else
        Roads.release(t.car)
        if goal == nil then goal = { x = x, y = y, z = z, heading = 0 } end
    end
    if goal == nil then
        -- Wait for a free curb instead of converging on the player.
        Roads.release(t.car)
        u.goal, u.since_order = nil, 0
        return
    end
    u.goal, u.anchor = goal, { x = x, y = y }
    u.slow, u.best, u.stuck = false, math.huge, 0
    order(u, t, goal)
end

-- Follow the driver in their current car. An accepted chase task can
-- still drive away or fall behind a moving target. Use actual separation
-- to decide when to follow the fleeing car's road for a short stretch.
local function report(u: Unit, p: Pursuit, reason: string, left: number, speed: number, pace: number)
    Log.info(string.format("backup: pursuit slot %d %s after %.1fs gap %.0fm unit %.1fm/s target %.1fm/s",
        u.place + 1, reason, p.time, left, speed, pace))
    p.log = p.time + 8
end

local function follow(t: Driving.Taken, p: Pursuit, gap: number): boolean
    Driving.handbrake(t.car, false)
    Native.call("VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT", "h->", t.car)
    Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", t.car, true, true, false)
    Native.call("PED::SET_DRIVER_ABILITY", "h,f32->", t.driver, 1.0)
    local ok = Native.call("TASK::TASK_VEHICLE_CHASE", "h,h,i32->", t.driver, p.who, 0)
    if ok then
        Native.call("TASK::SET_TASK_VEHICLE_CHASE_IDEAL_PURSUIT_DISTANCE", "h,f32->", t.driver, gap)
    end
    p.mode, p.order, p.route = if ok then "follow" else "refused", p.time, 0
    return ok
end

-- A fresh road point behind the fleeing car. Don't cut across a corner
-- or aim at the freeway overhead. The navigation task steers the car.
local function intercept(p: Pursuit, t: Driving.Taken, gap: number, extra: number, pace: number): string
    local x, y, z = Native.position(p.car)
    local read, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", p.car)
    if x == nil or y == nil or z == nil or not read or type(fx) ~= "number" or type(fy) ~= "number"
        or not (math.abs(fx * fx + fy * fy - 1) < 0.1) then return "no heading" end
    local back = math.max(gap * 0.55, gap - math.max(0, extra - 25) * 0.25)
    local bx, by = x - fx * back, y - fy * back
    local at = Roads.closest(bx, by, z)
    if at == nil or not ((at.x - bx)^2 + (at.y - by)^2 <= 8^2 and math.abs(at.z - z) <= 3
        and math.abs(-math.sin(at.heading) * fx + math.cos(at.heading) * fy) >= 0.8) then return "no road" end
    -- Don't let a moving unit repeatedly brake for a stale coordinate.
    -- Ease off near the assigned gap when the chase task itself is refused.
    local speed = math.min(p.limit, math.max(FAST_MPS, pace + math.clamp(extra * 0.18, 4, 14)))
    if extra < 35 then speed = math.min(speed, math.max(5, pace) + math.max(0, extra) * 0.2) end
    local ok = Native.call("TASK::TASK_VEHICLE_DRIVE_TO_COORD", "h,h,v3,f32,i32,u64,i32,f32,f32->",
        t.driver, t.car, at.x, at.y, at.z, speed, 1, 0, PURSUIT_TRAFFIC, STOP_RANGE_M, 0.0)
    return if ok then "catch-up" else "route refused"
end

local function unread(u: Unit, dt: number, reason: string): (boolean, string?)
    u.unread += dt
    if u.unread < MISSING_S then return true, nil end
    Log.info(string.format("backup: pursuit slot %d blocked after %.1fs without %s", u.place + 1, u.unread, reason))
    return true, "blocked"
end

local function chase(u: Unit, t: Driving.Taken, dt: number): (boolean, string?)
    local who = State.now.stop.driver
    if State.now.stop.chase ~= "vehicle" or who == nil then
        u.unread = 0
        if u.pursuit ~= nil then
            u.pursuit, u.goal, u.time, u.since_order, u.tries = nil, nil, 0, math.huge, 0
        end
        return false, nil
    end
    -- A transient seat read must not send a chasing officer back to a
    -- parking bay. Only route to a positively identified fleeing driver.
    local car = if Native.exists(who) and not Native.is_dead(who) then Native.vehicle(who) else nil
    if car == nil or car == t.car or not Native.exists(car) or Native.driver(car) ~= who then
        return unread(u, dt, "driver confirmation")
    end
    local left = distance(t.car, car)
    local speed, pace = Driving.measured(t.car), Driving.measured(car)
    if left == nil or speed == nil or pace == nil then
        return unread(u, dt, "speed or distance")
    end
    u.time, u.unread = 0, 0
    local current = u.pursuit
    local p: Pursuit
    if current ~= nil and current.who == who and current.car == car then
        p = current
    else
        Roads.release(t.car)
        u.goal = nil
        local ok, top = Native.call("VEHICLE::GET_VEHICLE_ESTIMATED_MAX_SPEED", "h->f32", t.car)
        local limit = if ok and type(top) == "number" and top > 0 and top < 200 then math.min(top, 44) else 38
        p = { who = who, car = car, mode = "start", time = 0, order = 0, route = 0, log = 0,
            best = left, stuck = 0, limit = limit }
        u.pursuit = p
    end
    p.time += dt
    local gap = GAP_M + 7 * u.place
    local extra = left - gap
    -- Hand back to the normal chase before the next fixed point can
    -- make a fast car brake. Keep a second, wider threshold to restart.
    local close = math.clamp(pace * ROUTE_S + 5, 24, 45)
    if extra <= close or (p.mode == "follow" and extra < close + 24) or left <= p.best - 4 then
        p.best, p.stuck = left, 0
    else
        p.best, p.stuck = math.max(p.best, left), p.stuck + dt
    end
    if p.stuck >= NO_GAIN_S then
        report(u, p, "blocked", left, speed, pace)
        return true, "blocked"
    end
    local since = p.time - p.order
    local retry = since >= CHASE_AGAIN_S
    local rejoin = p.mode == "closing" and extra <= close
    if p.mode == "start" or rejoin or (retry and (p.mode == "refused" or speed < CHASE_SLOW_MPS or p.stuck >= CHASE_AGAIN_S)) then
        local prior = p.mode
        local ok = follow(t, p, gap)
        if prior == "start" or p.time >= p.log or (prior ~= "follow" and ok and extra <= close) then
            report(u, p, if not ok then "chase refused" elseif prior == "closing" and extra <= close then "rejoined"
                else "chase requested", left, speed, pace)
        end
        if ok then return true, nil end
    end
    -- Stagger a wave. Don't keep rewriting a working chase just because
    -- the pursuing car has not yet covered the initial distance.
    local wait = 1.5 + u.place * 0.15
    if p.mode == "follow" and (extra < close + 24 or since < wait
        or (p.stuck < wait and speed >= pace + 4)) then return true, nil end
    if p.time >= p.route and extra > STOP_RANGE_M then
        p.route = p.time + ROUTE_S
        local result = intercept(p, t, gap, extra, pace)
        if p.mode == "follow" and result == "catch-up" then
            p.mode, p.order = "closing", p.time
            report(u, p, result, left, speed, pace)
        elseif p.time >= p.log then
            report(u, p, result, left, speed, pace)
        end
    end
    return true, nil
end

local function halt(u: Unit, t: Driving.Taken)
    local v = Driving.speed(t.car)
    Native.call("VEHICLE::BRING_VEHICLE_TO_HALT", "h,f32,i32,b,b->", t.car, math.clamp(v * 1.4, 4, 28), 5, false, false)
end

local function drive(u: Unit, t: Driving.Taken, me: string, dt: number): string?
    local x, y, z = Native.position(t.car)
    local mx, my, mz = Native.position(me)
    if x == nil or y == nil or z == nil or mx == nil or my == nil or mz == nil then
        if State.now.stop.chase == "vehicle" then
            local _, why = unread(u, dt, "patrol position")
            return why
        end
        return nil
    end
    local to_me = math.sqrt((x - mx) ^ 2 + (y - my) ^ 2 + (z - mz) ^ 2)
    if not (to_me < math.huge) then return nil end
    if to_me > TOO_FAR_M or u.time > TOO_LONG_S then
        return "blocked"
    end
    local pursuing, problem = chase(u, t, dt)
    if pursuing then return problem end
    local mine = my_speed(me)
    u.since_order += dt
    if (u.goal == nil and u.since_order >= 0.75) or (u.since_order >= ORDER_S and (mx - u.anchor.x) ^ 2 + (my - u.anchor.y) ^ 2 > MOVED_M ^ 2) then
        choose_goal(u, t, me, mine)
    end
    local goal = u.goal
    if goal == nil then
        return nil
    end
    local left, v = math.sqrt((x - goal.x) ^ 2 + (y - goal.y) ^ 2), Driving.speed(t.car)
    if left < u.best - CLOSER_M then
        u.best, u.stuck = left, 0
    else
        u.stuck += dt
    end
    if mine < DRIVING_MPS then
        local level = math.abs(z - mz) <= WALK_UP_M
        local braking = math.clamp(v * BRAKE_S, BRAKE_MIN_M, BRAKE_MAX_M)
        if level and (left <= braking or (u.place == 0 and to_me <= NEAR_ME_M) or (u.stuck >= STUCK_S and v < STILL_MPS and to_me <= WALK_M)) then
            halt(u, t)
            go(u, "stopping")
            return nil
        elseif level and to_me <= FAR_WALK_M and u.stuck >= (if v < STILL_MPS then STILL_STUCK_S else STUCK_S) then
            if u.tries > 0 then
                Log.info(string.format("backup: stops %.0f m from you", to_me))
                halt(u, t)
                go(u, "stopping")
                return nil
            end
            u.stuck = STUCK_S -- the second order, now
        elseif not u.slow and left <= SLOW_M then
            u.slow = true
            order(u, t, goal)
        end
    end
    if u.stuck >= STUCK_S then
        u.tries += 1
        Log.info(string.format("backup: no closer than %.0f m, order %d", u.best, u.tries))
        if u.tries > MAX_TRIES then
            return "blocked"
        end
        choose_goal(u, t, me, mine)
    end
    return nil
end

-- A timeout or a lost speed reading must never park a moving car or
-- advance an officer to the exit animation.
local function stop_car(u: Unit, t: Driving.Taken, dt: number): boolean
    local speed = Driving.measured(t.car)
    if speed ~= nil and speed < STILL_MPS then
        Driving.handbrake(t.car, true)
        Native.call("VEHICLE::SET_VEHICLE_KEEP_ENGINE_ON_WHEN_ABANDONED", "h,b->", t.car, true)
        u.loud = false
        Roads.parked(t.car)
        signal(t.car, true, false)
        go(u, "getting_out")
        return true
    elseif u.time >= HALT_MAX_S then
        Log.info(string.format("backup: %s could not confirm a stop after %.1f s, speed %s",
            u.agency.short, u.time, if speed == nil then "unknown" else string.format("%.1f m/s", speed)))
        return false
    end
    u.task += dt
    if u.task >= HALT_AGAIN_S then
        u.task = 0
        halt(u, t)
    end
    return true
end

-- true after readback, nil while waiting, false when this unit must be
-- handed back. Neither refused nor silently ignored orders reset the clock.
local function change_seat(u: Unit, t: Driving.Taken, dt: number, enter: boolean): boolean?
    local began = u.change_at or u.time
    u.change_at = began
    local elapsed = u.time - began
    local limit = if enter then BOARD_S else OUT_S
    local at = Native.seat_state(t.car, t.driver, -1)
    if at == (if enter then "seated" else "outside") then return true end
    if at == "changed" or elapsed >= limit + READBACK_S then
        Log.info(string.format("backup: %s %s stopped after %.1f s, seat %s, fallback %s",
            u.agency.short, u.step, elapsed, at, tostring(u.forced)))
        return false
    end
    if at == "unknown" or u.forced then return nil end
    local speed = Driving.measured(t.car)
    if speed == nil or speed >= STILL_MPS then return nil end
    u.task -= dt
    if elapsed >= limit then
        u.forced = true
        if enter then
            Log.info("backup: did not get in, trying the empty driver seat once")
            Native.call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", t.driver, t.car, -1)
        else
            Log.info("backup: did not get out, trying to put the driver out once")
            Native.call("PED::_WARP_PED_OUT_OF_VEHICLE", "h->", t.driver)
        end
    elseif u.task <= 0 then
        if enter then
            u.task = BOARD_AGAIN_S
            local pace = if u.step == "returning" then 1.0 else 2.0
            Native.call("TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", t.driver, t.car, BOARD_S * 1000, -1, pace, 1)
        else
            u.task = OUT_AGAIN_S
            Native.call("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", t.driver, 0, 0)
        end
    end
    return nil
end

-- True while there is somebody to run after.
local function run_after(u: Unit, t: Driving.Taken, dt: number): boolean
    local who = State.now.stop.driver
    if State.now.stop.chase ~= "foot" or who == nil or not Native.exists(who) then
        return false
    end
    u.task = math.min(u.task, RUN_S) - dt
    if u.task <= 0 then
        u.task, u.looks_at = RUN_S, nil
        Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", t.driver, who, -1, 1.0, RUN)
    end
    return true
end

-- The rest of the way on foot. "on_scene" when they are with you, "waits" once when they get no closer.
local function walk(u: Unit, t: Driving.Taken, me: string, far: number, dt: number): string?
    if far <= THERE_M then
        go(u, "on_scene")
        return "on_scene"
    end
    if far < u.best - CLOSER_M then
        u.best, u.stuck = far, 0
    else
        u.stuck += dt
    end
    u.task -= dt
    if u.task <= 0 then
        u.task = WALK_S
        Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", t.driver, me, -1, BESIDE_M + u.place * 0.55, 2.0)
    end
    if u.stuck >= NO_WAY_S and not u.waits then
        u.waits = true
        return "waits"
    end
    return nil
end

-- True when it is all over and you are back in your car. On foot you may still want them.
local function done(u: Unit, me: string, dt: number): boolean
    local active = business()
    if active then
        u.busy = true
    end
    u.done = if u.busy and not active and Native.vehicle(me) ~= nil then u.done + dt else 0
    return u.done >= DONE_S
end

-- Beside you, with an eye on whoever this is about. When you sit in your car they stay with a stopped driver, else they wait
-- at their own car and not in front of yours.
local function stand_by(u: Unit, t: Driving.Taken, me: string, far: number, dt: number)
    u.task -= dt
    if u.task > 0 then
        return
    elseif Native.vehicle(me) ~= nil then
        if State.now.stop.driver ~= nil and not State.now.custody.on then return end
        local from_car = distance(t.driver, t.car)
        if from_car ~= nil and from_car > AT_CAR_M then
            u.task, u.looks_at = WALK_S, nil
            Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", t.driver, t.car, -1, AT_CAR_M - 2, 1.0)
        end
        return
    end
    if far > FOLLOW_M or (u.looks_at == nil and far > BESIDE_M + u.place * 0.55 + 1) then
        u.task, u.looks_at = WALK_S, nil
        Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", t.driver, me, -1, BESIDE_M + u.place * 0.55, if far > HURRY_M then 2.0 else 1.0)
        return
    end
    local who = State.now.stop.driver or State.now.call.with
    local at = if who ~= nil and Native.exists(who) then who else me
    if at ~= u.looks_at then
        u.looks_at, u.task = at, WALK_S
        Native.call("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", t.driver, at, -1, 0, 0, 0)
    end
end

-- A held officer does not follow the player or take part in a chase. Cancel only their own order.
local function clear_post(u: Unit)
    local t = u.taken
    if u.post ~= nil and t ~= nil and Driving.driver_here(t) and not Native.is_dead(t.driver) and Native.vehicle(t.driver) == nil then
        Native.call("TASK::CLEAR_PED_TASKS", "h,b->", t.driver, true)
    end
    u.post = nil
end

function Unit.hold(u: Unit, hold: boolean): boolean
    local t = u.taken
    if u.step ~= "on_scene" or t == nil or Driving.lost(t) ~= "out" or Native.vehicle(t.driver) ~= nil then
        return false
    elseif (u.post ~= nil) == hold then
        return true
    end
    if hold then
        local x, y, z = Native.position(t.driver)
        if x == nil or y == nil or z == nil or not Native.call("TASK::TASK_STAND_STILL", "h,i32->", t.driver, -1) then
            return false
        end
        u.post = { x = x, y = y, z = z }
    else
        if not Native.call("TASK::CLEAR_PED_TASKS", "h,b->", t.driver, true) then return false end
        u.post = nil
    end
    -- Regroup is a fresh request. Only a current or later incident should dismiss this officer.
    u.task, u.looks_at, u.done, u.away, u.busy = 0, nil, 0, 0, business()
    return true
end

local function quiet(u: Unit)
    clear_post(u)
    local t = u.taken
    -- Revoke a pending seat task on our own officer before dismissal.
    -- Otherwise the earlier task could still put them in an occupied car.
    local getting_out = u.step == "getting_out"
    if t ~= nil and (u.change_at ~= nil or u.step == "returning")
        and Driving.driver_here(t) and not Native.is_dead(t.driver) then
        local vehicle = Native.vehicle(t.driver)
        if vehicle == nil or (getting_out and vehicle == t.car) then
            Native.call("PED::SET_PED_KEEP_TASK", "h,b->", t.driver, false)
            Native.call("TASK::CLEAR_PED_TASKS", "h,b->", t.driver, true)
        end
    end
    if t ~= nil and not t.left and Native.exists(t.car) and Native.model(t.car) == t.car_model then
        signal(t.car, false, false)
        Native.call("VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT", "h->", t.car)
        Native.call("VEHICLE::SET_VEHICLE_KEEP_ENGINE_ON_WHEN_ABANDONED", "h,b->", t.car, false)
    end
end

-- Retry only an unreadable model on a still-present handle within this tick. A missing
-- handle or a positive mismatch is final. Never search for another car or officer.
local function identity(entity: string, model: string): string
    if not Native.exists(entity) then return "missing" end
    local found = Native.model(entity)
    if found == nil then
        if not Native.exists(entity) then return "missing" end
        found = Native.model(entity)
        if found == nil then return "unknown" end
        if found == model then
            Log.once("backup.model", "backup: recovered an unreadable model on the same tick")
        end
    end
    return if found == model then "present" else "changed"
end

-- While driving, a missed seat query also needs corroboration before any new orders.
-- On foot the seat is expected to be empty. Capture the actual failed check for diagnostics.
local function lost(u: Unit, t: Driving.Taken): boolean
    local car = if t.left then "released" else identity(t.car, t.car_model)
    local officer = identity(t.driver, t.driver_model)
    local why = "gone"
    if car == "present" and officer == "present" then
        if Native.is_dead(t.driver) then
            why = "dead"
        elseif u.step == "en_route" or u.step == "stopping" then
            local driver = Native.driver(t.car)
            if driver == nil and Native.vehicle(t.driver) == t.car then
                driver = Native.driver(t.car)
                if driver == t.driver then
                    Log.once("backup.seat", "backup: recovered a missed driver seat reading on the same tick")
                end
            end
            if driver == t.driver then return false end
            why = if driver == nil then "out" else "driver changed"
        else
            return false
        end
    end
    Log.info(string.format("backup: %s lost during %s after %.1f s (%s), car %s, officer %s, held %s",
        u.agency.short, u.step, u.time, why, car, officer, tostring(u.post ~= nil)))
    return true
end

local function gone(u: Unit)
    if u.taken ~= nil then Roads.release(u.taken.car) end
    u.begin = nil
    u.taken, u.maker = nil, nil
    go(u, "gone")
end

local function abandon(u: Unit, t: Driving.Taken)
    quiet(u)
    Driving.give_back(t)
    gone(u)
end

-- Sends it away: the officer walks back to the car and drives on. More than once is no harm.
function Unit.leave(u: Unit)
    local m, t = u.maker, u.taken
    if u.step == "gone" or u.step == "returning" then
        return
    elseif t == nil then
        if m ~= nil then
            Maker.cancel(m)
        end
        gone(u)
        return
    end
    quiet(u)
    if Driving.lost(t) == "out" then
        if Native.seat_state(t.car, t.driver, -1) ~= "outside" then
            Driving.give_back(t)
            gone(u)
            return
        end
        go(u, "returning")
        Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", t.driver, t.car, -1, AT_CAR_M - 2, 1.0)
    else
        Driving.release(t)
        gone(u)
    end
end

-- Gives everything back at once: no more ticks will come.
function Unit.drop(u: Unit)
    local m, t = u.maker, u.taken
    if t ~= nil then
        quiet(u)
        if Driving.lost(t) == "out" then
            Driving.give_back(t)
        else
            Driving.release(t, true)
        end
    elseif m ~= nil then
        Maker.cancel(m)
    end
    gone(u)
end

-- Every tick. What happened, once each: "en_route" it is on the way, "on_scene" the officer stands there, "none" there is no
-- unit, "walks" the car gets no closer and the officer comes on foot, "waits" they find no way either, "lost" the officer or the car is gone, "blocked" it cannot get to you, "left" you drove off without it,
-- "done" it is over and you are back in your car. After "none" and the last four the unit is on its way out by itself. me: nil while you are dead or not there.
function Unit.tick(u: Unit, me: string?, dt: number, queued: boolean?): string?
    u.time += dt
    -- Check the incident even when another unit owns the creation queue.
    -- Pause creation through the brief gap between a pursuit and custody.
    if u.step == "making" then
        if me == nil then
            u.done = 0
            return nil
        end
        if done(u, me, dt) then
            Unit.leave(u)
            return "done"
        end
        if queued or u.done > 0 then return nil end
    end
    -- A queued slot owns no streaming requests until its turn to create a car.
    local begin = u.begin
    if u.step == "making" and me ~= nil and begin ~= nil then
        u.maker, u.begin = begin(), nil
    end
    local m, t = u.maker, u.taken
    if u.step == "gone" then
        return nil
    elseif t == nil then
        if m == nil or me == nil then
            return nil
        end
        local taken = Maker.tick(m, me, dt)
        if taken ~= nil then
            u.taken, u.maker = taken, nil
            go(u, "en_route")
            signal(taken.car, true, true)
            return "en_route"
        elseif m.step == "failed" then
            gone(u)
            return "none"
        end
        return nil
    end
    if lost(u, t) then -- every tick, before any orders
        abandon(u, t)
        return "lost"
    end
    u.check += dt
    if u.check < CHECK_S then
        return nil
    end
    dt, u.check = u.check, 0
    if u.step == "returning" then
        local from_car = distance(t.driver, t.car)
        -- Keep the seat under this unit's checks until the officer is
        -- actually driving. Dismissed units no longer occupy an active slot.
        if u.change_at ~= nil or (from_car ~= nil and from_car <= AT_CAR_M) or u.time >= RETURN_S then
            local back = change_seat(u, t, dt, true)
            if back == true then
                Driving.release(t)
                gone(u)
            elseif back == false then
                abandon(u, t)
            end
        elseif Native.seat_state(t.car, t.driver, -1) == "changed" then
            abandon(u, t)
        end
        return nil
    end
    keep_signal(u, t.car, dt)
    if me == nil then
        u.away, u.done = 0, 0
        return nil
    end
    local post = u.post
    if post ~= nil then
        -- A post survives the end of a call. The normal distance limit and cleanup still apply.
        local x, y, z = Native.position(t.driver)
        if x ~= nil and y ~= nil and z ~= nil and (x - post.x) ^ 2 + (y - post.y) ^ 2 + (z - post.z) ^ 2 > POST_M ^ 2 then
            Log.info("backup: " .. u.agency.short .. " left its post")
            clear_post(u)
            return "moved"
        end
        if drove_off(u, distance(t.driver, me), dt) then
            Unit.leave(u)
            return "left"
        end
        return nil
    end
    if done(u, me, dt) then -- also when it is still on its way
        Log.info("backup: " .. u.agency.short .. " returning after the incident ended")
        Unit.leave(u)
        return "done"
    end
    -- If the suspect pulls away during arrival, keep a confirmed driver
    -- in their car instead of completing an exit and then boarding again.
    if State.now.stop.chase == "vehicle" then
        local braking = u.step == "stopping"
        local seated = u.step == "getting_out" and Native.seat_state(t.car, t.driver, -1) == "seated"
        if braking or (seated and (u.change_at == nil or Native.call("TASK::CLEAR_PED_TASKS", "h,b->", t.driver, true))) then
            u.goal, u.pursuit, u.loud = nil, nil, true
            signal(t.car, true, true)
            go(u, "en_route")
        end
    end
    if u.step == "en_route" then
        local problem = drive(u, t, me, dt)
        if problem ~= nil then
            Unit.leave(u)
        end
        return problem
    elseif u.step == "stopping" then
        if not stop_car(u, t, dt) then
            abandon(u, t)
            return "blocked"
        end
    elseif u.step == "boarding" or u.step == "getting_out" then
        local enter = u.step == "boarding"
        local changed = change_seat(u, t, dt, enter)
        if changed == false then
            abandon(u, t)
            return "blocked"
        elseif changed == nil then
            return nil
        elseif enter then
            u.loud, u.pursuit = true, nil
            signal(t.car, true, true)
            u.goal, u.tries = nil, 0
            Driving.handbrake(t.car, false)
            go(u, "en_route")
        else
            local far = distance(t.driver, me)
            if far == nil then
                if u.time < OUT_S + READBACK_S then return nil end
                abandon(u, t)
                return "blocked"
            end
            if far > ON_FOOT_M then
                go(u, "walking")
                u.best, u.stuck = math.huge, 0
                return "walks"
            end
            go(u, "on_scene")
            return "on_scene"
        end
    elseif u.step == "walking" or u.step == "on_scene" then
        if State.now.stop.chase == "vehicle" then
            u.away = 0
            go(u, "boarding")
            return nil
        elseif run_after(u, t, dt) then
            u.away = 0
            return nil
        end
        local far = distance(t.driver, me)
        if drove_off(u, far, dt) then
            Unit.leave(u)
            return "left"
        end
        if far == nil then return nil end
        if u.step == "walking" then
            return walk(u, t, me, far, dt)
        end
        stand_by(u, t, me, far, dt)
    end
    return nil
end

-- The officer on foot, who can hold somebody.
function Unit.officer(u: Unit): string?
    return if u.taken ~= nil and u.step == "on_scene" and u.post == nil then u.taken.driver else nil
end

-- Mark the car on its way, or the officer walking the rest of the way or holding position.
function Unit.marked(u: Unit): string?
    local t = u.taken
    if t == nil then
        return nil
    elseif u.step == "walking" or u.post ~= nil then
        return t.driver
    end
    return if u.step == "en_route" or u.step == "stopping" then t.car else nil
end

return Unit
