--!strict
-- A driver who runs or resists. Whether, when and for how long is decided in lfr/pursuit as the stop begins, with the numbers in
-- content/pursuits.json. This part tells it what happens in the game and lets the driver do what it decides. The stop
-- (stop/stop) owns the driver and says what follows for you.
--
-- Fleeing in a car and on foot, and when to order it once more, are after Florinida FR by ItsMK1 (GPL-3.0). What the game does
-- with each order is written to the log, in lines with "chase:".
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local Data = require("lfr/data/pursuits")
local Offenses = require("lfr/data/offenses")
local Personalities = require("lfr/data/personalities")
local Pursuit = require("lfr/pursuit/pursuit")
local Types = require("lfr/core/types")
local Native = require("lfr/world/native")
local Checks = require("lfr/stop/checks")
local Driving = require("lfr/stop/driving")
local Hands = require("lfr/stop/hands")
local Assigned = require("lfr/voice/assigned")

local t = Text.t

local Chase = {}

Chase.random = math.random :: () -> number -- the tests put theirs here
-- TEST BUILD ONLY, put back to 1 before this goes anywhere else: about 1 stop in 4 goes wrong instead of 1 in 30.
Chase.odds = 6
Chase.sure = false -- the next driver drives off as you light them up, from the page Test
Chase.clock = function(): number return State.now.clock end

local CHECK_S = 0.2
local SEE_M, SIGN_M = 250, 40
local BLIND_M = 60 -- the game does not say whether you see them: this close you do
local TOP_SHARE, TOP_MIN, TOP_MAX, TOP_USUAL = 0.75, 22, 36, 30 -- of what the car can do, in m/s
local DRIVE_AGAIN_S, RUN_AGAIN_S, HALT_AGAIN_S, OUT_AGAIN_S = 2, 3.5, 2.5, 3
local STUCK_MPS, STILL_MPS, RUNS_MPS = 2, 1, 2
local FLEE_STYLE = 18
local GRAB_M, FALLEN_M, HELP_M = 2, 4, 1.8
local AWAY_S = 2 -- the start they get: whoever breaks loose stands right next to you
local HELD_S = 0.2 -- so long you have to be that close
local GIVES_UP_S = 1 -- with the hands up, or in a car that stands
local SHOUT_S = 1 -- they had this long to hear you
local STRUGGLE_M = 5
local COAST_S = 4 -- the driver's original halt order did not slow the car
local END_LOST_S, END_INVALID_S = 7, 5
local START_S, DIRECTION_S = 3, 20
local WAYS = { "way.n", "way.ne", "way.e", "way.se", "way.s", "way.sw", "way.w", "way.nw" }

export type Chase = {
    taken: Driving.Taken,
    case: Pursuit.Case,
    wants: string?, -- a moment that is still to be told
    next: string?, -- and the one after it
    last: string, -- the state before
    action: string,
    since: number, -- the last order
    check: number,
    time: number, -- since they ran
    parked: boolean, -- they had stopped for you
    signalled: boolean, -- or saw your lights
    seen: boolean,
    afoot: number, -- how long they have been running on foot
    held: number,
    ending: string?, -- decision to stop, still waiting for the actual speed
    roll: number?, unseen: number?, unread: number?,
    direction: number, -- until you say on the radio where they go
    way: string?,
    told: boolean, -- that they run
}

local engine: Pursuit.Engine? = nil
local first = false -- the next draw decides whether they run or resist
local certain = 0 -- so many draws come out as zero: they run, and at the first moment

-- Reads the content. Without it every driver does as you say.
function Chase.start()
    local made, err = Pursuit.new(function() return Chase.clock() end, function()
        if certain > 0 then
            certain -= 1
            return 0
        end
        local by = if first then Chase.odds else 1
        first = false
        return Chase.random() / by
    end, Data, Offenses, Personalities)
    engine = made
    if made == nil then
        Log.info("chase: nobody runs: " .. tostring(err))
    end
end

