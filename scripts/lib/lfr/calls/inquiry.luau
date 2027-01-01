--!strict
-- Non-armed investigations. Separate the actors, inspect physical evidence,
-- and match both accounts before an arrest can be offered.
local Events = require("lfr/core/events")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local Plates = require("lfr/stop/plates")
local Cues = require("lfr/armed/cues")
local Motion = require("lfr/armed/motion")
local Performance = require("lfr/calls/performance")
local Things = require("lfr/calls/things")
local Log = require("lfr/core/log")

local Inquiry = {}
local t = Text.t
export type Visit = {
    key: string, c: Cues.Control, ped: string, other: string, set: Things.Set, harmless: boolean,
    phase: string, time: number, tries: number, waiting: number,
    one: Performance.Cue?, two: Performance.Cue?, look: Performance.Cue?,
    plate: string?, separate: boolean, account: boolean, answer: boolean, checked: boolean,
}

function Inquiry.new(key: string, c: Cues.Control, ped: string, other: string, set: Things.Set, harmless: boolean): Visit
    Cues.hint(c, "incident.start." .. key)
    local ramp = key == "boat_ramp"
    local phase = if ramp then "separate" elseif key == "store_alarm" then "interview" else "find"
    return { key = key, c = c, ped = ped, other = other, set = set, harmless = harmless,
        phase = phase, time = 0, tries = 0, waiting = 0, separate = false, checked = false, account = false, answer = false,
        one = Performance.start(ped, if ramp then "fold" else "stress", nil),
        two = Performance.start(other, if ramp then "stress" else "watch", nil) }
end

function Inquiry.stop(v: Visit)
    Performance.stop(v.one)
    Performance.stop(v.two)
    Performance.stop(v.look)
    v.one, v.two, v.look = nil, nil, nil
end

local function next_step(v: Visit, phase: string)
    Cues.hide(v.c)
    Performance.stop(v.look)
    v.look = nil
    Log.info(string.format("calls: %s %s %.1fs -> %s", v.key, v.phase, v.time, phase))
    v.phase, v.time = phase, 0
end

local function item(v: Visit): string?
    local m = v.set.made[1]
    if m == nil or not Native.same_model(m.entity, m.model) then return nil end
    return m.entity
end

function Inquiry.target(v: Visit): string?
    if v.phase == "find" or v.phase == "check" then return item(v) end
    if v.phase == "witness" or v.phase == "moving" then return v.other end
    return v.ped
end

local function separated(v: Visit): boolean
    local distance = Motion.distance(v.ped, v.other)
    return distance >= 4 and distance < 1e6 -- Motion has no usable distance when either position is missing
end

function Inquiry.proof(v: Visit): { string }
    local h = item(v)
    if h == nil or not v.checked or not v.account or not v.answer or v.harmless then return {} end
    if v.key == "boat_ramp" and (not v.separate or not separated(v)) then return {} end
    if v.key == "missing_sedan" and (v.plate == nil or Plates.of(h) ~= v.plate) then return {} end
    return { "witness", "admission" }
end

local function near(me: string, entity: string, range: number): boolean
    return Native.vehicle(me) == nil and Motion.distance(me, entity) <= range and Motion.sees(me, entity)
        and not Motion.down(me) and not Motion.shot(me)
end

local function separate(v: Visit, me: string, dt: number): string?
    if v.phase == "separate" then
        if not Cues.ask(v.c, me, "inquiry.separate", near(me, v.ped, 10) and Motion.sees(me, v.other), dt, nil) then return nil end
        Inquiry.stop(v)
        Cues.speak(v.c, nil, t("inquiry.order"))
        next_step(v, "moving")
        v.waiting, v.tries = 0, 0
    end
    if separated(v) then
        Motion.stand(v.other)
        Motion.stand(v.ped)
        v.separate = true
        next_step(v, "witness")
        return nil
    end
    v.waiting -= dt
    if v.waiting <= 0 then
        if v.tries >= 4 then
            Motion.stand(v.ped)
            Motion.stand(v.other)
            next_step(v, "separate")
            Cues.hint(v.c, "field.blocked")
            return nil
        end
        v.tries += 1
        Cues.hint(v.c, "inquiry.wait")
        local ok = if v.tries % 2 == 1 then Motion.retreat(v.other, v.ped, false) else Motion.retreat(v.ped, v.other, false)
        v.waiting = if ok then 3.6 else 0.4
    end
    return nil
