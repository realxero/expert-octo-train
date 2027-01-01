--!nonstrict
-- Callouts in a stand-in for the game: people who come late, unseen or not at all, roofs, roads, and a player who drives off.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Store = require("lfr/core/store")
local History = require("lfr/callouts/history")
local Native = require("lfr/world/native")
local Text = require("lfr/core/text")
local Plans = require("lfr/data/fieldwork")
local Walking = require("lfr/world/walking")
local Nearby = require("lfr/world/nearby")
local Settings = require("lfr/core/settings")
local Places = require("lfr/data/callout_places")
local Scenes = require("lfr/data/callout_scenes")
local Things = require("lfr/data/callout_things")
local Callouts = require("lfr/data/callouts")
local Models = require("lfr/data/people_models")
local CaseFile = require("lfr/stop/case_file")
local Interview = require("lfr/calls/interview")
local GameUI = require("game_ui")
local Calls = require("lfr/calls/calls")

local ME, CAR = T.handle(1), T.handle(2)
local now = State.now
local world = { me = { x = 0, y = 0, z = 4 }, car = nil, dead = false, people = {}, road = false, busy = 0, never = false, ground = 3, made = 0, things = {}, wall = false, no_things = false, late = nil, physics = true, absent = nil, collision = true }
local told, spoken, list, prompt, blips, routes = {}, {}, nil, nil, {}, 0

local GATOR, GATOR_2 = "0xD824844D21A18524", "0x2BAC3FDB15AB81A9" -- vise-validate: model-hash
local reptiles = { [GATOR] = true, [GATOR_2] = true }
for _, info in Things do
    for _, item in info do
        if item.kind == "animal" then
            for _, model in item.models do reptiles[model] = true end
        end
    end
end
Walking.to = function(h, x, y, z)
    local o = world.people[h]
    if not o or o.gator or world.stuck then return false end
    world.walks += 1
    o.x, o.y, o.z = x, y, z
    return true
end
local function get(h) return world.people[h] or world.things[h] end
Native.exists = function(h) return h == ME or get(h) ~= nil end
Native.delete = function(h) world.people[h] = nil; world.things[h] = nil end
Native.is_dead = function(h)
    if h == ME then return world.dead end
    local p = world.people[h]
    return p.dead == true or p.dying == true
end
Native.model = function(h) return if h == ME then "officer" else get(h) and get(h).model end
Native.vehicle = function() return world.car end
Native.position = function(h)
    local o = if h == ME then world.me else get(h)
    if o == nil then return nil, nil, nil end
    return o.x, o.y, o.z
end
Native.place = function(h, x, y, z) local o = get(h); o.x, o.y, o.z = x, y, z end
Native.let_go = function(h) get(h).ours = false end
Nearby.people = function() local out = {} for h in world.people do table.insert(out, h) end return out end
Nearby.vehicles = function() local out = {} for h, o in world.things do if o.kind == "car" then table.insert(out, h) end end return out end
Native.call = function(name, _, ...)
    local a = { ... }
    local o = get(a[1])
    if name == "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD" then
        buffer.writef32(a[4], 0, world.ground + (if world.slope then a[1] * 0.3 % 1.9 else 0))
        return true, true
    elseif name == "STREAMING::DOES_ANIM_DICT_EXIST" or name == "STREAMING::HAS_ANIM_DICT_LOADED" then return true, true
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then world.clips += 1
    elseif name == "ENTITY::IS_ENTITY_PLAYING_ANIM" then return true, not (a[1] == ME and world.drop_gesture)
    elseif name == "PED::IS_PED_RAGDOLL" then return true, a[1] == ME and world.fell == true
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then return true, 4
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" and a[1] == ME then
        return true, world.me.x - (world.hand or 1.2), world.me.y, world.ground
    elseif name == "ENTITY::ATTACH_ENTITY_TO_ENTITY" then o.held = a[2]; world.held += 1
    elseif name == "ENTITY::DETACH_ENTITY" then o.held = nil
    elseif name == "ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY" then return true, o.held == a[2]
    elseif name == "ENTITY::GET_ENTITY_ATTACHED_TO" then return true, o.held
    elseif name == "PED::IS_PED_SHOOTING" then return true, world.shooting == true
    elseif name == "TASK::TASK_FLEE_PED" then o.runs = a[2]
    elseif name == "PATH::IS_POINT_ON_ROAD" then return true, world.road
    elseif name == "INTERIOR::GET_INTERIOR_AT_COORDS" then return true, if world.room ~= nil and world.room(a[1], a[2]) then 7 else 0
    elseif name == "INTERIOR::IS_COLLISION_MARKED_OUTSIDE" then return true, false
    elseif name == "PATH::GET_SAFE_COORD_FOR_PED" then
        if world.stand == nil then return true, false end
        local x, y = world.stand(a[1], a[2])
        buffer.writef32(a[5], 0, x); buffer.writef32(a[5], 4, y); buffer.writef32(a[5], 8, a[3])
        return true, true
    elseif name == "VEHICLE::IS_VEHICLE_ON_ALL_WHEELS" then return true, not o.tilted
    elseif name == "ENTITY::SET_ENTITY_ROTATION" then o.tilted = false
    elseif name == "GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD" then return true, false
    elseif name == "STREAMING::HAS_MODEL_LOADED" then return true, a[1] ~= world.absent
    elseif name == "ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY" then return true, world.collision
    elseif name == "ENTITY::FREEZE_ENTITY_POSITION" then o.frozen = a[2]
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_BROKEN" then o.broken = a[2]
    elseif name == "MISC::GET_HEADING_FROM_VECTOR_2D" then return true, 1
    elseif name == "VISE::_CREATE_PED" then
        if world.busy > 0 then world.busy -= 1 return true, 0 end
        if not world.never then
            world.made += 1
            world.people[T.handle(100 + world.made)] = { x = a[2] + 1, y = a[3], z = a[4], model = a[1], gator = reptiles[a[1]] == true }
        end
        return true, 1
    elseif name == "VISE::_CREATE_VEHICLE" or name == "VISE::_CREATE_OBJECT" then
        if world.no_things then return true, if name == "VISE::_CREATE_OBJECT" then 0 else 2 end
        world.made += 1
        local where = world.late or world.things -- late: the game takes its time
        where[T.handle(100 + world.made)] = { x = a[2], y = a[3], z = a[4], h = a[5], model = a[1],
            kind = if name == "VISE::_CREATE_VEHICLE" then "car" else "object" }
        return true, 1
    elseif name == "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" then
        for h, x in world.things do
            if x.kind == "object" and x.model == a[5] and math.abs(x.x - a[1]) + math.abs(x.y - a[2]) < a[4] then return true, h end
        end
        return true, nil
    elseif name == "MISC::GET_MODEL_DIMENSIONS" then buffer.writef32(a[2], 8, -0.2)
    elseif name == "MISC::IS_POSITION_OCCUPIED" then return true, world.taken ~= nil and world.taken()
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD" then return true, not world.wall
    elseif name == "VEHICLE::SET_VEHICLE_FORWARD_SPEED" then
        if world.physics and not o.frozen and not o.speed then -- rolls into the one in front
            o.x, o.y = o.x - math.sin(o.h) * 2, o.y + math.cos(o.h) * 2
            o.tilted = world.tilt
        elseif not world.physics then
            o.z = 2.4 -- sinks in
        end
        o.speed = a[2]
    elseif name == "VEHICLE::SET_VEHICLE_HANDBRAKE" then o.brake = a[2]
    elseif name == "ENTITY::SET_ENTITY_AS_MISSION_ENTITY" then o.ours = true
    elseif name == "ENTITY::SET_ENTITY_VISIBLE" then o.visible = a[2]
    elseif name == "VISE::_START_GPS_ROUTE" then routes += 1 return true, 1
    elseif name == "PATH::_STOP_ROUTE_IN_GPS_SLOT" then routes -= 1 end
    return true, nil
end
GameUI.menu = function(rows, opts) list = { rows = rows, opts = opts } return true end
GameUI.close_menu = function() list = nil end
GameUI.prompt_on = function(ped, text, _, press)
    local p = { gone = false, press = press, ped = ped, text = text }
    p.exists = function() return not p.gone end
    p.remove = function() p.gone = true end
    prompt = p
    return p
end
GameUI.prompt_at = function(x, y, z, text, press)
    local p = GameUI.prompt_on(nil, text, nil, press)
    p.x, p.y, p.z = x, y, z
    return p
end
GameUI.blip = function() table.insert(blips, true) return #blips end
GameUI.remove_blip = function(id) blips[id] = false return true end
Events.on("notice", function(e) table.insert(told, e.id) end)
local replies = {}
Events.on("speech", function(e)
    table.insert(spoken, e.body)
    if e.reply ~= nil then
        table.insert(replies, { ped = now.call.with, token = now.call.token, body = e.body,
            reply = e.reply, fragment = e.fragment, farewell = e.farewell })
    end
end)
local over = nil -- how the last call ended
Events.on("call.over", function(e) over = e end)

local IdRadio = require("lfr/stop/lookup")
local function run(s)
    for i = 1, math.ceil(s / 0.05) do
        now.clock += 0.05
        CaseFile.tick()
        IdRadio.tick(0.05)
        Calls.tick(0.05)
        if i % 20 == 0 then T.wait(1) end
    end
end
local function anybody() for h, o in world.people do if not o.gator then return h, o end end return nil, nil end
local function ours() local n = 0 for _, o in world.people do if o.ours and not o.gator then n += 1 end end return n end
local function things(kind)
    local out = {}
    for _, o in world.people do if o.gator and kind == "gator" then table.insert(out, o) end end
    for _, o in world.things do if o.kind == kind then table.insert(out, o) end end
    return out
end
local function marks() local n = 0 for _, b in blips do if b then n += 1 end end return n end
local function was(id) return table.find(told, id) ~= nil end
local function pick(i) local l = list; list = nil; T.truthy(l.rows[i].enabled); l.opts.on_select(i) end
local function clean()
    T.equal(now.call.stage, nil); T.equal(now.call.talking, false)
    T.equal(ours(), 0); T.equal(marks(), 0); T.equal(routes, 0)
    T.truthy(prompt == nil or prompt.gone)
    T.equal(list, nil)
end

now.player.ped, now.player.visible = ME, true
now.duty.on, now.duty.agency = true, "vcpd"
CaseFile.start()
require("lfr/community/packs").start()
Calls.start()

-- Asks for a call at a certain kind of place: you stand 500 m from the first one, and nothing else is near.
local real = table.clone(Places)
local wanted = {}
for _, s in Scenes do
    for _, c in Callouts do if c.id == s.id then wanted[c.location_type] = wanted[c.location_type] or c.id end end
end
local function title(id) for _, c in Callouts do if c.id == id then return c.title end end return nil end
local function offer(kind, id)
    world.hand, world.stuck, world.walks, world.clips, world.held = nil, false, 0, 0, 0
    world.fell, world.drop_gesture = false, false
    table.clear(told); table.clear(spoken); table.clear(world.people); table.clear(world.things); prompt = nil
    world.room, world.stand, world.slope, world.tilt, world.taken, world.shooting = nil, nil, false, false, nil, false
    world.wall, world.no_things, world.physics, world.absent, world.collision = false, false, true, nil, true
    world.car, world.dead, world.road, world.busy, world.never, world.ground = CAR, false, false, 0, false, 3
    table.clear(Places)
    local place
    for _, p in real do if p.kind == kind and place == nil then place = p; table.insert(Places, p) end end
    world.me = { x = place.x + 500, y = place.y, z = 4 }
    run(1.1)
    local want = title(id or wanted[kind])
    Events.emit("call.request")
    for _ = 1, 60 do
        if now.call.title == want then break end
        Events.emit("key.decline")
        run(0.1)
        T.wait(0)
        table.clear(told); table.clear(spoken)
        Events.emit("call.request")
    end
    T.equal(now.call.stage, "offered")
    T.equal(now.call.title, want)
    return place
end
local function arrive(place)
    Events.emit("key.accept")
    T.equal(now.call.stage, "en_route")
    world.me = { x = place.x + 45, y = place.y, z = 4 }
    run(5)
    local _, one = anybody()
    world.me = { x = one.x + 20, y = one.y, z = 4 }
    run(0.5)
    T.equal(now.call.stage, "on_scene")
