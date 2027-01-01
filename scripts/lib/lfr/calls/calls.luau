--!strict
-- Callouts in the game: dispatch offers a call, you take it, drive there, hear the people and settle it.
--
--   none -> offered -> en_route -> on_scene -> none
--
-- When a call comes and which one, its states and the radio lines are up to callouts/dispatch, which knows nothing of the
-- game. This module gives it what is true in the game and does what its events say. One way out for every call: `clean_up`.
-- Only callouts with a row in data/callout_scenes are played, and only where data/callout_places has a place for them.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Keybinds = require("lfr/core/keybinds")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Store = require("lfr/core/store")
local Text = require("lfr/core/text")
local Content = require("lfr/callouts/content")
local Dispatch = require("lfr/callouts/dispatch")
local Packs = require("lfr/community/packs")
local Radio = require("lfr/callouts/radio")
local Callouts = require("lfr/data/callouts")
local Scenes = require("lfr/data/callout_scenes")
local Spots = require("lfr/data/callout_places")
local RadioLines = require("lfr/data/radio_lines")
local Offenses = require("lfr/data/offenses")
local Personalities = require("lfr/data/personalities")
local Agencies = require("lfr/data/agencies")
local Assignment = require("lfr/duty/assignment")
local Native = require("lfr/world/native")
local CaseFile = require("lfr/stop/case_file")
local Lookup = require("lfr/stop/lookup")
local Person = require("lfr/stop/person")
local Age = require("lfr/data/age_bands")
local Prompt = require("lfr/stop/prompt")
local Interview = require("lfr/calls/interview")
local People = require("lfr/calls/people")
local Field = require("lfr/calls/field")
local Plans = require("lfr/data/fieldwork")
local Things = require("lfr/calls/things")
local Priority = require("lfr/calls/priority")
local Bank = require("lfr/armed/bank")
local Warrant = require("lfr/calls/warrant")
local Incidents = require("lfr/data/incidents")
local GameUI = require("game_ui")

local t = Text.t

local Calls: Types.Module = { name = "calls" }

local NEAR_M, FAR_M = 150, 3000 -- a call is this far away
local CLOSEST = 4 -- one of these many
local LOOK_S = 1 -- between two looks at which places are in reach
local CHECK_S = 0.25
local MAKE_M = 50 -- from the place, when its people are made
local THERE_M = 30 -- from the people, when you have arrived
local TALK_M, LEAVE_TALK_M = 3, 6
local LEFT_M, LEFT_S = 200, 8 -- you drove off again
local SHOT_M = 60 -- closer than this the people hear your shots
local SURE_S = 6 -- to press the key a second time, which gives the call up
local MILE_M = 1609
local TEST_M = 35 -- a test call is so far ahead of you
local COLOR, WAYPOINT = 0x333FC632, 0x85C4987B -- as the marker of the traffic stop
local ROUTE_SLOT, ROUTE_COLOR = 2, 0x0490DEB3 -- VISE's notes on routes: slot 0 is the player's own, the colour is a mission's
local NOBODY = string.rep("\0", 16)

type Now = {
    token: number,
    call: Content.Callout,
    place: Spots.Place,
    case: Interview.Case?, -- once you took it
    group: People.Group?,
    things: Things.Set?, -- once the people are there
    field: Field.Job?,
    priority: Priority.Job?,
    ending: string?,
    staged: boolean,
    guided: boolean?,
    marker: number?,
    route: boolean,
    shots: boolean, -- they run from you
    stop: string?, -- closed contact, only after records accepted it
    fits: boolean?, -- did you decide what fits, see core/events
    prompt: Prompt.Prompt,
    check: number,
    away: number,
    sure: number,
}

local duty, player, shared = State.now.duty, State.now.player, State.now.call
local dispatch: typeof(Dispatch.new({} :: any, os.clock, math.random, {} :: any))? = nil
local now: Now? = nil
local clearing: Bank.After? = nil

local function clear_bank(me: string?, dt: number)
    local a = clearing
    if a ~= nil and not Bank.finish(a, me, dt) then clearing = nil end
end
local stage: string? = nil -- of a traffic stop
local reach: { [string]: { Spots.Place } } = {} -- by kind, the closest first
local look = 0.0
local last: string? = nil -- the callout before
local forced: Spots.Place? = nil -- for a test: the next call is here
local AUTO = "lfr.dispatch_available"
local first_shift: ("new" | "pending")? = nil

local scenes: { [string]: Content.Scene } = {}
for _, s in Scenes do
    scenes[s.id] = s
