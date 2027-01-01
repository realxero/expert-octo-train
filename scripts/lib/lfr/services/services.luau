--!strict
-- Pure request coordinator. Host owns all entities and supplies fresh scene snapshots.
local Data = require("lfr/services/data")
local Scene = require("lfr/services/scene")
local Road = require("lfr/services/road")
local Services = {}

export type Scene = Scene.Input
export type Action = {kind: string, request_id: string, service: string, stage: string, target_id: string, target_kind: string,
    attempt: number, token: number, place_id: string?, count: number?, line_id: string?, speaker: Data.Speaker?, text: string?, result: string?}
export type View = {id: string, service: string, stage: string, target_id: string, target_kind: string,
    queued: boolean, attempt: number, token: number, place_id: string?, moves: number, deadline: number}
export type Suggestion = {service: string, target_id: string, reason: string}
export type Engine = {
    request: (string, Scene) -> (string?, string?, {Action}),
    tick: (Scene) -> {Action},
    report: (string, string, number, Scene, string?) -> (boolean, string?, {Action}),
    cancel: (string) -> (boolean, {Action}),
    clear: () -> {Action},
    list: () -> {View},
    suggest: (Scene) -> {Suggestion},
}
type Request = {id: string, service: string, target_id: string, target_kind: string, scene_id: string,
    stage: string, queued: boolean, attempt: number, token: number, deadline: number, fuel: number?,
    place_id: string?, chase_id: string?, moves: number, made: boolean, road_clear: boolean, rolling: boolean,
    outcome: string?, reason: string?, warned_fire: boolean?, announced: boolean?,
    count: number, backup_goal: number, order: number, unit: string?, area: string?, plate: string?}
type Target = {id: string, kind: string}

local limits, timeouts, rules = Data.limits, Data.timeouts, Data.road
local roadServices: {[string]: boolean} = {roadblock = true, spike_strip = true}
local queuedServices: {[string]: boolean} = {fire = true, ems = true, coroner = true, tow = true}
local results: {[string]: boolean} = {hit = true, avoided = true, stopped = true, turned_around = true, never_came = true}
local groups: {[string]: {Data.Line}} = {}
for _, line in Data.lines do
    local key = line.service .. "." .. line.situation
    local list = groups[key] or {}
    table.insert(list, line)
    groups[key] = list
end

local function findTarget(service: string, s: Scene): (Target?, string?)
    local wanted = s.target_id
    local function matches(id: string): boolean return wanted == nil or wanted == id end
    if service == "police" or service == "supervisor" then
        if service == "supervisor" and not s.serious then return nil, "not_serious" end
        return {id = s.id, kind = "scene"}, nil
    elseif roadServices[service] or service == "helicopter" then
        local c = s.chase
        if c ~= nil then return {id = c.vehicle_id, kind = "chase"}, nil end
        if service == "helicopter" and s.search_id ~= nil then return {id = s.search_id, kind = "area"}, nil end
        return nil, "no_chase_or_search"
    elseif service == "tow" then
        for _, v in s.vehicles do
            if matches(v.id) and (wanted ~= nil or (not v.player and not v.police and (not v.evidence or v.released))) then
                return {id = v.id, kind = "vehicle"}, nil
            end
        end
    elseif service == "ems" or service == "coroner" then
        for _, p in s.people do
            if matches(p.id) and ((service == "ems" and p.hurt and not p.dead)
                or (service == "coroner" and p.dead and p.death_confirmed)) then
                return {id = p.id, kind = "person"}, nil
            end
        end
    elseif service == "fire" then
        for _, f in s.fires do if matches(f.id) then return {id = f.id, kind = "fire"}, nil end end
        for _, p in s.people do if matches(p.id) and p.trapped then return {id = p.id, kind = "person"}, nil end end
        for _, v in s.vehicles do if matches(v.id) and v.unsafe then return {id = v.id, kind = "vehicle"}, nil end end
    elseif service == "k9" then
        for _, p in s.people do if matches(p.id) and p.missing and not p.dead then return {id = p.id, kind = "person"}, nil end end
        for _, v in s.vehicles do if matches(v.id) and not v.player and not v.police then return {id = v.id, kind = "vehicle"}, nil end end
    end
    return nil, "no_eligible_target"
end

-- Return an immediate refusal, or a dependency that may become clear later.
-- Only the host can confirm a death or release evidence. Never infer either.
local function waterBlocked(service: string, s: Scene): boolean
    return s.water and service ~= "helicopter"
end

