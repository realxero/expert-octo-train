--!strict
-- The tow truck, the ambulance, the fire engine, the coroner, the helicopter, the roadblock and the tire strip in the game.
--
-- Who may come, who waits for whom, how often something is tried again and what is said is up to services/services, which knows
-- nothing of the game. This module gives it what services/scan sees, does every action it returns, and reports what became of
-- it. More patrol cars are backup/backup's.
--
-- For the rest of the mod: emit "services.request" with the id of a service, and "services.dismiss".
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Garage = require("lfr/duty/garage")
local Air = require("lfr/services/air")
local Lying = require("lfr/services/lying")
local K9 = require("lfr/services/k9")
local Ride = require("lfr/services/ride")
local Roadwork = require("lfr/services/roadwork")
local Scan = require("lfr/services/scan")
local Scene = require("lfr/services/scene")
local Services = require("lfr/services/services")
local Towable = require("lfr/services/towable")
local Winch = require("lfr/services/winch")
local Work = require("lfr/services/work")
local Icons = require("lfr/world/icons")
local Native = require("lfr/world/native")

local t = Text.t

local Host = { name = "services", start = nil :: any, tick = nil :: any, stop = nil :: any }

local LOOK_S = 0.5
local FAR_M = 450 -- from where you asked, except in a chase
local AHEAD_M = 11 -- the truck stops so far ahead of the car it takes
local MARK_S, ICON_SIZE = 0.5, 1

-- The ids are written out: the check of the text file looks for them.
local REFUSED: { [string]: string } = {
    no_chase = "services.no.chase", no_chase_or_search = "services.no.chase", chase_ended = "services.no.chase",
    unsafe_chase = "services.no.unsafe", unsafe_strip_target = "services.no.strip", no_safe_place = "services.no.place",
    not_on_road = "services.no.place", road_service_busy = "services.no.road_busy", road_cooldown = "services.no.road_wait",
    capacity_full = "services.no.capacity", occupied_vehicle = "services.no.occupied", protected_vehicle = "services.no.car",
    evidence_not_released = "services.no.evidence", water_scene = "services.no.water",
}
local TOW_CAUSE: { [string]: string } = {
    moving = "services.no.moving", too_large = "services.no.size", unsupported_model = "services.no.unsupported",
    model_unreadable = "services.no.verify", speed_unreadable = "services.no.verify", seats_unreadable = "services.no.verify",
    dimensions_unreadable = "services.no.verify", evidence_not_released = "services.no.evidence",
    protected_vehicle = "services.no.protected", out_of_range = "services.no.range",
}
local NOTHING: { [string]: string } = {
    tow = "services.no.car", ems = "services.no.patient", coroner = "services.no.body", fire = "services.no.fire",
}
local STAGE: { [string]: string } = {
    requested = "services.stage.requesting", en_route = "services.stage.coming", on_scene = "services.stage.there", working = "services.stage.there",
    setting_up = "services.stage.there", ready = "services.stage.ready", passed = "services.stage.leaving", done = "services.stage.leaving",
    leaving = "services.stage.leaving",
}
local MARKER: { [string]: string } = {
    roadblock = "services.roadblock", spike_strip = "services.spike_strip",
    tow = "services.tow", ems = "services.ems", fire = "services.fire", coroner = "services.coroner", helicopter = "services.helicopter",
}

type Sent = {
    id: string,
    service: string,
    target: string?, -- the name services/services has for it
    entity: string?,
    at: Scan.Point?, -- where the target was last
    ride: Ride.Ride?,
    air: Air.Air?,
    road: Roadwork.Roadwork?,
    work: Work.Work?,
    marker: number?,
}

local engine: Services.Engine = Services.new(function() return State.now.clock end, function() return math.random() * 0.999999 end)
local sent: { [string]: Sent } = {}
-- One active request per service. Retries and queue time count toward the
-- same response. A camera sighting is a separate observation from arrival.
local asked_at: { [string]: number } = {}
local in_view: { [string]: boolean } = {}
local function elapsed(service: string): number
    return math.max(0, State.now.clock - (asked_at[service] or State.now.clock))
end
local function timestamp(service: string)
    asked_at[service], in_view[service] = State.now.clock, false
    Log.info(string.format("services: requested %s at %.2fs", service, State.now.clock))
