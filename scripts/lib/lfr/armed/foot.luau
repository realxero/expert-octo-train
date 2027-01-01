--!strict
-- Bridge between the observed world and the finite decisions in armed/armed.
-- Only the two call-owned actors may receive tasks here. The engine owns
-- deadlines. Never fire on the strength of an aim task having been accepted.
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Clips = require("lfr/world/clips")
local Hands = require("lfr/stop/hands")
local Performance = require("lfr/calls/performance")
local Armed = require("lfr/armed/armed")
local Motion = require("lfr/armed/motion")
local Kit = require("lfr/armed/kit")
local Cues = require("lfr/armed/cues")

local Foot = {}
-- A stumble or knockback can trip IS_PED_RAGDOLL for one frame.
-- The decision engine's "down" is a lasting handoff to medical care.
local FALL_S = 1.5
Foot.random = function(): number return math.random() end
local engine = Armed.new(function() return State.now.clock end, function() return Foot.random() end)
local profiles: { [string]: { string } } = {
    store_robbery = { "store_robbery", "counter", "gas_station" },
    -- Exterior retail confrontations share the counter decision tree. Their
    -- actual bank/ATM landmarks and evidence come from the dispatch record.
    bank_robbery = { "store_robbery", "counter", "shopping_center" },
    atm_robbery = { "store_robbery", "counter", "shopping_center" },
    shots_fired = { "shots_fired", "dispute", "residential" },
    knife_threat = { "knife", "passerby", "bar" },
    hostage = { "hostage", "surrender_window", "shopping_center" },
}

export type Scene = {
    api: Armed.Case, key: string, k: Kit.Item, w: string, control: Cues.Control,
    aim: Performance.Cue?, gesture: Performance.Cue?, drop: number?, release: number?,
    speed: number, fired: boolean, saw_shot: boolean, saw_threat: boolean, held: boolean, released: boolean,
    combat: boolean, behind: number, last: string?, held_at: number, running: number, shots: number, calls: number,
    fallen: number?, partner_fallen: number?, pending_shots: { string }, expires: number, closed: boolean,
}

function Foot.new(c: Cues.Control, key: string, k: Kit.Item, w: string, speed: number): Scene?
    local f = profiles[key]
    if f == nil then return nil end
    local api, why = engine.begin("lfr.armed." .. f[1], { place = f[3], version = f[2], capacity = 2,
        backup = 0, car = false, hostage_unlocked = true })
    if api == nil then
        Log.info("armed: no plan " .. tostring(why))
        return nil
    end
    local cast = api.cast()
    if #cast ~= 2 or cast[1].role ~= "suspect" or cast[2].weapon ~= "none"
        or cast[1].weapon ~= (if key == "knife_threat" then "knife" else "handgun") then return nil end
    -- In the initial waiting state this is the engine's case deadline.
    local _, expires = api.status("p1")
    if expires == nil then return nil end
    return { api = api, k = k, key = key, w = w, speed = speed, control = c, behind = 0, fired = false,
        expires = expires, pending_shots = {}, closed = false,
        saw_shot = false, saw_threat = false, combat = false, held = false, held_at = 0,
        released = false, running = 0, shots = 0, calls = 0 }
end

local function stop_aim(j: Scene)
    Performance.stop(j.aim)
    j.aim = nil
end

local function quiet(j: Scene)
    stop_aim(j)
    if j.combat and Kit.owns(j.k) and not Native.is_dead(j.k.ped) then Motion.stand(j.k.ped) end
    j.combat = false
end

local function release_poses(j: Scene)
    Performance.stop(j.gesture)
    j.gesture = nil
    if Hands.are_up(j.k.ped) or Hands.are_up(j.w) then Hands.drop() end
    j.held = false
    Cues.close(j.control)
end

-- Withdraw our combat order without asking a fallen person to stand,
-- moving their body, or giving the witness a new task.
local function interrupt(j: Scene)
    stop_aim(j)
    if j.combat and Kit.owns(j.k) and not Native.is_dead(j.k.ped) then
        Native.call("TASK::CLEAR_PED_TASKS", "h,b->", j.k.ped, true)
    end
    j.combat = false
    j.last = nil
    release_poses(j)
end

function Foot.stop(j: Scene)
    if j.closed then return end
    j.closed = true
    interrupt(j)
    table.clear(j.pending_shots)
    j.api.close()
    Log.info(string.format("armed: %s orders %d player triggers %d seen firing %s", j.key, j.calls, j.shots, tostring(j.saw_shot)))
end

local function report(j: Scene, a: Armed.Action, result: string)
    if result ~= "done" then Log.info("armed: " .. a.kind .. " " .. result) end
    j.api.report(a.person_id or "p1", a.token, result)
end

local function witness(j: Scene, a: Armed.Action)
    if a.kind == "hide" then
        if not Motion.retreat(j.w, j.k.ped, false) then j.gesture = Performance.start(j.w, "stress", 6) end
    elseif a.kind == "stand" then
        Motion.stand(j.w)
    end
end