local function eligibility(service: string, target: Target, s: Scene): (string?, Data.Message?)
    if not s.on_duty or not s.alive or s.far then return "not_available", nil end
    if waterBlocked(service, s) then return "water_scene", nil end
    if roadServices[service] then
        if s.chase ~= nil and s.chase.rolling then return Road.stageable(service, s.chase, s.water), nil end
        return Road.allowed(service, s.chase, s.road, s.water, rules), nil
    end
    if service == "helicopter" then
        local c = s.chase
        if target.kind == "chase" and (c == nil or c.vehicle_id ~= target.id) then return "chase_ended", nil end
        if target.kind == "area" and s.search_id ~= target.id then return "target_gone", nil end
    elseif service == "tow" then
        local v = Scene.vehicle(s, target.id)
        if v == nil then return "target_gone", nil end
        if v.player or v.police then return "protected_vehicle", nil end
        if v.evidence and not v.released then return "evidence_not_released", nil end
        local waiting, trapped = false, false
        for _, p in s.people do
            if p.vehicle_id == v.id then
                if p.trapped then trapped = true end
                if p.dead or p.hurt or p.trapped then waiting = true else return "occupied_vehicle", nil end
            end
        end
        if not waiting and v.occupants > 0 then return "occupied_vehicle", nil end
        if trapped or v.unsafe then return nil, Data.messages.wait_vehicle_fire end
        for _, f in s.fires do
            if f.vehicle_id == v.id then return nil, Data.messages.wait_vehicle_fire end
        end
        if waiting then return nil, Data.messages.wait_vehicle_care end
    elseif service == "ems" or service == "coroner" then
        local p = Scene.person(s, target.id)
        if p == nil then return "target_gone", nil end
        if service == "ems" then
            if p.dead or not p.hurt then return "not_hurt", nil end
        elseif not p.dead or not p.death_confirmed then return "death_not_confirmed", nil end
        if #s.fires > 0 or p.trapped then return nil, Data.messages.wait_scene_fire end
    elseif service == "fire" then
        if target.kind == "fire" and Scene.fire(s, target.id) == nil then return "target_gone", nil end
        if target.kind == "person" then
            local p = Scene.person(s, target.id)
            if p == nil or not p.trapped then return "target_gone", nil end
        elseif target.kind == "vehicle" then
            local v = Scene.vehicle(s, target.id)
            if v == nil or not v.unsafe then return "target_gone", nil end
        end
    elseif service == "k9" then
        if target.kind == "person" then
            local p = Scene.person(s, target.id)
            if p == nil or p.dead or not p.missing then return "target_gone", nil end
        else
            local v = Scene.vehicle(s, target.id)
            if v == nil or v.player or v.police then return "target_gone", nil end
        end
    end
    return nil, nil
end

local function sameTarget(r: Request, s: Scene): boolean
    local kind = r.target_kind
    if kind == "scene" then return true end
    if kind == "chase" then
        local c = s.chase
        return c ~= nil and c.id == r.chase_id and c.vehicle_id == r.target_id
    end
    if kind == "area" then return s.search_id == r.target_id end
    return s.target_id == nil or s.target_id == r.target_id
end