end
local latest: Scene.Input? = nil
local scene_id, scenes = "scene-0", 0
local anchor = { x = 0, y = 0 }
local look, mark = 0.0, 0.0
local off = false
local swept = false
local waiting_for: { string } = {} -- asked for, but first it is looked who lies around you
local said: { string } = {}
-- A newer status supersedes an unplayed update for this service only.
-- The voice queue and captions share these short-lived markers.
type Radio = { current: boolean, expires: number }
local tags: { Radio } = {}
local requests: { [string]: Radio } = {}
local replies: { [string]: Radio } = {}

local function retire_radio(service: string)
    local question, reply = requests[service], replies[service]
    if question ~= nil then question.current = false end
    if reply ~= nil then reply.current = false end
    requests[service], replies[service] = nil, nil
end

local function radio_tag(a: Services.Action): Radio
    local service = a.service
    local question = a.speaker == "officer" and a.stage == "requested"
    local marker = { current = true, expires = State.now.clock + (if question then 4.5 else 6) }
    if question then
        retire_radio(service)
        requests[service] = marker
    else
        if a.stage ~= "en_route" and a.stage ~= "requested" then retire_radio(service) end
        local previous = replies[service]
        if previous ~= nil then previous.current = false end
        replies[service] = marker
    end
    return marker
end
-- Only labels and a temporary selection number leave the host.
type Choice = { service: string, entity: string, model: string }
export type Shortcut = { service: string, label: string, dispatch: () -> () }
local choices: { Choice } = {}
local labels: { string } = {}
local until_time = 0
local function forget_choices()
    choices, labels = {}, {}
    until_time = 0
end

local perform: (actions: { Services.Action }) -> ()

local function view(id: string): Services.View?
    for _, v in engine.list() do
        if v.id == id then
            return v
        end
    end
    return nil
end

local function ours(): { [string]: boolean }
    local list: { [string]: boolean } = {}
    for _, s in sent do
        local car = if s.ride ~= nil then Ride.car(s.ride) elseif s.air ~= nil then Air.car(s.air) else nil
        if car ~= nil then
            list[car] = true
        end
        if s.ride ~= nil then
            for _, group in { s.ride.crew, s.ride.load } do
                for _, one in group do
                    list[one] = true
                end
            end
        elseif s.road ~= nil then
            for _, one in s.road.cars do
                list[one] = true
            end
        end
    end
    return list
end

local function snapshot(): Scene.Input?
    local me = State.now.player.ped
    if me == nil or not Native.exists(me) then
        return nil
    end
    local x, y = Native.position(me)
    if x == nil or y == nil then
        return nil
    end
    local waiting = #engine.list()
    if waiting == 0 then
        scenes += 1
        scene_id, anchor = "scene-" .. scenes, { x = x, y = y }
        if next(sent) == nil then
            Scan.forget()
        end
    elseif State.now.stop.chase ~= nil then
        anchor = { x = x, y = y }
    end
    table.clear(Scan.called)
    for _, v in engine.list() do
        local h = if v.target_id ~= nil and v.stage ~= "leaving" then Scan.handle(v.target_id) else nil
        if h ~= nil then
            Scan.called[h] = v.service
        end
    end
    latest = Scan.look(me, scene_id, (x - anchor.x) ^ 2 + (y - anchor.y) ^ 2 > FAR_M ^ 2, ours())
    return latest
end

local function report(s: Sent, what: string)
    local v, now = view(s.id), latest
    if v == nil or now == nil then
        return
    end
    if v.stage == "leaving" then
        what = "gone" -- however it went: nobody is there any more
    end
    local ok, why, actions = engine.report(s.id, what, v.token, now, s.target)
    local patient = s.entity
    if ok and s.service == "ems" and what == "treated" and patient ~= nil and Native.exists(patient) and not Work.down(patient) then
        local model = Native.model(patient)
        if model ~= nil then Events.emit("services.treated", { ped = patient, model = model }) end
    end
    Log.info(string.format("services: %s reports %s: %s after %.2fs", s.service, what, if ok then "ok" else tostring(why), elapsed(s.service)))
    perform(actions)
end

