--!strict
-- Each dispatchable incident has a real target and a sequence of field actions.
-- Menu callbacks only request work. On the next tick, verify ownership, range,
-- visibility, the actor and the current stage before touching any scene entity.
local Events = require("lfr/core/events")
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local Faces = require("lfr/world/faces")
local Walking = require("lfr/world/walking")
local Clips = require("lfr/world/clips")
local Plans = require("lfr/data/fieldwork")
local Prompt = require("lfr/stop/prompt")
local Plates = require("lfr/stop/plates")
local Interview = require("lfr/calls/interview")
local People = require("lfr/calls/people")
local Things = require("lfr/calls/things")
local Performance = require("lfr/calls/performance")
local Ground = require("lfr/calls/ground")

local Field = {}
local FIELD: string = "field"
local t, shared = Text.t, State.now.call
type Point = { x: number, y: number, z: number }
type Move = { ped: string, from: Point, to: Point, done: boolean }
export type Job = {
    plan: Plans.Plan, case: Interview.Case, set: Things.Set,
    at: number, age: number, timer: number, next: number, wait: number, message: string?,
    phase: string, ticket: number, pressed: boolean, last: Point?, origin: Point?, officer: string?,
    subject: Performance.Cue?, animal: Performance.Cue?, gesture: Performance.Cue?,
    moves: { Move }, held: string?, retries: number, removed: string?, plate_next: number?,
}

local function point(h: string): Point?
    local x, y, z = Native.position(h)
    if x == nil or y == nil or z == nil or not (math.abs(x) + math.abs(y) + math.abs(z) < 1e6) then return nil end
    return { x = x, y = y, z = z }
end

local function dist(a: Point, b: Point): number
    return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2 + (a.z - b.z)^2)
end

local function target(j: Job, i: number): string?
    local made = j.set.made[i]
    if made == nil or not Native.same_model(made.entity, made.model) then return nil end
    return made.entity
end

local function need(j: Job, message: string)
    shared.pending[FIELD] = t(message)
    if j.message == message and j.wait > 0 then return end
    j.wait, j.message = 5, message
    Events.emit("notice", { topic = "call.field", id = message, slow = true })
end

local function phase(j: Job, name: string)
    j.phase, j.timer, j.next, j.pressed = name, 0, 0, false
    j.ticket += 1
end

function Field.new(c: Interview.Case, set: Things.Set): Job?
    local p = Plans[c.call.id]
    if p == nil then return nil end
    return { plan = p, case = c, set = set, at = 1, age = 0, timer = 0, next = 0, wait = 0,
        phase = "loading", ticket = 0, pressed = false, moves = {}, retries = 0 }
end

-- A delayed or refused creation must never promote the second object to the first.
local function complete_set(j: Job): boolean
    local s = j.set
    if #s.made < #s.list then return false end
    for i, spec in s.list do
        if j.removed ~= nil and s.made[i].entity == j.removed then continue end
        if target(j, i) == nil or table.find(spec.models, s.made[i].model) == nil then return false end
    end
    return true
end

function Field.intact(j: Job): boolean
    if not complete_set(j) then return false end
    local animal = if j.plan.animal ~= nil then target(j, 1) else nil
    return animal == nil or not Native.is_dead(animal)
end

local function stand(ped: string)
    Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, -1)
end

local function pause(j: Job)
    Performance.stop(j.gesture)
    j.held, j.gesture = nil, nil
    local me = j.officer
    if me ~= nil and State.now.player.ped == me then Faces.look_away(me) end
    j.officer = nil
    for _, move in j.moves do
        for _, person in j.set.group.list do
            if person.ped == move.ped and Native.same_model(move.ped, person.model)
                and not Native.is_dead(move.ped) then stand(move.ped) end
        end
    end
    table.clear(j.moves)
end

function Field.stop(j: Job)
    phase(j, "over")
    pause(j)
    Performance.stop(j.subject)
    Performance.stop(j.animal)
    shared.pending[FIELD] = nil
end

-- A short retreat, always away from the hazard. Test a small fan of directions
-- at street level. Avoid roads, other characters, interiors and blocked paths.
local function destination(h: string, src: Point, from: Point, step: number, turns: number, avoid: Point?): Point?
    local bearing = math.atan2(src.y - from.y, src.x - from.x)
    for i = 0, 5 do
        local angle = bearing + (if i % 2 == 0 then 1 else -1) * (math.floor((i + 1) * 0.5) * 0.34 + turns * 0.16)
        local x, y = src.x + math.cos(angle) * step, src.y + math.sin(angle) * step
        local z = Ground.at(x, y, src.z - 0.75)
        if z == nil or math.abs(z + 0.75 - src.z) > 1 or Ground.indoors(x, y, z) or Ground.on_road(x, y, z)
            or Ground.on_road((x + src.x) / 2, (y + src.y) / 2, z)
            or Ground.taken(x, y, z + 0.8, 0.8, h) then continue end
        local ok, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD", "h,v3,b,b->b", h, x, y, z + 0.8, true, false)
        local goal = { x = x, y = y, z = z + 0.8 }
        if ok and clear == true and (avoid == nil or dist(goal, avoid) > 1.6) then return goal end
    end
    return nil