-- nil: this driver does as you say.
function Chase.new(taken: Driving.Taken, person: Types.Person, checks: Checks.Checks?, fleeing: boolean?): Chase?
    local e = engine
    if e == nil or not Settings.get("runners") then
        return nil
    end
    local risk = if checks ~= nil then Checks.risk(checks) else { impaired = false, illegal_item = false }
    first = true
    if fleeing then
        certain = 2 -- a reported fleeing driver, independent of the next traffic stop
    elseif Chase.sure then
        Chase.sure, certain = false, 2
        Log.info("chase: this driver runs, asked for by the test page")
    end
    local case, err = e.begin(person.personality, { suspended_license = person.license == "license.suspended",
        impaired = risk.impaired, illegal_item = risk.illegal_item })
    first, certain = false, 0
    if case == nil then
        Log.info("chase: nothing for this driver: " .. tostring(err))
        return nil
    end
    return { taken = taken, case = case, wants = "lights", next = nil, last = "contact", action = "cooperate", since = 0, check = 0, time = 0,
        parked = false, signalled = false, seen = true, afoot = 0, held = 0, ending = nil, direction = START_S, way = nil, told = false }
end

-- "approach", "step_out", "cuffing" or "transport" begins now.
function Chase.moment(c: Chase, id: string)
    c.parked = true
    if id == "transport" and c.wants == "cuffing" then -- cuffed at once, but this is the likelier moment
        c.next = id
    else
        c.wants, c.next = id, nil
    end
end

local function at_wheel(c: Chase): boolean
    return Driving.lost(c.taken) == nil
end

-- "vehicle" or "foot" while they run.
function Chase.mode(c: Chase): string?
    if c.ending ~= nil then
        return "vehicle"
    end
    local state = c.case.status().state
    return if c.case.status().terminal then nil
        elseif string.sub(state, 1, 8) == "vehicle_" then "vehicle"
        elseif string.sub(state, 1, 5) == "foot_" then "foot" else nil
end

-- What you say, what they say and what goes over the radio.
function Chase.say(c: Chase, situation: string, title: string, driver: boolean, binding: Assigned.Binding?, record: string?)
    local parts = {}
    local mine = c.case.line("officer", situation)
    local theirs = if driver then c.case.line("driver", situation) else nil
    if mine ~= nil then
        table.insert(parts, t("talk.you", { line = mine.text_en }))
    end
    if theirs ~= nil then
        table.insert(parts, t("talk.driver", { line = theirs.text_en }))
    end
    if #parts > 0 then
        Events.emit("speech", { title = title, body = table.concat(parts, "\n"), binding = binding, voice_record = record })
    end
end

function Chase.radio(c: Chase, situation: string)
    local line = c.case.line("radio", situation, { direction = if c.way ~= nil then t(c.way) else nil })
    if line ~= nil then
        Events.emit("speech", { title = t("call.radio"), body = t("talk.you", { line = line.text_en }) })
    end
end

local function speed(entity: string): number
    return Driving.speed(entity)
end

-- A nearby target can keep the encounter alive when sight cannot be checked. That alone is no evidence.
local function sees(me: string, them: string, far: number): (boolean, boolean)
    if far > SEE_M then
        return false, false
    end
    local mine = Native.vehicle(me) or me
    local ok, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", mine, them, true, false)
    if not ok then
        return far <= BLIND_M, false
    end
    return clear == true, clear == true
end