local function react(j: Scene, a: Armed.Action, me: string)
    local ped, move = j.k.ped, a.kind
    if move == "say" then
        if a.text == nil or a.speaker == "dispatcher" then return end
        if a.speaker == "sign" then
            Cues.tell("incident.sign", a.text)
        elseif a.speaker == "person" then
            Cues.speak(j.control, if a.person_id == "p2" then j.w else ped, a.text, a.reply)
        elseif a.speaker == "officer" then
            Cues.speak(j.control, nil, a.text)
            if a.choice == "wait_for_backup" then Events.emit("backup.request", nil) end
        end
        return
    end
    if move == "release" or move == "remove" then return end
    if a.person_id == "p2" then
        witness(j, a)
        return
    end
    if move == "stand" then
        Motion.stand(ped)
        Motion.face(ped, me)
    elseif move == "hold_hostage" then
        if Motion.distance(ped, j.w) > 4 or not Motion.sees(ped, j.w) or not Kit.drawn(j.k) then
            report(j, a, "failed")
            return
        end
        Motion.face(ped, j.w)
        Hands.up(j.w)
        j.held, j.held_at = true, Motion.distance(ped, j.w)
        j.aim = Performance.start(ped, "aim", nil)
    elseif move == "release_hostage" then
        stop_aim(j)
        Hands.drop()
        Motion.stand(j.w)
        if Motion.retreat(j.w, ped, false) then j.release = a.token else report(j, a, "no_path") end
    elseif move == "stop_shooting" then
        quiet(j)
    elseif move == "drop_weapon" then
        quiet(j)
        Motion.stand(ped)
        j.drop = a.token
        Kit.drop(j.k, 0)
    elseif move == "hands_up" or move == "kneel" then
        if j.k.gone then Hands.up(ped) end
    elseif move == "hide" or move == "take_cover" then
        quiet(j)
        if not Motion.retreat(ped, me, move == "take_cover") then report(j, a, "no_cover") end
    elseif move == "threaten" then
        Motion.stand(ped)
        Motion.face(ped, me)
        if j.key ~= "knife_threat" then j.aim = Performance.start(ped, "aim", 5) end
    elseif move == "aim" then
        quiet(j)
        if a.target_id ~= "player" or not Kit.drawn(j.k) or not Motion.clear(ped, me, j.w) then
            report(j, a, "failed")
            return
        end
        Motion.stand(ped)
        Motion.face(ped, me)
        j.aim = Performance.start(ped, "aim", 4)
        if j.aim == nil then report(j, a, "failed") end
    elseif move == "shoot" then
        local ms = math.floor(math.clamp(a.duration or 0, 0, 1.5) * 1000)
        if ms < 1 or a.target_id ~= "player" or not Kit.drawn(j.k) or not Motion.clear(ped, me, j.w)
            or not Motion.facing(ped, me) then
            report(j, a, "failed")
            return
        end
        stop_aim(j)
        j.combat = Native.call("TASK::TASK_COMBAT_PED", "h,h,u32,i32,i32,i32->", ped, me, 0, 16, ms, 0)
        Log.info(string.format("armed: combat %d ms sent=%s", ms, tostring(j.combat)))
        if not j.combat then report(j, a, "failed") end
    end
end

local function updates(j: Scene, dt: number): boolean
    Performance.tick(j.gesture, dt)
    Performance.tick(j.aim, dt)
    local release, drop = j.release, j.drop
    if release ~= nil and Motion.distance(j.k.ped, j.w) >= math.max(4.5, j.held_at + 2) then
        local ok = j.api.report("p1", release, "done")
        if not ok then return false end
        j.release, j.held, j.released = nil, false, true
        Motion.stand(j.w)
        Cues.tell("incident.separated", nil)
    end
    if drop ~= nil then
        local result = Kit.drop(j.k, dt)
        if result ~= nil then
            j.drop = nil
            if result ~= "done" or not j.api.report("p1", drop, result) then return false end
            Hands.up(j.k.ped)
        end
    end
    return true
end