end

local function move_people(j: Job, away: Point, both: boolean): boolean
    local other: Point? = nil
    for _, actor in j.set.group.list do
        if not both and actor.slot ~= j.case.scene.subject then continue end
        local ped = actor.ped
        if ped == nil then return false end
        local src = point(ped)
        if src == nil then return false end
        local step = if both then math.clamp(9.5 - dist(src, away), 3, 6.5) else 3.6
        local goal = destination(ped, src, away, step, j.retries, other)
        if goal == nil then return false end
        table.insert(j.moves, { ped = ped, from = src, to = goal, done = false })
        other = goal
    end
    if #j.moves == 0 then return false end
    for _, m in j.moves do
        if not Walking.to(m.ped, m.to.x, m.to.y, m.to.z, 1, 8) then return false end
    end
    return true
end

local function moved(j: Job, away: Point, both: boolean): boolean
    local all = true
    for _, m in j.moves do
        local at = point(m.ped)
        if at == nil or dist(m.from, at) < 1.8 or dist(at, away) < (if both then 7 else 2.6) then
            all = false
        elseif not m.done then
            stand(m.ped)
            m.done = true
        end
    end
    return all
end

local function blocked(j: Job): string
    pause(j)
    j.retries += 1
    Log.info("calls: field " .. j.case.call.id .. " blocked step " .. j.at .. " try " .. j.retries)
    -- A new attempt requires another player action. Bound the angle used
    -- by destination so the next retreat still leads away from the hazard.
    if j.retries >= 3 then j.retries = 0 end
    phase(j, "ready")
    need(j, "field.blocked")
    return "wait"
end

local function finish(j: Job, p: Prompt.Prompt)
    pause(j)
    Prompt.drop(p)
    j.at += 1
    j.retries = 0
    local next_action = j.plan.actions[j.at]
    -- A written-up crash can involve only the struck vehicle. The honest mix-up
    -- has two bags, while an actual theft has only the visitor's bag.
    if next_action ~= nil and (next_action.op == "second" or next_action.op == "pair")
        and j.set.made[next_action.which] == nil then
        j.at += 1
        next_action = j.plan.actions[j.at]
    end
    if next_action ~= nil then
        phase(j, "ready")
        need(j, j.plan.key .. "." .. j.at)
        return
    end
    Performance.stop(j.subject)
    phase(j, "done")
    shared.pending[FIELD] = nil
    local detail = j.plan.key .. (if j.case.truth == j.case.call.outcomes[1].id then ".a" else ".b")
    Events.emit("notice", { topic = "call.field", id = detail, slow = true })
    Log.info(string.format("calls: field %s completed in %.1f s", j.case.call.id, j.age))
end

local function close_enough(j: Job, op: string, me: string, pos: Point, goal: Point): boolean
    local animal = op == "watch" or op == "cordon"
    local min = if not animal then 0 elseif j.plan.animal == "alligator" then 6 else 2.5
    local max = if animal then 18 elseif op == "move" then 7 elseif op == "plate" or op == "pass" or op == "crash"
        or op == "second" then 4.8 else 2.5
    if op == "tag" or op == "pair" or op == "collect" or op == "clear" then max = 1.9 end
    if j.phase == "acting" then max += 0.45 end
    local metres = dist(pos, goal)
    if metres < min then
        need(j, "field.distance")
        return false
    end
    local ok, seen = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD", "h,v3,b,b->b", me,
        goal.x, goal.y, goal.z + 0.45, true, false)
    if metres > max or math.abs(pos.z - goal.z) > 2.6 or not ok or seen ~= true then
        if j.pressed then need(j, "field.far") end
        return false
    end
    local last = j.last
    if op == "pass" and last ~= nil then
        local dot = (pos.x - goal.x) * (last.x - goal.x) + (pos.y - goal.y) * (last.y - goal.y)
        if dot > 0 or dist(pos, last) < 2 then
            if j.pressed then need(j, "field.cross") end
            return false
        end
    end
    return true
end

local function start(j: Job, me: string, h: string, pos: Point, goal: Point, op: string): string
    phase(j, "acting")
    j.officer, j.origin = me, goal
    -- The entire crossing must stay opposite the first observation. Starting
    -- the second check must not overwrite that reference with our new feet.
    if op ~= "pass" then j.last = pos end
    local move = op == "cordon" or op == "move"
    local observe = move or op == "watch" or op == "pass"
    local upright = op == "plate" or op == "crash" or op == "second" or op == "quiet"
    local take = op == "tag" or op == "pair"
    local handled = j.plan.key == "field.unpaid_pump" or j.plan.key == "field.tile_critic"
        or j.plan.key == "field.sandcastle_charge" or j.plan.key == "field.beach_bag"
    local role = if observe then "watch" elseif upright then "inspect"
        elseif take then (if handled then "bag" else "small") else "kneel"
    local seconds = if move then 3.5 elseif op == "watch" then 3 elseif op == "pass" then 1 else 2.15
    if not observe then Clips.face(me, goal.x - pos.x, goal.y - pos.y) end
    j.gesture = Performance.start(me, role, seconds)
    Faces.look(me, h)
    if move or op == "quiet" then Performance.stop(j.subject) end
    if move then
        if not move_people(j, goal, op == "cordon") then return blocked(j) end
        need(j, "field.wait")
    elseif op == "plate" then
        Plates.ask(h)
    elseif op == "quiet" then
        local singer = People.of(j.set.group, j.case.scene.subject)
        if singer ~= nil then stand(singer) end
    end
    Log.info(string.format("calls: field %s step %d %s %.1f m", j.case.call.id, j.at, op, dist(pos, goal)))
    return "wait"