-- 0 whole, 1 a wreck. VISE's notes have the engine's health from 0 to 1; any other number says nothing.
local function damage(car: string): number
    local ok, drives = Native.call("VEHICLE::IS_VEHICLE_DRIVEABLE", "h,b,b->b", car, false, false)
    if ok and drives == false then
        return 1
    end
    local ok_r, rolled = Native.call("ENTITY::IS_ENTITY_UPSIDEDOWN", "h->b", car)
    if ok_r and rolled == true and speed(car) < STUCK_MPS then
        return 1
    end
    local ok_h, health = Native.call("VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "h->f32", car)
    return if ok_h and type(health) == "number" and health >= 0 and health <= 1 then math.min(0.99, 1 - health) else 0
end

local function between(a: string, b: string): number?
    local x, y, z = Native.position(a)
    local u, v, w = Native.position(b)
    if x == nil or y == nil or z == nil or u == nil or v == nil or w == nil then
        return nil
    end
    return math.sqrt((x - u) ^ 2 + (y - v) ^ 2 + (z - w) ^ 2)
end

-- On foot: you are right behind them, they fell, or an officer of the backup has them.
local function grabbed(c: Chase, me: string, far: number): boolean
    local ped = c.taken.driver
    for _, officer in State.now.backup.officers do
        if Native.exists(officer) and (between(officer, ped) or math.huge) <= HELP_M then
            return true
        end
    end
    if Native.vehicle(me) ~= nil then
        return false
    elseif far <= GRAB_M then
        return true
    end
    local ok, fallen = Native.call("PED::IS_PED_RAGDOLL", "h->b", ped)
    return far <= FALLEN_M and ok and fallen == true
end

local function sense(c: Chase, me: string, dt: number): Pursuit.Frame?
    local ped, car = c.taken.driver, c.taken.car
    local far = between(me, ped)
    if far == nil then
        return nil
    end
    local driving = at_wheel(c)
    local body = if driving then car else ped
    local v = Driving.measured(body)
    if v == nil then return nil end
    local lights = State.now.lights
    c.signalled = c.signalled or lights.flashing or lights.siren
    local visible, observed = sees(me, body, far)
    c.seen = visible
    local state = c.case.status()
    local on_foot = not driving and string.sub(state.state, 1, 5) == "foot_"
    c.afoot = if on_foot then c.afoot + dt else 0
    c.held = if c.afoot >= AWAY_S and Native.vehicle(ped) == nil and grabbed(c, me, far) then c.held + dt else 0
    local moves = observed and v > RUNS_MPS
    local knows = c.parked or c.signalled
    return {
        distance = far, driver_speed = v, officer_speed = speed(Native.vehicle(me) or me), visible = c.seen,
        damage = if driving then damage(car) else 0, in_vehicle = driving or Native.vehicle(ped) == car, -- the game may not name the driver for a moment
        driver_confirmed = driving,
        caught = c.held > HELD_S,
        surrendered = not (driving and string.sub(state.state, 1, 5) == "foot_") and c.seen and state.action == "surrender" and c.action == "surrender" and c.since >= GIVES_UP_S and v < STILL_MPS,
        flight_observed = driving and moves,
        obstruction_observed = if on_foot then moves and c.afoot >= SHOUT_S
            else observed and far <= STRUGGLE_M and state.resistance ~= nil and state.resistance ~= "refusing_exit",
        lawful_order = true, aware = knows, vehicle_eluding_context = knows, lawful_duty = State.now.duty.on,
        identity_confirmed = observed, -- it is still the one you stopped, see Driving.lost
    }
end

local function top(car: string, risky: boolean): number
    local ok, v = Native.call("VEHICLE::GET_VEHICLE_ESTIMATED_MAX_SPEED", "h->f32", car)
    local most = if ok and type(v) == "number" and v > 0 and v < 200 then v * TOP_SHARE else TOP_USUAL
    return math.clamp(most, TOP_MIN, TOP_MAX) * (if risky then 1.15 else 1)
end

local function stand(ped: string)
    Native.call("TASK::CLEAR_PED_TASKS", "h,b->", ped, true)
    Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, -1)
end

local function leave_car(ped: string)
    Native.call("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", ped, 0, 0)
end

