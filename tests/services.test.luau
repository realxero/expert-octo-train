--!nonstrict
local T = require("vise_test")
local Services = require("lfr/services/services")
local Data = require("lfr/services/data")
local Scene = require("lfr/services/scene")
local Road = require("lfr/services/road")

local function seeded(seed)
    return function()
        seed = seed * 16807 % 2147483647
        return (seed - 1) / 2147483646
    end
end
local function engine(time, random)
    return Services.new(function() return time.now end, random or seeded(19))
end
local function car(id)
    return {id = id, player = false, police = false, occupants = 0, evidence = false, released = false, unsafe = false}
end
local function person(id, hurt, dead)
    return {id = id, hurt = hurt == true, dead = dead == true, death_confirmed = dead == true, trapped = false, missing = false}
end
local function place(id)
    return {id = id, distance = 1000, travel_time = 5, width = 8, lanes = 2, bridge = false,
        tunnel = false, junction = false, curve = false, near_people = false, gap = true, crew_clear = true, police_eta = 100}
end
local function chase()
    return {id = "chase-1", vehicle_id = "wanted", vehicle_type = "car", speed = 20, heading = 90, time = 30,
        danger = 2, traffic = 1, people_nearby = false, hostage = false, child = false, police_near = false, places = {place("ahead")}}
end
local function scene()
    return {id = "scene-1", on_duty = true, alive = true, far = false, on_foot = true, road = true, water = false,
        serious = false, backup_units = 0, vehicles = {}, people = {}, fires = {}}
end
local function fixture(service)
    local s = scene()
    if service == "supervisor" then s.serious = true
    elseif service == "k9" then s.vehicles = {car("search-car")}; s.target_id = "search-car"
    elseif service == "tow" then s.vehicles = {car("tow-car")}; s.target_id = "tow-car"
    elseif service == "ems" then s.people = {person("patient", true, false)}; s.target_id = "patient"
    elseif service == "coroner" then s.people = {person("deceased", false, true)}; s.target_id = "deceased"
    elseif service == "fire" then s.fires = {{id = "fire-1"}}; s.target_id = "fire-1"
    elseif service == "helicopter" then s.search_id = "area-1"
    elseif service == "roadblock" or service == "spike_strip" then s.chase = chase() end
    return s
end
local ids = {"police", "supervisor", "k9", "helicopter", "tow", "ems", "fire", "coroner", "roadblock", "spike_strip"}
local function action(actions, kind)
    for _, a in actions do if a.kind == kind then return a end end
    return nil
end
local function view(e, id)
    for _, r in e.list() do if r.id == id then return r end end
    return nil
end
local function ask(e, service, s)
    local id, reason, actions = e.request(service, s)
    assert(id, reason)
    return id, actions
end
local function report(e, id, what, s, target)
    local v = assert(view(e, id))
    local ok, reason, actions = e.report(id, what, v.token, s, target)
    assert(ok, tostring(what) .. ": " .. tostring(reason))
    return actions
end
local function reach(e, id, s, goal)
    local r = assert(view(e, id))
    if goal == "requested" then return end
    if r.service == "police" then
        s.backup_units, s.backup_stage = 1, "en_route"
        e.tick(s)
        if goal == "en_route" then return end
        s.backup_stage = "on_scene"
        e.tick(s)
    else
        report(e, id, "spawned", s)
        if goal == "en_route" then return end
        report(e, id, "arrived", s)
    end
    if goal == "on_scene" then return end
    e.tick(s)
    if goal == "working" or goal == "setting_up" then return end
    if r.service == "police" or r.service == "supervisor" then
        assert(goal == "leaving")
        local ok, actions = e.cancel(id)
        T.truthy(ok and action(actions, if r.service == "police" then "dismiss_backup" else "leave"))
        return
    elseif r.service == "roadblock" or r.service == "spike_strip" then
        report(e, id, "ready", s)
        if goal == "ready" then return end
        report(e, id, "avoided", s)
        if goal == "passed" then return end
        e.tick(s)
    else
        report(e, id, "work_finished", s, r.target_id)
    end
    if goal == "done" then return end
    e.tick(s)
    if goal == "leaving" then return end
    if r.service == "police" then s.backup_units, s.backup_stage = 0, nil end
    report(e, id, "gone", s)
end