end
-- Several definitions can share one kind of place. Only pass finished IDs to the automatic picker.
local ready: { Content.Callout } = {}
local playable: { [string]: { string } } = {} -- the kind of place -> its callouts
for _, c in Callouts do
    if scenes[c.id] ~= nil or Incidents[c.id] ~= nil then
        table.insert(ready, c)
        local list = playable[c.location_type] or {}
        table.insert(list, c.id)
        playable[c.location_type] = list
    end
end

local function allowed(id: string): boolean
    if not Packs.allows(id) then return false end
    local def = Incidents[id]
    if def == nil or forced ~= nil then return true end
    return Settings.get("priority_calls") and (not def.warrant or Warrant.source() ~= nil)
end

local function tell(id: string, values: { [string]: any }?, slow: boolean?)
    Events.emit("notice", { topic = "call", id = id, values = values, slow = slow })
end

local function key(id: string): string
    return Keybinds.label(id, State.now.pad)
end

local function unit(): string
    local agency = Agencies.get(duty.agency)
    return Assignment.unit(agency)
end

-- Keep the duty announcement. Checking in replaces only the waiting dispatch instructions.
local function brief(station: boolean)
    if first_shift and duty.on and dispatch ~= nil and Settings.get("callouts") then
        if first_shift == "new" then
            -- A requested call or stop can create history before the first radio check-in.
            first_shift = "pending"
            Store.set(AUTO, "pending")
        end
        local id = if station and Settings.get("patrol_car") then "call.first_station" else "call.first_shift"
        Events.emit("notice", { topic = "call.availability", id = id, values = { unit = unit(), menu = key("menu") }, slow = true })
    end
end

local function check_in(on: any)
    if type(on) ~= "boolean" or not duty.on or not Settings.get("callouts") or dispatch == nil then
        return
    end
    if first_shift or shared.automatic ~= on then
        first_shift, shared.automatic = nil, on
        Store.set(AUTO, on)
    end
    Events.emit("notice", { topic = "call.availability", id = if on then "call.available" else "call.paused" })
end

local function radio(d: typeof(assert(dispatch)), situation: string, place: string)
    local values = { unit = unit(), location = place }
    local parts = {}
    local first = Radio.first(situation)
    for _, speaker in { first, if first == "officer" then "dispatcher" else "officer" } do
        local line = d.radio(speaker, situation, values)
        if line ~= nil then
            table.insert(parts, t(if speaker == "officer" then "talk.you" else "call.dispatch", { line = line.text }))
        end
    end
    if #parts > 0 then
        Events.emit("speech", { title = t("call.radio"), body = table.concat(parts, "\n") })
    end
end

local function say_dispatch(line: string)
    Events.emit("speech", { title = t("call.radio"), body = t("call.dispatch", { line = line }) })
end

-- From you to a point, on the map.
local function far_from(x: number, y: number): number?
    local me = player.ped
    if me == nil then
        return nil
    end
    local px, py = Native.position(me)
    return if px ~= nil and py ~= nil then math.sqrt((px - x) ^ 2 + (py - y) ^ 2) else nil
end

local function look_around(dt: number)
    look -= dt
    if look > 0 then
        return
    end
    look = LOOK_S
    table.clear(reach)
    local x, y = Native.position(player.ped or "")
    if x == nil or y == nil then
        return
    end
    local far: { [Spots.Place]: number } = {}
    for _, p in Spots do
        local m = math.sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2)
        if playable[p.kind] ~= nil and m >= NEAR_M and m <= FAR_M then
            far[p] = m
            local list = reach[p.kind] or {}
            table.insert(list, p)
            reach[p.kind] = list
        end
    end
    for _, list in reach do
        table.sort(list, function(a, b) return far[a] < far[b] end)
    end
end

local function available(): boolean
    local me = player.ped
    return duty.on and Settings.get("callouts") and (now ~= nil or not shared.talking) and stage == nil and not State.now.custody.on and me ~= nil and player.visible
        and not Native.is_dead(me)
end

local function context(): Dispatch.Context
    local kinds: { [string]: boolean } = {}
    local n = now
    if n ~= nil then
        kinds[n.call.location_type] = true -- an offer stays good while you drive around
    else
        for kind in reach do
            kinds[kind] = true
        end
    end
    return { on_duty = duty.on, available = available(), location_types = kinds }
end

local function unmark(n: Now)
    if n.marker ~= nil then
        pcall(GameUI.remove_blip, n.marker)
        n.marker = nil
    end
end