end

local function inspect(v: Visit, me: string, h: string, dt: number)
    local car = v.key == "missing_sedan"
    local label = if car then "inquiry.check_plate" elseif v.key == "store_alarm" then "inquiry.check_tool" else "inquiry.check_tackle"
    local close = near(me, h, if car then 4 else 3)
    if v.phase == "find" then
        Cues.hint(v.c, label)
        if Cues.ask(v.c, me, label, close, dt, nil) then
            next_step(v, "check")
            Motion.face(me, h)
            v.look = Performance.start(me, if car then "inspect" else "kneel", 2.5)
            if car then Plates.ask(h) end
            v.waiting = 0.6
        end
        return
    end
    local cue = v.look
    if not close or (cue ~= nil and (cue.interrupted or cue.ped ~= me)) then
        next_step(v, "find")
        return
    end
    if car and Plates.of(h) == nil and v.time >= v.waiting then
        Plates.again()
        v.waiting += 0.6
    end
    if v.time < 2.2 then return end
    v.checked = true
    if car then
        v.plate = Plates.of(h)
        if v.plate ~= nil then
            Events.emit("notice", { topic = "call", id = "inquiry.plate", values = { plate = v.plate }, slow = true })
        else
            Cues.tell("inquiry.unreadable", nil)
        end
    elseif v.key == "store_alarm" then
        Cues.tell(if v.harmless then "inquiry.bucket" else "inquiry.prybar", nil)
    else
        Cues.tell("inquiry.tackle", nil)
    end
    next_step(v, if v.account then "interview" else "witness")
end

function Inquiry.tick(v: Visit, me: string, dt: number): string?
    v.time += dt
    local h = item(v)
    if h == nil then return "failed" end
    if Native.is_dead(v.other) or Motion.down(v.other) or Motion.down(v.ped) then return "medical" end
    if Native.vehicle(v.ped) ~= nil or Native.vehicle(v.other) ~= nil then return "lost" end
    Performance.tick(v.one, dt)
    Performance.tick(v.two, dt)
    Performance.tick(v.look, dt)
    if v.phase == "separate" or v.phase == "moving" then return separate(v, me, dt) end
    if v.key == "boat_ramp" and not separated(v) then
        v.separate = false
        next_step(v, "separate")
        return nil
    end
    if v.phase == "find" or v.phase == "check" then
        inspect(v, me, h, dt)
    elseif v.phase == "witness" then
        local label = "incident.ask." .. v.key
        Cues.hint(v.c, label)
        if Cues.ask(v.c, me, label, near(me, v.other, 3), dt, nil) then
            Performance.stop(v.two)
            Motion.face(v.other, me)
            local match = v.key ~= "missing_sedan" or (v.plate ~= nil and Plates.of(h) == v.plate)
            local line = if not match then "inquiry.mismatch" elseif v.harmless then "incident.clear." .. v.key else "incident.witness." .. v.key
            Cues.speak(v.c, v.other, t(line))
            v.account = match
            next_step(v, if v.key == "boat_ramp" then "find" elseif v.answer then "review" else "interview")
        end
    elseif v.phase == "interview" then
        local label = "incident.interview." .. v.key
        Cues.hint(v.c, label)
        if Cues.ask(v.c, me, label, near(me, v.ped, 3), dt, nil) then
            Performance.stop(v.one)
            Motion.face(v.ped, me)
            local line = if v.harmless then "incident.explain." .. v.key else "incident.admit." .. v.key
            Cues.speak(v.c, v.ped, t(line))
            v.answer = true
            next_step(v, if v.key == "store_alarm" then "find" else "review")
        end
    elseif v.phase == "review" then
        local supported = #Inquiry.proof(v) > 0
        local choices = if supported then { "arrest", "refer" } elseif v.harmless and v.account then { "release" } else { "refer" }
        Cues.hint(v.c, if supported then "incident.decide" else "incident.no_charge")
        local choice = Cues.ask(v.c, me, "incident.review", near(me, v.ped, 3), dt, choices)
        if choice == "arrest" and supported then return "arrest" end
        if choice == "release" then return "cleared" end
        if choice == "refer" then return "referred" end
    end
    return nil
end

return Inquiry