function Services.new(clock: () -> number, random: () -> number): Engine
    local requests: {Request} = {}
    local serial, now, cooldown = 0, 0, 0
    local last: number? = nil

    local function emit(out: {Action}, r: Request, kind: string): Action
        local a: Action = {kind = kind, request_id = r.id, service = r.service, stage = r.stage, target_id = r.target_id,
            target_kind = r.target_kind, attempt = r.attempt, token = r.token, place_id = r.place_id}
        table.insert(out, a)
        return a
    end
    local function say(out: {Action}, r: Request, group: string, message: Data.Message?)
        local a = emit(out, r, "say")
        if message ~= nil then a.speaker, a.text = message.speaker, message.text_en; return end
        local lines = groups[r.service .. "." .. group]
        local ok, roll = pcall(random)
        local i = if ok and Scene.number(roll, 0, 1) and roll < 1 then math.floor(roll * #lines) + 1 else 1
        local line = lines[i]
        local values: {[string]: string} = {unit = r.unit or "your unit", area = r.area or "the scene", plate = r.plate or "the vehicle"}
        a.line_id, a.speaker = line.id, line.speaker
        a.text = string.gsub(line.text_en, "{(%w+)}", function(key) return values[key] end)
    end
    local function stage(r: Request, nextStage: string)
        r.stage = nextStage
        r.token += 1
        local work = Data.services[r.service].work_s
        if nextStage == "working" then
            local seconds = assert(work)
            r.deadline = if seconds == 0 then math.huge else now + seconds
            if r.fuel ~= nil then r.deadline = math.min(r.deadline, r.fuel) end
        elseif nextStage == "on_scene" and work == 0 then
            r.deadline = math.huge
        else
            r.deadline = now + timeouts[nextStage]
        end
    end
    local function find(id: string): Request?
        for _, r in requests do if r.id == id then return r end end
        return nil
    end
    local function clearRoad(out: {Action}, r: Request)
        if roadServices[r.service] and not r.road_clear then
            emit(out, r, "clear_road")
            r.road_clear = true
            -- No equipment touched the street during a cancelled search.
            if not r.rolling or r.place_id ~= nil then cooldown = math.max(cooldown, now + limits.road_cooldown_s) end
        end
    end
    local function release(out: {Action}, r: Request)
        clearRoad(out, r)
        if r.made then
            if r.service == "police" then emit(out, r, "dismiss_backup")
            else emit(out, r, "remove") end
            r.made = false
        end
    end
    local function announce(out: {Action}, r: Request, outcome: string)
        if outcome == "failed" then say(out, r, "unavailable")
        elseif outcome == "cancelled" then say(out, r, "cancelled") end
    end
    -- Hard cleanup, or final bookkeeping once the host confirms departure.
    local function retire(out: {Action}, r: Request, outcome: string, why: string?)
        release(out, r)
        r.stage = outcome
        r.token += 1
        emit(out, r, "state").result = why or outcome
        if r.outcome == nil then announce(out, r, outcome) end
        local index = table.find(requests, r)
        if index ~= nil then table.remove(requests, index) end
    end
    local function gone(out: {Action}, r: Request)
        r.made = false -- the host already released this attempt
        retire(out, r, r.outcome or "gone", r.reason)
    end
    local function depart(out: {Action}, r: Request, outcome: string, why: string?)
        if r.stage == "leaving" then return end
        if not r.made then retire(out, r, outcome, why); return end
        local onSite = r.stage == "working" or r.stage == "on_scene"
        clearRoad(out, r)
        r.outcome, r.reason = outcome, why
        stage(r, "leaving")
        if r.service == "police" then release(out, r)
        else emit(out, r, "leave") end
        if why == "road_timeout" then
            -- The immediate notice already explains the cause. Cleanup will
            -- report cancellation without announcing the same timeout twice.
            r.reason = nil
            emit(out, r, "result").result = why
        elseif onSite and outcome == "failed" then
            emit(out, r, "result").result = "work_failed"
        elseif outcome == "failed" and (why == "blocked" or why == "arrival_timeout" or why == "crew_lost") then
            emit(out, r, "result").result = if why == "crew_lost" then "crew_failed" else "approach_failed"
        else
            announce(out, r, outcome)
        end
    end
    local function clearAll(out: {Action}, why: string)
        while #requests > 0 do retire(out, requests[1], "cancelled", why) end
    end
    local function sample(out: {Action}): boolean
        local ok, value = pcall(clock)
        if not ok or not Scene.number(value, 0, 1e12) then clearAll(out, "invalid_clock"); return false end
        if last ~= nil and value < last then
            now, last = value, value
            cooldown = 0
            clearAll(out, "clock_reset")
            return false
        end
        now, last = value, value
        return true
    end
    local function counts(s: Scene, skipLeaving: boolean?): (number, number, number, number)
        -- The first two units share the five-vehicle service budget. Four more have dedicated patrol slots.
        local shared = math.min(2, s.backup_units)
        local n, q, vehicles, people = 0, 0, shared, shared
        for _, r in requests do
            if r.queued then q += 1
            elseif not skipLeaving or r.stage ~= "leaving" then
                n += 1
                local spec = Data.services[r.service]
                if r.service == "police" then
                    local reserved = math.max(0, r.backup_goal - s.backup_units)
                    vehicles += reserved; people += reserved
                else
                    vehicles += spec.vehicles; people += spec.people
                end
            end
        end
        return n, q, vehicles, people
    end
    local function fits(s: Scene, r: Request): boolean
        local n, _, v, p = counts(s)
        local spec = Data.services[r.service]
        local extra = if r.service == "police" then math.max(0, r.backup_goal - s.backup_units) else 0
        return n < limits.active and v + spec.vehicles + extra <= limits.vehicles
            and p + spec.people + extra <= limits.people
    end
    local function clash(service: string): boolean
        if not roadServices[service] then return false end
        for _, r in requests do if roadServices[r.service] then return true end end
        return false
    end
    local function choosePlace(r: Request, s: Scene, excluded: string?): boolean
        local c = s.chase
        if c == nil then return false end
        local p = Road.pick(r.service, c, rules, excluded)
        if p == nil then return false end
        r.place_id = p.id
        return true
    end
    local function deploy(out: {Action}, r: Request, s: Scene)
        r.queued = false
        r.attempt += 1
        r.fuel = nil
        stage(r, "requested")
        if r.service == "police" then
            r.count = math.max(0, r.backup_goal - s.backup_units)
            if r.count == 0 then depart(out, r, "failed", "backup_not_arrived"); return end
            r.made = true
            emit(out, r, "ask_backup").count = r.count
        else
            r.made = true
            r.road_clear = not roadServices[r.service]
            emit(out, r, "spawn")
        end
    end
    local function retry(out: {Action}, r: Request, s: Scene, why: string)
        if r.attempt >= limits.attempts then depart(out, r, "failed", why); return end
        -- Backup owns actual units. Do not dismiss an arriving patrol just to retry.
        if r.service ~= "police" then release(out, r) end
        deploy(out, r, s) -- without a word: "nobody is free" and then "on our way" is what you would hear
    end
    local function relocate(out: {Action}, r: Request, s: Scene): boolean
        if r.rolling or r.moves >= 1 or r.attempt >= limits.attempts then return false end
        local old = r.place_id
        local c = s.chase
        if c == nil or Road.allowed(r.service, c, s.road, s.water, rules) ~= nil then return false end
        local replacement = Road.pick(r.service, c, rules, old)
        if replacement == nil then return false end
        release(out, r)
        r.moves += 1
        r.place_id = replacement.id
        deploy(out, r, s)
        return true
    end
    local function advance(out: {Action}, r: Request, nextStage: string, action: string?)
        stage(r, nextStage)
        if action ~= nil then emit(out, r, action) end
    end
    local function finish(out: {Action}, r: Request)
        advance(out, r, "done", nil)
        say(out, r, "finished")
    end
    local function roadResult(out: {Action}, r: Request, what: string)
        clearRoad(out, r)
        advance(out, r, "passed", nil)
        local a = emit(out, r, "result")
        a.result = what
        if r.service == "spike_strip" and what == "hit" then
            say(out, r, "finished", Data.messages.strip_hit)
        end
    end
    local function checkRoad(out: {Action}, r: Request, s: Scene): boolean
        if r.road_clear then return true end
        local c = s.chase
        if c == nil or c.id ~= r.chase_id or c.vehicle_id ~= r.target_id then depart(out, r, "cancelled", "chase_ended"); return false end
        if r.rolling then
            if not c.rolling then depart(out, r, "cancelled", "chase_ended"); return false end
            if r.stage == "requested" or r.stage == "en_route" then return true end
        end
        -- A live site is measured on the runner's road. An officer on the
        -- shoulder or lagging behind does not invalidate a certified site.
        local reason = Road.allowed(r.service, c, r.rolling or s.road, s.water, rules)
        if reason ~= nil then depart(out, r, "cancelled", reason); return false end
        local place: Scene.Place? = nil
        for _, p in c.places do if p.id == r.place_id then place = p; break end end
        if place == nil then
            if not relocate(out, r, s) then depart(out, r, "cancelled", "route_changed") end
            return false
        end
        if r.stage == "ready" then
            -- Do not keep gear out when the host no longer certifies clearance.
            if place.bridge or place.tunnel or place.junction or place.curve or place.near_people
                or not place.gap or not place.crew_clear or place.width < rules.min_width or place.lanes < rules.min_lanes
                or (r.service == "spike_strip" and place.police_eta <= rules.safety_margin_s) then
                depart(out, r, "cancelled", "clearance_lost"); return false
            end
        else
            local setup = if r.stage == "setting_up" then math.max(0, r.deadline - now)
                elseif r.stage == "on_scene" then timeouts.setting_up
                else place.travel_time + timeouts.setting_up
            if r.rolling then
                setup = math.max(0, Road.DEPLOY_S - (timeouts.setting_up - setup))
            end
            if not Road.safe(r.service, c, place, rules, setup) then
                if not relocate(out, r, s) then depart(out, r, "cancelled", "unsafe_place") end
                return false
            end
        end
        return true
    end
    local function targetOf(r: Request): Target return {id = r.target_id, kind = r.target_kind} end
    local function validSnapshot(out: {Action}, s: Scene): boolean
        if not sample(out) then return false end
        if not Scene.valid(s, limits.max_scene_items) then clearAll(out, "invalid_scene"); return false end
        if not s.on_duty or not s.alive or s.far then clearAll(out, "scene_ended"); return false end
        return true
    end
    local function pending(service: string, s: Scene): Request?
        for _, r in requests do
            if r.scene_id == s.id and r.service == service and r.stage ~= "done" and r.stage ~= "leaving" then return r end
        end
        return nil
    end
    local function caringForOccupant(other: Request?, r: Request, s: Scene): boolean
        if other == nil then return false end
        local p = Scene.person(s, other.target_id)
        return p ~= nil and p.vehicle_id == r.target_id
    end
    local function sceneOrder(r: Request, s: Scene): Data.Message?
        if (r.service == "ems" or r.service == "coroner") and pending("fire", s) then
            return Data.messages.wait_fire
        end
        -- An unassigned injury elsewhere cannot hold up collection forever.
        -- Stage behind a real EMS response, never cancel work for a later call.
        if r.service == "coroner" and r.queued and pending("ems", s) then return Data.messages.wait_medical end
        if r.service == "tow" and (caringForOccupant(pending("ems", s), r, s)
            or caringForOccupant(pending("coroner", s), r, s)) then return Data.messages.wait_person end
        return nil
    end
    -- Promotion checks fire, EMS, coroner and tow in that order. A queued
    -- prerequisite can itself be waiting on an active crew further up the chain.
    local function progressing(other: Request?): boolean
        return other ~= nil and (not other.queued or other.deadline == math.huge)
    end
    local function waitFor(out: {Action}, r: Request, s: Scene, wait: Data.Message?, first: boolean)
        local fire = pending("fire", s)
        local busy, missingFire = false, false
        if wait == nil then
            -- All that is missing is capacity. Departures still reserve it.
            local active = counts(s)
            busy = active > 0 or s.backup_units > 0
        elseif wait == Data.messages.wait_fire or wait == Data.messages.wait_scene_fire then
            busy = progressing(fire)
            missingFire = r.service == "ems" and fire == nil
        elseif wait == Data.messages.wait_vehicle_fire then
            if fire ~= nil then
                local flame = Scene.fire(s, fire.target_id)
                busy = progressing(fire) and (fire.target_id == r.target_id
                    or (flame ~= nil and flame.vehicle_id == r.target_id) or caringForOccupant(fire, r, s))
            else missingFire = true end
        end
        -- Multiple hazards can overlap. A fire warning must not start the
        -- idle clock while medics are still clearing another prerequisite.
        if r.service == "coroner" and progressing(pending("ems", s)) then busy = true end
        if r.service == "tow" then
            for _, service in {"ems", "coroner"} do
                local other = pending(service, s)
                if caringForOccupant(other, r, s) and progressing(other) then busy = true end
            end
        end
        if busy then r.deadline = math.huge
        elseif r.deadline == math.huge then r.deadline = now + timeouts.queue_idle
        elseif now >= r.deadline then retire(out, r, "failed", "queue_timeout"); return end
        if missingFire and not r.warned_fire then say(out, r, "delayed", Data.messages.need_fire)
        elseif first then
            if wait == nil then emit(out, r, "result").result = "queued_capacity" end
            say(out, r, "delayed", wait or Data.messages.wait_capacity)
        end
        r.warned_fire = missingFire
    end
    local function safety(out: {Action}, r: Request, s: Scene): boolean
        if r.stage == "leaving" then return true end
        if r.scene_id ~= s.id then depart(out, r, "cancelled", "scene_changed"); return false end
        if r.stage == "done" or r.stage == "passed" then return true end
        if r.chase_id ~= nil then
            local c = s.chase
            if c == nil or c.id ~= r.chase_id or c.vehicle_id ~= r.target_id then
                depart(out, r, "cancelled", "chase_ended"); return false
            end
        end
        local reason, wait = eligibility(r.service, targetOf(r), s)
        if reason ~= nil then depart(out, r, "cancelled", reason); return false end
        -- Staging rules prevent starting care. Once treatment starts the crew
        -- keeps the patient, including during a new fire response.
        if r.service == "ems" and r.stage == "working" then return true end
        if not r.queued and (wait ~= nil or sceneOrder(r, s) ~= nil) then
            depart(out, r, "cancelled", "scene_safety_changed"); return false
        end
        if roadServices[r.service] then return checkRoad(out, r, s) end
        return true
    end
    local function pollBackup(out: {Action}, r: Request, s: Scene): boolean
        -- Backups expose one aggregate stage. At the arrival deadline keep
        -- any coverage that made it, even if a second requested car did not.
        if s.backup_stage == "on_scene" and (s.backup_units >= r.backup_goal or now >= r.deadline)
            and (r.stage == "requested" or r.stage == "en_route") then
            advance(out, r, "on_scene", nil); say(out, r, "arrived"); return true
        elseif s.backup_units > 0 and s.backup_stage == "en_route" and r.stage == "requested" then
            advance(out, r, "en_route", nil); say(out, r, "en_route"); return true
        elseif (r.stage == "working" or r.stage == "on_scene" or r.stage == "leaving") and s.backup_units == 0 then
            gone(out, r); return true
        end
        return false
    end
    local function step(out: {Action}, r: Request, s: Scene)
        if not safety(out, r, s) then return end
        if r.fuel ~= nil and now >= r.fuel then
            if r.stage ~= "done" and r.stage ~= "leaving" then
                advance(out, r, "done", nil)
                say(out, r, "finished", Data.messages.air_fuel)
            end
        end
        if r.queued then return end -- check dependencies after all active crews step
        if r.service == "police" and pollBackup(out, r, s) then return end
        if now >= r.deadline then
            if r.rolling and r.stage == "en_route" then depart(out, r, "cancelled", "road_timeout")
            elseif r.stage == "requested" or r.stage == "en_route" then retry(out, r, s, "arrival_timeout")
            elseif r.stage == "leaving" then retire(out, r, r.outcome or "gone", r.reason or "departure_timeout")
            elseif r.stage == "done" or r.stage == "passed" then depart(out, r, "gone", nil)
            else depart(out, r, "failed", "stage_timeout") end
            return
        end
        if r.rolling and r.stage == "en_route" then
            -- Only a snapshot from this tick can start placement. Preparation
            -- stays off the road through turns, traffic and missing terrain.
            local c = s.chase
            if c ~= nil and Road.allowed(r.service, c, #c.places > 0, s.water, rules) == nil and choosePlace(r, s, nil) then
                advance(out, r, "setting_up", "set_up")
            end
        elseif r.stage == "on_scene" then
            if roadServices[r.service] then
                advance(out, r, "setting_up", "set_up"); say(out, r, "crew")
            elseif r.service == "police" then advance(out, r, "working", nil)
            else advance(out, r, "working", "work_on"); say(out, r, "crew") end
        elseif r.stage == "passed" then finish(out, r)
        elseif r.stage == "done" then depart(out, r, "gone", nil) end
    end
    local function promote(out: {Action}, s: Scene)
        local queue: {Request} = {}
        for _, r in requests do if r.queued then table.insert(queue, r) end end
        table.sort(queue, function(a, b)
            local x, y = Data.services[a.service].priority, Data.services[b.service].priority
            return x < y or (x == y and a.order < b.order)
        end)
        for _, r in queue do
            local why, wait = eligibility(r.service, targetOf(r), s)
            wait = wait or sceneOrder(r, s)
            if why ~= nil then retire(out, r, "cancelled", why)
            elseif wait == nil and fits(s, r) then deploy(out, r, s)
            else waitFor(out, r, s, wait, false) end
        end
    end
    local function tick(s: Scene): {Action}
        local out: {Action} = {}
        if not validSnapshot(out, s) then return out end
        -- Plan only enough departures to cover external patrol growth. Actual
        -- admissions still count everyone until gone or forced cleanup.
        local _, _, v, p = counts(s, true)
        while v > limits.vehicles or p > limits.people do
            local victim: Request? = nil
            for _, r in requests do
                if not r.queued and r.stage ~= "leaving" and Data.services[r.service].work_s ~= 0 and (victim == nil
                    or Data.services[r.service].priority > Data.services[victim.service].priority
                    or (Data.services[r.service].priority == Data.services[victim.service].priority and r.order > victim.order)) then victim = r end
            end
            if victim == nil then break end
            depart(out, victim, "cancelled", "capacity_changed")
            local _, _, nextV, nextP = counts(s, true)
            v, p = nextV, nextP
        end
        for _, r in table.clone(requests) do step(out, r, s) end
        promote(out, s)
        return out
    end
    local function request(service: string, s: Scene): (string?, string?, {Action})
        local out: {Action} = {}
        if type(service) ~= "string" or Data.services[service] == nil then return nil, "unknown_service", out end
        if not validSnapshot(out, s) then return nil, "invalid_or_ended_scene", out end
        -- Start departures before considering requests in a different scene.
        for _, r in table.clone(requests) do
            if r.scene_id ~= s.id then depart(out, r, "cancelled", "scene_changed") end
        end
        -- An explicit repeat must still find its live request even after
        -- work changed or removed the target (e.g. during departure).
        for _, r in requests do
            if r.service == service then
                if r.scene_id == s.id and sameTarget(r, s) then return r.id, nil, out end
                return nil, "service_busy", out
            end
        end
        local target, why = findTarget(service, s)
        if target == nil then return nil, why, out end
        local reason, wait = eligibility(service, target, s)
        if reason ~= nil then return nil, reason, out end
        if clash(service) then return nil, "road_service_busy", out end
        if roadServices[service] and now < cooldown then return nil, "road_cooldown", out end
        local desired = if service == "police" then (if s.serious or s.chase ~= nil then 2 else 1) else 0
        if service == "police" and s.backup_units >= desired then return nil, "already_covered", out end
        serial += 1
        local c = s.chase
        local r: Request = {id = "service-" .. tostring(serial), service = service, target_id = target.id, target_kind = target.kind,
            scene_id = s.id, stage = "requested", queued = true, attempt = 0, token = 0, deadline = math.huge,
            rolling = roadServices[service] == true and c ~= nil and c.rolling == true,
            moves = 0, made = false, road_clear = true, count = 0, backup_goal = desired, order = serial,
            chase_id = if target.kind == "chase" and c ~= nil then c.id else nil, unit = s.unit, area = s.area, plate = s.plate}
        if roadServices[service] and not r.rolling and not choosePlace(r, s, nil) then return nil, "no_safe_place", out end
        wait = wait or sceneOrder(r, s)
        local admit = wait == nil and fits(s, r)
        if not admit then
            local _, q = counts(s)
            if not queuedServices[service] or q >= limits.queue then return nil, "capacity_full", out end
        end
        table.insert(requests, r)
        say(out, r, "request")
        if r.rolling then emit(out, r, "result").result = "searching_road" end
        if admit then deploy(out, r, s)
        else waitFor(out, r, s, wait, true) end
        return r.id, nil, out
    end
    local function report(id: string, what: string, token: number, s: Scene, observed: string?): (boolean, string?, {Action})
        local out: {Action} = {}
        if not validSnapshot(out, s) then return false, "invalid_or_ended_scene", out end
        if not Scene.id(id) or type(what) ~= "string" or not Scene.integer(token, 0, 1e9) then return false, "invalid_report", out end
        local r = find(id)
        if r == nil then return false, "unknown_request", out end
        if r.queued or token ~= r.token then return false, "stale_report", out end
        if now >= r.deadline then step(out, r, s); return false, "expired_report", out end
        if r.stage == "leaving" then
            if what == "gone" and (r.service ~= "police" or s.backup_units == 0) then
                gone(out, r); return true, nil, out
            end
            return false, "wrong_stage", out
        end
        -- An observed outcome is historical. Verify identity, but do not
        -- reapply placement rules to a car that may have already stopped.
        if r.stage == "ready" and roadServices[r.service] and results[what] then
            if r.scene_id ~= s.id or not sameTarget(r, s) then
                depart(out, r, "cancelled", if r.scene_id ~= s.id then "scene_changed" else "chase_ended")
                return false, "unsafe_scene", out
            end
            if observed ~= nil and observed ~= r.target_id then
                safety(out, r, s)
                return false, "wrong_target", out
            end
            roadResult(out, r, what)
            return true, nil, out
        end
        -- Completion may change the target (e.g. the fire is gone or patient
        -- transported). Require the exact assigned ID, not that it still exists.
        local emsOutcome = r.service == "ems" and (what == "treated" or what == "hospital")
        local standing = Data.services[r.service].work_s == 0
        local completing = (what == "work_finished" or emsOutcome) and r.stage == "working" and not standing
        if completing then
            if observed ~= r.target_id then return false, "wrong_target", out end
            if waterBlocked(r.service, s) then
                depart(out, r, "cancelled", "water_scene"); return false, "unsafe_scene", out
            end
            if r.service == "tow" and Scene.vehicle(s, r.target_id) ~= nil then
                local why, wait = eligibility(r.service, targetOf(r), s)
                if why ~= nil or wait ~= nil then depart(out, r, "cancelled", why or "unsafe_target"); return false, "unsafe_scene", out end
            elseif r.service == "coroner" then
                local p = Scene.person(s, r.target_id)
                if p ~= nil and (not p.dead or not p.death_confirmed) then
                    depart(out, r, "cancelled", "death_not_confirmed"); return false, "unsafe_scene", out
                end
            end
            if s.id ~= r.scene_id then depart(out, r, "cancelled", "scene_changed"); return false, "scene_changed", out end
            if r.chase_id ~= nil and (s.chase == nil or s.chase.id ~= r.chase_id or s.chase.vehicle_id ~= r.target_id) then
                depart(out, r, "cancelled", "chase_ended"); return false, "chase_ended", out
            end
        elseif not safety(out, r, s) then return false, "unsafe_scene", out end
        if what == "air_timeout" and r.service == "helicopter" and (r.stage == "requested" or r.stage == "en_route") then
            depart(out, r, "failed", "arrival_timeout")
        elseif (what == "blocked" or what == "crew_lost") and (r.stage == "requested" or r.stage == "en_route") then retry(out, r, s, what)
        elseif what == "treatment_failed" and r.service == "ems" and r.stage == "working" then
            if observed ~= r.target_id then return false, "wrong_target", out end
            depart(out, r, "failed", what)
        elseif what == "crew_lost" or what == "target_gone" then depart(out, r, "failed", what)
        elseif standing and what == "gone" and (r.stage == "working" or r.stage == "on_scene")
            and (r.service ~= "police" or s.backup_units == 0) then gone(out, r)
        elseif r.service == "police" then
            if what == "backup_stage" then
                if not pollBackup(out, r, s) then return false, "no_stage_change", out end
            else return false, "wrong_stage", out end
        elseif what == "spawned" and r.stage == "requested" then
            advance(out, r, "en_route", "drive_to")
            if r.rolling then r.deadline = now + Road.SEARCH_S
            elseif r.attempt == 1 and not queuedServices[r.service] then say(out, r, "en_route") end
            if r.service == "helicopter" then r.fuel = now + rules.fuel_s end
        elseif what == "moving" and r.stage == "en_route" and queuedServices[r.service] then
            if observed ~= r.target_id then return false, "wrong_target", out end
            -- The original drive deadline still applies. Replacements and
            -- repeated observations do not generate another radio update.
            if r.attempt == 1 and not r.announced then
                r.announced = true
                say(out, r, "en_route")
            end
        elseif what == "arrived" and r.stage == "en_route" and not r.rolling then
            advance(out, r, "on_scene", nil); say(out, r, "arrived")
        elseif what == "ready" and r.stage == "setting_up" then
            advance(out, r, "ready", nil)
            if r.rolling then emit(out, r, "result").result = "road_ready" end
            if r.service == "spike_strip" and s.chase ~= nil then
                for _, p in s.chase.places do
                    if p.id == r.place_id then r.deadline = math.min(r.deadline, now + p.police_eta - rules.safety_margin_s) end
                end
            end
        elseif roadServices[r.service] and what == "turned_around" and not r.road_clear then
            if not relocate(out, r, s) then roadResult(out, r, what) end
        elseif completing then
            if emsOutcome then emit(out, r, "result").result = what end
            finish(out, r)
        elseif (what == "sighting" or what == "lost_visual" or what == "area_clear") and r.service == "helicopter" and r.stage == "working" then
            if observed ~= r.target_id or (what == "area_clear" and r.target_kind ~= "area") then return false, "wrong_target", out end
            r.token += 1 -- do not extend the fuel or work deadline
            local a = emit(out, r, "result"); a.result = what
            say(out, r, "crew", if what == "sighting" then Data.messages.air_sighting
                elseif what == "lost_visual" then Data.messages.air_lost else Data.messages.air_clear)
        else return false, "wrong_stage", out end
        return true, nil, out
    end
    local function cancel(id: string): (boolean, {Action})
        local out: {Action} = {}
        if not sample(out) then return false, out end
        local r = find(id)
        if r == nil or r.stage == "leaving" then return false, out end
        depart(out, r, "cancelled", "player_cancelled")
        return true, out
    end
    local function clear(): {Action}
        local out: {Action} = {}
        sample(out); clearAll(out, "cleared")
        return out
    end
    local function list(): {View}
        local out: {View} = {}
        for _, r in requests do
            table.insert(out, {id = r.id, service = r.service, stage = r.stage, target_id = r.target_id,
                target_kind = r.target_kind, queued = r.queued, attempt = r.attempt, token = r.token,
                place_id = r.place_id, moves = r.moves, deadline = r.deadline})
        end
        return out
    end
    local function suggest(s: Scene): {Suggestion}
        local out: {Suggestion} = {}
        if not Scene.valid(s, limits.max_scene_items) or not s.on_duty or not s.alive or s.far then return out end
        local scoped = table.clone(s)
        scoped.target_id = nil
        local reasons = Data.suggestions
        for _, service in {"fire", "ems", "coroner", "helicopter", "supervisor", "tow", "police", "k9", "roadblock", "spike_strip"} do
            local target = findTarget(service, scoped)
            if service == "k9" and s.target_id ~= nil then
                local selected = table.clone(scoped)
                selected.target_id = s.target_id
                target = findTarget(service, selected) or target
            end
            local busy = clash(service)
            for _, r in requests do if r.service == service then busy = true end end
            if target ~= nil and not busy then
                local why, wait = eligibility(service, target, scoped)
                local c = scoped.chase
                local roadOK = not roadServices[service] or (now >= cooldown and c ~= nil and Road.pick(service, c, rules, nil) ~= nil)
                if why == nil and (wait == nil or queuedServices[service]) and roadOK and (service ~= "police" or scoped.backup_units < (if scoped.serious or c ~= nil then 2 else 1))
                    and (service ~= "k9" or target.kind == "person" or s.target_id == target.id)
                    and (service ~= "police" or s.serious or c ~= nil or #s.fires > 0) then
                    local key = if roadServices[service] then "road" else service
                    local suggestion: Suggestion = {service = service :: string, target_id = target.id,
                        reason = if wait ~= nil then wait.text_en else reasons[key]}
                    table.insert(out, suggestion)
                    if #out >= 2 then break end
                end
            end
        end
        return out
    end
    return {request = request, tick = tick, report = report, cancel = cancel, clear = clear, list = list, suggest = suggest}
end

return Services