-- Where the tow truck stops: ahead of the car, its flatbed towards it.
local function before(car: string): Ride.Goal?
    local x, y, z = Native.position(car)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", car)
    if x == nil or y == nil or z == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number" then
        return nil
    end
    local road = Ride.beside(x, y, z)
    if road == nil then
        return nil
    end
    local rx, ry = -math.sin(road.heading), math.cos(road.heading)
    if (road.x - x) ^ 2 + (road.y - y) ^ 2 > 20 ^ 2 then
        return road -- it stands far from any road: as close as a truck gets
    elseif math.abs(fx * rx + fy * ry) > 0.8 then
        local way = if fx * rx + fy * ry >= 0 then 1 else -1
        return { x = x + fx * way * AHEAD_M, y = y + fy * way * AHEAD_M, z = z, heading = road.heading }
    end
    return { x = road.x + rx * AHEAD_M * 1.5, y = road.y + ry * AHEAD_M * 1.5, z = road.z, heading = road.heading }
end

-- Project the original load into the proposed truck's frame. An adjacent
-- bay can clear traffic yet put the car beyond the cable or beside the bed.
local function tow_bay(car: string, truck_model: string, bay: Ride.Goal): boolean
    if not Native.exists(car) then return false end
    local x, y, z = Native.position(car)
    local model = Native.model(car)
    if x == nil or y == nil or z == nil or math.abs(z - bay.z) > 4 or model == nil then return false end
    local low, high = Work.size(model)
    local bed = Work.size(truck_model)
    local kind = Towable.kind(model)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", car)
    if low == nil or high == nil or bed == nil or kind == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number"
        or fx^2 + fy^2 < 0.5 then return false end
    local c, s = math.cos(bay.heading), math.sin(bay.heading)
    local dx, dy = x - bay.x, y - bay.y
    local start = { x = dx*c + dy*s, y = dy*c - dx*s, z = z - bay.z }
    local along = fy*c - fx*s
    local turn = math.atan2(math.abs(fx*c + fy*s), math.abs(along))
    return Winch.horizontal(start, Winch.deck_y(bed.y), bed.y, low, high, turn, along < 0, kind == "motorcycle") == nil
end

local function aim(s: Sent): () -> Ride.Goal?
    return function()
        local entity = s.entity
        if entity ~= nil and Native.exists(entity) then
            if s.service == "tow" then
                return before(entity)
            end
            local x, y, z = Native.position(entity)
            if x ~= nil and y ~= nil and z ~= nil then
                s.at = { x = x, y = y, z = z }
            end
        elseif s.service == "fire" then -- a car that burned out can be gone, the fire is still there
            s.at = (Scan.fire(s.target)) or s.at
        end
        local at = s.at
        if at == nil then
            return nil
        end
        return Ride.beside(at.x, at.y, at.z) -- do not drive directly into a crowd or a patient
    end
end

local function unmark(s: Sent)
    Icons.remove(s.marker)
    s.marker = nil
end

local function release(s: Sent)
    if s.entity ~= nil then
        Scan.held[s.entity] = nil
    end
    if s.target ~= nil and s.service == "fire" then
        Scan.held[s.target] = nil
    end
    if s.work ~= nil then
        Work.stop(s.work)
        s.work = nil
    end
end

-- Everything of it goes back at once. Safe to do twice.
local function drop(s: Sent)
    release(s)
    unmark(s)
    if s.ride ~= nil then
        Ride.drop(s.ride)
    elseif s.air ~= nil then
        Air.drop(s.air)
    elseif s.road ~= nil then
        Roadwork.clear(s.road)
    end
    if sent[s.id] == s then
        sent[s.id] = nil
    end
end

