--!strict
-- The dispatch token belongs to calls/calls until a real station booking,
-- release, loss, or cancellation. Only this job owns the spawned people.
local State = require("lfr/core/state")
local Types = require("lfr/core/types")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Incidents = require("lfr/data/incidents")
local Content = require("lfr/callouts/content")
local Native = require("lfr/world/native")
local People = require("lfr/calls/people")
local Things = require("lfr/calls/things")
local Custody = require("lfr/stop/custody")
local Driving = require("lfr/stop/driving")
local Hands = require("lfr/stop/hands")
local Person = require("lfr/stop/person")
local Lookup = require("lfr/stop/lookup")
local Bank = require("lfr/armed/bank")
local Foot = require("lfr/armed/foot")
local Drive = require("lfr/armed/drive")
local Cues = require("lfr/armed/cues")
local Kit = require("lfr/armed/kit")
local Motion = require("lfr/armed/motion")
local Casework = require("lfr/armed/casework")

local Inquiry = require("lfr/calls/inquiry")
local Warrant = require("lfr/calls/warrant")
local Lane = require("lfr/calls/lane")

local Priority = {}
local shared = State.now
export type Job = {
    call: Content.Callout, def: Incidents.Definition, x: number, y: number, c: Cues.Control,
    phase: string, time: number, age: number, away: number, harmless: boolean, conflicting: boolean,
    g: People.Group?, set: Things.Set?, who: Types.Person?, kit: Kit.Item?, foot: Foot.Scene?, run: Drive.Run?,
    custody: Custody.Custody?, file: Casework.File?, visit: Inquiry.Visit?, proof: { string },
    warrant: Warrant.Check?, match: Warrant.Source?, lane: Lane.Run?,
    bank: Bank.Scene?, tagged: boolean, closed: boolean, hand: string?,
}

local function change(j: Job, next_step: string)
    Cues.hide(j.c)
    Log.info(string.format("armed: %s %s after %.1f s -> %s", j.def.key, j.phase, j.time, next_step))
    j.phase, j.time = next_step, 0
end

function Priority.new(call: Content.Callout, x: number, y: number): Job?
    local def = Incidents[call.id]
    if def == nil or #call.outcomes ~= (if def.traffic then 4 elseif def.inquiry or def.warrant then 3 else 2) then return nil end
    if not def.warrant and not Person.offense(def.offense) then return nil end
    local updates = call.outcomes[2].record_updates
    if #updates ~= 1 or updates[1].person_id ~= call.people_involved[1].id or updates[1].disposition ~= "arrest" then return nil end
    if def.warrant then
        if #updates[1].offense_ids ~= 0 then return nil end
    elseif #updates[1].offense_ids ~= 1 or updates[1].offense_ids[1] ~= def.offense then return nil end
    local harmless = if def.inquiry then math.random() < 0.45 else def.key == "shots_fired" and math.random() < 0.2
    local mixed = def.key == "knife_threat" or def.key == "atm_robbery" or def.key == "shots_fired"
    return { call = call, def = def, x = x, y = y, c = Cues.new(call.title), age = 0, time = 0, away = 0, phase = "approach",
        harmless = harmless, conflicting = mixed and not harmless and math.random() < 0.2, proof = {},
        bank = if def.key == "bank_robbery" then Bank.new() else nil, tagged = false, closed = false }
end

local function untag(j: Job)
    if not j.tagged then return end
    j.tagged = false
    shared.stop.driver, shared.stop.chase = nil, nil
    Events.emit("stop.stage", nil)
end

local function tag(j: Job, t: Driving.Taken, mode: string)
    if not j.tagged then
        j.tagged = true
        shared.stop.driver = t.driver
        Events.emit("k9.bind", { taken = t, track_only = true })
        Events.emit("stop.stage", "chase")
    end
    shared.stop.chase = mode
end

local function release_set(j: Job)
    shared.call.vehicle = nil
    if j.set ~= nil then
        Things.release(j.set)
        j.set = nil
    end
end

-- A live driver and their car go back together. A parked call car is left at
-- the roadside once the suspect is on foot. Never delete an occupied car.
local function leave_car(j: Job)
    local run = j.run
    if run == nil then return end
    Drive.stop(run)
    local t = run.taken
    if t ~= nil then
        if j.set ~= nil then table.clear(j.set.made) end
        Driving.leave_car(t)
    end
    j.run = nil
end