end

local function act(j: Job, p: Prompt.Prompt, me: string, h: string, goal: Point, op: string): string
    if op == "move" or op == "cordon" then
        if moved(j, goal, op == "cordon") then
            finish(j, p)
        elseif j.timer > 8 then
            return blocked(j)
        end
        return "wait"
    end
    if op == "tag" or op == "pair" then
        if j.held == nil and Performance.lift(j.gesture, me, h) then j.held = h end
    elseif op == "plate" and j.timer < 1.5 then
        if j.timer >= (j.plate_next or 0.4) and Plates.of(h) == nil then
            j.plate_next = j.timer + 0.4
            Plates.again()
        end
    end
    local duration = if op == "watch" then 3 elseif op == "pass" then 1 else 2.15
    if j.timer < duration then return "wait" end
    if op == "plate" then
        local plate = Plates.of(h)
        Events.emit("notice", { topic = "call.plate", id = if plate then "field.plate" else "field.unreadable",
            values = { plate = plate or "" } })
    elseif op == "clear" or op == "collect" then
        -- These are LFR scene objects. Remove only the confirmed hazard at the
        -- end of the pickup, and only after rechecking the exact entity.
        Native.delete(h)
        if Native.exists(h) then return blocked(j) end
        j.removed = h
    end
    finish(j, p)
    return "wait"
end

-- Called on scene, once each tick. Nobody can resolve an incident by talking
-- while a required object is missing, the route is blocked or the actor is moving.
function Field.tick(j: Job, p: Prompt.Prompt, me: string, allowed: boolean, dt: number): string
    j.age += dt
    j.timer += dt
    j.wait -= dt
    j.next -= dt
    local group = j.set.group
    if j.phase == "loading" then
        if j.set.step ~= "done" then
            -- The cast and cars can be at opposite ends of the scene.
            -- Waiting to get close enough to a verified car is not a failed spawn.
            if j.set.waiting then j.timer -= dt end
            return if j.timer > 45 then "failed" else "wait"
        end
        if not Field.intact(j) then return "failed" end
        local ped = People.of(group, j.case.scene.subject)
        if ped == nil then return "failed" end
        j.subject = Performance.start(ped, j.plan.behavior, nil)
        local animal = j.plan.animal
        if animal ~= nil then j.animal = Performance.start(j.set.made[1].entity, animal, nil) end
        phase(j, "ready")
        need(j, j.plan.key .. ".goal")
    end
    Performance.tick(j.animal, dt)
    if j.phase == "done" then return if Field.intact(j) then "done" else "failed" end
    Performance.tick(j.subject, dt)
    Performance.tick(j.gesture, dt)
    local action = j.plan.actions[j.at]
    if action == nil then return "failed" end
    if j.phase == "ready" and not j.pressed and j.next > 0 then return "wait" end
    local step = math.max(dt, 0.15 - j.next)
    j.next = 0.15
    if not Field.intact(j) then return "failed" end
    local h = target(j, action.which)
    if h == nil then return "failed" end
    local pos, goal = point(me), point(h)
    if j.phase == "acting" and j.held ~= nil then goal = j.origin end
    local read, down = Native.call("PED::IS_PED_RAGDOLL", "h->b", me)
    local gesture = j.gesture
    if not allowed or Native.vehicle(me) ~= nil or pos == nil or goal == nil or (read and down == true)
        or (gesture ~= nil and gesture.interrupted)
        or (j.officer ~= nil and me ~= j.officer) then
        Prompt.drop(p)
        if j.phase == "acting" then pause(j) end
        phase(j, "ready")
        return "wait"
    end
    local ok = close_enough(j, action.op, me, pos, goal)
    if j.phase == "acting" then
        if not ok then
            pause(j)
            phase(j, "ready")
            need(j, "field.hold")
            return "wait"
        end
        return act(j, p, me, h, goal, action.op)
    end
    local key = j.plan.key .. "." .. j.at
    if j.pressed then
        Prompt.drop(p)
        j.pressed = false
        if ok then return start(j, me, h, pos, goal, action.op) end
    end
    if dist(pos, goal) > 35 then
        Prompt.drop(p)
        return "wait"
    end
    local aim: Point = goal
    local ticket = j.ticket
    local label = t(key)
    Prompt.offer(p, me, label, step, function()
        if j.ticket == ticket and j.phase == "ready" and p.on == label then j.pressed = true end
    end, function()
        return aim.x, aim.y, aim.z + 0.65
    end)
    return "wait"
end

return Field
