--!strict
-- One identified vehicle and driver throughout. The witness and their
-- original location are independent of the chase. Never recreate a lost car.
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Types = require("lfr/core/types")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local Driving = require("lfr/stop/driving")
local Plates = require("lfr/stop/plates")
local Chase = require("lfr/stop/chase")
local Cues = require("lfr/armed/cues")
local Motion = require("lfr/armed/motion")
local Kit = require("lfr/armed/kit")

local Drive = {}
local t = Text.t
export type Run = {
    k: Kit.Item, car: string, model: string, witness: string, control: Cues.Control, who: Types.Person,
    phase: string, age: number, check: number, seen: boolean, identified: boolean, heard: boolean,
    taken: Driving.Taken?, chase: Chase.Chase?, fire: boolean, time: number, plate: string?, last: string?,
}

local function phase(r: Run, next_step: string)
    Log.info(string.format("armed: car %s in %.1f s -> %s", r.phase, r.age, next_step))
    r.phase, r.age, r.check = next_step, 0, 0
end

function Drive.new(c: Cues.Control, k: Kit.Item, w: string, car: string, model: string, who: Types.Person): Run?
    if Native.driver(car) ~= nil or not Native.call("TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->",
        k.ped, car, 12000, -1, 1.8, 1) then return nil end
    Plates.ask(car)
    Cues.hint(c, "incident.start.drive_by")
    return { k = k, car = car, model = model, witness = w, who = who, control = c, phase = "seat",
        age = 0, check = 0, time = 0, seen = false, identified = false, heard = false, fire = false }
end

local function stop_fire(r: Run)
    if r.fire then
        if Kit.owns(r.k) and not Native.is_dead(r.k.ped) then
            Native.call("TASK::CLEAR_PED_TASKS", "h,b->", r.k.ped, true)
        end
        r.fire = false
    end
end

function Drive.stop(r: Run)
    stop_fire(r)
    if r.chase ~= nil then
        Chase.close(r.chase, "called_off")
        r.chase = nil
    end
    local owned = Native.exists(r.car) and Native.model(r.car) == r.model
    if owned and Native.driver(r.car) == nil then Driving.handbrake(r.car, false) end
end

local function pursue(r: Run, me: string): string?
    stop_fire(r)
    local taken = r.taken
    if taken == nil or Driving.lost(taken) ~= nil then return "lost" end
    local ch = Chase.new(taken, r.who, nil, true)
    if ch == nil then return "failed" end
    r.chase = ch
    Cues.hint(r.control, "incident.follow")
    if not Driving.flee(taken, me, 19) then Log.info("armed: getaway task refused") end
    phase(r, "pursuit")
    return "pursuit"
end

local function chase(r: Run, ch: Chase.Chase, me: string, dt: number): string?
    local result = Chase.tick(ch, me, dt)
    local mode = Chase.mode(ch)
    if mode ~= nil and r.last ~= mode then
        r.last = mode
        State.now.stop.chase = mode
        Cues.hint(r.control, if mode == "vehicle" then "incident.follow" else "incident.pursue")
    end
    if result == "away" then return "lost" end
    if result == "caught" or result == "surrendered" then
        Chase.close(ch, "stop_complete")
        r.chase = nil
        phase(r, "stop")
    end
    return nil
end

local function identify(r: Run, me: string, dt: number)
    local plate = Plates.of(r.car)
    r.check -= dt
    if plate == nil and r.check <= 0 then
        Plates.again()
        r.check = 1
    end
    if not r.heard and r.phase ~= "pursuit" and Motion.distance(me, r.witness) <= 27
        and Motion.sees(r.witness, r.k.ped) and Native.driver(r.car) == r.k.ped then
        r.heard, r.plate = true, plate
        Cues.speak(r.control, r.witness, if plate == nil then t("incident.witness.drive_by")
            else t("incident.plate", { plate = plate }))
        Motion.retreat(r.witness, r.car, false)
    end
    -- The officer must personally see the same driver. A plate alone is not enough.
    if r.heard and not r.identified and Native.driver(r.car) == r.k.ped and Motion.distance(me, r.k.ped) <= 16
        and Motion.sees(me, r.k.ped) and (r.plate == nil or plate == r.plate) then
        r.identified = true
        Cues.tell("incident.matched", nil)
    end
end

local function moving(r: Run, me: string): boolean
    return Native.driver(r.car) == r.k.ped and Driving.speed(r.car) > 1.5 and Kit.drawn(r.k)
        and Motion.clear(r.k.ped, me, r.witness)
end

function Drive.tick(r: Run, me: string, dt: number): string?
    local ped, car = r.k.ped, r.car
    r.age += dt
    r.time += dt
    if not Native.exists(car) or Native.model(car) ~= r.model or Native.vehicle(me) == car then return "lost" end
    local driver = Native.driver(car)
    if r.phase == "seat" then
        if driver == ped then
            local taken = Driving.claim(car, ped, "call")
            if taken == nil then return "failed" end
            r.taken = taken
            phase(r, "pass")
            Driving.handbrake(car, false)
            Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", car, true, true, false)
            if not Native.call("TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", ped, car, 4.0, 786603, false) then
                return "failed"
            end
        elseif driver ~= nil or r.age > 13 then return "failed" end
        return nil
    end
    if r.phase == "pursuit" then
        local ch = r.chase
        if ch == nil then return "failed" end
        if not r.identified and r.heard and driver == ped and Motion.distance(me, ped) <= 16
            and Motion.sees(me, ped) and (r.plate == nil or r.plate == Plates.of(car)) then
            r.identified = true
            Cues.tell("incident.matched", nil)
        end
        return chase(r, ch, me, dt)
    elseif r.phase == "stop" then
        if Native.vehicle(ped) == nil then return "cornered" end
        if driver ~= ped or r.age > 12 then return "lost" end
        if Driving.speed(car) < 0.8 and r.check <= r.age then
            Driving.handbrake(car, true)
            Native.call("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", ped, 0, 0)
            r.check = r.age + 4
        end
        return nil
    end
    if driver ~= ped then return "lost" end
    identify(r, me, dt)
    if Motion.shot(ped) and Motion.sees(me, ped) and Driving.speed(car) > 1.5 then r.seen = true end
    if r.phase == "pass" then
        if moving(r, me) then
            Cues.hint(r.control, "incident.window")
            if not Native.call("TASK::TASK_VEHICLE_AIM_AT_PED", "h,h->", ped, me) then return pursue(r, me) end
            r.fire = true
            phase(r, "aim")
        elseif r.age >= 5 then
            return pursue(r, me)
        end
    elseif r.phase == "aim" then
        if not moving(r, me) or r.age > 4 then return pursue(r, me) end
        if r.age >= 3 then
            local read, aiming = Native.call("PED::_IS_PED_AIMING", "h->b", ped)
            if not read or aiming ~= true or not Native.call("TASK::TASK_VEHICLE_SHOOT_AT_PED", "h,h,f32->", ped, me, 1.0) then
                return pursue(r, me)
            end
            phase(r, "burst")
        end
    elseif r.phase == "burst" and (r.age >= 1 or not moving(r, me)) then
        return pursue(r, me)
    end
    return nil
end

return Drive