local function mark(n: Now, x: number, y: number, z: number)
    unmark(n)
    local at = { x = x, y = y, z = z }
    local id, err = GameUI.blip({ coords = at, style = WAYPOINT, color = COLOR, text = n.call.title })
    if id == nil then
        id, err = GameUI.blip({ coords = at, style = WAYPOINT, color = COLOR }) -- no text hook
    end
    if id == nil then
        Log.once("calls.marker", "calls: no marker: " .. tostring(err))
    end
    n.marker = id
end

local function guide_vehicle(n: Now, set: Things.Set?)
    if n.guided or set == nil or set.step ~= "hold" or not set.waiting then return end
    local job = set.jobs[#set.jobs]
    if job == nil then return end
    n.guided = true
    mark(n, job.spot.x, job.spot.y, job.spot.z)
    tell("field.approach_vehicle", nil, true)
    Log.info("calls: waiting for approach to vehicle " .. n.call.id)
end

local function stop_route(n: Now)
    if n.route then
        n.route = false
        Native.call("PATH::_STOP_ROUTE_IN_GPS_SLOT", "i32->", ROUTE_SLOT)
    end
end

-- However a call ends.
local function clean_up(immediate: boolean?)
    local n = now
    now = nil -- first, so that nothing below can end it twice
    shared.stage, shared.title, shared.with, shared.priority = nil, nil, nil, false
    shared.vehicle, shared.acting = nil, nil
    shared.token, shared.place, shared.line, shared.deadline = nil, nil, nil, nil
    table.clear(shared.pending)
    Interview.close()
    Lookup.hold(nil)
    if n == nil then
        return
    end
    Prompt.drop(n.prompt)
    if n.field ~= nil then Field.stop(n.field) end
    if n.priority ~= nil then Priority.stop(n.priority, immediate) end
    stop_route(n)
    unmark(n)
    if n.group ~= nil then
        People.release(n.group, if n.shots then player.ped else nil)
    end
    if n.things ~= nil then
        Things.release(n.things)
    end
end

local function set_stage(n: Now, name: string)
    shared.stage, shared.title = name, n.call.title
end

local ENDED: { [string]: string } = {
    offer_timeout = "call.missed", scene_unavailable = "call.nobody", entity_lost = "call.lost", player_cancelled = "call.given_up",
    unavailable = "call.passed",
}

-- Keep the dispatch reason for older tools. The previous stage and
-- detail distinguish deliberate cancellation from an automatic shutdown.
local function log_event(e: Dispatch.Event, detail: string?)
    local extra = ""
    if e.state == "cancelled" then
        extra = ", from " .. (e.previous or "unknown")
        if detail ~= nil then extra ..= ", detail " .. detail end
    end
    Log.info(string.format("calls: %s %s%s%s%s", e.callout_id, e.state, if e.reason ~= nil then ", " .. e.reason else "",
        if e.outcome_id ~= nil then ", " .. e.outcome_id else "", extra))
end

-- Everything dispatch says comes through here, each event once.
local function on_event(d: typeof(assert(dispatch)), e: Dispatch.Event?, _err: string?, detail: string?)
    if e == nil then
        return
    end
    log_event(e, detail)
    if e.save_error ~= nil then
        Log.once("calls.save", "calls: the list of recent calls is not saved: " .. e.save_error)
    end
    if e.state == "offered" then
        local call = e.definition
        if call == nil or call.id ~= e.callout_id
            or (Incidents[call.id] == nil and (scenes[call.id] == nil or scenes[call.id].id ~= call.id)) then
            on_event(d, d.cancel(e.token, "scene_unavailable"))
            return
        end
        local list = reach[call.location_type]
        local place = forced
        if place == nil and list ~= nil and #list > 0 then
            place = list[math.random(math.min(CLOSEST, #list))]
        end
        if place == nil then
            on_event(d, d.cancel(e.token, "scene_unavailable"))
            return
        end
        local n: Now = { token = e.token, call = call, place = place, case = nil, group = nil, things = nil, staged = false, marker = nil, route = false, shots = false, fits = nil,
            prompt = Prompt.new(), check = 0, away = 0, sure = 0 }
        now, last = n, call.id
        shared.token, shared.place, shared.line, shared.deadline = n.token, place.name, call.dispatch_line, e.deadline
        set_stage(n, "offered")
        say_dispatch(call.dispatch_line .. " " .. t("call.where", { place = place.name }))
        tell("call.offered", { title = call.title, place = place.name, accept = key("accept"), decline = key("decline"),
            miles = string.format("%.1f", (far_from(place.x, place.y) or 0) / MILE_M) }, true)
        return
    end
    local n = now
    if n == nil or n.token ~= e.token then
        return
    end
    local scene = scenes[n.call.id]
    if e.state == "accepted" and Incidents[n.call.id] == nil and (scene == nil or scene.id ~= n.call.id or scene.titles[scene.subject] == nil) then
        on_event(d, d.cancel(n.token, "scene_unavailable"))
        return
    end
    if e.radio_situation ~= nil then
        radio(d, e.radio_situation, n.place.name)
    end
    if e.state == "accepted" then
        shared.deadline = nil
        if Incidents[n.call.id] ~= nil then
            n.priority = Priority.new(n.call, n.place.x, n.place.y)
            if n.priority == nil then
                on_event(d, d.cancel(n.token, "scene_unavailable"))
                return
            end
            shared.priority = true
        else
            shared.pending = table.clone(scene.titles)
            n.case = Interview.new_case(n.call, scene, math.random)
        end
        on_event(d, d.advance(n.token, "en_route"))
    elseif e.state == "en_route" then
        local _, _, z = Native.position(player.ped or "")
        mark(n, n.place.x, n.place.y, z or 0)
        local ok, started = Native.call("VISE::_START_GPS_ROUTE", "i32,u32,u32,v3,h->i32", ROUTE_SLOT, ROUTE_COLOR, 0, n.place.x,
            n.place.y, z or 0, NOBODY)
        n.route = ok and started == 1
        set_stage(n, "en_route")
        tell("call.en_route", { place = n.place.name, key = key("decline") }, true)
    elseif e.state == "on_scene" then
        stop_route(n)
        set_stage(n, "on_scene")
        tell("call.on_scene", nil, true)
    else -- it is over
        clean_up()
        Events.emit("call.over", { stop = n.stop, id = n.call.id, fits = n.fits, result = if e.state == "resolved" or e.state == "declined" then e.state
            elseif e.state == "expired" then "missed" elseif e.reason == "player_cancelled" and not n.shots then "abandoned" else "cancelled" })
        local id = if n.ending ~= nil then n.ending elseif e.state == "resolved" or e.reason == nil then nil elseif n.shots then "call.shots"
            elseif e.reason == "scene_unavailable" and n.staged then "field.missing" else ENDED[e.reason]
        if id ~= nil then
            tell(id)
        end
    end
end

local function cancel(reason: string, detail: string?)
    local d, n = dispatch, now
    if d ~= nil and n ~= nil then
        local e, err = d.cancel(n.token, reason)
        on_event(d, e, err, detail)
        clean_up() -- whatever dispatch says
    end
end

-- What you decided goes on record and closes the call.
local function settle(n: Now, decision: string)
    local d, case = dispatch, n.case
    local outcome = if case ~= nil then Interview.outcome(case, decision) else nil
    if d == nil or case == nil or outcome == nil or now ~= n or shared.stage ~= "on_scene" or not Interview.heard_all(case)
        or (decision == "cite" and (case.offense == nil or outcome ~= case.truth)) then
        return
    end
    local work = n.field
    if work == nil or work.phase ~= "done" or not Field.intact(work) then return end
    local subject = case.scene.subject
    local who = case.people[subject]
    local contact = CaseFile.open_contact(who)
    local recorded = false
    local citations: { { id: string, fine: number } } = {}
    if contact ~= nil then
        local bound, why = d.bindPerson(n.token, subject, contact.person)
        local updates: { Dispatch.RecordUpdate }? = nil
        if bound then
            updates, why = d.planResolution(n.token, outcome)
        end
        if updates ~= nil then
            for _, u in updates do
                for _, id in u.offense_ids do
                    local offense = Person.offense(id)
                    if u.disposition == "citation" and offense ~= nil then
                        table.insert(citations, { id = id, fine = Person.fine(offense, math.random) })
                    end
                end
            end
        else
            Log.info("calls: not settled: " .. tostring(why))
        end
        -- Even a refused finish is terminal. Do not reopen the contact or repeat the court handoff.
        recorded = CaseFile.close_contact(contact, citations, updates ~= nil) and updates ~= nil
    end
    if recorded and contact ~= nil then
        n.stop = contact.stop
        n.fits = true -- once all the statements are in, the officer may also let them go
        on_event(d, d.resolve(n.token, outcome))
        local c = citations[1]
        local offense = if c ~= nil then Person.offense(c.id) else nil
        if c ~= nil and offense ~= nil then
            tell("call.cited", { name = who.name, offense = offense.name, fine = c.fine }, true)
        else
            tell(if case.call.id == "lfr.callout.gator_queue" then "field.verified" else "call.cleared", nil, true)
        end
    else -- no records: the call still ends, and nobody claims that something was written down
        cancel("record_refused")
        tell("call.no_record", nil, true)
    end
    say_dispatch(t("call.code4"))
end

local function on_accept()
    local d, n = dispatch, now
    if d == nil or n == nil or shared.stage ~= "offered" then
        tell("call.none")
        return
    end
    if not available() then -- a stop can begin between the last tick and the key press
        cancel("unavailable")
        return
    end
    on_event(d, d.accept(n.token))
end

local function on_decline()
    local d, n = dispatch, now
    if d == nil or n == nil then
        tell("call.none")
    elseif shared.stage == "offered" then
        on_event(d, d.decline(n.token))
    elseif n.priority ~= nil and Priority.moving(n.priority) then
        tell("incident.park")
    elseif n.sure > 0 then
        cancel("player_cancelled", "confirmed_decline")
    else
        n.sure = SURE_S
        tell("call.sure", { key = key("decline") })
    end
end

-- From the menu: a call now instead of in a minute or two. Another one than the last when there is a choice.
local function on_request()
    local d = dispatch
    if d == nil or not duty.on then
        tell("car.off_duty")
        return
    elseif now ~= nil or not available() or d.status() ~= "ready" then
        tell("call.busy")
        return
    end
    local ids: { string }, others: { string }, preferred: { string } = {}, {}, {}
    for kind in reach do
        for _, id in playable[kind] do
            if not allowed(id) then continue end
            table.insert(ids, id)
            if id ~= last then
                table.insert(others, id)
                if Assignment.prefers(duty.agency, kind) then table.insert(preferred, id) end
            end
        end
    end
    local list = if #preferred > 0 then preferred elseif #others > 0 then others else ids
    if #list == 0 then
        tell("call.no_place")
        return
    end
    on_event(d, d.startById(list[math.random(#list)], context()))
end

-- From the page Test: this very call, a few steps ahead of you.
local function on_test(id: any)
    local d, me = dispatch, player.ped
    if d == nil or not duty.on then
        tell("car.off_duty")
        return
    elseif now ~= nil or me == nil or not available() or d.status() ~= "ready" then
        tell("call.busy")
        return
    end
    local kind: string? = nil
    for _, c in ready do
        if c.id == id then
            kind = c.location_type
        end
    end
    local x, y = Native.position(me)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", Native.vehicle(me) or me)
    if kind == nil or x == nil or y == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number" then
        tell("call.no_place")
        return
    end
    forced = { kind = kind, name = t("test.here"), x = x + fx * TEST_M, y = y + fy * TEST_M }
    local e, why = d.startById(id, { on_duty = true, available = true, location_types = { [kind] = true } })
    on_event(d, e)
    forced = nil
    if e == nil then
        Log.info("calls: test call not started: " .. tostring(why))
        tell("call.busy")
    end
end

local function talk_to(n: Now, me: string, dt: number)
    local g, case = n.group, n.case
    if g == nil or case == nil then
        return
    end
    local on_foot = player.visible and stage == nil and not State.now.custody.on and Native.vehicle(me) == nil
    local x, y, z = Native.position(me)
    local best: string?, best_m = nil, math.huge
    for _, s in g.list do
        local px, py, pz = Native.position(s.ped or "")
        local m = math.huge
        if x ~= nil and y ~= nil and z ~= nil and px ~= nil and py ~= nil and pz ~= nil then
            m = math.sqrt((px - x) ^ 2 + (py - y) ^ 2 + (pz - z) ^ 2)
        end
        if Interview.slot() == s.slot and (m > LEAVE_TALK_M or not on_foot) then
            Interview.close()
        end
        if m < best_m then
            best, best_m = s.slot, m
        end
    end
    local slot = best
    local ped = if slot ~= nil then People.of(g, slot) else nil
    if slot == nil or ped == nil or not on_foot or best_m > TALK_M or Interview.is_on() then
        Prompt.drop(n.prompt)
        return
    end
    -- The menu callback can arrive before the next position or death check, or after changing speakers.
    local function here(): boolean
        if now ~= n or shared.stage ~= "on_scene" or not available() or player.ped ~= me or Native.vehicle(me) ~= nil
            or (Interview.is_on() and shared.with ~= ped) or People.lost(g) or People.of(g, slot) ~= ped then
            return false
        end
        local px, py, pz = Native.position(me)
        local sx, sy, sz = Native.position(ped)
        if px == nil or py == nil or pz == nil or sx == nil or sy == nil or sz == nil then return false end
        local reach = if Interview.is_on() then LEAVE_TALK_M else TALK_M
        return (px - sx)^2 + (py - sy)^2 + (pz - sz)^2 <= reach^2
    end
    local label = t("call.talk", { who = case.scene.titles[slot] })
    Prompt.offer(n.prompt, ped, label, dt, function()
        if n.prompt.on == label and Interview.start(case, slot, function(decision: string) settle(n, decision) end, here, ped) then
            People.look_at(ped, me)
            shared.with = ped
            Interview.greet(case, slot, ped)
        end
    end)
end

local function finish_priority(d: typeof(assert(dispatch)), n: Now, job: Priority.Job, result: string)
    local booked = result == "booked"
    local outcome = n.call.outcomes[if booked then 2 elseif result == "referred" then 3 else 1]
    local c, who, check = job.custody, job.who, job.warrant
    if outcome == nil or who == nil or (booked and (c == nil or not c.cuffed or #job.proof == 0
        or (if check ~= nil then #c.charges ~= 0 else #c.charges ~= 1 or c.charges[1] ~= job.def.offense))) then
        n.ending = "incident.no_record"
        cancel("record_refused")
        return
    end
    if check ~= nil then
        local current = CaseFile.current()
        local bound = current ~= nil and d.bindPerson(n.token, "subject", current.person)
        local plan = if bound then d.planResolution(n.token, outcome.id) else nil
        local expected = if booked then "arrest" else "contact"
        local valid = current ~= nil and plan ~= nil and #plan == 1 and plan[1].disposition == expected
            and plan[1].person_id == current.person and #plan[1].offense_ids == 0
        local stop = if valid then Warrant.finish(check, booked) else nil
        if stop == nil then
            n.ending = "incident.no_record"
            cancel("record_refused")
            return
        end
        n.stop = stop
        if booked then Events.emit("stop.booked", { stop = stop, warrant = true, charges = {}, improper = false }) end
    elseif booked or #outcome.record_updates > 0 then
        local contact = CaseFile.open_contact(who)
        local recorded = false
        if contact ~= nil then
            local bound = d.bindPerson(n.token, n.call.people_involved[1].id, contact.person)
            local plan = if bound then d.planResolution(n.token, outcome.id) else nil
            local ok = plan ~= nil and #plan == 1 and plan[1].person_id == contact.person
                and (if booked then plan[1].disposition == "arrest" and #plan[1].offense_ids == 1 and plan[1].offense_ids[1] == job.def.offense
                    else plan[1].disposition == "contact" and #plan[1].offense_ids == 0)
            local charges = if booked and c ~= nil then c.charges else nil
            recorded = CaseFile.close_contact(contact, {}, ok, charges, { [job.def.offense] = job.proof }) and ok
        end
        if not recorded or contact == nil then
            n.ending = "incident.no_record"
            cancel("record_refused")
            return
        end
        n.stop = contact.stop
        if booked and c ~= nil then
            Events.emit("stop.booked", { stop = contact.stop, warrant = false, charges = c.charges, improper = false })
        end
    end
    n.fits = true
    local transferred = booked and c ~= nil and c.transferred
    local complete = d.resolve(n.token, outcome.id)
    if complete == nil then
        n.ending = "incident.no_record"
        cancel("record_refused")
        return
    end
    on_event(d, complete, nil)
    tell(if transferred then "pickup.received" elseif result == "referred" then "inquiry.follow"
        elseif booked and check ~= nil then "wcheck.served"
        elseif booked then "incident.booked" else "incident.cleared", nil, true)
    say_dispatch(t("call.code4"))
end

local function run_priority(d: typeof(assert(dispatch)), n: Now, job: Priority.Job, me: string, dt: number)
    n.sure = math.max(0, n.sure - dt)
    local result = Priority.tick(job, me, dt)
    if now ~= n then return end
    if result == "arrived" then
        on_event(d, d.advance(n.token, "on_scene"))
    elseif result == "traffic" and job.lane ~= nil then
        local contact, index = job.lane.contact, job.lane.outcome
        local outcome = if index ~= nil then n.call.outcomes[index] else nil
        local bound = contact ~= nil and d.bindPerson(n.token, "driver", contact.person)
        local plan = if bound and outcome ~= nil then d.planResolution(n.token, outcome.id) else nil
        if contact == nil or outcome == nil or plan == nil or #plan ~= 1 or plan[1].person_id ~= contact.person then
            n.ending = "lane.unresolved"
            cancel("record_refused")
            return
        end
        n.stop, n.fits = contact.stop, true
        local resolved = d.resolve(n.token, outcome.id)
        if resolved == nil then
            n.ending = "lane.unresolved"
            cancel("record_refused")
            return
        end
        on_event(d, resolved, nil)
        tell("lane.closed")
        say_dispatch(t("call.code4"))
        return
    elseif result == "booked" or result == "cleared" or result == "referred" then
        finish_priority(d, n, job, result)
        return
    elseif result ~= nil then
        if job.bank ~= nil then
            clear_bank(nil, 0)
            clearing = Bank.handoff(job.bank, job.x, job.y, result)
            if clearing ~= nil then job.bank = nil end -- only the officer and guards remain
        end
        n.ending = if result == "unfinished" then "lane.unresolved" elseif result == "revoked" then "wcheck.invalid" elseif result == "medical" then "incident.medical" elseif result == "lost" then "incident.lost"
            elseif result == "timeout" then "incident.timeout"
            elseif job.phase == "cast" then "incident.cast_missing"
            elseif job.phase == "load" then "incident.prop_missing"
            elseif job.phase == "equip" then "incident.equipment" else "incident.unavailable"
        cancel(if result == "failed" then "scene_unavailable" else "entity_lost", "priority_" .. result)
        return
    end
    if shared.stage ~= "on_scene" then
        guide_vehicle(n, job.set)
        return
    end
    n.check -= dt
    if n.check > 0 then return end
    n.check = 0.75
    local h = Priority.target(job, me)
    if h == nil or not Native.exists(h) then
        unmark(n)
        return
    end
    local x, y, z = Native.position(h)
    if x ~= nil and y ~= nil and z ~= nil then mark(n, x, y, z) end
end

local function run(d: typeof(assert(dispatch)), n: Now, me: string, dt: number)
    if n.priority ~= nil then
        run_priority(d, n, n.priority, me, dt)
        return
    end
    local case = n.case
    if case == nil or case.scene == nil or case.scene.id ~= n.call.id or case.people[case.scene.subject] == nil then
        cancel("scene_unavailable", "scene_missing")
        return
    end
    n.sure = math.max(0, n.sure - dt)
    local g = n.group
    if g ~= nil then
        if People.lost(g) then -- every tick: nothing below may ask about somebody who is gone
            cancel("entity_lost", "cast_lost")
            return
        end
        local made = People.tick(g, me, dt)
        if made == "failed" then
            cancel("scene_unavailable", "cast_failed")
            return
        elseif made ~= "ready" then
            return
        end
        local ok, shooting = Native.call("PED::IS_PED_SHOOTING", "h->b", me)
        local x, y = Native.position(People.of(g, case.scene.subject) or "")
        if ok and shooting == true and x ~= nil and y ~= nil and (far_from(x, y) or math.huge) <= SHOT_M then
            Log.info("calls: shots, the people run")
            n.shots = true
            cancel("entity_lost", "shots")
            return
        end
        if not n.staged then
            n.staged = true
            for _, actor in g.list do
                local person = case.people[actor.slot]
                if person ~= nil then person.age = Age.draw(actor.model, math.random()) end
            end
            local set = Things.new(n.call.id, case.truth, g)
            n.things = set
            if set == nil or Plans[n.call.id] == nil then
                cancel("scene_unavailable", "props_missing")
                return
            end
            n.field = Field.new(case, set)
        end
        if n.things ~= nil then
            Things.tick(n.things, me, dt)
        end
    end
    local done = false
    if n.field ~= nil and shared.stage == "on_scene" then
        guide_vehicle(n, n.things)
        local result = Field.tick(n.field, n.prompt, me, available(), dt)
        if result == "failed" then
            Log.info("calls: field lost or incomplete " .. n.call.id .. " step " .. n.field.at)
            cancel("scene_unavailable", "field_lost")
            return
        end
        done = result == "done"
    end
    Interview.tick(dt)
    if now ~= n then
        return
    end
    n.check += dt
    if n.check < CHECK_S then
        return
    end
    local step = n.check
    n.check = 0
    local at = if g ~= nil then People.of(g, case.scene.subject) else nil
    local x, y, z = n.place.x, n.place.y, 0
    if at ~= nil then
        local px, py, pz = Native.position(at)
        x, y, z = px or x, py or y, pz or z
    end
    local far = far_from(x, y) or math.huge
    if g == nil then
        if far <= MAKE_M then
            local slots = {}
            for _, p in n.call.people_involved do
                table.insert(slots, p.id)
            end
            n.group = People.new(n.place.x, n.place.y, slots, math.random)
        end
    elseif shared.stage == "en_route" then
        if far <= THERE_M then
            mark(n, x, y, z)
            on_event(d, d.advance(n.token, "on_scene"))
        end
    elseif done then
        talk_to(n, me, step)
    end
    n.away = if n.group ~= nil and far > LEFT_M then n.away + step else 0
    if n.away >= LEFT_S then
        cancel("player_cancelled", "left_area")
    end
end

-- Closes the call at once, without a word: the shift is over, you died, or the mod goes away.
local function shut(reason: string, detail: string?)
    clear_bank(nil, 0)
    local d = dispatch
    if d ~= nil then
        local e = d.shutdown(reason)
        if e ~= nil then
            log_event(e, detail)
        end
    end
    clean_up(true)
end

function Calls.start()
    local d = Dispatch.new(Store, function() return State.now.clock end, math.random,
        { callouts = ready, radio_lines = RadioLines, offenses = Offenses, personalities = Personalities }, allowed)
    dispatch = d
    -- Existing players keep automatic offers. A new patrol stays quiet until the officer checks in.
    local ok, saved = pcall(Store.get, AUTO)
    local book = CaseFile.book()
    first_shift = if ok and saved == "pending" then "pending"
        elseif ok and saved == nil and d.historyStatus() == "new" and (book == nil or book.status() == "new") then "new" else nil
    shared.automatic = if ok and type(saved) == "boolean" then saved else not first_shift
    brief(false) -- reloaded while on duty
    Log.info("calls: list of recent calls: " .. d.historyStatus())
    Events.on("key.accept", on_accept)
    Events.on("key.decline", on_decline)
    Events.on("call.request", on_request)
    Events.on("call.test", on_test)
    Events.on("call.availability", check_in)
    Events.on("services.treated", function(e: any)
        local n = now
        if n ~= nil and n.priority ~= nil and type(e) == "table" and type(e.ped) == "string" and type(e.model) == "string" then
            Priority.treated(n.priority, e.ped, e.model)
        end
    end)
    Events.on("stop.stage", function(name: any)
        stage = name
    end)
    Events.on("duty.changed", function(e: any)
        if not e.on then
            shut("off_duty")
        else
            brief(e.station == true)
        end
    end)
    Events.on("setting.changed", function(e: any)
        if (e.id == "priority_calls" or e.id == "callouts") and not e.value then clear_bank(nil, 0) end
        if e.id == "priority_calls" and not e.value and now ~= nil and Incidents[now.call.id] ~= nil then
            if now.priority == nil or not Priority.moving(now.priority) then cancel("player_cancelled", "setting_disabled") end
        elseif e.id == "callouts" then
            if e.value then
                brief(false)
            else
                cancel(if shared.stage == "offered" then "unavailable" else "player_cancelled", "setting_disabled")
            end
        end
    end)
    Events.on("module.failed", function(name: any)
        if name == Calls.name then -- no more ticks for us
            shut("unload")
            Things.remove_all(player.ped)
            dispatch = nil
        end
    end)
end

function Calls.tick(dt: number)
    if clearing ~= nil then clear_bank(if duty.on and now == nil then player.ped else nil, dt) end
    local d = dispatch
    Things.tick_old(player.ped, dt)
    if d == nil then
        return
    elseif d.status() == "loading" then
        local status = d.loadStep()
        if status ~= "loading" then
            Log.info("calls: content " .. status)
        end
        return
    elseif not duty.on then
        return
    end
    local me = player.ped
    if me == nil or Native.is_dead(me) then
        if now ~= nil then
            shut("death", if me == nil then "officer_missing" else "officer_dead")
        end
        return
    end
    local n = now
    if n ~= nil and shared.stage ~= "offered" then
        run(d, n, me, dt)
        return
    end
    look_around(dt)
    local ctx = context()
    if n == nil and not shared.automatic then
        ctx.available = false -- Busy pauses new offers only. Keep explicit requests and accepted calls alive.
    end
    on_event(d, d.tick(ctx))
end

function Calls.stop(reason: string)
    if reason ~= "shutdown" then
        shut(if reason == "reload" then "reload" else "unload")
        Things.remove_all(player.ped)
    end
end

return Calls