function Priority.stop(j: Job, immediate: boolean?)
    if j.closed then return end
    j.closed = true
    if j.bank ~= nil then Bank.stop(j.bank) end
    untag(j)
    Cues.close(j.c)
    if j.foot ~= nil then
        Foot.stop(j.foot)
        j.foot = nil
    end
    if j.lane ~= nil then
        Lane.stop(j.lane)
    end
    if j.warrant ~= nil then
        Warrant.stop(j.warrant)
        j.warrant = nil
    end
    if j.visit ~= nil then
        Inquiry.stop(j.visit)
        j.visit = nil
    end
    if j.file ~= nil then
        Casework.stop(j.file)
        j.file = nil
    end
    if j.hand ~= nil or j.kit ~= nil then Hands.drop() end
    leave_car(j)
    Kit.clear(j.kit)
    if j.custody ~= nil then
        Custody.release(j.custody, immediate)
        j.custody = nil
    end
    if j.g ~= nil then
        People.release(j.g, nil)
        j.g = nil
    end
    release_set(j)
    Lookup.hold(nil)
    Log.info(string.format("armed: %s closed at %s %.1f s", j.def.key, j.phase, j.age))
end

function Priority.moving(j: Job): boolean
    return j.custody ~= nil and Custody.moving(j.custody)
end

function Priority.treated(j: Job, ped: string, model: string)
    local v, g = j.visit, j.g
    if j.closed or v == nil or v.pause == nil or g == nil then return end
    local member = if ped == v.ped then g.list[1] elseif ped == v.other then g.list[2] else nil
    if member ~= nil and member.ped == ped and member.model == model then Inquiry.treated(v, ped) end
end

local function stage(j: Job, me: string, dt: number): string?
    local pos = Motion.point(me)
    if pos == nil then return nil end
    local range = math.sqrt((pos.x - j.x)^2 + (pos.y - j.y)^2)
    if j.g == nil then
        if range > 50 then return nil end
        local cast = People.new(j.x, j.y, { "subject", "witness" }, math.random)
        if j.def.warrant then
            local source = Warrant.source()
            j.match = source
            if source ~= nil then Warrant.assign(cast, source) end
        end
        j.g = cast
        change(j, "cast")
    end
    local g = j.g
    if g == nil then return "failed" end
    j.away = if range > 110 then j.away + dt else 0
    -- Loading is bounded. Once everything is present, waiting nearby for
    -- backup or walking in cautiously is not a failure to set up the call.
    local ready = j.phase == "load" and (j.set == nil or j.set.step == "done"
        or j.set.step == "hold" or j.set.step == "crash")
    if j.away > 25 then return "lost" end
    if j.time > 75 and (not ready or range > 60) then return "failed" end
    if People.lost(g) then return "lost" end
    local done = People.tick(g, me, dt)
    if done == "failed" then return "failed" end
    if done ~= "ready" then return nil end
    local ped, w = g.list[1].ped, g.list[2].ped
    if ped == nil or w == nil or ped == me or w == me or ped == w then return "failed" end
    if j.phase == "cast" then
        local who = Person.make(math.random, g.list[1].model)
        who.personality = j.call.people_involved[1].personality_id
        if j.match ~= nil then who = Person.again(j.match.who, nil, nil, math.random) end
        j.who = who
        local outcome = if j.harmless then 1 else 2
        j.set = Things.new(j.call.id, j.call.outcomes[outcome].id, g)
        if j.set == nil and (j.def.prop or j.harmless) then return "failed" end
        change(j, "load")
    end
    local set = j.set
    if set ~= nil then
        Things.tick(set, me, dt)
        if set.step ~= "done" then return nil end
        local m = set.made[1]
        if m == nil or not Native.same_model(m.entity, m.model) then return "failed" end
    end
    if Motion.distance(ped, me) > 30 then return nil end
    if j.def.traffic then
        if j.who == nil or set == nil then return "failed" end
        local m = set.made[1]
        j.lane = Lane.new(j.c, ped, g.list[1].model, m.entity, m.model, j.who, w)
        if j.lane == nil then return "failed" end
        shared.call.vehicle = m.entity
        change(j, "lane")
    elseif j.def.warrant then
        if j.who == nil or set == nil then return "failed" end
        local m = set.made[1]
        j.warrant = Warrant.new(j.c, j.who, j.match, g, m.entity, m.model)
        change(j, "evidence")
    elseif j.def.inquiry then
        if set == nil then return "failed" end
        if j.def.key == "missing_sedan" then shared.call.vehicle = set.made[1].entity end
        j.visit = Inquiry.new(j.def.key, j.c, ped, w, set, j.harmless)
        change(j, "evidence")
    elseif j.harmless then
        j.file = Casework.new(j.def.key, j.c, ped, w, j.set, true)
        change(j, "evidence")
    else
        j.kit = Kit.new(ped, g.list[1].model, j.def.key == "knife_threat")
        change(j, "equip")
    end
    return "arrived"