local function spawn(a: Services.Action)
    local before_it = sent[a.request_id]
    if before_it ~= nil then
        drop(before_it)
    end
    local s: Sent = { id = a.request_id, service = a.service, target = a.target_id, entity = Scan.handle(a.target_id), at = nil, ride = nil, air = nil, road = nil,
        work = nil, marker = nil }
    sent[s.id] = s
    if a.service == "helicopter" then
        s.air = Air.new()
    elseif a.service == "roadblock" or a.service == "spike_strip" then
        s.road = Roadwork.new(a.service, (Garage.chosen(State.now.duty.agency)))
    else
        if a.service == "fire" and a.target_id ~= nil then
            Scan.held[a.target_id] = "fire" -- they come to look also when it burned out by itself
            if s.entity == nil then
                s.at, s.entity = Scan.fire(a.target_id)
            end
        end
        local ride = Ride.new(a.service, aim(s))
        ride.subject, s.ride = s.entity, ride
        if a.service == "tow" then
            local car, model = s.entity, ride.spec.model
            ride.bay_ok = function(bay: Ride.Goal): boolean return car ~= nil and tow_bay(car, model, bay) end
        elseif a.service == "fire" then
            ride.bay_ok = function(bay: Ride.Goal): boolean
                local at = s.at
                return at ~= nil and math.abs(bay.z - at.z) <= 4 and (bay.x - at.x)^2 + (bay.y - at.y)^2 <= 32^2
            end
        end
    end
end

local function begin(s: Sent)
    local r = s.ride
    if r == nil then
        return
    end
    local where = nil :: Scan.Point?
    if s.service == "fire" then
        where = (Scan.fire(s.target))
        if s.target ~= nil then
            Scan.held[s.target] = "fire"
        end
    end
    local entity = s.entity
    if entity ~= nil and Native.exists(entity) then
        if s.service ~= "fire" then
            Scan.held[entity] = s.service
        end
        local x, y, z = Native.position(entity)
        if where == nil and x ~= nil and y ~= nil and z ~= nil then
            where = { x = x, y = y, z = z }
        end
    end
    s.work = Work.new(r, entity, where or { x = anchor.x, y = anchor.y, z = 0 })
end

local function act(a: Services.Action)
    local s = sent[a.request_id]
    if a.kind == "say" then
        local text = a.text
        if text ~= nil then
            Log.info(string.format("services: %s %s %.2fs %s: %s", a.request_id, a.service, State.now.clock, tostring(a.speaker), text))
            table.insert(tags, radio_tag(a))
            table.insert(said, if a.speaker == "officer" then t("talk.you", { line = text })
                elseif a.speaker == "crew" then t("call.crew", { line = text })
                else t("call.dispatch", { line = text }))
        end
    elseif a.kind == "spawn" then
        spawn(a)
    elseif a.kind == "result" or a.kind == "state" then
        if a.kind == "result" and (a.result == "work_failed" or a.result == "approach_failed" or a.result == "crew_failed"
            or a.result == "road_timeout") then retire_radio(a.service) end
        if a.result == "queued_capacity" then
            Events.emit("notice", { topic = "services", id = "services.queued", slow = true })
        elseif a.result == "searching_road" then
            Events.emit("notice", { topic = "services", id = "services.scouting", slow = true })
        elseif a.kind == "result" and a.result == "road_timeout" then
            Events.emit("notice", { topic = "services", id = "services.no.place", slow = true })
        elseif a.result == "road_ready" then
            Events.emit("notice", { topic = "services", id = "services.in_place", slow = true })
        elseif a.result == "approach_failed" then
            Events.emit("notice", { topic = "services", id = "services.approach_failed", slow = true })
        elseif a.result == "crew_failed" then
            Events.emit("notice", { topic = "services", id = "services.crew_failed", slow = true })
        elseif a.result == "work_failed" then
            Events.emit("notice", { topic = "services", id = "services.incomplete", slow = true })
        end
        Log.info(string.format("services: %s: %s", a.service, tostring(a.result)))
    elseif s == nil then
        return -- it is gone already
    elseif a.kind == "drive_to" then
        if s.road ~= nil then
            s.road.called = true
        end
    elseif a.kind == "work_on" then
        begin(s)
    elseif a.kind == "set_up" then
        if s.road ~= nil then
            Roadwork.set_up(s.road)
        end
    elseif a.kind == "clear_road" then
        if s.road ~= nil then
            Roadwork.clear(s.road)
        end
    elseif a.kind == "leave" then
        release(s)
        if s.ride ~= nil then
            Ride.leave(s.ride)
        elseif s.air ~= nil then
            Air.leave(s.air, State.now.player.ped)
        elseif s.road ~= nil then
            Roadwork.clear(s.road)
        end
    elseif a.kind == "remove" then
        -- A silent replacement invalidates only the old crew's queued reply.
        local reply = replies[a.service]
        if s.ride ~= nil and a.stage == "en_route" and reply ~= nil then
            reply.current, replies[a.service] = false, nil
        end
        drop(s)
    end