end
local function fieldwork()
    world.car = nil
    for i = 1, 120 do
        run(0.25)
        if i % 4 == 0 then T.wait(0) end
        T.equal(now.call.stage, "on_scene")
        local p = prompt
        if p ~= nil and p.x ~= nil and not p.gone then
            local distance = 1.2
            for _, plan in Plans do
                for step, a in plan.actions do
                    if p.text == Text.t(plan.key .. "." .. step) then
                        if a.op == "watch" or a.op == "cordon" then distance = 9
                        elseif a.op == "pass" then distance = -2.2 end
                    end
                end
            end
            world.me = { x = p.x + distance, y = p.y, z = 4 }
            p.press()
            run(0.25)
            T.wait(0)
        end
        if now.call.pending.field == nil and i > 4 and world.clips > 0 then return end
    end
    error("field action not completed " .. tostring(now.call.pending.field))
end
local function walk_to(text)
    world.car = nil
    if now.call.pending.field ~= nil or world.clips == 0 then fieldwork() end
    for _, o in world.people do
        if o.ours and not o.gator then
            world.me = { x = o.x + 0.5, y = o.y, z = 4 }
            run(0.6)
            if prompt ~= nil and not prompt.gone and prompt.text == text then return end
        end
    end
    error("nobody to talk to: " .. text)
end