end

local function equip(j: Job, me: string, dt: number, k: Kit.Item, w: string): string?
    local ready = Kit.equip(k, dt)
    if ready == nil then return nil end
    if ready == "failed" then
        local key = j.def.key
        Log.info(string.format("armed: %s equipment %s after %.2f s", key, k.problem or "unconfirmed", k.age))
        if Kit.empty_after_refusal(k) and not Motion.shot(k.ped) and not Motion.down(k.ped) then
            local inquiry = Casework.inquiry(key, j.c, k.ped, w, j.set)
            if inquiry ~= nil then
                j.file, j.kit = inquiry, nil
                Log.info("armed: " .. key .. " property inquiry")
                change(j, "evidence")
                return nil
            end
        end
        return "failed"
    end
    if j.def.key == "drive_by" then
        local set, who = j.set, j.who
        if set == nil or who == nil then return "failed" end
        local m = set.made[1]
        if m == nil or not Native.same_model(m.entity, m.model) then return "failed" end
        j.run = Drive.new(j.c, k, w, m.entity, m.model, who)
        if j.run == nil then return "failed" end
        change(j, "drive")
    else
        j.foot = Foot.new(j.c, j.def.key, k, w, math.clamp(Driving.speed(Native.vehicle(me) or me), 0, 100))
        if j.foot == nil then return "failed" end
        change(j, "confront")
    end
    return nil
end

local function secure(j: Job, k: Kit.Item, w: string?)
    local f = Casework.new(j.def.key, j.c, k.ped, w, j.set, false)
    f.conflicting = j.conflicting
    local foot, run = j.foot, j.run
    if foot ~= nil then
        f.shot, f.threat, f.separated = foot.saw_shot, foot.saw_threat, foot.released
        Foot.stop(foot)
        j.foot = nil
    elseif run ~= nil then
        f.shot, f.statement, f.identified = run.seen, run.heard, run.identified
        leave_car(j)
        release_set(j)
        f.set = nil
    end
    untag(j)
    j.file = f
    Motion.stand(k.ped)
    Hands.up(k.ped)
    j.hand = k.ped
    change(j, "evidence")
end

local function examine(j: Job, me: string, dt: number): string?
    local f, v, g, who = j.file, j.visit, j.g, j.who
    if g == nil or who == nil then return "failed" end
    local proof: { string }
    local ped: string
    local check = j.warrant
    if check ~= nil then
        local result = Warrant.tick(check, me, dt)
        if result ~= "arrest" then return result end
        if not Warrant.confirmed(check) then return "failed" end
        proof, ped = { "record" }, check.ped
    elseif v ~= nil then
        local result = Inquiry.tick(v, me, dt)
        if result ~= "arrest" then return result end
        proof, ped = Inquiry.proof(v), v.ped
        Inquiry.stop(v)
        j.visit = nil
    elseif f ~= nil then
        local result = Casework.tick(f, me, dt)
        if result ~= "arrest" then return result end
        if not (j.kit and j.kit.gone) then return "failed" end
        proof, ped = Casework.proof(f), f.ped
        Casework.stop(f)
        j.file = nil
    else
        return "failed"
    end
    local taken = Driving.on_foot(ped)
    if #proof == 0 or taken == nil or shared.custody.on then return "failed" end
    j.proof = proof
    Cues.close(j.c)
    Hands.drop()
    j.hand = nil
    -- Transfer the subject exactly once. Only the witness goes home here.
    g.list[1].ped = nil
    People.release(g, nil)
    j.g = nil
    release_set(j)
    Lookup.hold(who)
    shared.stop.driver = taken.driver
    j.tagged = true
    local charges: { string } = if j.def.warrant then {} else { j.def.offense }
    j.custody = Custody.begin(taken, who.name, charges, nil, nil)
    Events.emit("stop.stage", "arrest")
    change(j, "custody")
    return nil
end

local function transport(j: Job, c: Custody.Custody, me: string, dt: number): string?
    if Custody.lost(c) then return "lost" end
    if j.warrant ~= nil and not Warrant.confirmed(j.warrant) then return "revoked" end
    local range = Motion.distance(me, c.taken.driver)
    j.away = if range > 90 then j.away + dt else 0
    if j.away > 15 and not Custody.moving(c) then return "lost" end
    local result = Custody.tick(c, me, range, dt)
    if result == "aboard" then
        Events.emit("stop.stage", "transport")
    elseif result == "booked" then
        return "booked"
    elseif result == "stuck" then return "failed" end
    return nil
