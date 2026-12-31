--!strict
-- The same person and car go from a reported lane departure to an ordinary
-- traffic stop. Only things the officer saw or established at the stop count.
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Types = require("lfr/core/types")
local Native = require("lfr/world/native")
local Driving = require("lfr/stop/driving")
local Roadside = require("lfr/stop/roadside")
local Known = require("lfr/stop/known")
local Checks = require("lfr/stop/checks")
local Talk = require("lfr/stop/talk")
local CaseFile = require("lfr/stop/case_file")
local Roads = require("lfr/backup/roads")
local Motion = require("lfr/armed/motion")
local Cues = require("lfr/armed/cues")
local Work = require("lfr/services/work")
local Ground = require("lfr/calls/ground")

local Lane = {}
local t = Text.t
local CARELESS = "lfr.offense.careless_driving"
local DUI = "lfr.offense.dui"
type Pass = { x: number, y: number, fx: number, fy: number, side: number, visible: boolean }
export type Run = {
    car: string, model: string, ped: string, body: string, c: Cues.Control, who: Types.Person,
    phase: string, time: number, away: number, check: number, attempt: number, sign: number,
    seen: number, ready: boolean, drifts: number, pass: Pass?, taken: Driving.Taken?,
    medical: boolean, impaired: boolean, asked: boolean, treated: boolean, ended: boolean,
    adopted: boolean, closed: boolean, outcome: number?, contact: CaseFile.Contact?,
}
local active: Run? = nil
Lane.random = math.random :: () -> number

function Lane.new(c: Cues.Control, ped: string, body: string, car: string, model: string, who: Types.Person, witness: string): Run?
    if active ~= nil or Native.driver(car) ~= nil or not Native.call("TASK::TASK_ENTER_VEHICLE",
        "h,h,i32,i32,f32,i32->", ped, car, 12000, -1, 1.75, 1) then return nil end
    local roll = Lane.random()
    local r: Run = { c = c, car = car, model = model, ped = ped, body = body, who = who, phase = "seat", time = 0,
        away = 0, check = 0, attempt = 0, sign = 1, seen = 0, ready = false, drifts = 0,
        medical = roll < 0.28, impaired = roll >= 0.28 and roll < 0.74, asked = false, treated = false, ended = false,
        adopted = false, closed = false }
    active = r
    Cues.hint(c, "incident.start.late_night_swerve")
    Cues.speak(c, witness, t("incident.witness.late_night_swerve"))
    return r
end

function Lane.pending(): Run?
    local r = active
    return if r ~= nil and r.phase == "drive" and not r.closed and not r.adopted then r else nil
end

function Lane.stop(r: Run)
    if r.closed then return end
    r.closed = true
    if active == r then active = nil end
    if r.adopted then
        if not r.ended and State.now.duty.on and State.now.stop.driver == r.ped then Cues.tell("lane.dismissed", nil) end
    elseif r.taken ~= nil then
        Driving.release(r.taken, true)
    elseif Native.exists(r.car) and Native.model(r.car) == r.model then
        Driving.handbrake(r.car, false)
    end
end

-- Try a shallow correction only on an open stretch with a clear approach.
-- If any probe fails, maintain normal traffic and make no finding.
local function offset(r: Run, taken: Driving.Taken): Pass?
    local car = r.car
    local x, y, z = Native.position(car)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", car)
    if x == nil or y == nil or z == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number"
        or fx^2 + fy^2 < 0.96 or fx^2 + fy^2 > 1.04 or Roadside.at_red(car) or Roadside.crossing(x, y, z) then return nil end
    local sign = r.sign
    local function straight(m: number): boolean
        local ax, ay = x + fx * m, y + fy * m
        local road = Roads.closest(ax, ay, z)
        if road == nil or math.abs(road.z - z) > 1.1 or Roadside.crossing(ax, ay, z)
            or math.abs(-math.sin(road.heading) * fx + math.cos(road.heading) * fy) < 0.994 then return false end
        for _, d in { -1.2, 1.2 } do
            local side = sign * 1.15 * m / 17 + d
            if not Ground.on_road(ax + fy * side, ay - fx * side, z) then return false end
        end
        return true
    end
    if not straight(6) or not straight(12) or not straight(17) then return nil end
    local px, py = x + fx * 17 + fy * sign * 1.15, y + fy * 17 - fx * sign * 1.15
    if not Roadside.clear(car, x, y, z, { x = px, y = py, z = z, fx = fx, fy = fy, ahead = 17 })
        or not Driving.go(taken, px, py, z, 8) then return nil end
    return { x = x, y = y, fx = fx, fy = fy, side = sign, visible = true }
end

local function travel(r: Run, car: Driving.Taken, seen: boolean)
    local prior = r.pass
    if prior ~= nil then
        local x, y = Native.position(r.car)
        if x ~= nil and y ~= nil then
            local dx, dy = x - prior.x, y - prior.y
            local forward, side = dx * prior.fx + dy * prior.fy, dx * prior.fy - dy * prior.fx
            if prior.visible and seen and forward >= 7 and forward <= 22 and side * prior.side >= 0.8 and math.abs(side) <= 2.8 then
                r.drifts += 1
                r.sign = -prior.side
                Log.info(string.format("calls: lane deviation %d measured %.2f m in %.1f m", r.drifts, side, forward))
                if r.drifts == 2 then Cues.tell("lane.drift", nil) end
            end
        end
        r.pass = nil
    end
    if seen and r.drifts < 2 and r.attempt < 6 then
        r.attempt += 1
        r.pass = offset(r, car)
    end
    if r.pass ~= nil then
        r.check = 1.7
    else
        Native.call("TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", r.ped, r.car, 8, 786603, false)
        r.check = if r.drifts >= 2 then 10 else 2.5
    end