-- Lets the driver do it. new: it is another action than before.
local function act(c: Chase, me: string, action: string, new: boolean)
    local taken = c.taken
    local ped, car = taken.driver, taken.car
    local driving = at_wheel(c)
    local v = speed(if driving then car else ped)
    if action == "drive_off" or action == "take_risks" then
        if driving and (new or (c.since >= DRIVE_AGAIN_S and v < STUCK_MPS)) then
            c.since = 0
            local mps = top(car, action == "take_risks")
            local ok = Driving.flee(taken, me, mps)
            Log.info(string.format("chase: %s at up to %.0f m/s, from %.1f m/s: %s", action, mps, v, tostring(ok)))
        end
    elseif action == "slow_down" or action == "stop" or action == "slow_to_exit" or (action == "surrender" and driving) then
        if new or (c.since >= HALT_AGAIN_S and v >= STILL_MPS) then
            c.since = 0
            Driving.halt(taken)
        elseif action == "surrender" and v < STILL_MPS then
            Driving.lock(taken)
        end
    elseif action == "exit_vehicle" then
        if driving and (new or c.since >= OUT_AGAIN_S) then
            c.since = 0
            Driving.handbrake(car, true)
            leave_car(ped)
        end
    elseif action == "run" or action == "tire" then
        if new and action == "run" or (c.since >= RUN_AGAIN_S and v < RUNS_MPS) then
            c.since = 0
            Native.call("PED::SET_PED_KEEP_TASK", "h,b->", ped, true)
            local ok = Native.call("TASK::TASK_FLEE_PED", "h,h,i32,u64->", ped, me, FLEE_STYLE, "0x0000000000000000")
            Log.info(string.format("chase: runs, from %.1f m/s: %s", v, tostring(ok)))
        end
    elseif action == "hide" or action == "surrender" then
        if new then
            c.since = 0
            stand(ped)
            if action == "surrender" then
                Hands.up(ped)
            end
        end
    elseif action == "refusing_exit" or action == "struggling" or action == "pulling_away" then
        if new then
            c.since = 0
            Native.call("TASK::CLEAR_PED_TASKS", "h,b->", ped, true)
            if Native.vehicle(ped) == nil then
                Native.call("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", ped, me, -1, 0, 0, 0)
            end
        end
    end
end

-- Over the radio: that they run, and then where to, whenever that changes.
local function tell_way(c: Chase, dt: number, driving: boolean)
    c.direction -= dt
    if c.direction > 0 or not c.seen then
        return
    end
    local before = c.way
    local ok, x, y = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", if at_wheel(c) then c.taken.car else c.taken.driver)
    if ok and type(x) == "number" and type(y) == "number" then
        c.way = WAYS[math.floor(math.atan2(x, y) / (math.pi / 4) + 0.5) % 8 + 1]
    end
    if not c.told then
        c.told, c.direction = true, DIRECTION_S
        Chase.radio(c, "start")
    elseif driving and c.way ~= before then
        c.direction = DIRECTION_S
        Chase.radio(c, "direction")
    end
end

local function show_signs(c: Chase, me: string)
    local far = between(me, c.taken.driver)
    for _, sign in c.case.signs(far ~= nil and far <= SIGN_M) do
        Events.emit("notice", { topic = "chase", id = "chase.sign", values = { sign = sign.text_en }, slow = true })
    end
end

local function tell_moment(c: Chase, me: string)
    local id = c.wants
    if id == nil then
        return
    end
    local _, why = c.case.advance(id, at_wheel(c))
    if why ~= "busy" then
        c.wants, c.next = c.next, nil
    end
    if why == nil then
        show_signs(c, me)
    end
end

-- A deadline is intent. Only a real stop can hand this person to custody.
-- Keep the original clock, light/siren orders, cancellation and loss of sight.
local function roll_out(c: Chase, me: string, dt: number): string?
    c.time += dt
    local t = c.taken
    local driving = at_wheel(c)
    local body = if driving then t.car else t.driver
    local far, v = between(me, t.driver), Driving.measured(body)
    if far == nil or v == nil or (not driving and Native.vehicle(t.driver) ~= nil) then
        c.unread = (c.unread or 0) + dt
        return if (c.unread or 0) >= END_INVALID_S then "away" else nil
    end
    c.unread = 0
    c.seen = sees(me, body, far)
    c.unseen = if c.seen then 0 else (c.unseen or 0) + dt
    if (c.unseen or 0) >= END_LOST_S and (far >= 90 or v < STILL_MPS) then return "away" end
    if v < STILL_MPS and c.seen then
        if not driving then stand(t.driver) end
        Log.info(string.format("chase: end %s after %.1fs at %.1f m/s wheel %s", tostring(c.ending), c.time, v, tostring(driving)))
        return c.ending
    end
    if driving then
        local elapsed = c.time - (c.roll or c.time)
        if elapsed >= COAST_S and c.since >= HALT_AGAIN_S then Driving.coast(t) end
        act(c, me, "stop", false)
        tell_way(c, dt, true)
    elseif c.since >= HALT_AGAIN_S then
        c.since = 0
        stand(t.driver)
    end
    return nil