end

function Priority.tick(j: Job, me: string, dt: number): string?
    if j.closed then return nil end
    j.time += dt
    j.age += dt
    if j.bank ~= nil then
        local cast = j.g
        if j.custody ~= nil then
            Bank.stop(j.bank)
            j.bank = nil
        else
            Bank.tick(j.bank, me, j.x, j.y, if cast then cast.list[1].ped else nil, if cast then cast.list[2].ped else nil,
                dt, if cast then cast.list[1].model else nil)
        end
    end
    if j.custody ~= nil then return transport(j, j.custody, me, dt) end
    if j.lane ~= nil then
        local result = Lane.tick(j.lane, me, dt)
        if result ~= "driving" then return result end
        -- The moving driver and car are owned by Lane until Stop adopts them.
        if j.g ~= nil then
            j.g.list[1].ped = nil
            People.release(j.g, nil)
            j.g = nil
        end
        if j.set ~= nil then
            table.clear(j.set.made)
            Things.release(j.set)
            j.set = nil
        end
        return nil
    end
    if j.phase == "approach" or j.phase == "cast" or j.phase == "load" then return stage(j, me, dt) end
    local g = j.g
    if g == nil then return "failed" end
    local ped, w = g.list[1].ped, g.list[2].ped
    if ped == nil or ped == me or not Native.same_model(ped, g.list[1].model) then return "lost" end
    local visit = j.visit
    if visit ~= nil and (visit.ped ~= ped or visit.other ~= w) then return "lost" end
    if visit == nil and Native.is_dead(ped) then return "medical" end
    if w ~= nil and (w == me or not Native.same_model(w, g.list[2].model) or (visit == nil and Native.is_dead(w))) then
        return "lost"
    end
    local range = Motion.distance(me, ped)
    if j.phase ~= "drive" then
        j.away = if range > 75 then j.away + dt else 0
        if j.away > 10 then return "lost" end
    end
    -- Foot reads ragdolls before advancing any pending hands-up motion.
    if j.foot == nil or j.phase ~= "confront" then Hands.tick(dt) end
    if j.phase == "evidence" then return examine(j, me, dt) end
    local k = j.kit
    if k == nil then return "failed" end
    if j.phase == "equip" and w ~= nil then return equip(j, me, dt, k, w) end
    if j.phase == "disarm" then
        local dropped = Kit.drop(k, dt)
        if dropped == "failed" then return "failed" end
        if dropped == "done" then secure(j, k, w) end
        return nil
    end
    local result: string? = nil
    local foot, run = j.foot, j.run
    if foot ~= nil then
        result = Foot.tick(foot, me, dt)
        if foot.last == "running" and not j.tagged then
            local t = Driving.on_foot(ped)
            if t ~= nil then tag(j, t, "foot") end
        elseif foot.last ~= "running" and j.tagged then untag(j) end
    elseif run ~= nil then
        result = Drive.tick(run, me, dt)
        if result == "pursuit" and run.taken ~= nil then
            tag(j, run.taken, "vehicle")
            -- Leave the witness safely behind at the scene, out of the
            -- streaming radius of the moving car. Keep their statement only.
            local owner = g.list[1].ped
            g.list[1].ped = nil
            People.release(g, nil)
            g.list[1].ped = owner
            return nil
        end
    else
        return "failed"
    end
    if result == "cornered" then
        Motion.stand(ped)
        untag(j)
        change(j, "disarm")
        return nil
    elseif result == "secured" then
        secure(j, k, w)
        return nil
    end
    return result
end

-- Follow objectives without revealing a fleeing actor behind a wall.
function Priority.target(j: Job, me: string): string?
    if j.custody ~= nil then return nil end
    local lane = j.lane
    if lane ~= nil then return if not lane.adopted and Motion.sees(me, lane.car) then lane.car else nil end
    if j.warrant ~= nil then return Warrant.target(j.warrant) end
    if j.visit ~= nil then return Inquiry.target(j.visit) end
    local f, g = j.file, j.g
    if g == nil then return nil end
    if f ~= nil then
        if f.phase == "witness" or f.phase == "return" then return f.witness end
        if f.phase == "find" or f.phase == "check" then
            local set = f.set
            if set ~= nil and set.made[1] ~= nil then return set.made[1].entity end
        end
    end
    local h = g.list[1].ped
    if h ~= nil and (not j.tagged or Motion.sees(me, h)) then return h end
    return nil
end

return Priority