end

local depth = 0
function perform(actions: { Services.Action })
    depth += 1
    for _, a in actions do
        act(a)
    end
    depth -= 1
    if depth == 0 and #said > 0 then
        Events.emit("speech", { title = t("call.radio"), body = table.concat(said, "\n"), radio = tags })
        said, tags = {}, {}
    end
end

local function tell(id: string)
    Events.emit("notice", { topic = "services", id = id, slow = true })
end

-- Nobody to help, but somebody for the other service: say so.
local function nobody(service: string, now: Scene.Input): string
    local hurt, dead = false, false
    for _, p in now.people do
        hurt, dead = hurt or p.hurt, dead or p.dead
    end
    if service == "ems" or service == "coroner" then
        Lying.report(Lying.known())
    end
    return if service == "ems" and dead then "services.no.only_dead"
        elseif service == "coroner" and hurt then "services.no.only_hurt"
        else NOTHING[service]
end

local function nearby_label(me: string, entity: string, service: string): string?
    local x, y, z = Native.position(me)
    if x == nil or y == nil or z == nil then return nil end
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", me)
    local u, v, w = Native.position(entity)
    if u == nil or v == nil or w == nil then return nil end
    local dx, dy = u - x, v - y
    local far = math.sqrt(dx ^ 2 + dy ^ 2 + (w - z) ^ 2)
    local where = ""
    if ok and type(fx) == "number" and type(fy) == "number" then
        local ahead, right = fx * dx + fy * dy, fy * dx - fx * dy
        where = if math.abs(right) > math.abs(ahead) then (if right > 0 then t("services.right") else t("services.left"))
            elseif ahead >= 0 then t("services.ahead") else t("services.behind")
    end
    return t("services.person", { unit = t(MARKER[service]), metres = tostring(math.floor(far + 0.5)), side = where })
end