T.test("services content has all stable IDs and unique spoken lines with complete groups", function()
    local seen, counts = {}, {}
    T.equal(Data.schema_version, 1)
    for _, line in Data.lines do
        T.truthy(not seen[line.id])
        seen[line.id] = true
        T.truthy(line.speaker == "officer" or line.speaker == "dispatcher" or line.speaker == "crew")
        if line.situation == "request" then T.equal(line.speaker, "officer") end
        if line.situation == "crew" then T.equal(line.speaker, "crew") end
        T.truthy(line.id:find("^lfr%.services%."))
        T.truthy(#line.text_en <= 160 and line.text_en:match("^[A-Z].*[%.!?]$"))
        T.equal(line.text_en:find(":"), nil)
        local stripped = line.text_en:gsub("{unit}", ""):gsub("{area}", ""):gsub("{plate}", "")
        T.equal(stripped:find("[{}]"), nil)
        local group = line.service .. "." .. line.situation
        counts[group] = (counts[group] or 0) + 1
    end
    for _, service in ids do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        T.truthy(Data.services[service])
        for _, group in {"request", "en_route", "arrived", "finished", "delayed", "cancelled", "unavailable", "crew"} do
            T.truthy(counts[service .. "." .. group] >= (if group == "crew" then 3 else 4))
        end
    end
end)

T.test("every say action uses the speaker of its selected line or special message", function()
    local lines = {}
    for _, line in Data.lines do lines[line.id] = line end
    local function check(actions, role)
        local a = assert(action(actions, "say"))
        T.equal(a.speaker, role)
        if a.line_id then T.equal(a.speaker, lines[a.line_id].speaker) end
        T.equal(a.text:find("[{}]"), nil)
    end
    for _, roll in {0, 0.99} do
        T.wait(0)
        local e, s = engine({now = 0}, function() return roll end), fixture("helicopter")
        local id, actions = ask(e, "helicopter", s)
        check(actions, "officer")
        check(report(e, id, "spawned", s), if roll == 0 then "dispatcher" else "crew")
        check(report(e, id, "arrived", s), "crew")
        check(e.tick(s), "crew")
        check(report(e, id, "area_clear", s, "area-1"), "crew")
        local _, cancelled = e.cancel(id)
        check(cancelled, "dispatcher")
        e.clear()
    end
end)

T.test("all services leave without redundant removal, patrols remain delegated", function()
    for _, service in ids do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local time = {now = 0}
        local e, s = engine(time), fixture(service)
        local id, actions = ask(e, service, s)
        local a = assert(action(actions, if service == "police" then "ask_backup" else "spawn"))
        T.equal(a.request_id, id)
        T.equal(a.target_id, view(e, id).target_id)
        if service == "police" then
            T.equal(a.count, 1); T.equal(action(actions, "spawn"), nil)
        end
        reach(e, id, s, "leaving")
        T.equal(view(e, id).stage, "leaving")
        if service == "police" then s.backup_units, s.backup_stage = 0, nil end
        local final = report(e, id, "gone", s)
        local standing = service == "police" or service == "supervisor"
        T.equal(action(final, "state").stage, if standing then "cancelled" else "gone")
        T.equal(action(final, "remove"), nil)
        T.equal(#e.list(), 0)
    end
end)

T.test("timeouts on every bounded stage and exactly three arrival attempts", function()
    for _, goal in {"requested", "en_route"} do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local time, s = {now = 0}, fixture("supervisor")
        local e = engine(time)
        local id = ask(e, "supervisor", s)
        for attempt = 1, 3 do
            T.wait(0) -- keep independent cases within VISE's per-tick execution budget
            reach(e, id, s, goal)
            local r = view(e, id)
            T.equal(r.attempt, attempt)
            time.now = r.deadline
            local actions = e.tick(s)
            if attempt < 3 then
                T.truthy(action(actions, "remove"))
                T.truthy(action(actions, "spawn"))
                T.equal(view(e, id).attempt, attempt + 1)
            else
                T.equal(action(actions, "remove"), nil)
                T.truthy(action(actions, "leave"))
                T.equal(action(actions, "spawn"), nil)
                local final = report(e, id, "gone", s)
                T.equal(action(final, "state").stage, "failed")
                T.equal(action(final, "state").result, "arrival_timeout")
                T.equal(#e.list(), 0)
            end
        end
    end
    for _, goal in {"on_scene", "working", "done", "leaving", "setting_up", "ready", "passed"} do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local service = if goal == "setting_up" or goal == "ready" or goal == "passed" then "roadblock" else "tow"
        local time, s = {now = 0}, fixture(service)
        local e = engine(time)
        local id = ask(e, service, s)
        reach(e, id, s, goal)
        time.now = view(e, id).deadline
        local out = e.tick(s)
        if goal ~= "leaving" then
            T.equal(action(out, "remove"), nil)
            T.truthy(action(out, "leave"))
            if goal == "setting_up" or goal == "ready" then T.equal(out[1].kind, "clear_road") end
            T.equal(view(e, id).stage, "leaving")
            time.now = view(e, id).deadline
            out = e.tick(s)
        end
        T.truthy(action(out, "remove"))
        T.equal(action(out, "leave"), nil)
        T.equal(#e.list(), 0)
    end
end)

T.test("repeat for a removed target during departure returns the existing ID", function()
    local e, s = engine({now = 0}), fixture("tow")
    local id = ask(e, "tow", s)
    reach(e, id, s, "working")
    s.vehicles = {}
    report(e, id, "work_finished", s, "tow-car")
    e.tick(s)
    local repeatId, _, actions = e.request("tow", s)
    T.equal(repeatId, id); T.equal(#actions, 0)
    report(e, id, "gone", s)
    T.equal(#e.list(), 0)
end)

T.test("ground crews speak once on verified progress without renewing a deadline or changing the order", function()
    for _, service in { "tow", "ems", "coroner", "fire" } do
        T.wait(0)
        local time, s = {now = 0}, fixture(service)
        local e = engine(time)
        local id = ask(e, service, s)
        local before = view(e, id)
        T.equal(e.report(id, "moving", before.token, s, before.target_id), false)
        local spawned = report(e, id, "spawned", s)
        T.truthy(action(spawned, "drive_to"))
        T.equal(action(spawned, "say"), nil)
        local travel = view(e, id)
        T.equal(travel.stage, "en_route")
        time.now = 4
        T.equal(e.report(id, "moving", before.token, s, travel.target_id), false)
        T.equal(e.report(id, "moving", travel.token, s, "someone-else"), false)
        local moving = report(e, id, "moving", s, travel.target_id)
        T.equal(#moving, 1)
        T.equal(assert(action(moving, "say")).stage, "en_route")
        T.equal(view(e, id).token, travel.token)
        T.equal(view(e, id).deadline, travel.deadline)
        T.equal(#report(e, id, "moving", s, travel.target_id), 0)
        T.equal(assert(action(report(e, id, "arrived", s), "say")).stage, "on_scene")
        T.equal(e.report(id, "moving", view(e, id).token, s, travel.target_id), false)
    end
end)

T.test("a late movement observation expires silently at the original deadline", function()
    local time, s = {now = 0}, fixture("ems")
    local e = engine(time)
    local id = ask(e, "ems", s)
    report(e, id, "spawned", s)
    local first = view(e, id)
    time.now = first.deadline
    local ok, reason, out = e.report(id, "moving", first.token, s, first.target_id)
    T.truthy(not ok and reason == "expired_report")
    T.equal(action(out, "say"), nil)
    T.equal(action(out, "spawn").attempt, 2)
end)

T.test("a silent replacement can arrive even when the original crew never moved", function()
    local e, s = engine({now = 0}), fixture("tow")
    local id = ask(e, "tow", s)
    report(e, id, "spawned", s)
    local first = view(e, id)
    T.equal(action(report(e, id, "blocked", s), "say"), nil)
    T.equal(action(report(e, id, "spawned", s), "say"), nil)
    T.equal(e.report(id, "moving", first.token, s, first.target_id), false)
    T.equal(#report(e, id, "moving", s, first.target_id), 0)
    T.equal(assert(action(report(e, id, "arrived", s), "say")).stage, "on_scene")
end)

T.test("blocked retry cleans old attempt, rejects duplicate and late reports", function()
    local time, s = {now = 0}, fixture("tow")
    local e = engine(time)
    local id = ask(e, "tow", s)
    local again, _, actions = e.request("tow", s)
    T.equal(again, id); T.equal(#actions, 0)
    local old = view(e, id).token
    report(e, id, "spawned", s)
    T.equal(e.report(id, "spawned", old, s), false)
    local actions2 = report(e, id, "blocked", s)
    local remove, spawn = action(actions2, "remove"), action(actions2, "spawn")
    T.equal(remove.attempt, 1); T.equal(spawn.attempt, 2)
    T.equal(e.report(id, "arrived", old, s), false)
    T.equal(e.report("unknown", "arrived", 1, s), false)
    report(e, id, "blocked", s)
    local last = report(e, id, "blocked", s)
    T.truthy(action(last, "leave"))
    T.equal(action(last, "spawn"), nil)
    T.equal(action(report(e, id, "gone", s), "state").result, "blocked")
    T.equal(#e.list(), 0)
    T.equal(e.report(id, "gone", 1, s), false)
end)

T.test("priority queues reserve capacity and promote fire before EMS", function()
    local time, s = {now = 0}, scene()
    s.serious, s.search_id = true, "search"
    s.vehicles = {car("search-car")}
    local e = engine(time)
    local a = ask(e, "supervisor", s)
    local b = ask(e, "helicopter", s)
    local c = ask(e, "k9", s)
    s.people = {person("patient", true, false)}
    s.target_id = "patient"
    local ems = ask(e, "ems", s)
    s.fires = {{id = "flame"}}
    s.target_id = "flame"
    local fire = ask(e, "fire", s)
    T.truthy(view(e, ems).queued and view(e, fire).queued)
    e.cancel(a)
    T.equal(action(e.tick(s), "spawn"), nil) -- departure still reserves the last place
    report(e, a, "gone", s)
    local out = e.tick(s)
    T.equal(action(out, "spawn").request_id, fire)
    T.truthy(view(e, ems).queued)
    e.cancel(b); e.cancel(c)
    report(e, b, "gone", s); report(e, c, "gone", s)
    e.tick(s)
    T.truthy(view(e, ems).queued)
    reach(e, fire, s, "working")
    s.fires = {}
    report(e, fire, "work_finished", s, "flame")
    out = e.tick(s)
    T.equal(action(out, "spawn").request_id, ems)
    T.truthy(not view(e, ems).queued)
    e.clear()
    T.equal(#e.list(), 0)
end)

T.test("queued timeout and external patrol reservation prevent additional entities", function()
    local time, s = {now = 0}, scene()
    s.chase, s.serious = chase(), true
    s.backup_units, s.backup_stage = 2, "on_scene"
    local e = engine(time)
    local road = ask(e, "roadblock", s)
    local air = ask(e, "helicopter", s)
    -- 2 external patrols + 2 roadblock + 1 air. A third road unit cannot be
    -- requested because one road intervention is already active.
    T.equal(e.request("spike_strip", s), nil)
    s.fires = {{id = "flame"}}
    local fire, response = ask(e, "fire", s)
    T.equal(action(response, "result").result, "queued_capacity")
    T.truthy(view(e, fire).queued) -- entity budget is full despite one free request slot
    s.people = {person("patient", true, false)}
    s.target_id = "patient"
    local ems = ask(e, "ems", s)
    T.truthy(view(e, ems).queued)
    T.equal(view(e, ems).deadline, math.huge)
    time.now = Data.timeouts.requested
    e.tick(s)
    T.truthy(view(e, ems).queued and view(e, fire).queued)
    e.cancel(fire)
    e.tick(s)
    T.equal(view(e, ems).deadline, time.now + Data.timeouts.queue_idle)
    time.now = view(e, ems).deadline
    T.equal(action(e.tick(s), "state").result, "queue_timeout")
    T.equal(view(e, ems), nil)
    e.clear()
end)

T.test("crash order waits for fire, EMS, coroner and exact occupied tow target", function()
    local time, s = {now = 0}, scene()
    local a, b = car("car-a"), car("car-b")
    a.occupants, b.occupants = 1, 1
    s.vehicles = {a, b}
    local hurt, dead = person("patient", true, false), person("deceased", false, true)
    hurt.vehicle_id, dead.vehicle_id = a.id, b.id
    s.people = {hurt, dead}
    s.fires = {{id = "flame", vehicle_id = a.id}}
    local e = engine(time)
    s.target_id = "car-b"
    local tow = ask(e, "tow", s)
    s.target_id = "deceased"
    local coroner = ask(e, "coroner", s)
    s.target_id = "patient"
    local ems = ask(e, "ems", s)
    s.target_id = "flame"
    local fire = ask(e, "fire", s)
    T.truthy(view(e, ems).queued and view(e, coroner).queued and view(e, tow).queued)
    reach(e, fire, s, "working")
    s.fires = {}
    report(e, fire, "work_finished", s, "flame")
    T.equal(action(e.tick(s), "spawn").request_id, ems)
    T.truthy(view(e, coroner).queued and view(e, tow).queued)
    reach(e, ems, s, "working")
    T.equal(e.report(ems, "hospital", view(e, ems).token, s, "deceased"), false)
    table.remove(s.people, 1); a.occupants = 0
    report(e, ems, "hospital", s, "patient")
    T.equal(action(e.tick(s), "spawn").request_id, coroner)
    T.truthy(view(e, tow).queued)
    reach(e, coroner, s, "working")
    s.people = {}; b.occupants = 0
    report(e, coroner, "work_finished", s, "deceased")
    local out = e.tick(s)
    -- Fire and EMS are still leaving, so tow is held until a slot frees.
    if view(e, tow).queued then
        report(e, fire, "gone", s)
        out = e.tick(s)
    end
    local a2 = assert(action(out, "spawn"))
    T.equal(a2.target_id, "car-b")
    e.clear()
end)

T.test("an unrelated injury does not invent an ambulance or cancel a working coroner", function()
    local s = fixture("coroner")
    table.insert(s.people, person("another", true, false))
    local e = engine({now = 0})
    local id = ask(e, "coroner", s)
    T.truthy(not view(e, id).queued)
    reach(e, id, s, "working")
    s.target_id = "another"
    ask(e, "ems", s)
    e.tick(s)
    T.equal(view(e, id).stage, "working")
    e.clear()
end)

T.test("tow and coroner are conservative and safety is rechecked before work", function()
    for _, field in {"player", "police", "evidence", "occupants"} do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local s = fixture("tow")
        s.vehicles[1][field] = if field == "occupants" then 1 else true
        local e = engine({now = 0})
        T.equal(e.request("tow", s), nil)
        if field == "evidence" then
            s.vehicles[1].released = true
            T.truthy(e.request("tow", s))
        end
    end
    local s = fixture("coroner")
    local e = engine({now = 0})
    s.people[1].death_confirmed = false
    T.equal(e.request("coroner", s), nil)
    s.people[1].death_confirmed = true
    local id = ask(e, "coroner", s)
    reach(e, id, s, "on_scene")
    s.people[1].dead, s.people[1].death_confirmed = false, false
    local out = e.tick(s)
    T.truthy(action(out, "leave")); T.equal(action(out, "work_on"), nil)
    T.equal(action(out, "remove"), nil)
    T.equal(action(report(e, id, "gone", s), "state").result, "death_not_confirmed")
    local towScene = fixture("tow")
    id = ask(e, "tow", towScene)
    reach(e, id, towScene, "working")
    towScene.vehicles[1].occupants = 1
    local ok, why, leave = e.report(id, "work_finished", view(e, id).token, towScene, "tow-car")
    T.equal(ok, false); T.equal(why, "unsafe_scene")
    T.truthy(action(leave, "leave")); T.equal(action(leave, "remove"), nil)
    T.equal(action(report(e, id, "gone", towScene), "state").result, "occupied_vehicle")
    T.equal(#e.list(), 0)
end)

T.test("road place restrictions, vehicle exclusions, best candidate and result coverage", function()
    for _, service in {"roadblock", "spike_strip"} do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        for _, flag in {"bridge", "tunnel", "junction", "curve", "near_people", "gap", "crew_clear"} do
            T.wait(0) -- keep independent cases within VISE's per-tick execution budget
            local s = fixture(service)
            s.chase.places[1][flag] = flag ~= "gap" and flag ~= "crew_clear"
            T.equal(engine({now = 0}).request(service, s), nil)
        end
        for _, field in {"distance", "width", "lanes", "travel_time"} do
            T.wait(0) -- keep independent cases within VISE's per-tick execution budget
            local s = fixture(service)
            s.chase.places[1][field] = if field == "travel_time" then 600 elseif field == "lanes" then 1 else 1
            T.equal(engine({now = 0}).request(service, s), nil)
        end
        for _, result in {"hit", "avoided", "stopped", "turned_around", "never_came"} do
            T.wait(0) -- keep independent cases within VISE's per-tick execution budget
            local s, time = fixture(service), {now = 0}
            local e = engine(time)
            local air = ask(e, "helicopter", s)
            local id = ask(e, service, s)
            reach(e, air, s, "working")
            local sight = report(e, air, "sighting", s, "wanted")
            T.equal(action(sight, "result").result, "sighting")
            reach(e, id, s, "ready")
            local out = report(e, id, result, s)
            T.truthy(action(out, "clear_road"))
            T.equal(action(out, "result").result, result)
            T.equal(view(e, id).stage, "passed")
            e.tick(s); e.tick(s); report(e, id, "gone", s)
            T.equal(e.request(service, s), nil)
            time.now += Data.limits.road_cooldown_s
            T.truthy(e.request(service, s))
            e.clear()
        end
    end
    for _, kind in {"motorcycle", "bicycle", "large_truck", "bus", "unknown"} do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local s = fixture("spike_strip")
        s.chase.vehicle_type = kind
        T.equal(engine({now = 0}).request("spike_strip", s), nil)
    end
    for _, flag in {"hostage", "child", "police_near", "people_nearby"} do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local s = fixture("spike_strip")
        s.chase[flag] = true
        T.equal(engine({now = 0}).request("spike_strip", s), nil)
    end
    local s = fixture("spike_strip")
    s.chase.places[1].police_eta = 40
    T.equal(engine({now = 0}).request("spike_strip", s), nil)
    s = fixture("roadblock")
    s.chase.places[1].travel_time = 15
    local p = place("better"); p.travel_time = 2
    table.insert(s.chase.places, p)
    local e = engine({now = 0})
    local id = ask(e, "roadblock", s)
    T.equal(view(e, id).place_id, "better")
end)

T.test("route changes move once and chase end or police proximity clears road immediately", function()
    for _, service in {"roadblock", "spike_strip"} do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local s = fixture(service)
        local e = engine({now = 0})
        local id = ask(e, service, s)
        reach(e, id, s, "setting_up")
        s.chase.places = {place("elsewhere")}
        local out = e.tick(s)
        T.truthy(action(out, "clear_road") and action(out, "remove") and action(out, "spawn"))
        T.equal(view(e, id).moves, 1)
        T.equal(view(e, id).place_id, "elsewhere")
        s.chase.places = {place("third")}
        out = e.tick(s)
        T.equal(out[1].kind, "clear_road"); T.equal(out[2].kind, "leave")
        T.equal(action(out, "remove"), nil)
        report(e, id, "gone", s)
        T.equal(#e.list(), 0)
        e = engine({now = 0}); s = fixture(service)
        id = ask(e, service, s); reach(e, id, s, "setting_up")
        s.chase = nil
        out = e.tick(s)
        T.equal(out[1].kind, "clear_road"); T.equal(out[2].kind, "leave")
        T.equal(action(out, "remove"), nil)
        T.equal(action(report(e, id, "gone", s), "state").result, "chase_ended")
        T.equal(#e.list(), 0)
    end
    local s = fixture("spike_strip")
    local e = engine({now = 0})
    local id = ask(e, "spike_strip", s)
    reach(e, id, s, "ready")
    s.chase.police_near = true
    local close = e.tick(s)
    T.equal(close[1].kind, "clear_road"); T.equal(close[2].kind, "leave")
    report(e, id, "gone", s)
    T.equal(#e.list(), 0)
end)

T.test("helicopter fuel and sightings are bounded, report does not extend deadline", function()
    local time, s = {now = 0}, fixture("helicopter")
    local e = engine(time)
    local id = ask(e, "helicopter", s)
    reach(e, id, s, "working")
    local before = view(e, id).deadline
    local token = view(e, id).token
    report(e, id, "area_clear", s, "area-1")
    T.equal(e.report(id, "area_clear", token, s, "area-1"), false)
    T.equal(view(e, id).deadline, before)
    time.now = before
    T.truthy(action(e.tick(s), "leave"))
    report(e, id, "gone", s)
    T.equal(#e.list(), 0)
end)

T.test("cancel every stage and cut all services on off duty death travel or clock reset", function()
    for _, goal in {"requested", "en_route", "on_scene", "working", "done", "leaving", "setting_up", "ready", "passed"} do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local service = if goal == "setting_up" or goal == "ready" or goal == "passed" then "spike_strip" else "tow"
        local e, s = engine({now = 0}), fixture(service)
        local id = ask(e, service, s)
        reach(e, id, s, goal)
        local ok, out = e.cancel(id)
        T.equal(ok, goal ~= "leaving")
        T.equal(action(out, "remove"), nil)
        if goal == "leaving" then T.equal(#out, 0) else T.truthy(action(out, "leave")) end
        if goal == "setting_up" or goal == "ready" then T.equal(out[1].kind, "clear_road") end
        T.equal(e.cancel(id), false)
        local final = report(e, id, "gone", s)
        T.equal(action(final, "state").result, if goal == "leaving" then "gone" else "player_cancelled")
        T.equal(#e.list(), 0)
        T.equal(e.cancel(id), false)
    end
    for _, reason in {"off", "death", "travel", "reset"} do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local s, time = fixture("roadblock"), {now = 100}
        s.serious = true
        local e = engine(time)
        local police = ask(e, "police", s)
        T.equal(view(e, police).attempt, 1)
        ask(e, "roadblock", s); ask(e, "helicopter", s)
        if reason == "off" then s.on_duty = false
        elseif reason == "death" then s.alive = false
        elseif reason == "travel" then s.far = true
        else time.now = 0 end
        local out = e.tick(s)
        T.truthy(action(out, "dismiss_backup") and action(out, "remove") and action(out, "clear_road"))
        T.equal(#e.list(), 0)
    end
end)

T.test("suggest is nonmutating; inputs and malformed updates fail closed", function()
    local e = engine({now = 0})
    local s = scene()
    T.equal(e.request("bogus", s), nil)
    T.equal(e.request("tow", nil), nil)
    s.fires = {{id = "flame"}}
    s.people = {person("patient", true, false)}
    local suggestions = e.suggest(s)
    T.truthy(#suggestions <= 2 and #suggestions > 0)
    T.equal(suggestions[1].service, "fire")
    T.equal(suggestions[2].service, "ems")
    T.equal(#e.list(), 0)
    s = fixture("tow")
    local id = ask(e, "tow", s)
    s.vehicles[1].id = "changed"
    T.truthy(action(e.tick(s), "leave"))
    T.equal(action(report(e, id, "gone", s), "state").result, "target_gone")
    T.equal(view(e, id), nil)
    for _, mutate in {
        function(x) x.on_duty = "true" end,
        function(x) x.vehicles[0] = car("bad") end,
        function(x) x.backup_units = 99 end,
        function(x) x.chase = chase(); x.chase.speed = 0/0 end,
        function(x) x.people = {person("dup", false, false), person("dup", false, false)} end,
    } do
        s = fixture("tow"); mutate(s)
        T.equal(e.request("tow", s), nil)
    end
    local time = {now = 0}
    s = fixture("tow"); e = engine(time, function() return 0/0 end)
    id = ask(e, "tow", s)
    time.now = 0/0
    T.truthy(action(e.tick(s), "remove"))
    T.equal(#e.list(), 0)
end)

T.test("patrol goal counts existing officers and reports the existing aggregate stage", function()
    local s = scene()
    s.serious, s.backup_units, s.backup_stage = true, 1, "on_scene"
    local e = engine({now = 0})
    local id, out = ask(e, "police", s)
    T.equal(action(out, "ask_backup").count, 1)
    T.equal(action(out, "spawn"), nil)
    s.backup_units, s.backup_stage = 2, "en_route"
    report(e, id, "backup_stage", s)
    T.equal(view(e, id).stage, "en_route")
    T.equal(e.report(id, "backup_stage", view(e, id).token, s), false)
    s.backup_stage = "on_scene"
    report(e, id, "backup_stage", s)
    e.tick(s)
    T.equal(e.report(id, "work_finished", view(e, id).token, s), false)
    local ok
    ok, out = e.cancel(id)
    T.truthy(ok and action(out, "dismiss_backup"))
    T.equal(action(e.tick(s), "dismiss_backup"), nil)
    T.equal(action(out, "remove"), nil)
    s.backup_units, s.backup_stage = 0, nil
    report(e, id, "gone", s)
    T.equal(#e.list(), 0)
end)

T.test("fire can work on trapped people or unsafe cars, K9 can search for a missing person", function()
    local cases = {
        {service = "fire", kind = "person", p = {id = "trapped", hurt = true, dead = false,
            death_confirmed = false, trapped = true, missing = false}},
        {service = "fire", kind = "vehicle", v = car("unsafe")},
        {service = "k9", kind = "person", p = person("missing", false, false)},
    }
    for _, case in cases do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local s = scene()
        if case.v then case.v.unsafe = true; s.vehicles = {case.v}; s.target_id = case.v.id
        else
            if case.service == "k9" then case.p.missing = true end
            s.people = {case.p}; s.target_id = case.p.id
        end
        local e = engine({now = 0})
        local id = ask(e, case.service, s)
        T.equal(view(e, id).target_kind, case.kind)
        reach(e, id, s, "working")
        report(e, id, "work_finished", s, s.target_id)
        e.tick(s); report(e, id, "gone", s)
        T.equal(#e.list(), 0)
    end
end)

T.test("external patrol growth evicts a lower priority service, queued cancellation creates no entity", function()
    local s, time = fixture("roadblock"), {now = 0}
    s.serious = true
    local e = engine(time)
    ask(e, "roadblock", s); ask(e, "helicopter", s)
    local supervisor = ask(e, "supervisor", s)
    reach(e, supervisor, s, "working")
    s.backup_units, s.backup_stage = 2, "on_scene"
    local out = e.tick(s)
    local leaving = assert(action(out, "leave"))
    T.equal(view(e, supervisor).stage, "working")
    T.equal(leaving.service, "helicopter")
    T.equal(action(out, "remove"), nil)
    T.equal(action(e.tick(s), "leave"), nil)
    T.equal(action(report(e, leaving.request_id, "gone", s), "state").result, "capacity_changed")
    e.clear()
    local s2 = fixture("ems")
    s2.fires = {{id = "fire"}}
    e = engine(time)
    local id, actions = ask(e, "ems", s2)
    T.truthy(view(e, id).queued)
    T.equal(action(actions, "spawn"), nil)
    local _, cancelled = e.cancel(id)
    T.equal(action(cancelled, "remove"), nil)
    T.equal(#e.list(), 0)
end)

T.test("water, off duty, invalid scene, no chase and high traffic are refused", function()
    for _, service in ids do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local s = fixture(service)
        s.on_duty = false
        T.equal(engine({now = 0}).request(service, s), nil)
        s.on_duty, s.water = true, true
        if service ~= "helicopter" then T.equal(engine({now = 0}).request(service, s), nil) end
    end
    for _, service in {"roadblock", "spike_strip"} do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local s = fixture(service)
        s.chase.traffic = 3
        T.equal(engine({now = 0}).request(service, s), nil)
        s.chase = nil
        T.equal(engine({now = 0}).request(service, s), nil)
    end
    local s = fixture("tow")
    local e = engine({now = 0})
    local id = ask(e, "tow", s)
    report(e, id, "crew_lost", s)
    T.equal(view(e, id).attempt, 2)
    s.alive = nil
    T.truthy(action(e.tick(s), "remove"))
    T.equal(#e.list(), 0)
end)

local function tracked(raw)
    local owned, roads, leaving = {}, {}, {}
    local backup = false
    local function apply(actions)
        for _, a in actions do
            local key = a.request_id .. "/" .. tostring(a.attempt)
            if a.kind == "spawn" then
                T.truthy(not owned[key]); owned[key] = true
            elseif a.kind == "leave" then
                T.truthy(owned[key] and not roads[key] and not leaving[key])
                leaving[key] = true
            elseif a.kind == "remove" then
                T.truthy(owned[key] and not roads[key])
                owned[key], leaving[key] = nil, nil
            elseif a.kind == "set_up" then
                T.truthy(owned[key]); roads[key] = true
            elseif a.kind == "clear_road" then roads[key] = nil
            elseif a.kind == "ask_backup" then backup = true
            elseif a.kind == "dismiss_backup" then backup = false end
        end
        return actions
    end
    return {
        request = function(...) local id, why, a = raw.request(...); return id, why, apply(a) end,
        report = function(id, what, ...)
            local ok, why, a = raw.report(id, what, ...)
            if ok and what == "gone" then
                local state = assert(action(a, "state"))
                local key = id .. "/" .. tostring(state.attempt)
                if state.service ~= "police" then
                    T.truthy(owned[key] and leaving[key] and not roads[key])
                    owned[key], leaving[key] = nil, nil
                end
            end
            return ok, why, apply(a)
        end,
        cancel = function(...) local ok, a = raw.cancel(...); return ok, apply(a) end,
        tick = function(...) return apply(raw.tick(...)) end,
        clear = function() return apply(raw.clear()) end,
        list = raw.list,
        empty = function() return next(owned) == nil and next(roads) == nil and next(leaving) == nil and not backup end,
    }
end

T.test("one thousand seeded runs drain every request and owned attempt", function()
    local random = seeded(4201)
    for i = 1, 1000 do
        T.wait(0) -- keep independent cases within VISE's per-tick execution budget
        local service = ids[math.floor(random() * #ids) + 1]
        local time, s = {now = 0}, fixture(service)
        local e = tracked(engine(time, random))
        local id = ask(e, service, s)
        local goals = if service == "roadblock" or service == "spike_strip" then
            {"requested", "en_route", "on_scene", "setting_up", "ready", "passed", "done", "leaving"}
            elseif service == "police" or service == "supervisor" then {"requested", "en_route", "on_scene", "working", "leaving"}
            else {"requested", "en_route", "on_scene", "working", "done", "leaving"}
        local goal = goals[math.floor(random() * #goals) + 1]
        reach(e, id, s, goal)
        assert(view(e, id))
        if random() < 0.5 then
            local ok, out = e.cancel(id)
            T.equal(ok, goal ~= "leaving")
            if ok then T.truthy(action(out, if service == "police" then "dismiss_backup" else "leave")) end
            T.equal(action(out, "remove"), nil)
            if service == "police" then s.backup_units, s.backup_stage = 0, nil end
            report(e, id, "gone", s)
        else
            for _ = 1, 5 do
                time.now += 1000
                e.tick(s)
            end
            if (service == "police" or service == "supervisor") and (goal == "on_scene" or goal == "working") then
                T.equal(view(e, id).stage, "working")
                if service == "police" then s.backup_units, s.backup_stage = 0, nil end
                e.cancel(id)
                time.now += Data.timeouts.leaving
                e.tick(s)
            end
        end
        T.equal(#e.list(), 0)
        T.equal(#e.clear(), 0)
        T.truthy(e.empty())
    end
end)

local function startWork(e, id, s, time)
    report(e, id, "spawned", s)
    time.now += 60
    report(e, id, "arrived", s)
    T.equal(action(e.tick(s), "work_on").request_id, id)
end

T.test("a crash keeps EMS and tow queued across dispatch, travel and treatment", function()
    local time, s = {now = 0}, fixture("ems")
    local e = engine(time)
    s.vehicles = {car("wreck")}
    s.vehicles[1].occupants, s.people[1].vehicle_id = 1, "wreck"
    s.fires = {{id = "flame", vehicle_id = "wreck"}}
    local ems = ask(e, "ems", s)
    s.target_id = "wreck"
    local tow = ask(e, "tow", s)
    s.target_id = "flame"
    local fire = ask(e, "fire", s)
    -- Dispatch takes a minute before the engine can roll.
    time.now = 60
    e.tick(s)
    startWork(e, fire, s, time)
    time.now += 90
    T.equal(action(e.tick(s), "state"), nil)
    T.truthy(view(e, ems).queued and view(e, tow).queued)
    s.fires = {}
    report(e, fire, "work_finished", s, "flame")
    T.equal(action(e.tick(s), "spawn").request_id, ems)
    report(e, fire, "gone", s)
    T.wait(0)
    startWork(e, ems, s, time)
    time.now += 90
    e.tick(s)
    T.truthy(view(e, tow).queued)
    s.people, s.vehicles[1].occupants = {}, 0
    report(e, ems, "hospital", s, "patient")
    T.equal(action(e.tick(s), "spawn").request_id, tow)
    T.equal(view(e, tow).attempt, 1)
    e.clear()
end)

T.test("missing fire rescue gets one reminder and unrelated supervision cannot defer queue timeout", function()
    for _, service in {"ems", "tow"} do
        T.wait(0)
        local time, s = {now = 0}, fixture(service)
        local e = engine(time)
        s.serious = true
        local supervisor = ask(e, "supervisor", s)
        startWork(e, supervisor, s, time)
        s.fires = {{id = "flame", vehicle_id = if service == "tow" then "tow-car" else nil}}
        local id, out = ask(e, service, s)
        local reminders = 0
        for _, a in out do
            if a.kind == "say" and a.text == Data.messages.need_fire.text_en then
                T.equal(a.speaker, "dispatcher")
                reminders += 1
            end
        end
        T.equal(reminders, 1)
        local deadline = time.now + Data.timeouts.queue_idle
        for _, at in {time.now + 90, deadline - 1} do
            time.now = at
            T.equal(action(e.tick(s), "say"), nil)
            T.truthy(view(e, id).queued)
        end
        time.now = deadline
        local expired = e.tick(s)
        T.equal(action(expired, "state").result, "queue_timeout")
        T.equal(action(expired, "remove"), nil)
        T.equal(view(e, id), nil)
        T.equal(view(e, supervisor).stage, "working")
        e.clear()
    end
end)

T.test("patrol and supervisor stay on duty after the two minute mark until they leave", function()
    local time, s = {now = 0}, fixture("supervisor")
    local e = engine(time)
    local patrol = ask(e, "police", s)
    local supervisor = ask(e, "supervisor", s)
    s.backup_units, s.backup_stage = 2, "en_route"
    report(e, patrol, "backup_stage", s)
    report(e, supervisor, "spawned", s)
    time.now, s.backup_stage = 60, "on_scene"
    report(e, patrol, "backup_stage", s)
    report(e, supervisor, "arrived", s)
    e.tick(s)
    for _, elapsed in {90, 120, 121, 3600} do
        time.now = 60 + elapsed
        T.equal(#e.tick(s), 0)
        for _, id in {patrol, supervisor} do
            T.equal(view(e, id).stage, "working")
            T.equal(view(e, id).deadline, math.huge)
        end
    end
    for _, id in {patrol, supervisor} do
        T.equal(e.report(id, "work_finished", view(e, id).token, s, s.id), false)
        T.equal(view(e, id).stage, "working")
    end
    local out = report(e, supervisor, "gone", s)
    T.equal(action(out, "remove"), nil)
    T.equal(view(e, supervisor), nil)
    s.backup_units, s.backup_stage = 0, nil
    for _ = 1, 3 do T.equal(action(e.tick(s), "dismiss_backup"), nil) end
    T.equal(#e.list(), 0)
end)

T.test("one patrol on scene stays when a second unit never arrives", function()
    local time, s = {now = 0}, fixture("supervisor")
    local e = engine(time)
    local id, actions = ask(e, "police", s)
    T.equal(action(actions, "ask_backup").count, 2)
    s.backup_units, s.backup_stage = 1, "en_route"
    e.tick(s)
    time.now, s.backup_stage = 60, "on_scene"
    e.tick(s)
    for _, at in {90, 150, 240, 480} do
        time.now = at
        local out = e.tick(s)
        T.equal(action(out, "dismiss_backup"), nil)
        T.equal(action(out, "ask_backup"), nil)
    end
    T.equal(view(e, id).stage, "working")
    local ok, out = e.cancel(id)
    T.truthy(ok and action(out, "dismiss_backup"))
    s.backup_units, s.backup_stage = 0, nil
    T.equal(action(e.tick(s), "state").result, "player_cancelled")
    T.equal(#e.list(), 0)
end)

T.test("tow waits for its own patient even while fire rescue has not been called", function()
    local time, s = {now = 0}, fixture("ems")
    local e = engine(time)
    s.vehicles = {car("wreck")}
    s.people[1].vehicle_id, s.vehicles[1].occupants = "wreck", 1
    local ems = ask(e, "ems", s)
    startWork(e, ems, s, time)
    s.fires, s.target_id = {{id = "smoke", vehicle_id = "wreck"}}, "wreck"
    local tow, out = ask(e, "tow", s)
    T.equal(out[2].text, Data.messages.need_fire.text_en)
    time.now += Data.timeouts.queue_idle
    T.equal(#e.tick(s), 0)
    T.equal(view(e, tow).deadline, math.huge)
    s.people, s.vehicles[1].occupants = {}, 0
    report(e, ems, "hospital", s, "patient")
    e.tick(s)
    T.equal(view(e, tow).deadline, time.now + Data.timeouts.queue_idle)
    report(e, ems, "gone", s)
    time.now += Data.timeouts.queue_idle
    T.equal(action(e.tick(s), "state").result, "queue_timeout")
    T.equal(#e.list(), 0)
end)

T.test("ready does not accept a different car or chase and still clears an unsafe road", function()
    for _, change in {"chase", "vehicle", "observed"} do
        T.wait(0)
        local s = fixture("spike_strip")
        local e = engine({now = 0})
        local id = ask(e, "spike_strip", s)
        reach(e, id, s, "ready")
        s.chase.speed = 0
        if change == "chase" then s.chase.id = "second"
        elseif change == "vehicle" then s.chase.vehicle_id = "other" end
        local ok, _, out = e.report(id, "hit", view(e, id).token, s, if change == "observed" then "other" else "wanted")
        T.equal(ok, false)
        T.equal(action(out, "result"), nil)
        T.equal(out[1].kind, "clear_road"); T.equal(out[2].kind, "leave")
        report(e, id, "gone", s)
    end
end)

T.test("a ready road result clears gear before reporting even after the car stops in traffic", function()
    for _, service in {"roadblock", "spike_strip"} do
        for _, outcome in {"stopped", "hit", "avoided", "turned_around", "never_came"} do
            T.wait(0)
            local time, s = {now = 0}, fixture("ems")
            local e = engine(time)
            local ems = ask(e, "ems", s)
            startWork(e, ems, s, time)
            -- A road crew travels for 60 s while EMS works for 90 s.
            s.chase = chase()
            local p = s.chase.places[1]
            p.travel_time, p.distance = 60, 1800
            local id = ask(e, service, s)
            report(e, id, "spawned", s)
            time.now += 60
            p.travel_time, p.distance, p.police_eta = 0, 600, 40
            report(e, id, "arrived", s)
            T.truthy(action(e.tick(s), "set_up"))
            time.now += 2
            p.distance, p.police_eta = 300, 25
            report(e, id, "ready", s)
            time.now += 15
            s.chase.speed, s.chase.traffic = 0, 3
            s.chase.people_nearby, s.chase.police_near, s.chase.places = true, true, {}
            local token = view(e, id).token
            T.equal(e.report(id, outcome, token - 1, s), false)
            local out = report(e, id, outcome, s)
            T.equal(out[1].kind, "clear_road")
            T.equal(action(out, "result").result, outcome)
            T.equal(action(out, "remove"), nil)
            T.equal(view(e, id).stage, "passed")
            T.equal(e.report(id, outcome, token, s), false)
            report(e, ems, "treated", s, "patient")
            e.clear()
        end
    end
end)

T.test("a visible crew leaves once and retains its cancellation reason until gone or timeout", function()
    for _, why in {"not_hurt", "scene_changed", "player_cancelled"} do
        T.wait(0)
        local time, s = {now = 0}, fixture("ems")
        local e = engine(time)
        local id = ask(e, "ems", s)
        startWork(e, id, s, time)
        local old = view(e, id).token
        time.now += 90
        local out
        if why == "player_cancelled" then
            local ok, actions = e.cancel(id)
            T.truthy(ok)
            out = actions
        else
            if why == "not_hurt" then s.people[1].hurt = false else s.id = "scene-2" end
            out = e.tick(s)
        end
        T.equal(action(out, "remove"), nil)
        T.equal(action(out, "state"), nil)
        T.equal(action(out, "leave").token, view(e, id).token)
        T.equal(view(e, id).stage, "leaving")
        T.equal(e.report(id, "gone", old, s), false)
        time.now += Data.timeouts.leaving - 1
        local waiting = e.tick(s)
        T.equal(action(waiting, "leave"), nil)
        T.equal(action(waiting, "remove"), nil)
        if why == "player_cancelled" then
            time.now += 1
            out = e.tick(s)
            T.equal(action(out, "remove").request_id, id)
        else
            out = report(e, id, "gone", s)
            T.equal(action(out, "remove"), nil)
        end
        T.equal(action(out, "state").stage, "cancelled")
        T.equal(action(out, "state").result, why)
        T.equal(#e.list(), 0)
    end
end)

T.test("a new fire does not interrupt the medics treating their patient", function()
    local time, s = {now = 0}, fixture("ems")
    local e = engine(time)
    local ems = ask(e, "ems", s)
    startWork(e, ems, s, time)
    local token = view(e, ems).token
    time.now += 30
    s.fires, s.target_id = {{id = "flame"}}, "flame"
    T.equal(#e.tick(s), 0)
    local fire = ask(e, "fire", s)
    startWork(e, fire, s, time)
    T.equal(view(e, ems).stage, "working")
    T.equal(view(e, ems).target_id, "patient")
    T.equal(view(e, ems).token, token)
    s.people = {}
    local out = report(e, ems, "hospital", s, "patient")
    T.equal(action(out, "result").result, "hospital")
    T.equal(action(e.tick(s), "leave").request_id, ems)
    report(e, ems, "gone", s)
    time.now += 90
    s.fires = {}
    report(e, fire, "work_finished", s, "flame")
    T.equal(action(e.tick(s), "leave").request_id, fire)
    report(e, fire, "gone", s)
    T.equal(#e.list(), 0)
end)

T.test("road dispatch stages once and keeps looking until equipment can actually go down", function()
    for _, service in {"roadblock", "spike_strip"} do
        T.wait(0)
        local s, time = fixture(service), {now = 0}
        local e = engine(time)
        s.chase.rolling, s.chase.places = true, {}
        local id, start = ask(e, service, s)
        T.truthy(action(start, "spawn"))
        T.equal(action(start, "result").result, "searching_road")
        T.equal(e.request(service, s), id)
        T.equal(e.request(if service == "roadblock" then "spike_strip" else "roadblock", s), nil)
        local staged = report(e, id, "spawned", s)
        T.truthy(action(staged, "drive_to"))
        T.equal(action(staged, "say"), nil)
        T.equal(e.report(id, "arrived", view(e, id).token, s), false)
        time.now = 7
        T.equal(action(e.tick(s), "set_up"), nil)
        local p = place("straight")
        p.distance, p.travel_time, p.bridge = 60, 0, true
        s.chase.places = {p}
        T.equal(action(e.tick(s), "set_up"), nil)
        p.bridge, s.chase.people_nearby = false, true
        T.equal(action(e.tick(s), "set_up"), nil)
        s.chase.people_nearby, p.distance = false, 30
        T.equal(action(e.tick(s), "set_up"), nil)
        p.distance = 60
        T.truthy(action(e.tick(s), "set_up"))
        T.equal(view(e, id).place_id, "straight")
        T.equal(view(e, id).stage, "setting_up")
        time.now += 0.6
        p.distance = 48
        T.equal(action(report(e, id, "ready", s), "result").result, "road_ready")
        s.chase.rolling = false
        T.truthy(action(e.tick(s), "clear_road"))
        report(e, id, "gone", s)
    end
end)

T.test("no cooldown for undelivered gear, bounded scouting, and no reuse across chases", function()
    local s, time = fixture("roadblock"), {now = 0}
    local e = engine(time)
    s.chase.rolling, s.chase.places = true, {}
    local id = ask(e, "roadblock", s)
    report(e, id, "spawned", s)
    time.now = 45
    local timeout = e.tick(s)
    T.truthy(action(timeout, "clear_road"))
    T.equal(action(timeout, "result").result, "road_timeout")
    T.equal(action(timeout, "say"), nil)
    report(e, id, "gone", s)
    id = ask(e, "spike_strip", s)
    s.chase.vehicle_id = "replacement"
    T.truthy(action(e.tick(s), "clear_road"))
    report(e, id, "gone", s)
    s.chase.vehicle_type = "motorcycle"
    T.equal(e.request("spike_strip", s), nil)
    s.chase.rolling = "bad"
    T.equal(Scene.valid(s, Data.limits.max_scene_items), false)
end)

T.test("six assigned patrols still leave space for emergency care", function()
    local s, time = fixture("ems"), { now = 0 }
    s.backup_units, s.backup_stage = 6, "en_route"
    T.truthy(Scene.valid(s, Data.limits.max_scene_items))
    local e = engine(time)
    local id, out = ask(e, "ems", s)
    T.truthy(action(out, "spawn"))
    T.equal(view(e, id).queued, false)
    reach(e, id, s, "working")
    T.equal(action(e.tick(s), "leave"), nil)
    s.backup_units = 7
    T.equal(Scene.valid(s, Data.limits.max_scene_items), false)
end)