end

function Lane.tick(r: Run, me: string, dt: number): string?
    if r.ended then return if r.outcome ~= nil then "traffic" else "unfinished" end
    if r.adopted then
        if State.now.stop.driver ~= r.ped then return "unfinished" end
        return nil
    end
    r.time += dt
    if not Native.exists(r.car) or Native.model(r.car) ~= r.model or not Native.exists(r.ped) or Native.model(r.ped) ~= r.body
        or Native.is_dead(r.ped) or Native.vehicle(me) == r.car then return "lost" end
    if r.phase == "seat" then
        local driver = Native.driver(r.car)
        if driver == r.ped then
            local taken = Driving.claim(r.car, r.ped, "call")
            if taken == nil then return "failed" end
            r.taken, r.phase, r.time = taken, "drive", 0
            Driving.handbrake(r.car, false)
            Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", r.car, true, true, false)
            Native.call("TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", r.ped, r.car, 6, 786603, false)
            Cues.hint(r.c, "incident.ask.late_night_swerve")
            return "driving"
        end
        if driver ~= nil or r.time > 13 then return "failed" end
        return nil
    end
    local car = r.taken
    if car == nil or Driving.lost(car) ~= nil then return "lost" end
    local range = Motion.distance(me, r.car)
    local mine = Native.vehicle(me)
    local visible = range <= 55 and Motion.sees(me, r.car)
    local seen = visible and mine ~= nil and Native.driver(mine) == me and Driving.speed(r.car) >= 2.5
    r.away = if range > 90 and not visible then r.away + dt else 0
    if r.away >= 10 or r.time > 180 then return "lost" end
    if not r.ready then
        r.seen = if seen then r.seen + dt else 0
        if r.seen >= 2 then
            r.ready = true
            Cues.hint(r.c, "lane.ready")
        end
    end
    if r.pass ~= nil and not seen then r.pass.visible = false end
    r.check -= dt
    if r.check <= 0 then travel(r, car, seen) end
    return nil
end

-- Called by the existing traffic-stop key, after the ordinary selection
-- cone has identified this exact car as the one ahead.
function Lane.adopt(r: Run, me: string, car: string, driver: string): (Driving.Taken?, CaseFile.Known?)
    local taken, mine = r.taken, Native.vehicle(me)
    if Lane.pending() ~= r or not r.ready or taken == nil or mine == nil or Native.driver(mine) ~= me
        or car ~= r.car or driver ~= r.ped or Driving.lost(taken) ~= nil or not Motion.sees(me, car) then
        return nil, nil
    end
    local profile = if r.impaired then "lfr.evidence.profile.alcohol_over_limit" else "lfr.evidence.profile.sober"
    local checks = Checks.new(r.who.personality, profile)
    if checks == nil or Driving.approach(taken) == nil then return nil, nil end
    local identity: CaseFile.Known = { ped = driver, model = r.body, person = r.who, checks = checks }
    Known.remember(identity)
    r.adopted = true
    r.pass = nil
    Cues.close(r.c)
    Log.info("calls: lane report transferred to the observed traffic stop")
    return taken, identity
end

function Lane.notice(r: Run, case: Talk.Case)
    if r.drifts >= 2 and not r.medical then
        if not table.find(case.found, CARELESS) then table.insert(case.found, CARELESS) end
        if case.reason == nil then case.reason = CARELESS end
        Talk.prove(case, CARELESS, "observation")
    end
end

-- A reported symptom makes this specific driver eligible for EMS. Do not
-- manufacture an injury, alter health or claim the person was treated.
function Lane.at_window(r: Run)
    if not r.medical or r.asked or r.closed or State.now.stop.driver ~= r.ped or not Native.exists(r.ped)
        or Native.model(r.ped) ~= r.body or Native.is_dead(r.ped) then return end
    r.asked = true
    State.now.stop.patient = r.ped
    Cues.speak(r.c, r.ped, t("lane.sick"))
    Cues.hint(r.c, "lane.medic")
end

function Lane.helped(ped: string, model: string)
    local r = active
    if r == nil or r.ended or r.closed or not r.adopted or not r.asked or r.treated or r.ped ~= ped or r.body ~= model
        or State.now.stop.patient ~= ped or State.now.stop.driver ~= ped or not Native.exists(ped)
        or Native.model(ped) ~= model or Work.down(ped) then return end
    r.treated = true
    State.now.stop.patient = nil
    Cues.hint(r.c, "lane.helped")
end

-- CaseFile has already written this stop and notified court. Dispatch gets
-- a reference to the same person and outcome. No second record or charge.
function Lane.complete(r: Run, case: Talk.Case, person: string?, stop: string?, completed: boolean)
    if r.ended or r.closed then return end
    r.ended = true
    if not completed or stop == nil or person == nil or not r.adopted or case.person ~= r.who then return end
    r.contact = { stop = stop, person = person }
    local tests = case.checks
    if case.booked and table.find(case.charges, DUI) and tests ~= nil and table.find(Checks.found(tests), DUI) then
        r.outcome = 2
        return
    end
    for _, ticket in case.cited do
        if ticket.id == CARELESS and r.drifts >= 2 then
            r.outcome = 3
            return
        end
    end
    r.outcome = if r.treated and not case.booked and #case.cited == 0 then 1 else 4
end

return Lane