function Foot.tick(j: Scene, me: string, dt: number): string?
    if j.closed then return nil end
    local ped = j.k.ped
    if not Kit.owns(j.k) or j.w == me or not Native.exists(j.w) then return "lost" end
    local r, w = Motion.read(ped, me), Motion.read(j.w, me)
    local officer = Motion.player(me, ped, j.w, j.speed, j.fired)
    if officer.shooting and not j.fired then
        j.shots += 1
        Log.info("armed: officer firing at " .. (officer.aiming_at or "unidentified"))
    end
    j.fired = officer.shooting
    local now = State.now.clock
    local was_down = j.fallen ~= nil or j.partner_fallen ~= nil
    local alive = r.alive and w.alive and officer.alive and officer.on_duty
    j.fallen = if r.down then j.fallen or now else nil
    j.partner_fallen = if w.down then j.partner_fallen or now else nil
    if not alive or r.down or w.down then
        if not was_down then
            interrupt(j)
            Log.info(string.format("armed: %s interrupted, suspect down=%s witness down=%s", j.key, tostring(r.down), tostring(w.down)))
        elseif r.alive and r.shooting then
            -- A prior cancellation can be refused. Never send another
            -- combat task or force a ragdolled body into a standing pose.
            Native.call("TASK::CLEAR_PED_TASKS", "h,b->", ped, true)
        end
        -- Withhold the irreversible down reading only briefly. Keep the
        -- original engine clock and the officer's trigger edges. Death and
        -- the case deadline always take precedence over this grace period.
        local since = math.min(j.fallen or now, j.partner_fallen or now)
        if alive and now >= since and now - since < FALL_S and now < j.expires then
            if officer.shots ~= nil then
                for _, target in officer.shots do table.insert(j.pending_shots, target) end
            end
            return nil
        end
    else
        if was_down then
            -- Invalidate a queued menu decision and any aim from before
            -- the fall. A future burst needs a new, observed aim.
            if j.api.status("p1") ~= "running" then r.visible = false end
            r.sees_player = false
            Log.info("armed: " .. j.key .. " back on feet")
        end
        Hands.tick(dt)
        if not updates(j, dt) then return "failed" end
    end
    if #j.pending_shots > 0 then
        if officer.shots ~= nil then
            for _, target in officer.shots do table.insert(j.pending_shots, target) end
        end
        officer.shots, j.pending_shots = j.pending_shots, {}
    end
    local pose = j.aim
    local drawn = alive and not r.down and not w.down and Kit.drawn(j.k)
    local aim = pose ~= nil and pose.loaded and pose.sent ~= nil and Clips.plays(ped, pose.dict, pose.name)
    r.aiming = drawn and aim and not j.held and Motion.facing(ped, me)
    r.weapon_visible, r.dropped_weapon = r.visible == true and drawn, j.k.gone
    r.holding_hostage = j.held and Motion.distance(ped, j.w) < 4.5 and drawn
    r.threatening = drawn and j.last == "threatening" and Motion.facing(ped, me)
    if r.alive and not r.down and r.visible and r.shooting and not j.saw_shot then
        j.saw_shot = true
        Log.info("armed: seen firing")
    end
    if r.visible and (r.aiming or r.threatening or (r.holding_hostage and w.visible and aim)) then j.saw_threat = true end
    if j.combat and (not drawn or r.down or not Motion.clear(ped, me, j.w)) then
        quiet(j)
        r.sees_player = false
    end
    local backup = 0
    for _, h in State.now.backup.officers do
        if Native.exists(h) and not Native.is_dead(h) and Motion.distance(ped, h) <= 30 then backup += 1 end
    end
    local actions, why = j.api.tick({ arrived = true, people = { p1 = r, p2 = w }, player = officer, backup = backup })
    if why ~= nil then
        Log.info("armed: " .. why)
        return "failed"
    end
    local result = j.api.result()
    if result ~= nil then
        return if result.outcome == "dead" then "medical" elseif result.outcome == "escaped" then "lost" else "timeout"
    end
    local phase = j.api.status("p1")
    if not r.alive or phase == "down" or j.api.status("p2") == "down" then
        interrupt(j)
        Log.info("armed: " .. j.key .. " down confirmed")
        return "medical"
    elseif not alive then
        interrupt(j)
        return "lost"
    end
    -- The running line follows its task in this batch. A refused request
    -- cannot earn a taunt, and an earlier run cannot authorize a later one.
    local run_accepted = false
    for _, action in actions do
        if action.kind == "run" and action.person_id == "p1" then
            quiet(j)
            Hands.drop()
            run_accepted = Native.call("TASK::TASK_FLEE_PED", "h,h,i32,u64->", ped, me, 0, 0)
            if not run_accepted then report(j, action, "no_path") end
        elseif action.reply ~= "taunt" or run_accepted then
            react(j, action, me)
        end
    end
    if j.last ~= phase then
        Log.info(string.format("armed: %s %s at %.1f m", j.key, tostring(phase), r.distance))
        j.last = phase
        if phase ~= "threatening" and phase ~= "aiming" and not j.held then stop_aim(j) end
    end
    local can = Native.vehicle(me) == nil and not officer.down and not officer.shooting and r.visible == true
    if phase == "running" then
        Cues.hint(j.control, "incident.pursue")
        j.running += dt
        if j.running >= 1 and can and r.distance <= 2.5 and Motion.aimed_at(ped) then return "cornered" end
    elseif phase == "surrendered" or (phase == "complying" and j.k.gone) then
        Cues.hint(j.control, "incident.approach")
        if Cues.ask(j.control, me, "incident.detain", can and r.distance <= 3 and j.k.gone, dt, nil) then return "secured" end
        return nil
    elseif phase == "ready" or phase == "holding" or phase == "threatening" or phase == "cover" then
        Cues.hint(j.control, "incident.start." .. j.key)
        local choices = j.api.choices("p1")
        local offer = table.find(choices, "offer_deal")
        if offer ~= nil and not j.held then table.remove(choices, offer) end
        local command = Cues.ask(j.control, me, "incident.orders", can, dt, choices)
        if command ~= nil and j.api.choose("p1", command) then j.calls += 1 end
        return nil
    end
    Cues.hide(j.control)
    return nil
end

return Foot