T.test("calls: the lists fit together", function()
    run(8) -- the content loads a step per tick
    Events.emit("call.availability", true) -- check in for timed offers
    local known = {}
    for _, c in Callouts do known[c.id] = c end
    for _, s in Scenes do
        local kind, n = known[s.id].location_type, 0
        for _, p in real do if p.kind == kind then n += 1 end end
        T.truthy(n >= 5)
        if s.inquiry then
            for slot in s.titles do
                local q = s.inquiry[slot]
                T.truthy(q and #q.opening > 0 and #q.opening <= 160 and #q.topic > 0 and #q.topic <= 30)
                T.truthy(#q.question <= 60 and string.sub(q.question, -1) == "?")
                T.equal(string.find(q.opening .. q.topic .. q.question, "[:{}%c]"), nil)
            end
            for slot in s.inquiry do T.truthy(s.titles[slot]) end
        end
    end
    for _, p in real do
        T.truthy(#p.name <= 48 and string.find(p.name, "[:{}\128-\255]") == nil)
    end
    local seen = {}
    for _, m in Models do T.equal(seen[m], nil); seen[m] = true end
end)

for _, scene in Scenes do
    local call
    for _, c in Callouts do if c.id == scene.id then call = c end end
    for truth = 1, 2 do
        T.test(string.format("calls: %s from start to finish, truth %d", scene.id, truth), function()
            local new_case = Interview.new_case
            local place = offer(call.location_type, call.id)
            Interview.new_case = function(c, s)
                local case = new_case(c, s, math.random)
                case.truth = c.outcomes[truth].id
                case.offense = c.outcomes[truth].record_updates[1].offense_ids[1]
                return case
            end
            T.truthy(string.find(spoken[1], call.dispatch_line, 1, true) ~= nil)
            T.truthy(string.find(spoken[1], place.name, 1, true) ~= nil)
            T.truthy(was("call.offered"))
            arrive(place)
            Interview.new_case = new_case
            T.equal(ours(), 2); T.equal(marks(), 1); T.equal(routes, 0)
            fieldwork()
            for _, o in world.people do T.equal(o.visible, true) end
            for _, o in world.things do T.equal(o.held, nil) end
            T.truthy(world.clips > 0)
            for _, a in Plans[scene.id].actions do
                if a.op == "move" then T.truthy(world.walks >= 1)
                elseif a.op == "cordon" then T.equal(world.walks, 2)
                elseif a.op == "tag" then T.truthy(world.held >= 1) end
            end
            local before = #CaseFile.book().recent(32)
            local other
            for id in scene.titles do if id ~= scene.subject then other = id end end
            -- the subject first: nothing can be decided yet
            walk_to("TALK: " .. scene.titles[scene.subject])
            prompt.press()
            T.equal(#list.rows, 5)
            T.equal(list.rows[3].enabled, false); T.equal(list.rows[4].enabled, false)
            local function hear(id)
                local opening = scene.greetings[id]
                local latest = replies[#replies]
                T.equal({ latest.ped, latest.reply, latest.body, latest.token },
                    { now.call.with, opening.reply, opening.text_en, now.call.token })
                T.truthy(not was("call.summary"))
                local q = if scene.inquiry then scene.inquiry[id] else nil
                pick(1); run(0.5)
                if q then
                    T.truthy(string.find(spoken[#spoken], q.opening, 1, true))
                    T.truthy(string.find(now.call.pending[id], q.topic, 1, true))
                    T.equal(list.rows[1].text, q.question)
                    T.truthy(not was("call.summary"))
                    pick(1); run(0.5)
                    T.truthy(string.find(spoken[#spoken], q.question, 1, true))
                end
                T.equal(now.call.pending[id], nil)
                T.wait(0)
            end
            hear(scene.subject)
            T.equal(list.rows[4].enabled, false)
            T.truthy(not was("call.summary"))
            pick(5); run(0.5)
            T.equal(now.call.talking, false)
            walk_to("TALK: " .. scene.titles[other])
            prompt.press()
            T.equal(#list.rows, 3)
            hear(other)
            T.truthy(was("call.summary"))
            T.equal(#list.rows, 4)
            pick(4)
            local seen = #replies
            walk_to("TALK: " .. scene.titles[scene.subject])
            prompt.press()
            T.equal(#replies, seen, "the first person already greeted us")
            local wildlife = scene.id == "lfr.callout.gator_queue"
            T.equal(list.rows[3].enabled, wildlife or truth == 2)
            T.equal(list.rows[4].enabled, true)
            if wildlife then
                pick(if truth == 1 then 4 else 3)
                run(0.5)
                T.truthy(was("field.wrong"))
                T.equal(now.call.stage, "on_scene")
                pick(if truth == 1 then 3 else 4)
                T.truthy(was("field.verified") and not was("call.cited"))
            else
                pick(if truth == 2 then 3 else 4)
                T.truthy(was(if truth == 2 then "call.cited" else "call.cleared"))
            end
            T.truthy(string.match(over.stop, "^s%-%d+$"))
            T.equal(over, { id = scene.id, result = "resolved", fits = true, stop = over.stop })
            clean()
            local recent = CaseFile.book().recent(32)
            T.equal(#recent, math.min(before + 1, 32))
            local stop = recent[1].history[1]
            T.equal(stop.status, "completed"); T.equal(stop.vehicle_id, nil)
            T.equal(#stop.outcome.citations, if wildlife then 0 else truth - 1)
            if truth == 2 and not wildlife then T.equal(stop.outcome.citations[1].id, call.outcomes[2].record_updates[1].offense_ids[1]) end
        end)
    end
end

T.test("calls: opening accounts do not prove a charge and stale callbacks cannot switch witnesses", function()
    T.wait(0)
    local place = offer("beach_parking", "lfr.callout.beach_bag")
    local make = Interview.new_case
    Interview.new_case = function(c, s)
        local current = make(c, s, math.random)
        current.truth = c.outcomes[2].id
        current.offense = c.outcomes[2].record_updates[1].offense_ids[1]
        return current
    end
    arrive(place)
    Interview.new_case = make
    walk_to("TALK: Visitor"); prompt.press()
    local first = list.opts
    pick(1); run(0.5)
    T.truthy(now.call.pending.visitor)
    first.on_select(1) -- must not answer the follow-up
    T.truthy(now.call.pending.visitor)
    pick(3)
    walk_to("TALK: Beachgoer"); prompt.press()
    first.on_cancel()
    T.wait(0)
    T.equal(now.call.talking, true)
    pick(1); run(0.5)
    T.truthy(now.call.pending.holder and now.call.pending.visitor)
    T.equal(list.rows[3].enabled, false)
    list.opts.on_select(3) -- a disabled option must be rejected even when the host calls it
    T.equal(now.call.stage, "on_scene")
    pick(1); run(0.5)
    T.equal(now.call.pending.holder, nil)
    T.equal(list.rows[3].enabled, false)
    local said = spoken[#spoken]
    pick(1); run(0.5)
    T.equal(spoken[#spoken], said)
    T.wait(0)
    pick(5)
    walk_to("TALK: Visitor"); prompt.press()
    pick(1); run(0.5)
    T.equal(next(now.call.pending), nil)
    T.truthy(was("call.summary"))
    table.clear(told)
    pick(3); run(0.5)
    T.truthy(was("call.summary"))
    T.wait(0)
    pick(4)
    walk_to("TALK: Beachgoer"); prompt.press()
    T.equal(list.rows[3].enabled, true)
    local old = list.opts
    world.car = CAR -- between ticks
    pick(3)
    T.equal(now.call.talking, false)
    T.equal(now.call.stage, "on_scene")
    T.truthy(not was("call.cited"))
    world.car = nil
    run(0.5)
    walk_to("TALK: Beachgoer"); prompt.press()
    old.on_select(3)
    T.equal(now.call.talking, true)
    T.equal(now.call.stage, "on_scene")
    pick(4)
    T.truthy(was("call.cleared")); T.truthy(not was("call.cited"))
    clean()
end)

T.test("calls: a vanished interviewee cannot be selected between checks", function()
    T.wait(0)
    arrive(offer("drive_through"))
    walk_to("TALK: Customer")
    local ped = prompt.ped
    prompt.press()
    world.people[ped] = nil
    pick(1)
    T.equal(now.call.talking, false)
    T.truthy(now.call.pending.customer)
    run(0.5)
    T.truthy(was("call.lost"))
    clean()
end)

T.test("calls: only the clerk's actual farewell gets a native fragment, once, on the correct account", function()
    for _, mode in { "farewell", "apology", "theft" } do
        T.wait(0)
        local place = offer("clothing_store", "lfr.callout.plastic_date")
        local make = Interview.new_case
        Interview.new_case = function(c, s)
            local current = make(c, s, math.random)
            local truth = c.outcomes[if mode == "theft" then 2 else 1]
            current.truth, current.offense = truth.id, truth.record_updates[1].offense_ids[1]
            current.variant = if mode == "apology" then 0 else 0.75
            return current
        end
        arrive(place)
        Interview.new_case = make
        table.clear(replies)
        walk_to("TALK: Customer")
        local customer = prompt.ped
        prompt.press(); pick(1); run(0.5); pick(1); run(0.5); pick(5)
        walk_to("TALK: Clerk")
        local clerk = prompt.ped
        T.truthy(clerk and clerk ~= customer)
        prompt.press(); pick(1); run(0.5)
        T.equal(#replies, 2)
        T.equal({ replies[1].ped, replies[2].ped, replies[1].reply, replies[2].reply }, { customer, clerk, "greet_back", "hello" })
        table.clear(replies)
        if mode == "farewell" then
            local before = #spoken
            now.call.with = customer -- a stale menu must not give the customer the clerk's words
            pick(1)
            T.equal(#spoken, before)
            T.truthy(now.call.pending.clerk and not now.call.talking)
            walk_to("TALK: Clerk"); prompt.press()
        end
        pick(1); run(0.5)
        local statement = spoken[#spoken]
        pick(1); run(0.5)
        T.equal(spoken[#spoken], statement)
        if mode == "farewell" then
            T.truthy(string.find(statement, "The receipt is real", 1, true))
            T.truthy(string.find(statement, "Have a lovely day, both of you!", 1, true))
            T.equal(replies, { { ped = clerk, token = now.call.token, body = statement, reply = "bye", fragment = true } })
        else
            T.equal(#replies, 0)
        end
        pick(4)
        Events.emit("key.decline"); Events.emit("key.decline")
        clean()
    end
end)

T.test("calls: the alligator lies there, bites nobody, and goes once you are far away", function()
    local place = offer("drive_through")
    arrive(place)
    run(3)
    local gators = things("gator")
    T.equal(#gators, 1)
    T.truthy(gators[1].ours and gators[1].visible)
    for _, o in world.people do
        if not o.gator then T.truthy(math.sqrt((o.x - gators[1].x) ^ 2 + (o.y - gators[1].y) ^ 2) >= 3) end
    end
    gators[1].dead = true -- a dead animal cannot be certified as a contained live one
    run(1)
    T.truthy(was("field.missing"))
    T.equal(was("call.cited"), false)
    clean()
    run(3)
    T.equal(#things("gator"), 1) -- not before your eyes
    world.me = { x = place.x + 300, y = place.y, z = 4 }
    run(1.2)
    T.equal(#things("gator"), 0)
end)

T.test("calls: another alligator when the first model is not in the game", function()
    world.absent = nil
    local place = offer("drive_through")
    world.absent = GATOR
    arrive(place)
    run(12)
    T.equal(#things("gator"), 1)
    T.equal(things("gator")[1].model, GATOR_2)
    Calls.stop("reload")
    clean()
end)

local function two_cars()
    local cars = things("car")
    T.equal(#cars, 2)
    local front, back = cars[1], cars[2]
    if front.speed ~= nil then front, back = back, front end
    return front, back
end

T.test("calls: the witness can be near before the collision site streams, keep the marker and let the officer approach", function()
    local place = offer("shopping_center")
    Events.emit("key.accept")
    local token = now.call.token
    world.me = { x = place.x + 37, y = place.y, z = 4 }
    run(53)
    T.equal(now.call.stage, "on_scene")
    T.equal(now.call.token, token)
    T.equal(marks(), 1)
    T.truthy(was("field.approach_vehicle"))
    T.truthy(not was("field.missing"))
    local a, b = two_cars()
    T.truthy(a.frozen and b.frozen and not a.visible and not b.visible)
    world.me = { x = place.x + 16, y = place.y, z = 4 }
    run(6)
    T.equal(now.call.token, token)
    T.truthy(a.visible and b.visible)
    T.truthy(not a.frozen and not b.frozen)
    T.truthy(a.brake and b.brake)
    local hints = 0
    for _, label in told do if label == "field.approach_vehicle" then hints += 1 end end
    T.equal(hints, 1)
    Calls.stop("reload")
    clean()
end)

T.test("calls: cancelling while both cars wait does not leave frozen, invisible traffic", function()
    local place = offer("shopping_center")
    Events.emit("key.accept")
    world.me = { x = place.x + 37, y = place.y, z = 4 }
    run(6)
    local a, b = two_cars()
    T.truthy(a.frozen and b.frozen)
    Events.emit("key.decline"); Events.emit("key.decline")
    clean()
    T.truthy(a.visible and b.visible and a.brake and b.brake)
    T.truthy(not a.frozen and not b.frozen)
    world.me.x += 200
    run(2)
    T.equal(#things("car"), 0)
end)

T.test("calls: two cars wait unseen until you are near, then one runs into the back of the other", function()
    local place = offer("shopping_center")
    Events.emit("key.accept")
    world.me = { x = place.x + 49, y = place.y, z = 4 }
    run(6)
    local cars = things("car")
    if #cars == 2 then
        local far = math.sqrt((cars[1].x - world.me.x) ^ 2 + (cars[1].y - world.me.y) ^ 2)
        if far > 40 then T.truthy(cars[1].frozen and cars[1].visible == false and cars[1].speed == nil) end
    end
    local _, one = anybody()
    world.me = { x = one.x + 20, y = one.y, z = 4 }
    run(8)
    local front, back = two_cars()
    T.truthy(front.model ~= back.model and front.brake and back.brake and front.visible and back.visible)
    T.truthy(not front.frozen and not back.frozen)
    T.equal(front.speed, nil); T.equal(back.speed, 8)
    -- in one line, bumper to bumper, the one behind facing the other
    local dx, dy = front.x - back.x, front.y - back.y
    T.near(math.sqrt(dx * dx + dy * dy), 4.9, 0.01)
    T.near(-math.sin(back.h) * 4.9, dx, 0.01); T.near(math.cos(back.h) * 4.9, dy, 0.01)
    T.near(front.z, 3.2, 0.01); T.near(back.z, 3.2, 0.01)
    Calls.stop("reload")
    T.equal(#things("car"), 0) -- a reload forgets them, so they go at once
    clean()
end)

T.test("calls: when the push moves nothing and a car sinks in, both are put right by hand", function()
    local place = offer("shopping_center")
    world.physics, world.collision = false, false
    arrive(place)
    run(14)
    local front, back = two_cars()
    T.near(math.sqrt((front.x - back.x) ^ 2 + (front.y - back.y) ^ 2), 4.75, 0.01)
    T.near(front.z, 3.2, 0.01); T.near(back.z, 3.2, 0.01)
    T.truthy(back.frozen and front.visible and back.visible)
    T.equal(front.broken, 5); T.equal(back.broken, 4)
    Calls.stop("reload")
    clean()
end)

T.test("calls: nobody and nothing is put into a room", function()
    local place = offer("shopping_center")
    world.room = function(x) return x > place.x + 7 end -- the side you come from
    arrive(place)
    for _, o in world.people do T.truthy(o.x <= place.x + 7) end
    run(10)
    T.equal(#things("car"), 2)
    for _, o in things("car") do T.truthy(o.x <= place.x + 7) end
    Calls.stop("reload")
end)

T.test("calls: people stand where the game lets them, next to each other", function()
    local place = offer("shopping_center")
    world.stand = function(x) return x, place.y + 4 end -- a sidewalk
    arrive(place)
    local seen = {}
    for _, o in world.people do T.near(o.y, place.y + 4, 0.01); table.insert(seen, o.x) end
    T.equal(#seen, 2)
    T.near(math.abs(seen[1] - seen[2]), 2.2, 0.75)
    Calls.stop("reload")
end)

T.test("calls: no crash on a slope, and a car on its nose is put on its wheels", function()
    local place = offer("shopping_center")
    arrive(place)
    Calls.stop("reload")
    place = offer("shopping_center")
    world.tilt = true
    arrive(place)
    run(10)
    T.equal(#things("car"), 2)
    for _, o in things("car") do T.truthy(not o.tilted) end
    Calls.stop("reload")
    place = offer("shopping_center")
    world.slope = true
    arrive(place)
    run(10)
    T.equal(#things("car"), 0)
    Calls.stop("reload")
end)

T.test("calls: with room for one car only, the one that was hit stands there", function()
    local place = offer("shopping_center")
    arrive(place)
    Calls.stop("reload")
    place = offer("shopping_center")
    local n = 0
    world.taken = function() n += 1; return n % 3 == 0 end -- never three free places in a row
    arrive(place)
    run(5)
    T.equal(#things("car"), 0)
    run(15)
    local cars = things("car")
    T.equal(#cars, 1)
    T.equal(cars[1].broken, 5)
    T.truthy(cars[1].visible and not cars[1].tilted)
    Calls.stop("reload")
end)

T.test("calls: a shot near the people makes them run and ends the call", function()
    local place = offer("shopping_center")
    arrive(place)
    world.car = nil
    local _, one = anybody()
    world.me = { x = one.x + 0.5, y = one.y, z = 4 }
    run(4)
    T.truthy(prompt ~= nil and not prompt.gone)
    world.shooting = true
    run(0.1)
    world.shooting = false
    T.truthy(was("call.shots")); T.equal(was("call.lost"), false)
    local n = 0
    for _, o in world.people do T.equal(o.runs, ME); n += 1 end
    T.equal(n, 2)
    clean()
end)

T.test("calls: a second bag only when it was a mix-up, standing on the ground", function()
    local new_case = Interview.new_case
    for truth = 1, 2 do
        local place = offer("beach_parking")
        Interview.new_case = function(c, s)
            local case = new_case(c, s, math.random)
            case.truth = c.outcomes[truth].id
            return case
        end
        arrive(place)
        Interview.new_case = new_case
        run(3)
        local bags = things("object")
        T.equal(#bags, 3 - truth)
        T.near(bags[1].z, 3.2, 0.01)
        Calls.stop("reload")
        T.equal(#things("object"), 0)
    end
end)

T.test("calls: every object lies on the ground, as far from its person as it should be", function()
    for id, list in Things do
        -- Priority props have their own dispatch and custody coverage below.
        if require("lfr/data/incidents")[id] ~= nil then continue end
        for _, thing in list do
            if thing.kind == "object" and thing.only == nil then
                local kind
                for _, c in Callouts do if c.id == id then kind = c.location_type end end
                arrive(offer(kind, id))
                run(3)
                local one, close = things("object")[1], math.huge
                T.equal(one.model, thing.models[1])
                for _, o in world.people do
                    if o.ours then close = math.min(close, math.sqrt((o.x - one.x) ^ 2 + (o.y - one.y) ^ 2)) end
                end
                T.near(close, thing.m or 0.7, 0.05)
                Calls.stop("reload")
                T.equal(#things("object"), 0)
            end
        end
    end
end)

T.test("calls: a car that comes only after the call is over does not stay behind", function()
    local place = offer("shopping_center")
    world.late = {}
    arrive(place)
    run(2)
    local h, car = next(world.late)
    T.truthy(car ~= nil)
    Events.emit("key.decline"); Events.emit("key.decline")
    clean()
    world.things[h] = car
    world.late = nil
    run(2)
    T.equal(#things("car"), 1)
    T.truthy(car.visible and car.brake and not car.frozen)
    world.me = { x = place.x + 300, y = place.y, z = 4 }
    run(1.2)
    T.equal(#things("car"), 0)
end)

T.test("calls: no invented impact or incident report without a real car", function()
    for _, wrong in { "wall", "no_things" } do
        local place = offer("shopping_center")
        world[wrong] = true
        Events.emit("key.accept")
        world.me = { x = place.x + 20, y = place.y, z = 4 }
        run(50)
        T.equal(#things("car"), 0)
        T.truthy(was("field.missing"))
        T.truthy(not was("call.cleared") and not was("call.cited"))
        clean()
    end
end)

-- Capture the module's first dispatch message for a terminal event.
-- Ordinary log forwarding can be rate-limited under the simulated frame load.
local function observe_end(trigger)
    local Log = require("lfr/core/log")
    local saved, result, count = Log.info, nil, 0
    Log.info = function(line)
        if string.match(line, "^calls: lfr%.callout%.[a-z0-9_]+ cancelled, ") then
            count += 1
            result = line
        end
        saved(line)
    end
    trigger()
    Log.info = saved
    T.equal(count, 1)
    return result
end

T.test("calls: cancellation records the dispatch stage and separates a decline from leaving", function()
    local place = offer("drive_through")
    Events.emit("key.accept")
    Events.emit("key.decline")
    T.equal(observe_end(function() Events.emit("key.decline") end),
        "calls: lfr.callout.gator_queue cancelled, player_cancelled, from en_route, detail confirmed_decline")
    clean()

    place = offer("drive_through")
    arrive(place)
    world.me = { x = place.x + 420, y = place.y, z = 4 }
    T.equal(observe_end(function() run(10) end),
        "calls: lfr.callout.gator_queue cancelled, player_cancelled, from on_scene, detail left_area")
    clean()
end)

T.test("calls: a shutdown records the actual previous stage", function()
    offer("drive_through")
    T.equal(observe_end(function() Calls.stop("reload") end),
        "calls: lfr.callout.gator_queue cancelled, reload, from offered")
    clean()
end)

T.test("calls: turned down, missed, and given up only at the second press", function()
    offer("drive_through")
    Events.emit("key.decline")
    clean()
    offer("drive_through")
    run(31)
    T.truthy(was("call.missed")); T.equal(over.result, "missed"); T.equal(over.fits, nil)
    clean()
    offer("drive_through")
    Events.emit("key.accept"); Events.emit("key.decline")
    T.equal(now.call.stage, "en_route"); T.truthy(was("call.sure"))
    run(7); Events.emit("key.decline")
    T.equal(now.call.stage, "en_route")
    Events.emit("key.decline")
    T.truthy(was("call.given_up")); T.equal(over.result, "abandoned")
    clean()
    Events.emit("key.accept")
    T.truthy(was("call.none"))
end)

T.test("calls: none during a traffic stop, and one that is offered goes to somebody else", function()
    offer("drive_through")
    Events.emit("stop.stage", "pulling_over")
    run(0.2)
    T.truthy(was("call.passed")); T.equal(over.result, "cancelled")
    clean()
    Events.emit("call.request")
    T.truthy(was("call.busy"))
    run(200)
    T.equal(now.call.stage, nil)
    Events.emit("stop.stage", nil)
    now.custody.on = true
    run(200)
    T.equal(now.call.stage, nil)
    now.custody.on = false
    run(5)
    T.equal(now.call.stage, nil) -- not in the very moment you are free
end)

T.test("calls: by themselves one comes within two minutes, and none with the setting off or off duty", function()
    offer("drive_through")
    Events.emit("key.decline")
    table.clear(Places)
    for _, p in real do table.insert(Places, p) end
    local n = 0
    for _ = 1, 125 do
        run(1)
        if now.call.stage == "offered" then n = 1 break end
    end
    T.equal(n, 1)
    Settings.set("callouts", false)
    T.equal(over.result, "cancelled") -- disabling an unanswered offer is not abandoning an accepted call
    T.truthy(was("call.passed"))
    run(200)
    clean()
    Settings.set("callouts", true)
    now.duty.on = false; Events.emit("duty.changed", { on = false })
    run(200)
    clean()
    now.duty.on = true
end)

T.test("calls: no talk while a prisoner is with you or from the car", function()
    local place = offer("beach_parking")
    arrive(place)
    walk_to("TALK: Beachgoer")
    local stale = prompt.press
    world.me.z += 10 -- nearby on the map but on a different floor
    stale()
    T.equal(now.call.talking, false)
    run(0.5)
    T.equal(prompt.gone, true)
    world.me.z -= 10; run(0.5)
    now.custody.on = true; run(0.5)
    T.equal(prompt.gone, true)
    now.custody.on = false; run(0.5)
    T.equal(prompt.gone, false)
    prompt.press()
    T.equal(now.call.talking, true)
    world.car = CAR; run(0.5)
    T.equal(now.call.talking, false); T.equal(list, nil)
    Calls.stop("reload")
    clean()
end)

T.test("calls: the only open piece of sidewalk lies between two original search directions", function()
    local People = require("lfr/calls/people")
    local g = People.new(0, 0, { "subject", "witness" }, math.random)
    local call, px, py = Native.call, math.cos(math.pi / 8) * 15, math.sin(math.pi / 8) * 15
    world.me, world.stand, world.room = { x = 40, y = 0, z = 4 }, nil, nil
    world.ground, world.slope = 3, false
    Native.call = function(name, sig, ...)
        if name == "PATH::IS_POINT_ON_ROAD" then
            local x, y = ...
            return true, (x - px)^2 + (y - py)^2 > 2.5^2
        end
        return call(name, sig, ...)
    end
    for i = 1, 20 do
        People.tick(g, ME, 0.11)
        if g.step ~= "spot" then break end
        if i % 4 == 0 then T.wait(0) end
    end
    Native.call = call
    T.equal(g.step, "ask")
    T.truthy(g.try > 8)
    for _, p in g.list do
        T.truthy((p.spot.x - px)^2 + (p.spot.y - py)^2 <= 2.5^2)
    end
end)

T.test("calls: keep the same animal search and try the gaps between occupied spots", function()
    local Props = require("lfr/calls/things")
    local group = { x = 1, y = 0, list = {
        { slot = "subject", spot = { x = 0, y = 1, z = 3.8 } },
        { slot = "witness", spot = { x = 0, y = -1, z = 3.8 } },
    } }
    local set = Props.new("lfr.callout.gator_queue", "test", group)
    local call, px, py = Native.call, math.cos(math.pi / 12) * 13, math.sin(math.pi / 12) * 13
    world.me, world.room, world.ground, world.slope = { x = 40, y = 0, z = 4 }, nil, 3, false
    Native.call = function(name, sig, ...)
        if name == "MISC::IS_POSITION_OCCUPIED" then
            local x, y = ...
            return true, (x - px)^2 + (y - py)^2 > 0.01
        end
        return call(name, sig, ...)
    end
    for i = 1, 90 do
        Props.tick(set, ME, 0.05)
        if set.step ~= "spot" then break end
        if i % 4 == 0 then T.wait(0) end
    end
    Native.call = call
    T.equal(set.step, "load")
    T.near(set.jobs[1].spot.x, px, 0.01)
    T.near(set.jobs[1].spot.y, py, 0.01)
end)

T.test("calls: only road, a roof, or nobody who comes: the call closes and nothing is left", function()
    for _, wrong in { "road", "roof", "never" } do
        local place = offer("drive_through")
        Events.emit("key.accept")
        if wrong == "road" then world.road = true elseif wrong == "roof" then world.ground = 12 else world.never = true end
        world.me = { x = place.x + 45, y = place.y, z = 4 }
        run(25)
        T.truthy(was("call.nobody"))
        clean()
    end
end)

T.test("calls: the game is busy, and you drive past before anybody stands there", function()
    local place = offer("drive_through")
    world.busy, world.road = 5, true
    Events.emit("key.accept")
    world.me = { x = place.x + 45, y = place.y, z = 4 }; run(3)
    world.me = { x = place.x + 400, y = place.y, z = 4 }; run(60)
    T.equal(now.call.stage, "en_route")
    world.road = false
    world.me = { x = place.x + 45, y = place.y, z = 4 }; run(5)
    T.equal(ours(), 2)
    world.me = { x = place.x + 400, y = place.y, z = 4 }; run(9)
    T.truthy(was("call.given_up"))
    clean()
end)

T.test("calls: somebody dies or vanishes, you die, the shift ends", function()
    local place = offer("drive_through"); arrive(place)
    local _, one = anybody(); one.dead = true
    run(0.1); T.truthy(was("call.lost")); clean()

    place = offer("drive_through"); arrive(place)
    world.people[anybody()] = nil
    run(0.1); T.truthy(was("call.lost")); clean()

    place = offer("drive_through"); arrive(place)
    world.dead = true; run(0.1); clean()

    place = offer("drive_through"); arrive(place)
    now.duty.on = false; Events.emit("duty.changed", { on = false }); clean()
    now.duty.on = true
end)

T.test("calls: without records the call ends and no citation is claimed", function()
    local place = offer("drive_through"); arrive(place)
    walk_to("TALK: Manager"); prompt.press(); pick(1); run(0.5); pick(3)
    walk_to("TALK: Customer"); prompt.press(); pick(1); run(0.5)
    local open_contact = CaseFile.open_contact
    CaseFile.open_contact = function() return nil end
    pick(4)
    if now.call.stage ~= nil then run(0.5); pick(3) end
    CaseFile.open_contact = open_contact
    T.truthy(was("call.no_record")); T.truthy(not was("call.cleared"))
    clean()
end)

T.test("calls: manual and automatic gas station offers have a playable scene even on rotation", function()
    T.wait(0)
    local playable = {}
    for _, scene in Scenes do
        for _, c in Callouts do
            if c.id == scene.id and c.location_type == "gas_station" then playable[c.title] = true end
        end
    end
    local place = offer("gas_station")
    T.truthy(playable[now.call.title])
    -- Even when all playable IDs are recent, an unfinished one must never beat them.
    for _ = 1, 4 do
        Events.emit("key.decline")
        clean()
        run(0.1)
        now.clock += 301 -- past the repeat cooldown, without a manual call request
        run(0.1)
        T.equal(now.call.stage, "offered")
        T.truthy(playable[now.call.title])
        T.wait(0)
    end
    arrive(place)
    Calls.stop("reload")
    clean()
end)

T.test("calls: a scene lost before acceptance or arrival releases the offer and route", function()
    local scene
    for _, s in Scenes do if s.id == "lfr.callout.gator_queue" then scene = s end end
    local id = scene.id
    for _, accepted in { false, true } do
        local place = offer("drive_through")
        if accepted then Events.emit("key.accept"); T.equal(routes, 1) end
        scene.id = "unavailable"
        if accepted then
            world.me = { x = place.x + 45, y = place.y, z = 4 }
            run(0.5)
        else
            Events.emit("key.accept")
        end
        scene.id = id
        T.truthy(was("call.nobody"))
        clean()
    end
end)

T.test("calls: a stop starting before the next dispatch tick prevents acceptance", function()
    offer("drive_through")
    Events.emit("stop.stage", "pulling_over")
    Events.emit("key.accept")
    Events.emit("stop.stage", nil)
    T.truthy(was("call.passed"))
    clean()
end)

T.test("calls: a refused finish records no citation and the next call can file exactly once", function()
    local filed = 0
    Events.on("case.closed", function() filed += 1 end)
    for _, refuse in { true, false } do
        local place = offer("gas_station", "lfr.callout.unpaid_pump")
        local new_case = Interview.new_case
        Interview.new_case = function(c, s)
            local case = new_case(c, s, math.random)
            case.truth = c.outcomes[2].id
            case.offense = c.outcomes[2].record_updates[1].offense_ids[1]
            return case
        end
        arrive(place)
        Interview.new_case = new_case
        walk_to("TALK: Clerk"); prompt.press(); pick(1); run(0.5); pick(1); run(0.5); pick(3)
        walk_to("TALK: Customer"); prompt.press(); pick(1); run(0.5); pick(1); run(0.5)
        T.wait(0)
        local book = CaseFile.book()
        local finish, attempts = book.finish, 0
        book.finish = function(stop, outcome, completed)
            attempts += 1
            if refuse then outcome.citations[1].fine = -1 end -- actual refusal and interrupted contact
            return finish(stop, outcome, completed)
        end
        local replay = list.opts.on_select
        pick(3)
        replay(3)
        book.finish = finish
        T.equal(attempts, 1)
        T.equal(filed, if refuse then 0 else 1)
        T.equal(was("call.no_record"), refuse)
        T.equal(was("call.cited"), not refuse)
        T.equal(was("call.cleared"), false)
        T.equal(was("call.passed"), false)
        clean()
        T.wait(0)
        local stop = book.recent(1)[1].history[1]
        T.equal(stop.status, if refuse then "interrupted" else "completed")
        T.equal(#stop.outcome.citations, if refuse then 0 else 1)
        local recent = History.new(Store).recent(1)[1]
        T.equal(recent.state, if refuse then "cancelled" else "resolved")
        T.equal(recent.outcome_id == nil, refuse)
    end
end)

T.test("calls: CAD keeps the offer details and only the people still to be heard", function()
    T.wait(0)
    local place = offer("drive_through")
    local call = now.call
    local token = call.token
    T.truthy(token)
    T.equal(call.place, place.name)
    T.truthy(string.find(spoken[1], call.line, 1, true))
    T.equal(call.deadline, now.clock + 30)
    T.equal(next(call.pending), nil)
    arrive(place)
    T.equal(call.token, token)
    T.equal(call.deadline, nil)
    fieldwork()
    T.equal(call.pending, { customer = "Customer", manager = "Manager" })
    walk_to("TALK: Manager"); prompt.press(); pick(1)
    T.equal(call.pending, { customer = "Customer" })
    run(0.5); pick(3)
    walk_to("TALK: Customer"); prompt.press(); pick(1)
    T.equal(next(call.pending), nil)
    run(0.5); pick(4)
    if now.call.stage ~= nil then run(0.5); pick(3) end
    clean()
    T.equal(call.token, nil); T.equal(call.place, nil)
    T.equal(call.line, nil); T.equal(call.deadline, nil)
    offer("drive_through")
    T.truthy(call.token ~= token)
    run(31)
    clean()
    T.equal(call.token, nil); T.equal(call.place, nil)
    T.equal(call.line, nil); T.equal(call.deadline, nil)
end)

T.test("calls: a test call is the one asked for, close by, and the next one is an ordinary call again", function()
    T.wait(0)
    local place = offer("drive_through")
    Events.emit("key.decline"); run(0.1); T.wait(0)
    local id = wanted.gas_station
    T.truthy(id)
    table.clear(told); table.clear(Places) -- there is no such place around here
    run(1.1)
    local call_native = Native.call
    Native.call = function(name, ...)
        if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, 0, 1, 0 end
        return call_native(name, ...)
    end
    world.car = nil
    Events.emit("call.test", id)
    T.equal(now.call.stage, "offered"); T.equal(now.call.title, title(id))
    Events.emit("call.test", id); T.truthy(was("call.busy"))
    local x, y = world.me.x, world.me.y
    Events.emit("key.accept"); run(6)
    local _, one = anybody()
    T.truthy(one)
    local far = math.sqrt((one.x - x) ^ 2 + (one.y - y) ^ 2)
    T.truthy(far >= 9 and far <= 50)
    world.me = { x = one.x + 10, y = one.y, z = 4 }; run(0.5)
    T.equal(now.call.stage, "on_scene")
    Events.emit("key.decline"); Events.emit("key.decline"); run(0.5); clean()
    Native.call = call_native
    now.duty.on = false; table.clear(told)
    Events.emit("call.test", id); T.equal(now.call.stage, nil); T.truthy(was("car.off_duty"))
    now.duty.on = true; run(0.5)
    table.insert(Places, place); run(1.1); T.wait(0)
    Events.emit("call.request")
    T.equal(now.call.place, place.name)
    Events.emit("key.decline"); run(0.1); clean()
end)

T.test("calls: wildlife needs distance, a real retreat and a live animal even between presses", function()
    T.wait(0)
    arrive(offer("drive_through"))
    world.car = nil
    run(1)
    local animal = things("gator")[1]
    local p = prompt
    T.truthy(p and p.x)
    world.me = { x = animal.x, y = animal.y, z = 4 }
    p.press()
    run(0.5)
    T.equal(world.walks, 0)
    T.truthy(was("field.distance"))
    world.me.x += 9
    run(0.5)
    world.stuck = true
    local stale = prompt.press
    for _ = 1, 4 do
        prompt.press()
        run(0.75)
        T.equal(now.call.stage, "on_scene")
        T.equal(world.walks, 0)
    end
    T.truthy(was("field.blocked"))
    T.equal(now.call.stage, "on_scene")
    world.stuck = false
    stale(); run(0.25)
    T.equal(world.walks, 0)
    prompt.press(); animal.dead = true
    run(0.25)
    T.equal(world.walks, 0)
    T.truthy(was("field.missing"))
    clean()
end)

T.test("calls: a fall during a bag inspection restores the bag and the prompt", function()
    T.wait(0)
    arrive(offer("beach_parking", "lfr.callout.beach_bag"))
    world.car = nil
    run(1)
    local p = prompt
    world.me = { x = p.x + 1.2, y = p.y, z = 4 }
    p.press()
    run(0.65)
    T.truthy(world.held >= 1)
    world.fell = true
    run(2.5)
    T.equal(now.call.acting, nil)
    for _, o in world.things do T.equal(o.held, nil) end
    world.fell = false
    run(0.4)
    T.equal(prompt.text, p.text)
    fieldwork()
    T.equal(now.call.pending.field, nil)
    now.duty.on = false
    Events.emit("duty.changed", { on = false })
    clean()
    now.duty.on = true
end)

T.test("calls: a missed hand contact leaves both beach bags on the ground", function()
    T.wait(0)
    arrive(offer("beach_parking", "lfr.callout.beach_bag"))
    world.hand = 0
    fieldwork()
    T.equal(world.held, 0)
    for _, o in world.things do T.equal(o.held, nil) end
    now.duty.on = false
    Events.emit("duty.changed", { on = false })
    clean()
    now.duty.on = true
end)

T.test("calls: a disappearing prop is not replaced by an unrelated entity with the same handle", function()
    T.wait(0)
    arrive(offer("beach_parking", "lfr.callout.beach_bag"))
    world.car = nil
    run(1)
    local p = prompt
    world.me = { x = p.x + 1, y = p.y, z = 4 }
    p.press()
    for _, o in world.things do o.model = "different" end
    run(0.5)
    T.truthy(was("field.missing"))
    T.equal(world.held, 0)
    T.equal(was("call.cited"), false)
    clean()
end)

-- Integrated dispatch, actual decision engine, in-world goals, custody prompts and case filing.
-- Only the game calls, cuff clip and the station entrance are simulated.
local Priority = require("lfr/calls/priority")
local Foot = require("lfr/armed/foot")
local Cuffing = require("lfr/stop/cuffing")
local Stations = require("lfr/duty/places")
local WalkIn = require("lfr/stop/walk_in")
local active, arsenal, closed, bookings = nil, {}, {}, {}
Events.on("case.closed", function(e) table.insert(closed, e) end)
Events.on("stop.booked", function(e) table.insert(bookings, e) end)

local function priority_world()
    local actual = Native.call
    Native.call = function(name, sig, ...)
        local a = { ... }
        local ped = a[1]
        local person = world.people[ped]
        if person and name == "PED::IS_PED_RAGDOLL" then return true, person.fell == true
        elseif person and name == "ENTITY::IS_ENTITY_DEAD" then return true, person.dead == true
        elseif person and name == "PED::IS_PED_FATALLY_INJURED" then return true, person.critical == true
        elseif person and name == "ENTITY::GET_ENTITY_HEALTH" then
            if person.unread then return false end
            return true, person.health or 100
        elseif person and name == "ENTITY::GET_ENTITY_MAX_HEALTH" then return true, 100
        elseif name == "LAW::_SET_ALL_PEDS_IGNORE_PED_CRIMES" then
            T.equal(ped, ME)
            world.bank = a[2]
            return true
        elseif name == "LAW::_SUPPRESS_WITNESS_REPORTS_FOR_PED" then
            world.suppressed[ped] = a[2]
            return true
        elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, 0, 1, 0
        elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return true, not world.wall
        elseif name == "WEAPON::HAS_PED_GOT_WEAPON" then return true, arsenal[ped] == a[2]
        elseif name == "VISE::_GIVE_ITEM_TO_PED" then
            if ped == ME then error("player inventory") end
            if not world.refuse then arsenal[ped] = a[2] end
            return true, 1
        elseif name == "WEAPON::_GET_CURRENT_PED_WEAPON_GUID" then return true, arsenal[ped] ~= nil
        elseif name == "WEAPON::_GET_WEAPONTYPE_OF_PED_WEAPON_GUID" then return true, arsenal[ped]
        elseif name == "WEAPON::GET_PED_AMMO_TYPE_FROM_WEAPON" then return true, 14
        elseif name == "WEAPON::GET_PED_AMMO_BY_TYPE" then return true, 6
        elseif name == "WEAPON::SET_AMMO_IN_CLIP" then return true, a[3] <= 6
        elseif name == "WEAPON::MAKE_PED_DROP_WEAPON" or name == "WEAPON::_REMOVE_WEAPON_FROM_PED_BY_GUID" then
            arsenal[ped] = nil
            return true, nil
        elseif name == "TASK::TASK_COMBAT_PED" then
            error("no combat during a surrender")
        end
        return actual(name, sig, ...)
    end
    local new = Priority.new
    Priority.new = function(...)
        active = new(...)
        if active ~= nil then
            active.harmless = world.harmless == true
            active.conflicting = world.conflicting == true
        end
        return active
    end
    Foot.random = function() return 0 end
    Stations.nearest = function() return nil, 1 end
    Cuffing.start = function() return false end -- no synchronized clip available
    WalkIn.begin = function() return false end
end

local function beat(s)
    for _ = 1, math.ceil((s or 0.1) * 10) do
        run(0.1)
        T.wait(0)
    end
end

local function launch(key, flag, approach)
    T.wait(0)
    if now.call.stage == "offered" then Events.emit("key.decline") end
    Events.emit("call.availability", false)
    table.clear(Places); table.clear(told); table.clear(spoken); table.clear(world.people); table.clear(world.things)
    table.clear(arsenal); table.clear(closed); table.clear(bookings)
    active, prompt, list, over = nil, nil, nil, nil
    world.wall, world.shooting, world.stuck, world.road, world.dead = false, false, false, false, false
    world.car, world.room, world.stand, world.absent, world.taken = nil, nil, nil, nil, nil
    world.never, world.collision, world.no_things, world.ground = false, true, false, 3
    world.suppressed = {}
    world.fell, world.drop_gesture = false, false
    world.hand, world.late, world.busy, world.walks, world.held, world.clips = 0.8, nil, 0, 0, 0, 0
    world.slope, world.refuse, world.harmless, world.conflicting = false, flag == "refuse", flag == "box", flag == "conflict"
    world.me = { x = 2, y = 1, z = 4 }
    beat(1.2)
    Events.emit("call.test", "lfr.callout." .. key)
    T.equal(now.call.stage, "offered")
    Events.emit("key.accept")
    T.equal(now.call.stage, "en_route")
    T.truthy(now.call.priority)
    if approach then world.me = { x = active.x, y = active.y - 46, z = 4 } end
    beat(4)
    local _, one = anybody()
    T.truthy(one)
    if approach then approach() end
    world.me = { x = one.x + 8, y = one.y, z = 4 }
    beat(2)
    T.equal(now.call.stage, "on_scene")
    T.equal(routes, 0)
    T.equal(#closed, 0)
end

local function near_actor(h)
    local o = get(h)
    world.me = { x = o.x + 0.8, y = o.y, z = 4 }
    beat(0.4)
end

local function press_id(id)
    T.truthy(prompt and not prompt.gone, id)
    T.equal(prompt.text, Text.t(id))
    prompt.press()
    beat(0.2)
end

local function comply()
    local g = active.g
    local ped, w = g.list[1].ped, g.list[2].ped
    T.truthy(arsenal[ped] ~= nil)
    T.equal(arsenal[w], nil)
    press_id("incident.orders")
    T.truthy(list)
    local choice = if active.def.key == "hostage" then "offer_deal" else "order_drop_weapon"
    local i = nil
    for at, row in list.rows do if row.text == Text.t("incident.order." .. choice) then i = at end end
    T.truthy(i)
    pick(i)
    beat(if choice == "offer_deal" then 6 else 3)
    T.equal(arsenal[ped], nil)
    T.truthy(was("incident.approach"))
    near_actor(ped)
    press_id("incident.detain")
    T.equal(active.phase, "evidence")
    return ped, w
end

T.test("priority: opt-in by default, refusal never arms a witness or charges a suspect", function()
    priority_world()
    T.equal(Settings.get("priority_calls"), false)
    launch("store_robbery", "refuse")
    beat(9)
    T.truthy(was("incident.equipment"))
    T.equal(active.kit.problem, "not_delivered")
    T.equal(over.result, "cancelled")
    T.equal(#closed, 0)
    T.equal(next(arsenal), nil)
    T.equal(now.call.priority, false)
    clean()
end)

for _, key in { "store_robbery", "bank_robbery", "atm_robbery", "knife_threat", "hostage", "shots_fired" } do
    T.test("priority: " .. key .. " follows one summoned subject through a supported booking", function()
        launch(key)
        local ped, w = comply()
        if key == "hostage" then T.truthy(active.file.separated and was("incident.separated")) end
        near_actor(w)
        press_id("incident.ask." .. key)
        if active.set ~= nil then
            local made = active.set.made[1]
            near_actor(made.entity)
            press_id("incident.item." .. key)
            beat(2.6)
            T.truthy(active.file.checked)
            T.equal(get(made.entity).held, nil)
            if key == "store_robbery" or key == "atm_robbery" then T.truthy(world.held >= 1) end
            if key == "atm_robbery" then near_actor(w); press_id("incident.wallet") end
        end
        near_actor(ped)
        press_id("incident.review")
        T.equal(list.rows[1].text, Text.t("incident.order.arrest"))
        pick(1)
        beat(2.2)
        T.equal(now.custody.on, true)
        T.equal(active.custody.taken.driver, ped)
        T.equal(#closed, 0)
        press_id("arrest.cuff")
        beat(0.6)
        T.equal(#closed, 0)
        press_id("arrest.book")
        beat(1.5)
        T.truthy(was("incident.booked"))
        T.equal(#closed, 1)
        T.equal(#bookings, 1)
        T.equal(closed[1].charges, { active.def.offense })
        T.truthy(table.find(closed[1].proof[active.def.offense], "witness"))
        T.equal(bookings[1].stop, closed[1].stop)
        T.equal(over.stop, closed[1].stop)
        T.equal(over.result, "resolved")
        local recent = CaseFile.book().recent(1)[1].history[1]
        T.equal(recent.status, "completed")
        T.equal(recent.outcome.charges, { active.def.offense })
        T.equal(recent.vehicle_id, nil)
        T.equal(now.custody.on, false)
        T.equal(now.call.priority, false)
        clean()
    end)
end

T.test("priority: a dropped pickup leaves the store bag available for a fresh check", function()
    launch("store_robbery")
    local _, w = comply()
    near_actor(w)
    press_id("incident.ask.store_robbery")
    local item = active.set.made[1].entity
    near_actor(item)
    press_id("incident.item.store_robbery")
    beat(0.4)
    T.equal(get(item).held, ME)
    world.drop_gesture = true
    beat(2.4)
    T.equal(get(item).held, nil)
    T.equal(active.file.checked, false)
    T.equal(active.file.phase, "find")
    T.equal(now.call.acting, nil)
    world.drop_gesture = false
    press_id("incident.item.store_robbery")
    beat(2.6)
    T.truthy(active.file.checked)
    Events.emit("key.decline")
    Events.emit("key.decline")
    beat()
    clean()
end)

T.test("priority: arriving cautiously at an already loaded scene does not consume its setup deadline", function()
    launch("atm_robbery", nil, function()
        local token, ped, wallet = now.call.token, active.g.list[1].ped, active.set.made[1].entity
        local actor = get(ped)
        world.me = { x = actor.x + 34, y = actor.y, z = 4 }
        run(78)
        T.equal(now.call.stage, "en_route")
        T.equal(now.call.token, token)
        T.equal(active.g.list[1].ped, ped)
        T.equal(active.set.made[1].entity, wallet)
        T.equal(next(arsenal), nil)
    end)
    T.equal(active.phase, "confront")
    Events.emit("key.decline"); Events.emit("key.decline")
    clean()
end)

T.test("priority: retry one unreadable model but never follow a replacement actor", function()
    launch("atm_robbery")
    local h, model, reads = active.g.list[1].ped, Native.model, 0
    Native.model = function(ped)
        if ped == h then
            reads += 1
            if reads == 1 then return nil end
        end
        return model(ped)
    end
    beat(0.2)
    Native.model = model
    T.truthy(reads >= 2)
    T.equal(now.call.stage, "on_scene")
    local replacement, n = "other_model", 0
    world.people[h].model = replacement
    Native.model = function(ped)
        if ped == h then n += 1 end
        return model(ped)
    end
    T.equal(Native.same_model(h, active.g.list[1].model), false)
    Native.model = model
    T.equal(n, 1)
    -- The unrelated replacement must be left alone, even during teardown.
    world.people[h].ours = false
    arsenal[h] = nil
    beat(0.2)
    T.truthy(was("incident.lost"))
    T.equal(world.people[h].model, replacement)
    T.equal(#bookings, 0)
    clean()
end)

T.test("priority: a busy ATM wallet and a slow approach to a surrender preserve the same case", function()
    local native, random, requests = Native.call, Foot.random, 0
    Native.call = function(name, ...)
        if name == "VISE::_CREATE_OBJECT" then
            requests += 1
            if requests <= 3 then return true, 0 end
        end
        return native(name, ...)
    end
    Foot.random = function() return 0.2 end -- complies without a planned second attempt
    launch("atm_robbery")
    Native.call, Foot.random = native, random
    T.equal(requests, 4)
    T.equal(#things("object"), 1)
    local handle, token = active.g.list[1].ped, now.call.token
    press_id("incident.orders")
    for i, row in list.rows do
        if row.text == Text.t("incident.order.order_drop_weapon") then pick(i); break end
    end
    beat(3.5)
    T.equal(arsenal[handle], nil)
    run(33)
    T.equal(now.call.stage, "on_scene")
    T.equal(now.call.token, token)
    T.equal(active.g.list[1].ped, handle)
    near_actor(handle)
    press_id("incident.detain")
    T.equal(active.phase, "evidence")
    T.equal(#bookings, 0)
    Events.emit("key.decline")
    Events.emit("key.decline")
    clean()
end)

T.test("priority: a medical ending is reported once and never counts as an ATM booking", function()
    launch("atm_robbery")
    local actor = active.g.list[1].ped
    world.people[actor].dead = true
    T.equal(observe_end(function() run(0.1) end),
        "calls: lfr.callout.atm_robbery cancelled, entity_lost, from on_scene, detail priority_medical")
    T.equal(over.result, "cancelled")
    T.truthy(was("incident.medical"))
    T.equal(#closed, 0)
    T.equal(#bookings, 0)
    clean()
end)

T.test("priority: delayed rounds use the equipped GUID and are bought once before a verified draw", function()
    local native, gives, buys, reads, clips = Native.call, 0, 0, 0, 0
    Native.call = function(name, sig, ...)
        local ped, kind, count = ...
        if name == "VISE::_GIVE_ITEM_TO_PED" then gives += 1
        elseif name == "WEAPON::_GET_CURRENT_AMMO_TYPE_FROM_GUID" then
            T.equal(sig, "h,buf->u32")
            T.equal(typeof(kind), "buffer")
            return true, 41
        elseif name == "WEAPON::SET_PED_AMMO_BY_TYPE" then
            T.equal(kind, 41)
            T.equal(count, 6)
            buys += 1
            return true
        elseif name == "WEAPON::GET_PED_AMMO_BY_TYPE" then
            T.equal(kind, 41)
            reads += 1
            return true, if reads < 3 then 0 else 6
        elseif name == "WEAPON::SET_AMMO_IN_CLIP" then
            T.equal(count, 6)
            clips += 1
            return true, clips >= 2
        end
        return native(name, sig, ...)
    end
    launch("atm_robbery")
    Native.call = native
    T.equal(gives, 1)
    T.equal(buys, 1)
    T.truthy(reads >= 3)
    T.equal(clips, 2)
    T.equal(active.phase, "confront")
    T.equal(arsenal[active.g.list[2].ped], nil)
    Events.emit("key.decline"); Events.emit("key.decline")
    clean()
end)

T.test("priority: explicit refusal with a verified empty hand keeps three distinct property investigations playable", function()
    for _, key in { "atm_robbery", "bank_robbery", "store_robbery" } do
        local native, gives = Native.call, 0
        Native.call = function(name, sig, ...)
            if name == "VISE::_GIVE_ITEM_TO_PED" then
                local ped = ...
                T.equal(ped, active.g.list[1].ped)
                gives += 1
                return true, 0
            elseif name == "WEAPON::IS_PED_ARMED" then return true, false end
            return native(name, sig, ...)
        end
        launch(key)
        beat(6)
        local calls = gives
        T.truthy(calls > 1 and calls <= 21)
        T.equal(now.call.stage, "on_scene")
        T.equal(active.phase, "evidence")
        T.equal(active.kit, nil)
        T.equal(next(arsenal), nil)
        T.equal(#closed, 0)
        local f, prop = active.file, active.set.made[1].entity
        T.truthy(f.unconfirmed)
        near_actor(f.witness)
        press_id("incident.ask." .. key)
        T.truthy(table.find(spoken, Text.t("incident.uncertain." .. key)))
        T.equal(table.find(spoken, Text.t("incident.witness." .. key)), nil)
        near_actor(prop)
        press_id("incident.item." .. key)
        beat(2.6)
        T.truthy(f.checked)
        if key == "atm_robbery" then near_actor(f.witness); press_id("incident.wallet") end
        T.equal(#require("lfr/armed/casework").proof(f), 0)
        T.equal(now.call.stage, "on_scene")
        near_actor(f.ped)
        press_id("incident.follow." .. key)
        T.truthy(table.find(spoken, Text.t("incident.account." .. key)))
        beat(0.5)
        Native.call = native
        T.equal(gives, calls)
        T.equal(over.result, "resolved")
        T.equal(#closed, 0)
        T.equal(#bookings, 0)
        T.equal(now.custody.on, false)
        clean()
    end
end)

T.test("priority: unreadable inventory or a possible weapon rules out a property-only interview", function()
    for _, mode in { "unknown", "armed", "with_item" } do
        local native, gives = Native.call, 0
        Native.call = function(name, sig, ...)
            if name == "VISE::_GIVE_ITEM_TO_PED" then
                gives += 1
                return true, 0
            elseif name == "WEAPON::IS_PED_ARMED" then
                if mode == "unknown" then return false, nil end
                return true, mode == "armed"
            elseif name == "WEAPON::_GET_CURRENT_PED_WEAPON_GUID" and mode == "with_item" then
                return true, true
            end
            return native(name, sig, ...)
        end
        launch("atm_robbery")
        beat(6)
        Native.call = native
        T.truthy(gives > 1 and gives <= 21)
        T.truthy(was("incident.equipment"))
        T.equal(over.result, "cancelled")
        T.equal(#closed, 0)
        T.equal(#bookings, 0)
        clean()
    end
end)

T.test("priority: an uncertain item request cannot be retried or treated as a confirmed refusal", function()
    local Kit = require("lfr/armed/kit")
    local h, native, gives = T.handle(44100), Native.call, 0
    world.people[h] = { model = "test" }
    local k = Kit.new(h, "test", false)
    Native.call = function(name, sig, ...)
        if name == "VISE::_GIVE_ITEM_TO_PED" then gives += 1; return false, nil end
        return native(name, sig, ...)
    end
    local outcome = Kit.equip(k, 0.1)
    T.equal(Kit.equip(k, 0.5), "failed")
    Native.call = native
    T.equal(outcome, "failed")
    T.equal(gives, 1)
    T.equal(k.problem, "request_unknown")
    T.equal(Kit.empty_after_refusal(k), false)
    world.people[h] = nil
end)

T.test("priority: an accepted but late request is read back without a second give or a false release", function()
    local native, sent, gives = Native.call, nil, 0
    Native.call = function(name, sig, ...)
        local ped, item = ...
        if name == "VISE::_GIVE_ITEM_TO_PED" then
            sent = now.clock
            gives += 1
            return true, 1
        elseif name == "WEAPON::HAS_PED_GOT_WEAPON" and sent and now.clock - sent >= 5.5 then
            arsenal[ped] = item
        end
        return native(name, sig, ...)
    end
    launch("atm_robbery")
    T.equal(active.phase, "equip")
    beat(3.2)
    Native.call = native
    T.equal(gives, 1)
    T.equal(active.phase, "confront")
    T.truthy(active.kit.ready)
    T.equal(active.file, nil)
    T.equal(arsenal[active.g.list[2].ped], nil)
    Events.emit("key.decline"); Events.emit("key.decline")
    clean()
end)

T.test("priority: late acceptance gets one bounded delivery window, with no second item or false interview", function()
    for _, key in { "bank_robbery", "atm_robbery" } do
        local deliver = key == "bank_robbery"
        local native, sent, refused, accepted, delivered = Native.call, nil, 0, 0, false
        Native.call = function(name, sig, ...)
            local ped, item = ...
            if name == "VISE::_GIVE_ITEM_TO_PED" then
                T.equal(ped, active.g.list[1].ped)
                if active.kit.age < 4 then
                    refused += 1
                    return true, 0
                end
                sent = sent or now.clock
                accepted += 1
                return true, 1
            elseif name == "WEAPON::HAS_PED_GOT_WEAPON" and deliver and sent and not delivered and now.clock - sent >= 5.5 then
                T.equal(ped, active.g.list[1].ped)
                arsenal[ped], delivered = item, true
            end
            return native(name, sig, ...)
        end
        launch(key)
        beat(3)
        -- Both cases now cross eight seconds from the first request.
        beat(math.max(0, assert(sent) + (if deliver then 5 else 7.8) - now.clock))
        local pending = now.call.stage == "on_scene" and active.phase == "equip" and not active.closed
        beat(if deliver then 1.5 else 0.5)
        Native.call = native
        T.truthy(refused > 1)
        T.truthy(pending, key .. " closed before the delivery deadline")
        T.equal(accepted, 1)
        T.equal(delivered, deliver)
        T.equal(active.file, nil)
        T.equal(#closed, 0)
        T.equal(#bookings, 0)
        if deliver then
            T.truthy(active.phase == "confront" and active.kit.ready)
            T.equal(arsenal[active.g.list[2].ped], nil)
            Events.emit("key.decline"); Events.emit("key.decline")
        else
            T.truthy(was("incident.equipment"))
            T.equal(active.kit.problem, "not_delivered")
            T.equal(over.result, "cancelled")
        end
        T.equal(next(arsenal), nil)
        clean()
    end
end)

T.test("priority: a disputed ATM report does not turn a found wallet into robbery", function()
    launch("atm_robbery", "conflict")
    local ped, w = comply()
    near_actor(w)
    press_id("incident.ask.atm_robbery")
    near_actor(active.set.made[1].entity)
    press_id("incident.item.atm_robbery")
    beat(2.5)
    near_actor(w)
    press_id("incident.wallet")
    near_actor(ped)
    press_id("incident.review")
    T.equal(#list.rows, 1)
    T.equal(list.rows[1].text, Text.t("incident.order.release"))
    pick(1)
    beat()
    T.equal(over.result, "resolved")
    T.equal(#closed, 0)
    T.equal(#bookings, 0)
    clean()
end)

T.test("priority: firework carton and two statements, neither person armed", function()
    launch("shots_fired", "box")
    T.equal(next(arsenal), nil)
    local f = active.file
    near_actor(f.witness)
    press_id("incident.ask.fireworks")
    near_actor(active.set.made[1].entity)
    press_id("incident.item.fireworks")
    beat(2.6)
    near_actor(f.ped)
    press_id("incident.other")
    T.equal(over.result, "resolved")
    T.equal(#closed, 0)
    T.equal(#bookings, 0)
    clean()
end)

T.test("priority: withdrawn choices and a lost subject cannot open another case", function()
    launch("bank_robbery")
    T.equal(world.bank, true)
    T.equal(world.suppressed[ME], true)
    T.equal(world.suppressed[active.g.list[1].ped], true)
    T.equal(world.suppressed[active.g.list[2].ped], nil)
    press_id("incident.orders")
    local late = list.opts.on_select
    world.wall = true
    beat()
    T.equal(list, nil)
    late(1)
    beat()
    T.equal(active.foot.calls, 0)
    world.people[active.g.list[1].ped].model = "reused"
    beat(0.25)
    T.equal(world.bank, false)
    T.equal(world.suppressed[ME], false)
    T.truthy(was("incident.lost"))
    T.equal(#closed, 0)
    T.equal(now.call.priority, false)
    T.equal(now.call.talking, false)
    T.equal(routes, 0)
    T.equal(marks(), 0)
end)

T.test("priority: call-off during active orders clears tasks, inventory and controls once", function()
    launch("knife_threat")
    press_id("incident.orders")
    local late = list.opts.on_select
    Events.emit("key.decline")
    Events.emit("key.decline")
    beat()
    late(1)
    T.equal(next(arsenal), nil)
    T.equal(over.result, "abandoned")
    T.equal(now.call.priority, false)
    T.equal(#closed, 0)
    clean()
end)

local Plates = require("lfr/stop/plates")
local plate_for, reply
local function investigate(key, harmless, unreadable, before_interview)
    plate_for, reply = nil, if unreadable then nil else "374 LFR"
    Plates.ask = function(h) plate_for = h end
    Plates.again = function() end
    Plates.of = function(h) return if h == plate_for then reply else nil end
    launch(key, if harmless then "box" else nil)
    T.truthy(active.visit)
    local a, b, item = active.visit.ped, active.visit.other, active.set.made[1].entity
    T.equal(next(arsenal), nil)
    if key == "boat_ramp" then
        near_actor(a)
        press_id("inquiry.separate")
        beat(0.5)
        T.truthy(world.walks > 0 and active.visit.separate)
        near_actor(b)
        press_id("incident.ask.boat_ramp")
        near_actor(item)
        press_id("inquiry.check_tackle")
        beat(2.6)
    elseif key == "store_alarm" then
        near_actor(a)
        press_id("incident.interview.store_alarm")
        near_actor(item)
        press_id("inquiry.check_tool")
        beat(2.6)
        T.truthy(was(if harmless then "inquiry.bucket" else "inquiry.prybar"))
    else
        T.equal(now.call.vehicle, item)
        near_actor(item)
        press_id("inquiry.check_plate")
        beat(2.6)
        T.truthy(was(if unreadable then "inquiry.unreadable" else "inquiry.plate"))
    end
    if key ~= "boat_ramp" then
        near_actor(b)
        press_id("incident.ask." .. key)
    end
    near_actor(a)
    if before_interview then return a end
    if key ~= "store_alarm" then press_id("incident.interview." .. key) end
    T.equal(active.visit.phase, "review")
    T.truthy(active.visit.checked)
    press_id("incident.review")
    T.equal(#bookings, 0)
    T.equal(#closed, 0)
    return a
end

for _, key in { "missing_sedan", "store_alarm", "boat_ramp" } do
    T.test("investigation: " .. key .. " requires corroboration and custody before charging", function()
        local a = investigate(key, false)
        T.equal(list.rows[1].text, Text.t("incident.order.arrest"))
        pick(1)
        beat(2.1)
        T.equal(now.custody.on, true)
        T.equal(active.custody.taken.driver, a)
        T.equal(now.call.vehicle, nil)
        press_id("arrest.cuff")
        beat(0.6)
        T.equal(#closed, 0)
        press_id("arrest.book")
        beat(1.4)
        T.equal(#bookings, 1)
        T.equal(#closed, 1)
        T.equal(closed[1].proof[active.def.offense], { "witness", "admission" })
        T.equal(closed[1].charges, { active.def.offense })
        T.equal(over.result, "resolved")
        clean()
    end)
    T.test("investigation: " .. key .. " can clear an innocent subject, including the actual report slot", function()
        investigate(key, true)
        T.equal(#list.rows, 1)
        T.equal(list.rows[1].text, Text.t("incident.order.release"))
        pick(1)
        beat(1)
        T.truthy(was("incident.cleared"))
        T.equal(#bookings, 0)
        T.equal(#closed, 0)
        T.equal(over.result, "resolved")
        T.equal(now.call.vehicle, nil)
        local contact = CaseFile.book().recent(1)[1].history[1]
        T.equal(contact.outcome.charges, {})
        T.equal(contact.status, "completed")
        clean()
    end)
end

T.test("investigation: no plate return leaves theft unverified even with an admission", function()
    investigate("missing_sedan", false, true)
    T.equal(#list.rows, 1)
    T.equal(list.rows[1].text, Text.t("incident.order.refer"))
    pick(1)
    beat(1)
    T.truthy(was("inquiry.follow"))
    T.equal(over.result, "resolved")
    T.equal(#closed, 0)
    clean()
end)

T.test("investigation: a witness stumble preserves the inspected sedan and statement, not a pending interview", function()
    local a = investigate("missing_sedan", false, false, true)
    local v, token, car = active.visit, now.call.token, now.call.vehicle
    local witness = get(v.other)
    local clips, walks, stale = world.clips, world.walks, prompt.press
    stale()
    witness.fell = true
    beat(0.7)
    T.equal(now.call.stage, "on_scene")
    T.truthy(prompt.gone and v.checked and v.account and not v.answer)
    T.equal(v.phase, "interview")
    T.equal(world.clips, clips)
    T.equal(world.walks, walks)
    T.truthy(not was("incident.medical") and not was("inquiry.medical"))
    witness.fell = false
    stale()
    beat(0.6)
    T.equal(now.call.token, token)
    T.equal(now.call.vehicle, car)
    T.equal(v.ped, a)
    T.equal(v.answer, false)
    press_id("incident.interview.missing_sedan")
    press_id("incident.review")
    T.equal(list.rows[1].text, Text.t("incident.order.arrest"))
    pick(2)
    beat(0.2)
    T.equal(over.result, "resolved")
    T.equal(#bookings, 0)
    T.equal(#closed, 0)
    clean()
end)

T.test("investigation: standing up before the deadline leaves time to verify the recovery", function()
    launch("boat_ramp")
    local v = active.visit
    get(v.ped).fell = true
    beat(0.1)
    now.clock += 4.8
    get(v.ped).fell = false
    beat(0.5)
    T.equal(now.call.stage, "on_scene")
    T.equal(v.pause, nil)
    T.equal(v.phase, "separate")
    T.equal(world.walks, 0)
    T.truthy(not was("incident.medical"))
    Events.emit("key.decline"); Events.emit("key.decline")
    clean()
end)

T.test("investigation: an interrupted inspection must be repeated, an earlier interview survives", function()
    launch("store_alarm")
    local v = active.visit
    near_actor(v.ped)
    press_id("incident.interview.store_alarm")
    near_actor(active.set.made[1].entity)
    press_id("inquiry.check_tool")
    beat(1.6)
    T.equal(v.phase, "check")
    get(v.ped).fell = true
    beat(0.8)
    get(v.ped).fell = false
    beat(2.6)
    T.equal(v.phase, "find")
    T.truthy(v.answer and not v.checked and not v.account)
    T.truthy(not was("inquiry.prybar"))
    press_id("inquiry.check_tool")
    beat(2.6)
    T.truthy(v.checked and was("inquiry.prybar"))
    Events.emit("key.decline"); Events.emit("key.decline")
    clean()
end)

T.test("investigation: only verified treatment of this witness permits a fresh review", function()
    local a = investigate("missing_sedan", false)
    local v, stale = active.visit, list.opts.on_select
    local b = v.other
    get(b).health = 55
    pick(1)
    beat(0.2)
    T.truthy(was("inquiry.medical"))
    T.equal(now.call.stage, "on_scene")
    T.equal(Priority.target(active, ME), b)
    T.equal(now.custody.on, false)
    T.equal(active.custody, nil)
    -- A call owns both actors. Neither belongs to a service crew.
    local Scan = require("lfr/services/scan")
    local scene = Scan.look(ME, "incident", false, {})
    T.equal(#scene.people, 1)
    T.equal(Scan.handle(scene.people[1].id), b)
    T.truthy(scene.people[1].hurt and not scene.people[1].dead)
    scene.road = true -- the simulated street has no pathfinding graph
    local engine = require("lfr/services/services").new(function() return now.clock end, function() return 0.1 end)
    local request, why = engine.request("ems", scene)
    T.truthy(request, why)
    T.equal(Scan.handle(engine.list()[1].target_id), b)
    Scan.forget()
    local function treated(ped, model)
        Events.emit("services.treated", { ped = ped, model = model })
        beat(0.5)
    end
    treated(b, Native.model(b)) -- still injured on the next reading
    get(b).health = 100
    treated(a, Native.model(a))
    treated(b, "not the witness")
    T.truthy(prompt.gone and list == nil)
    T.truthy(v.checked and v.answer and v.account)
    stale(1)
    treated(b, Native.model(b))
    T.truthy(active.custody == nil and not now.custody.on)
    reply = "DIFFERENT"
    beat(0.2) -- the changed plate invalidates the prior set of choices
    press_id("incident.review")
    T.equal(#list.rows, 1)
    T.equal(list.rows[1].text, Text.t("incident.order.refer"))
    pick(1)
    beat(0.3)
    T.equal(#closed, 0)
    T.equal(#bookings, 0)
    clean()
end)

T.test("investigation: two casualties require two matching treatment reports and clean readback", function()
    local a = investigate("missing_sedan", false, false, true)
    local b = active.visit.other
    local first, second = get(a), get(b)
    first.dying, second.critical = true, true
    beat(0.3)
    T.truthy(was("inquiry.medical"))
    T.equal(Priority.target(active, ME), a)
    first.dying = false
    Events.emit("services.treated", { ped = a, model = first.model })
    beat(0.4)
    T.equal(Priority.target(active, ME), b)
    second.critical = false
    Events.emit("services.treated", { ped = a, model = first.model })
    beat(0.4)
    T.truthy(prompt.gone)
    second.unread = true
    Events.emit("services.treated", { ped = b, model = second.model })
    beat(0.4)
    T.truthy(prompt.gone and not active.visit.answer)
    second.unread = false
    beat(0.5)
    press_id("incident.interview.missing_sedan")
    T.truthy(active.visit.answer)
    Events.emit("key.decline"); Events.emit("key.decline")
    clean()
end)

T.test("investigation: a lasting fall, death, lost actor or treatment timeout always releases the scene", function()
    for _, reason in { "fall", "death", "missing", "replacement", "timeout", "cancel" } do
        launch("boat_ramp")
        local v = active.visit
        local h, subject = v.ped, get(v.ped)
        local model = subject.model
        subject.fell = true
        subject.critical = reason == "timeout" or reason == "cancel"
        beat(0.1)
        T.equal(now.call.stage, "on_scene")
        if reason == "death" then subject.dead = true
        elseif reason == "missing" then world.people[h] = nil
        elseif reason == "replacement" then
            subject.model, subject.ours = "replacement", false
            Events.emit("services.treated", { ped = h, model = model })
        elseif reason == "cancel" then Events.emit("key.decline"); Events.emit("key.decline")
        else now.clock += if reason == "fall" then 9 else 310 end
        beat(0.2)
        Events.emit("services.treated", { ped = h, model = model })
        T.equal(over.result, if reason == "cancel" then "abandoned" else "cancelled")
        T.equal(#closed, 0)
        T.equal(#bookings, 0)
        T.equal(now.call.vehicle, nil)
        clean()
    end
end)

T.test("investigation: moving nobody at a ramp cannot advance to taking statements", function()
    launch("boat_ramp")
    world.stuck = true
    near_actor(active.visit.ped)
    press_id("inquiry.separate")
    beat(3)
    T.equal(now.call.stage, "on_scene")
    T.equal(active.visit.phase, "separate")
    T.truthy(was("field.blocked"))
    T.truthy(not active.visit.separate and not active.visit.account)
    T.equal(#closed, 0)
    T.equal(#bookings, 0)
    world.stuck = false
    press_id("inquiry.separate")
    beat(0.5)
    T.truthy(world.walks > 0 and active.visit.separate)
    T.equal(active.visit.phase, "witness")
    Events.emit("key.decline"); Events.emit("key.decline")
    clean()
end)

local function warrant_visit()
    table.clear(replies)
    launch("warrant_check")
    local file = active.warrant
    near_actor(file.clerk)
    press_id("incident.ask.warrant_check")
    near_actor(file.wallet)
    press_id("wcheck.inspect")
    beat(2.6)
    T.equal(get(file.wallet).held, nil)
    T.truthy(world.held >= 1)
    near_actor(file.ped)
    press_id("wcheck.show")
    T.equal(IdRadio.holds(), file.who)
    T.equal(CaseFile.current().car, nil)
    press_id("wcheck.confirm")
    T.equal(now.custody.on, false)
    T.equal(file.phase, "wait")
    beat(4.2)
    T.equal(#replies, 0, "neither the clerk's account nor an ID claim is a courtesy")
    return file
end

local function outstanding()
    local b = CaseFile.book()
    local e = b.begin({ name = "Morgan Dale", age = 27, personality = "lfr.personality.nervous", license = "license.valid" }, nil, "Patrol", nil)
    T.truthy(e)
    T.truthy(b.finish(e.stop_id, require("lfr/records/schema").emptyOutcome(), true))
    T.truthy(b.setWarrant(e.person.id, { status = "active", reference = "W-47" }))
    return b, e.person.id
end

T.test("warrant: a clerk's report alone can never create a live warrant", function()
    local file = warrant_visit()
    T.equal(file.phase, "clear")
    T.equal(file.source, nil)
    local token = now.call.token
    T.truthy(token and file.ped ~= file.clerk)
    press_id("wcheck.release")
    beat(1)
    T.equal(replies, { { ped = file.ped, token = token, body = Text.t("wcheck.thanks"),
        reply = "thanks", fragment = true, farewell = true } })
    T.equal(now.call.with, nil)
    T.equal(over.result, "resolved")
    T.equal(#bookings, 0)
    T.equal(#closed, 0)
    T.equal(CaseFile.current(), nil)
    clean()
end)

T.test("warrant: losing the wallet owner after pressing return cannot make another actor thank the officer", function()
    local file = warrant_visit()
    T.equal(file.phase, "clear")
    T.equal(prompt.text, Text.t("wcheck.release"))
    prompt.press()
    local original = world.people[file.ped]
    original.ours, original.model = false, "replacement"
    beat(0.3)
    T.equal(#replies, 0)
    T.equal(table.find(spoken, Text.t("wcheck.thanks")), nil)
    T.equal(over.result, "cancelled")
    T.equal(CaseFile.current(), nil)
    clean()
end)

T.test("warrant: a verified return reuses the actual record and booking serves it once without a new charge", function()
    local b, id = outstanding()
    local file = warrant_visit()
    T.equal(file.phase, "serve")
    T.equal(file.source.id, id)
    T.equal(CaseFile.current().person, id)
    T.equal(IdRadio.person.warrant, "active")
    T.equal(b.getPerson(id).warrant.status, "active")
    press_id("wcheck.decision")
    pick(1)
    beat(2.1)
    press_id("arrest.cuff")
    beat(0.6)
    T.equal(#bookings, 0)
    T.equal(b.getPerson(id).warrant.status, "active")
    press_id("arrest.book")
    beat(1.2)
    T.equal(#bookings, 1)
    T.truthy(bookings[1].warrant and was("wcheck.served"))
    T.equal(#replies, 0)
    T.equal(#closed, 0)
    local p = b.getPerson(id)
    T.equal(p.warrant.status, "cleared")
    T.equal(p.history[#p.history].outcome.warrant_arrest, true)
    T.equal(over.result, "resolved")
    T.equal(CaseFile.current(), nil)
    clean()
end)

T.test("warrant: replacement while the suspect is in custody invalidates that booking", function()
    local b, id = outstanding()
    local file = warrant_visit()
    T.equal(file.phase, "serve")
    press_id("wcheck.decision")
    pick(1)
    beat(2.1)
    T.truthy(now.custody.on)
    T.truthy(b.setWarrant(id, { status = "active", reference = "W-49" }))
    beat(1)
    T.equal(now.custody.on, false)
    T.equal(b.getPerson(id).warrant.reference, "W-49")
    T.equal(b.getPerson(id).warrant.status, "active")
    T.equal(#bookings, 0)
    T.equal(CaseFile.current(), nil)
    T.truthy(was("wcheck.invalid"))
    clean()
end)

T.test("calls: a corrected getaway or lane-report car is held only by the handbrake", function()
    local props = require("lfr/calls/things")
    for _, key in { "drive_by", "late_night_swerve" } do
        local set = props.new("lfr.callout." .. key, "test", { list = {} })
        local h, model = T.handle(401), set.list[1].models[1]
        local car = { kind = "car", model = model, x = 0, y = 1, z = 1, tilted = true, frozen = false }
        world.things[h] = car
        world.ground, world.slope = 3, false
        set.step = "crash"
        set.jobs = { { ground = 3, low = -0.6, spot = { heading = 1 } } }
        set.made = { { entity = h, model = model, vehicle = true } }
        props.tick(set, ME, 0.1)
        T.equal(set.step, "done")
        T.near(car.z, 3.6, 0.01)
        T.truthy(car.visible and not car.tilted and car.brake)
        T.equal(car.frozen, false)
        world.things[h] = nil
    end
end)

-- The in-game create queue may be saturated by backup, the service fleet or
-- other props. Simulate its refusal, delayed success and ambiguous readback.
local function wallet_set()
    local group = { list = {
        { slot = "subject", spot = { x = 14, y = 0, z = 3.8 } },
        { slot = "witness", spot = { x = 17, y = 0, z = 3.8 } },
    } }
    world.me = { x = 10, y = 0, z = 4 }
    world.ground, world.slope, world.no_things, world.late = 3, false, false, nil
    table.clear(world.things)
    return require("lfr/calls/things").new("lfr.callout.atm_robbery", "test", group)
end

local function advance_set(set, duration)
    local props = require("lfr/calls/things")
    for i = 1, math.ceil(duration * 20) do
        props.tick(set, ME, 0.05)
        if i % 10 == 0 then T.wait(0) end
    end
end

T.test("call setup: retry busy slots, then wait for the accepted wallet without duplicating it", function()
    local set = wallet_set()
    local ask, requests = Native.call, 0
    world.late = {}
    Native.call = function(name, ...)
        if name == "VISE::_CREATE_OBJECT" then
            requests += 1
            if requests < 4 then return true, 0 end
        end
        return ask(name, ...)
    end
    advance_set(set, 2.5)
    local h, wallet = next(world.late)
    world.late = nil
    if h then world.things[h] = wallet end
    advance_set(set, 1)
    Native.call = ask
    T.equal(requests, 4)
    T.equal(set.step, "done")
    T.equal(#set.made, 1)
    T.equal(set.made[1].entity, h)
    T.truthy(wallet.ours)
end)

T.test("call setup: a busy queue is bounded and a rejected creation is not sent again", function()
    for _, code in { 0, 2 } do
        local set, ask, requests = wallet_set(), Native.call, 0
        Native.call = function(name, ...)
            if name == "VISE::_CREATE_OBJECT" then requests += 1; return true, code end
            return ask(name, ...)
        end
        advance_set(set, 12)
        Native.call = ask
        T.equal(set.step, "done")
        T.equal(#set.made, 0)
        T.truthy(if code == 0 then requests > 1 and requests <= 42 else requests == 1)
    end
end)

T.test("call setup: a nearby object list finds one new wallet and leaves the pre-existing one alone", function()
    local set, ask = wallet_set(), Native.call
    local existing = T.handle(44001)
    world.things[existing] = { kind = "object", x = 18.1, y = 0, z = 3.2, model = set.list[1].models[1] }
    local lists, closed, keys = 0, 0, {}
    Native.call = function(name, sig, ...)
        local a = { ... }
        if name == "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" then return true, nil end
        if name == "ITEMSETS::CREATE_ITEMSET" then lists += 1; return true, 37 end
        if name == "ITEMSETS::IS_ITEMSET_VALID" then return true, true end
        if name == "ENTITY::_GET_ENTITIES_NEAR_POINT" then
            T.equal(a[5], 37)
            T.equal(a[6], 3)
            table.clear(keys)
            for h in world.things do table.insert(keys, h) end
            return true, #keys
        end
        if name == "ITEMSETS::GET_ITEMSET_SIZE" then return true, #keys end
        if name == "ITEMSETS::GET_INDEXED_ITEM_IN_ITEMSET" then return true, a[1] + 1 end
        if name == "MISC::_GET_ENTITY_FROM_ITEM" then return true, keys[a[1]] end
        if name == "ITEMSETS::DESTROY_ITEMSET" then closed += 1; return true end
        return ask(name, sig, ...)
    end
    advance_set(set, 2)
    Native.call = ask
    T.equal(#set.made, 1)
    T.truthy(set.made[1].entity ~= existing and world.things[set.made[1].entity].ours)
    T.truthy(not world.things[existing].ours)
    T.equal(#things("object"), 2)
    T.truthy(lists >= 2 and lists == closed)
end)

T.test("call setup: two new matching wallets cannot become one confirmed item after either disappears", function()
    local set, native = wallet_set(), Native.call
    local one, two = T.handle(44101), T.handle(44102)
    local wallet = { kind = "object", x = 18.1, y = 0, z = 3.2, model = set.list[1].models[1] }
    Native.call = function(name, sig, ...)
        if name == "VISE::_CREATE_OBJECT" then
            world.things[one], world.things[two] = wallet, table.clone(wallet)
            return true, 1
        elseif name == "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" then
            local a = { ... }
            local h = if a[7] then one else two
            return true, if world.things[h] then h else nil
        end
        return native(name, sig, ...)
    end
    advance_set(set, 1)
    world.things[two] = nil
    advance_set(set, 6)
    Native.call = native
    T.equal(set.step, "done")
    T.equal(#set.made, 0)
    T.truthy(not wallet.ours)
end)

T.test("call setup: never adopt attached, displaced or previously seen evidence", function()
    for _, why in { "attached", "other level", "existing" } do
        local set, ask = wallet_set(), Native.call
        local h = T.handle(44002)
        local wallet = { kind = "object", x = 18.1, y = 0, z = 3.2, model = set.list[1].models[1] }
        if why == "existing" then world.things[h] = wallet end
        Native.call = function(name, sig, ...)
            if name == "VISE::_CREATE_OBJECT" then
                if why == "attached" then wallet.held = CAR end
                if why == "other level" then wallet.z += 4 end
                world.things[h] = wallet
                return true, 1
            end
            return ask(name, sig, ...)
        end
        advance_set(set, 8)
        Native.call = ask
        T.equal(set.step, "done")
        T.equal(#set.made, 0)
        T.truthy(not wallet.ours)
    end
end)