local function list_people(me: string)
    forget_choices()
    local scene = snapshot()
    if scene == nil then return end
    for _, p in scene.people do
        local ped = Scan.handle(p.id)
        if ped == nil or Scan.called[ped] ~= nil or Scan.held[ped] ~= nil then continue end
        local model = Native.model(ped)
        local service = if p.dead then "coroner" else "ems"
        local label = nearby_label(me, ped, service)
        if model == nil or label == nil then continue end
        table.insert(choices, { service = service, entity = ped, model = model })
        table.insert(labels, label)
    end
    until_time = State.now.clock + 20
    Log.info("services: selectable casualties " .. #choices)
    if #choices == 0 then tell("services.none_found") end
end

function Host.search()
    local me = State.now.player.ped
    if off or not State.now.duty.on or me == nil or not Native.exists(me) or Native.is_dead(me) then return end
    if table.find(waiting_for, "list") ~= nil then return end
    forget_choices()
    if #waiting_for == 0 then Lying.start(me) end
    table.insert(waiting_for, "list")
end

function Host.options(): { string }
    return labels
end

local send: (service: string, choice: Choice?, rechecked: boolean?) -> boolean
type TowCheck = { choice: Choice, me: string, x: number, y: number, z: number, again: number, deadline: number }
local checking: TowCheck? = nil

local function transient(why: string): boolean
    return why == "speed_unreadable" or why == "dimensions_unreadable" or why == "seats_unreadable"
end

local function wait_for_tow(why: string, car: string?): boolean
    local me = State.now.player.ped
    if car == nil or me == nil or not transient(why) or not Native.exists(car) then return false end
    local model = Native.model(car)
    local x, y, z = Native.position(car)
    if model == nil or x == nil or y == nil or z == nil or Work.burns(car) then return false end
    local clock = State.now.clock
    checking = { choice = { service = "tow", entity = car, model = model }, me = me,
        x = x, y = y, z = z, again = clock + 0.25, deadline = clock + 1.5 }
    Log.info("services: tow rechecking " .. why)
    return true
end

-- Never switch to a newer or more convenient car while waiting for a read.
local function check_tow(pending: TowCheck, me: string)
    local choice = pending.choice
    local car = choice.entity
    local clock = State.now.clock
    checking = nil
    if me ~= pending.me or not Native.exists(car) or Native.model(car) ~= choice.model then
        tell("services.changed")
        return
    end
    local x, y, z = Native.position(car)
    if x == nil or y == nil or z == nil or (x-pending.x)^2 + (y-pending.y)^2 + (z-pending.z)^2 > 1.5^2 then
        tell("services.changed")
        return
    end
    local why = Scan.tow_check(car)
    if why == nil then
        if send("tow", choice, true) then Log.info("services: tow recheck accepted") end
    elseif transient(why) and clock < pending.deadline then
        pending.again = clock + 0.25
        checking = pending
    else
        Log.info("services: tow refused: " .. why)
        Log.info("services: tow scan: " .. why .. " at -1m")
        tell(TOW_CAUSE[why] or REFUSED[why] or "services.no.verify")
    end
end

-- True when somebody is on the way, or waits until they can come, or it is still looked for whom.
function Host.request(service: any): boolean
    if off or type(service) ~= "string" or MARKER[service] == nil then
        return false
    elseif not State.now.duty.on then
        tell("car.off_duty")
        return false
    end
    local me = State.now.player.ped
    local existing = Host.stage(service)
    if existing ~= nil then
        tell(if existing == "services.stage.leaving" then "services.leaving" elseif existing == "services.searching" then "services.checking" else "services.already")
        return true
    end
    timestamp(service)
    if (service == "ems" or service == "coroner") and me ~= nil and Native.exists(me) then
        if #waiting_for == 0 then
            Lying.start(me)
        end
        if table.find(waiting_for, service) == nil then
            table.insert(waiting_for, service)
        end
        return true
    end
    return send(service, nil)
end

function send(service: string, choice: Choice?, rechecked: boolean?): boolean
    local now = snapshot()
    if now == nil then
        return false
    end
    if choice ~= nil then
        if Native.exists(choice.entity) and Native.model(choice.entity) == choice.model then
            if service == "tow" then
                for _, v in now.vehicles do
                    if Scan.handle(v.id) == choice.entity and v.occupants == 0 and not v.unsafe then
                        now.target_id = v.id
                        break
                    end
                end
            else
                for _, p in now.people do
                    if Scan.handle(p.id) == choice.entity
                        and ((service == "ems" and p.hurt and not p.dead) or (service == "coroner" and p.dead)) then
                        now.target_id = p.id
                        break
                    end
                end
            end
        end
        if now.target_id == nil then
            tell("services.changed")
            return false
        end
    end
    if choice ~= nil and not rechecked then timestamp(service) end
    local id, why, actions = engine.request(service, now)
    now.target_id = nil
    perform(actions)
    if id == nil then
        local message = if why == "no_eligible_target" and NOTHING[service] ~= nil then nobody(service, now) else REFUSED[why or ""] or "services.no.now"
        if service == "tow" then
            local detail, metres, car = Scan.tow_reason(why, now.vehicles)
            if choice == nil and wait_for_tow(detail, car) then return true end
            Log.info(string.format("services: tow scan: %s at %dm", detail, metres))
            message = TOW_CAUSE[detail] or message
        end
        Log.info(string.format("services: %s refused: %s", service, tostring(why)))
        tell(message)
        return false
    else
        Log.info(string.format("services: %s %s %s, %d people, %d vehicles, %d fires", id, service, tostring(Host.stage(service)), #now.people, #now.vehicles, #now.fires))
    end
    return true
end

function Host.choose(index: number, shown: { string })
    local choice = choices[index]
    if off or not State.now.duty.on or choice == nil or shown ~= labels or State.now.clock >= until_time then
        tell("services.changed")
        return
    end
    if Host.stage(choice.service) ~= nil then
        tell("services.already")
        return
    end
    forget_choices()
    send(choice.service, choice)
end

function Host.dismiss()
    forget_choices()
    local searching = #waiting_for > 0 or checking ~= nil
    checking = nil
    table.clear(waiting_for)
    swept = false
    Lying.stop()
    local list = engine.list()
    if #list == 0 then
        if K9.busy() and not searching then return end
        tell(if searching then "services.cancel_search" else "services.none")
        return
    end
    for _, v in list do
        local _, actions = engine.cancel(v.id)
        perform(actions)
    end
end

-- What the menu shows about it. nil: nobody was asked for.
function Host.stage(service: string): string?
    if (service == "tow" and checking ~= nil) or table.find(waiting_for, service) ~= nil then return "services.searching" end
    for _, v in engine.list() do
        if v.service == service then
            if not v.queued and (service == "roadblock" or service == "spike_strip")
                and (v.stage == "requested" or v.stage == "en_route") then return "services.stage.scouting" end
            return if v.queued then "services.stage.waiting" else STAGE[v.stage]
        end
    end
    return nil
end

-- One snapshot when the officer opens the menu on foot. Never turn a
-- stale suggestion into a request for a different person or vehicle.
function Host.shortcuts(): { Shortcut }
    local rows: { Shortcut } = {}
    local me = State.now.player.ped
    if off or me == nil or not State.now.duty.on or State.now.stop.chase ~= nil then return rows end
    local scene = snapshot()
    if scene == nil or not scene.on_foot then return rows end
    local scope = table.clone(scene)
    scope.search_id = nil -- no area helicopter proposal for an ordinary street scene
    local until_clock = State.now.clock + 15
    for _, hint in engine.suggest(scope) do
        local service = hint.service
        if Host.stage(service) ~= nil then continue end
        if service == "fire" then
            table.insert(rows, { service = service :: string, label = t("services.fire"), dispatch = function()
                if State.now.player.ped == me and State.now.clock < until_clock then Host.request("fire")
                else tell("services.changed") end
            end })
        elseif service == "ems" or service == "coroner" or service == "tow" then
            local h = Scan.handle(hint.target_id)
            if h == nil or Scan.called[h] ~= nil or Scan.held[h] ~= nil then continue end
            local car = Scene.vehicle(scope, hint.target_id)
            if car ~= nil and (car.occupants ~= 0 or car.unsafe) then continue end
            local model = Native.model(h)
            local label = nearby_label(me, h, service)
            if model == nil or label == nil then continue end
            local choice: Choice = { service = service, entity = h, model = model }
            table.insert(rows, { service = service :: string, label = label, dispatch = function()
                if off or not State.now.duty.on or State.now.player.ped ~= me or State.now.clock >= until_clock
                    or State.now.stop.chase ~= nil or Host.stage(service) ~= nil or Native.vehicle(me) ~= nil then
                    tell("services.changed")
                    return
                end
                send(service, choice)
            end })
        end
    end
    return rows
end

function Host.busy(): boolean
    return K9.busy() or checking ~= nil or #waiting_for > 0 or #engine.list() > 0
end

local function drop_all()
    for service in table.clone(requests) do retire_radio(service) end
    for service in table.clone(replies) do retire_radio(service) end
    said, tags = {}, {}
    Scan.reset_driver()
    checking = nil
    forget_choices()
    table.clear(waiting_for)
    swept = false
    table.clear(asked_at)
    table.clear(in_view)
    Lying.stop()
    engine.clear() -- what it returns is done here, and nobody speaks any more
    for _, s in table.clone(sent) do
        drop(s)
    end
    Scan.forget()
end

function Host.start()
    Events.on("services.request", Host.request)
    Events.on("services.dismiss", Host.dismiss)
    Events.on("module.failed", function(name: any)
        if name == Host.name or name == "stop" then
            off = true
            drop_all()
        end
    end)
end

local function put_markers(dt: number)
    mark -= dt
    if mark > 0 then
        return
    end
    mark = MARK_S
    for _, s in sent do
        local car = nil :: string?
        if s.ride ~= nil and s.ride.taken ~= nil and s.ride.step ~= "leaving" and s.ride.step ~= "gone" then
            car = s.ride.taken.car
        elseif s.air ~= nil and s.air.step ~= "leaving" then
            car = Air.car(s.air)
        end
        local x, y, z = nil :: number?, nil :: number?, nil :: number?
        local road = s.road
        if car ~= nil then
            x, y, z = Native.position(car)
        elseif road ~= nil and road.step == "ready" and road.site ~= nil then
            x, y, z = road.site.x, road.site.y, road.site.z
        end
        local me = State.now.player.ped
        if me ~= nil and car ~= nil and x ~= nil and y ~= nil and z ~= nil and in_view[s.service] == false then
            local ok, visible = Native.call("CAMERA::IS_SPHERE_VISIBLE", "v3,f32->b", x, y, z + 1, 2)
            if ok and visible == true then
                local read, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", me, car, true, false)
                if read and clear == true then
                    in_view[s.service] = true
                    Log.info(string.format("services: %s in view after %.2fs", s.service, elapsed(s.service)))
                end
            end
        end
        if x == nil or y == nil or z == nil then
            unmark(s)
        else
            s.marker = Icons.follow(s.marker, s.service, ICON_SIZE, x, y, z, t(MARKER[s.service]))
        end
    end
end

local function units(me: string, dt: number)
    for _, s in table.clone(sent) do
        local what = nil :: string?
        local ride, air, road = s.ride, s.air, s.road
        if ride ~= nil then
            what = Ride.tick(ride, me, dt)
            if what == nil and s.work ~= nil and ride.step == "there" and ride.uncertain == 0 then
                what = Work.tick(s.work, dt)
                if (what == "work_finished" or what == "hospital") and #ride.load > 0 then
                    Ride.loaded(ride, what)
                    what = nil -- report only on confirmed departure with the load
                end
            end
        elseif air ~= nil then
            if (air.step == "making" or air.step == "launch" or air.step == "en_route") and elapsed(s.service) >= 45 then
                what = "air_timeout" -- all attempts share one dispatch clock
            else
                what = Air.tick(air, me, dt)
            end
        elseif road ~= nil then
            what = Roadwork.tick(road, me, dt)
        end
        if what ~= nil then
            report(s, what)
            if what == "work_finished" or what == "treated" or what == "hospital" then
                release(s)
            end
        end
        if sent[s.id] == s then
            local v = view(s.id)
            if v == nil then
                drop(s)
            elseif v.stage == "leaving" and (if ride ~= nil then ride.step elseif air ~= nil then air.step elseif road ~= nil then road.step else "gone") == "gone" then
                report(s, "gone")
                -- A failed boarding can enter and finish departure in this
                -- tick. Retire its marker with the request, even between map updates.
                if sent[s.id] == s and view(s.id) == nil then drop(s) end
            end
        end
    end
end

function Host.tick(dt: number)
    if off then
        return
    end
    local me = State.now.player.ped
    if State.now.duty.on then Scan.remember(State.now.stop.driver) else Scan.reset_driver() end
    Roadwork.clean(me, dt)
    if #choices > 0 and (State.now.clock >= until_time or not State.now.duty.on or me == nil or not Native.exists(me) or Native.is_dead(me)) then
        forget_choices()
    end
    if (#waiting_for > 0 or checking ~= nil) and (me == nil or not State.now.duty.on or not Native.exists(me) or Native.is_dead(me)) then
        drop_all()
        return
    end
    -- Reuse the ground sweep, never the eligibility snapshot. Drain one
    -- request per callback so a joint EMS, coroner and list request does
    -- not trigger four complete searches in the frame the sweep finishes.
    local dispatched = false
    if me ~= nil and #waiting_for > 0 and (swept or Lying.tick(me)) then
        local service = table.remove(waiting_for, 1)
        swept = #waiting_for > 0
        if service == "list" then
            list_people(me)
        elseif service ~= nil then
            send(service, nil)
        end
        dispatched = true
    end
    local pending = checking
    if not dispatched and me ~= nil and pending ~= nil and State.now.clock >= pending.again then
        check_tow(pending, me)
        dispatched = true
    end
    if #engine.list() == 0 and next(sent) == nil then
        return
    end
    if me == nil or not Native.exists(me) or Native.is_dead(me) or not State.now.duty.on then
        drop_all()
        return
    end
    look -= dt
    if look <= 0 and not dispatched then
        look = LOOK_S
        local now = snapshot()
        if now ~= nil then
            perform(engine.tick(now))
        end
    end
    units(me, dt)
    put_markers(dt)
end

function Host.stop()
    drop_all()
    Roadwork.clean_all()
end

return Host :: typeof(Host) & Types.Module