end

-- Every tick while the driver lives. What happened, once each: "flees", "bails" out of the car and runs, "resists", "complies"
-- after that, "surrendered" and "caught": they are yours, "away": they are not.
function Chase.tick(c: Chase, me: string, dt: number): string?
    c.since += dt
    c.check += dt
    if c.check < CHECK_S then
        return nil
    end
    dt, c.check = c.check, 0
    if c.ending ~= nil then
        return roll_out(c, me, dt)
    end
    local ped = c.taken.driver
    local inside = Native.vehicle(ped)
    if Chase.mode(c) == nil and inside ~= nil and inside ~= c.taken.car then
        return nil -- in the back of your car nobody runs
    end
    tell_moment(c, me)
    if c.last == "contact" and c.case.status().state == "contact" then
        return nil
    end
    local frame = sense(c, me, dt)
    local s = c.case.tick(frame :: any) -- nil is a bad frame, which it counts
    local before, state = c.last, s.state
    c.last = state
    if s.terminal then
        local seen = frame ~= nil and frame.visible
        if s.outcome == "caught" or s.outcome == "surrendered"
            or (seen and (s.outcome == "chase_timeout" or s.outcome == "state_timeout")) then
            local how = if s.outcome == "caught" then "caught" else "surrendered"
            if frame == nil or (inside ~= nil and (not frame.driver_confirmed or frame.driver_speed >= STILL_MPS))
                or (how == "surrendered" and frame.driver_speed >= STILL_MPS) then
                c.ending, c.roll, c.since = how, c.time, 0
                if at_wheel(c) then Driving.halt(c.taken) end
                Log.info("chase: waiting for a verified stop before accepting surrender")
                return nil
            end
            Log.info("chase: " .. c.case.summary())
            Log.info(string.format("chase: end %s after %.1fs at %.1f m/s wheel %s", how, c.time, frame.driver_speed, tostring(frame.driver_confirmed)))
            if inside == nil then
                stand(ped)
            end
            return how
        end
        Log.info("chase: " .. c.case.summary())
        if frame ~= nil then
            Log.info(string.format("chase: end %s after %.1fs at %.1f m/s wheel %s", tostring(s.outcome), c.time, frame.driver_speed, tostring(frame.driver_confirmed)))
        end
        return "away"
    end
    local new = s.action ~= c.action
    c.action = s.action
    if s.action ~= "await_response" and s.action ~= "cooperate" then
        act(c, me, s.action, new)
    end
    local mode = Chase.mode(c)
    if mode ~= nil then
        c.time += dt
    end
    if state ~= before then
        Log.info(string.format("chase: %s -> %s%s", before, state, if frame == nil then "" else string.format(
            ", %.0f s in, they do %.1f m/s, %.0f m away, seen %s, damage %.2f, at the wheel %s", c.time, frame.driver_speed,
            frame.distance, tostring(frame.visible), frame.damage, tostring(frame.in_vehicle))))
        if state == "resisting" then
            return "resists"
        elseif before == "resisting" then
            return "complies"
        elseif before == "pending" and mode ~= nil then
            return "flees"
        elseif state == "vehicle_fleeing" and string.sub(before, 1, 5) == "foot_" then
            return "drives_again"
        elseif state == "foot_running" then
            return "bails"
        end
    end
    if mode ~= nil then
        tell_way(c, dt, mode == "vehicle")
    end
    return nil
end

-- They look as if they might run, and you have not tried this yet.
function Chase.can_calm(c: Chase): boolean
    if c.case.status().state ~= "pending" or #c.case.signs(true) == 0 then
        return false
    end
    for _, choice in c.case.status().choices do
        if choice.id == "talk_down" then
            return true
        end
    end
    return false
end

-- The offenses you saw.
function Chase.findings(c: Chase): { string }
    local ids = {}
    for _, f in c.case.findings() do
        table.insert(ids, f.offense_id)
    end
    return ids
end

-- why: as lfr/pursuit names it.
function Chase.close(c: Chase, why: string)
    c.wants, c.next, c.ending = nil, nil, nil
    c.case.close(why)
end

return Chase
