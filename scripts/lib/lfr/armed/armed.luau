--!strict
-- One host-owned, adult-only scene. The host supplies observations and carries out requests.
-- Menu polling never advances the clock, consumes a draw or changes the result.
local Data = require("lfr/armed/data")
local Intent = require("lfr/armed/intent")
local Record = require("lfr/armed/record")
local Types = require("lfr/armed/types")
local Armed = {}

export type Facts = Types.Facts
export type Frame = Types.Frame
export type Action = Types.Action
export type Case = Types.Case
export type Result = Types.Result
export type Engine = Types.Engine

local L = Data.limits
local REPORTS: { [string]: boolean } = {
    done = true, failed = true, no_path = true, no_cover = true,
    gone = true, down = true, dead = true, cuffed = true, escaped = true,
}
local OUT: { [string]: boolean } = { gone = true, down = true, dead = true, cuffed = true, escaped = true }
type Ticket = { kind: string, expires: number }
type Person = {
    plan: Intent.Plan, state: string, since: number, deadline: number, made: boolean, status: string?,
    pending: { [number]: Ticket }, event: string?, failure: string?, page: Record.Page,
    turn: number, attempts: { [string]: number }, line: number, nextMove: string?, target: string?,
    dropped: boolean, relapsed: boolean, holding: boolean, medical: boolean, waiting: boolean,
    bursts: number, fire: number, silenced: boolean, signFailed: boolean, aimed: boolean,
}
type Order = { id: string, choice: string }

local function sample(clock: Types.Clock, previous: number): number?
    local ok, n = pcall(clock)
    return if ok and Types.number(n, 1e12) and n >= previous then n else nil
end

local function pick(lines: { string }, offset: number): string
    return lines[1 + offset % #lines]
end

local function newPerson(plan: Intent.Plan, now: number): Person
    return {
        plan = plan, state = "waiting", since = now, deadline = now + L.case_s, made = false,
        pending = {}, page = Record.page(), turn = 0, attempts = {}, line = plan.offset,
        dropped = false, relapsed = false, holding = false, medical = false, waiting = false,
        bursts = 0, fire = 0, silenced = false, signFailed = false, aimed = false,
    }
end

local function make(scene: Intent.Scene, clock: Types.Clock, started: number, token: () -> number): Case
    local now, last = started, started
    local hardEnd = started + L.case_s
    local out: { Action } = {}
    local people: { Person } = {}
    local ids: { [string]: boolean } = {}
    local byId: { [string]: Person } = {}
    local force: { Types.Force } = {}
    local final: Result? = nil
    local options: { [string]: { string } } = {}
    local order: Order? = nil
    local arrived, dispatched, updated = false, false, false
    local brokenClock, noTime = false, 0
    local units, suspects, armed = scene.backup, 0, false
    local hostage: Person? = nil
    local freed, greeted = false, false
    local direction: string? = nil
    local api = {}

    for _, plan in scene.cast do
        local p = newPerson(plan, started)
        table.insert(people, p)
        ids[plan.id], byId[plan.id] = true, p
        if plan.role == "hostage" then hostage = p end
        if plan.role == "suspect" then
            suspects += 1
            armed = armed or plan.weapon ~= "none"
        end
    end

    local function emit(p: Person?, kind: string): Action
        local a: Action = { kind = kind, token = token() }
        if p ~= nil then
            a.person_id = p.plan.id
            if kind ~= "remove" and kind ~= "release" then
                p.pending[a.token] = { kind = kind, expires = now + L.report_s }
            end
        end
        table.insert(out, a)
        return a
    end

    local function say(p: Person?, speaker: string, text: string): Action
        local a = emit(p, "say")
        a.speaker, a.text = speaker, text
        if p ~= nil and speaker == "sign" then p.pending[a.token].kind = "sign" end
        return a
    end

    local function dispatch(stage: string)
        say(nil, "dispatcher", pick(scene.definition.lines[stage], scene.offset))
    end

    -- Only the reviewed variants have a matching in-game reaction. Identify
    -- them at selection, before the turn advances. Never classify a caption.
    local function reaction(p: Person, lines: { string })
        local variant = 1 + p.line % #lines
        local a = say(p, "person", lines[variant])
        if lines == Data.civilians.hostage and variant == 3 then
            a.reply = "thanks"
        elseif variant == 4 and (lines == Data.tempers.guarded.lines.running or lines == Data.tempers.volatile.lines.running) then
            a.reply = "taunt"
        end
        p.line += 1
    end

    local function speak(p: Person, group: string)
        reaction(p, p.plan.temper.lines[group])
    end

    local function silence(p: Person)
        if not p.silenced then
            emit(p, "stop_shooting")
            p.silenced = true
        end
    end

    local function enter(p: Person, state: string, seconds: number)
        local wasFiring = p.state == "shooting"
        table.clear(p.pending)
        p.failure, p.nextMove, p.target = nil, nil, nil
        p.waiting, p.signFailed, p.aimed = false, false, false
        p.state, p.since, p.deadline = state, now, math.min(now + seconds, hardEnd)
        if wasFiring then silence(p) end
    end

    local function release(p: Person)
        local other = hostage
        if p.holding and other ~= nil then
            p.holding = false
            emit(p, "release_hostage").partner_id = other.plan.id
        end
    end

    local function resolve(p: Person, status: string)
        if p.status ~= nil then return end
        enter(p, "ended", 0)
        release(p)
        p.status = status
    end

    local function disposition(p: Person): string?
        local event = p.event
        if event == "cuffed" or event == "dead" then return event end
        if event == "escaped" or event == "gone" then
            return if p.plan.role == "suspect" then "escaped" else "never_threat"
        end
        return nil
    end

    local function finish(reason: string)
        if final ~= nil then return end
        local result: Result = { outcome = reason, people = {}, force = force }
        for _, p in people do
            if p.status == nil then
                resolve(p, disposition(p) or (if p.plan.role == "suspect" then "unresolved" else "never_threat"))
            end
            table.insert(result.people, { id = p.plan.id, status = p.status or "unresolved", conduct = p.page.entries })
            if p.made then
                -- The host owns custody and medical care. Relinquish those people to it.
                local keep = p.status == "cuffed" or p.status == "dead" or p.event == "down" or p.medical
                emit(p, if keep or p.plan.role ~= "suspect" then "release" else "remove")
            end
            table.clear(p.pending)
        end
        dispatch("ending")
        final, order = result, nil
        table.clear(options)
    end

    local function target(r: Types.Reading, f: Frame): string?
        if r.sees_player and not f.player.down then return "player" end
        if r.sees_officer and units > 0 and not f.officer_down then return "officer" end
        return nil
    end

    local function canSee(id: string?, r: Types.Reading, f: Frame): boolean
        if id == "player" then return r.sees_player and not f.player.down end
        return id == "officer" and units > 0 and r.sees_officer == true and not f.officer_down
    end

    local function partnerReady(): boolean
        local other = hostage
        return other ~= nil and other.status == nil and other.state ~= "down" and other.event == nil
    end

    local function choices(p: Person, r: Types.Reading, f: Frame): { string }
        local list: { string } = {}
        if f.player.down or p.status ~= nil or p.event ~= nil or not r.exists or not r.alive or r.down
            or r.cuffed or r.in_car or not r.visible or r.distance > 30 or p.waiting then return list end
        local role = p.plan.role
        if role ~= "suspect" then
            if p.state ~= "safe" or r.shooting or r.attacking then return list end
            if (role == "witness" or role == "clerk" or (role == "hostage" and freed))
                and r.distance <= 12 and not f.player.shooting and (p.attempts.ask_witness or 0) < 3 then
                table.insert(list, "ask_witness")
            end
            return list
        end
        if p.state ~= "ready" and p.state ~= "holding" and p.state ~= "threatening" and p.state ~= "cover" then
            return list
        end
        if r.shooting or r.attacking or (p.holding and not partnerReady()) then return list end
        if r.weapon_visible and not p.dropped then table.insert(list, "order_drop_weapon") end
        table.insert(list, "order_hands_up")
        if r.distance <= 12 and not f.player.shooting then
            table.insert(list, "talk")
            table.insert(list, "calm")
            if p.holding then table.insert(list, "offer_deal") end
        end
        if units == 0 and not p.attempts.wait_for_backup then table.insert(list, "wait_for_backup") end
        if units > 0 and not f.officer_down and f.player.cover and (p.holding or p.state == "threatening") then
            table.insert(list, "order_assault")
        end
        return list
    end

    local function witness(p: Person)
        local lines = Data.witness_facts
        local i = p.line
        p.line += 1
        local answer = pick(Data.civilians[p.plan.role], i)
        if suspects == 0 then
            answer ..= " " .. pick(lines.harmless, i)
        else
            local count = string.gsub(pick(lines.count, i), "{count}", tostring(suspects))
            answer ..= " " .. count .. " " .. pick(if armed then lines.armed else lines.unarmed, i)
            local way = direction
            if way ~= nil then answer ..= " " .. string.gsub(pick(lines.direction, i), "{direction}", way) end
        end
        say(p, "person", answer)
    end

    local function signal(p: Person, move: string)
        enter(p, "sign", p.plan.delay)
        p.nextMove = move
        say(p, "sign", pick(Data.signs[move], p.line))
        p.line += 1
    end

    local function decide(p: Person, f: Frame, choice: string?)
        p.turn += 1
        local tries = if choice ~= nil then (p.attempts[choice] or 1) - 1 else 0
        local move = Intent.decide(p.plan, p.turn, f, units, choice, tries, p.holding,
            p.plan.weapon ~= "none" and not p.dropped)
        signal(p, move)
        if choice ~= nil then speak(p, if move == "give_up" then "wavering" else "refusing") end
    end

    local function handle(p: Person, f: Frame, choice: string)
        local n = p.attempts[choice] or 0
        p.attempts[choice] = n + 1
        say(nil, "officer", pick(Data.officer[choice], scene.offset + n)).choice = choice
        if choice == "ask_witness" then
            witness(p)
        elseif choice == "wait_for_backup" then
            p.waiting = true
            p.deadline = math.min(p.deadline, now + L.wait_s)
        else
            decide(p, f, choice)
        end
    end

    local function start(p: Person)
        local role = p.plan.role
        if role ~= "suspect" then
            enter(p, "safe", if suspects == 0 then L.decision_s else L.case_s)
            if role ~= "hostage" or not people[1].holding then
                emit(p, if scene.mode == "fireworks" then "stand" else "hide")
            end
        elseif scene.mode == "hostage" and partnerReady() then
            enter(p, "holding", scene.patience)
            p.holding = true
            emit(p, "hold_hostage").partner_id = people[2].plan.id
        elseif scene.mode == "foot" or scene.mode == "car" then
            signal(p, "run")
        else
            enter(p, "ready", L.decision_s)
            emit(p, "stand")
        end
    end

    local function cover(p: Person)
        enter(p, "cover", L.hide_s)
        emit(p, "take_cover")
    end

    local function perform(p: Person, r: Types.Reading, f: Frame)
        local move = p.nextMove
        if move == "give_up" then
            enter(p, "complying", L.report_s)
            if p.plan.weapon ~= "none" and not p.dropped then emit(p, "drop_weapon") end
            emit(p, "hands_up")
            speak(p, "giving_up")
        elseif move == "run" or move == "relapse" then
            local car = r.in_car or (scene.mode == "car" and move ~= "relapse")
            enter(p, if car then "car" else "running", L.run_s)
            -- A seated person already has a vehicle task owned by the host.
            if not r.in_car then emit(p, if car then "run_to_car" else "run").direction = p.plan.direction end
            speak(p, "running")
        elseif move == "hide" then
            enter(p, "hiding", L.hide_s)
            emit(p, "hide")
        else
            local who = target(r, f)
            if who == nil or p.dropped then
                cover(p)
            elseif move == "threaten" or p.plan.weapon == "knife" then
                -- No scripted strike or injury. The host can report an independently observed attack.
                enter(p, "threatening", L.decision_s)
                p.target = who
                emit(p, "threaten").target_id = who
                speak(p, "threatening")
            elseif p.bursts >= L.max_bursts or p.fire >= L.max_fire_s then
                signal(p, "give_up")
            else
                enter(p, "aiming", L.aim_s)
                p.target = who
                local a = emit(p, "aim")
                a.target_id, a.duration = who, L.aim_s
            end
        end
    end

    local function occupied(p: Person, frame: Frame): number
        local total = 0
        for _, other in people do
            if other ~= p and other.plan.role == "suspect" then
                local r = frame.people[other.plan.id]
                if other.state == "shooting" or (r.exists and r.alive and r.shooting) then total += 1 end
            end
        end
        return total
    end

    local function unexpectedFire(p: Person, r: Types.Reading): boolean
        return r.shooting and p.state ~= "shooting"
    end

    local function advance(p: Person, r: Types.Reading, f: Frame)
        local state, due = p.state, now >= p.deadline
        local failed = p.failure
        p.failure = nil
        if state == "down" then
            if due then resolve(p, "unresolved") end
            return
        end
        if unexpectedFire(p, r) then
            if not p.silenced then
                -- A conflicting observation cannot turn a civilian into a suspect,
                -- or grant a person who surrendered a new attempt to flee.
                if p.plan.role ~= "suspect" or p.holding or state == "releasing"
                    or p.dropped or state == "complying" or state == "surrendered" then
                    resolve(p, "unresolved")
                else
                    enter(p, "cover", L.report_s)
                end
                silence(p)
            elseif due then
                resolve(p, "unresolved")
            end
            return
        end
        if state == "waiting" then start(p); return end
        if state == "safe" then
            if p.plan.role == "hostage" and freed and not greeted then
                greeted = true
                reaction(p, Data.civilians.hostage)
            end
            return
        end
        if p.holding and (not partnerReady() or failed == "hold_hostage") then
            resolve(p, "unresolved")
            return
        end
        if state == "releasing" then
            if failed or (due and not freed) then
                resolve(p, "unresolved")
            elseif freed then
                -- Re-cue after the host separates the pair. A task must never move both actors together.
                signal(p, p.nextMove or "give_up")
            end
        elseif state == "sign" then
            if p.signFailed or (due and p.nextMove == "give_up" and r.attacking) then
                resolve(p, "unresolved")
            elseif due then
                if now - p.since > L.sign_max_s then
                    -- A late host tick cannot turn a stale cue into a surprise.
                    signal(p, p.nextMove or "give_up")
                elseif p.holding then
                    local move = p.nextMove
                    enter(p, "releasing", L.report_s)
                    p.nextMove = move
                    release(p)
                else
                    perform(p, r, f)
                end
            end
        elseif state == "aiming" then
            if failed or p.dropped or not canSee(p.target, r, f) then
                cover(p)
            elseif due then
                local who = p.target
                local duration = math.min(L.burst_s, L.max_fire_s - p.fire, hardEnd - now)
                if r.aiming == false or (r.aiming == nil and not p.aimed)
                    or occupied(p, f) >= 2 or now - p.since > L.sign_max_s then
                    cover(p)
                elseif duration <= 0 or p.bursts >= L.max_bursts then
                    signal(p, "give_up")
                else
                    enter(p, "shooting", duration)
                    p.target, p.silenced = who, false
                    p.bursts += 1
                    p.fire += duration -- reserve the full interval, even on refusal or an early stop
                    local a = emit(p, "shoot")
                    a.target_id, a.duration = who, duration
                end
            end
        elseif state == "shooting" then
            if failed or p.dropped or not canSee(p.target, r, f) then
                cover(p)
            elseif due then
                enter(p, "pause", L.pause_s)
            end
        elseif state == "pause" and due then
            local spent = p.bursts >= L.max_bursts or p.fire >= L.max_fire_s
            signal(p, if spent or p.dropped then "give_up" else "attack")
        elseif state == "complying" then
            if failed or r.attacking then
                resolve(p, "unresolved")
            elseif due then
                enter(p, "surrendered", L.comply_s)
                emit(p, "kneel")
                if p.dropped and p.plan.relapse and not p.relapsed then
                    p.deadline = math.min(p.deadline, now + L.wait_s)
                end
            end
        elseif state == "surrendered" and due then
            if p.dropped and p.plan.relapse and not p.relapsed then
                p.relapsed = true
                signal(p, "relapse")
            elseif p.dropped and r.visible == true and r.distance <= 75 and not r.shooting and not r.attacking then
                -- The officer may still be approaching or waiting for cover.
                -- Preserve the actual surrender, without rerolling the plan.
                p.deadline = math.min(hardEnd, now + L.comply_s)
            else
                resolve(p, "unresolved")
            end
        elseif state == "running" or state == "car" then
            if failed then
                signal(p, "give_up")
            elseif due and state == "running" and r.visible == true and r.distance <= 75 and not r.in_car then
                -- An observed foot pursuit is still active at the next check.
                p.deadline = math.min(hardEnd, now + L.run_s)
            elseif due then
                resolve(p, if r.visible == false then "escaped" else "unresolved")
            end
        elseif state == "cover" and failed then
            signal(p, "hide")
        elseif state == "hiding" and (failed or due) then
            signal(p, "give_up")
        elseif state == "threatening" and (failed or not canSee(p.target, r, f)) then
            cover(p)
        elseif due or (p.waiting and units > 0) then
            decide(p, f, if p.waiting then "wait_for_backup" else nil)
        end
    end

    -- Liveness is processed for the whole cast before any decision or shot.
    local function observe(p: Person, r: Types.Reading, at: number): boolean
        if p.status ~= nil then return false end
        if r.exists then p.made = true end
        if r.dropped_weapon then p.dropped = true end
        local confirmed = disposition(p)
        if confirmed ~= nil then
            resolve(p, confirmed)
        elseif not r.exists then
            resolve(p, if p.medical or p.event == "down" then "unresolved"
                elseif p.plan.role == "suspect" then "escaped" else "never_threat")
        elseif not r.alive then
            resolve(p, "dead")
        elseif r.cuffed then
            resolve(p, "cuffed")
        elseif p.event == "down" or r.down then
            p.medical = true
            if p.state ~= "down" then
                enter(p, "down", L.down_s)
                release(p)
            end
        end
        if p.status ~= nil or p.state == "down" then return false end
        if p.state == "releasing" and r.holding_hostage then freed = false end
        Record.update(p.page, at, r)
        if not r.shooting and p.state ~= "shooting" then p.silenced = false end
        local hasWeapon = not p.dropped and p.plan.weapon ~= "none"
        return (hasWeapon and r.aiming == true) or r.shooting or r.attacking == true
    end

    local function complete(): string?
        local remaining, unresolved = 0, false
        local caught, lost, deaths = 0, 0, 0
        for _, p in people do
            if p.plan.role ~= "suspect" then continue end
            if p.status == nil then remaining += 1
            elseif p.status == "unresolved" then unresolved = true
            elseif p.status == "cuffed" then caught += 1
            elseif p.status == "escaped" then lost += 1
            elseif p.status == "dead" then deaths += 1 end
        end
        if remaining > 0 then return nil end
        if suspects == 0 then
            for _, p in people do
                if p.status == nil and now < p.deadline and not p.attempts.ask_witness then return nil end
            end
            return "harmless"
        end
        if unresolved then return "timeout" end
        if caught == suspects then return "cuffed" end
        if lost == suspects then return "escaped" end
        if deaths == suspects then return "dead" end
        return "mixed"
    end

    function api.cast(): { Types.Actor }
        local actors: { Types.Actor } = {}
        for _, p in people do
            local plan = p.plan
            table.insert(actors, { id = plan.id, role = plan.role, weapon = plan.weapon, adult = true })
        end
        return actors
    end

    function api.status(id: string): (string?, number?)
        local p = byId[id]
        if p == nil then return nil, nil end
        return p.state, if p.state == "ended" then nil else p.deadline
    end

    function api.choices(id: string): { string }
        if order ~= nil or final ~= nil then return {} end
        return table.clone(options[id] or {})
    end

    function api.choose(id: string, choice: string): (boolean, string?)
        if not table.find(api.choices(id), choice) then return false, "not_available" end
        order = { id = id, choice = choice }
        return true, nil
    end

    function api.report(id: string, serial: number, what: string): (boolean, string?)
        local p = byId[id]
        if final ~= nil or p == nil or not Types.number(serial, 1e15) or type(what) ~= "string"
            or not REPORTS[what] then return false, "invalid_report" end
        local ticket = p.pending[serial]
        if ticket == nil then return false, "stale" end
        local t = sample(clock, last)
        if t == nil then brokenClock = true; return false, "invalid_clock" end
        last = t
        if t >= ticket.expires or t >= hardEnd or t >= p.deadline then
            p.pending[serial] = nil
            return false, "stale"
        end
        p.pending[serial] = nil
        local kind = ticket.kind
        if OUT[what] then
            if what == "escaped" and (kind == "run" or kind == "run_to_car") then direction = p.plan.direction end
            p.event = what
            table.clear(p.pending)
            options[id] = nil
        elseif what == "done" then
            if kind == "drop_weapon" then p.dropped = true end
            if kind == "aim" then p.aimed = true end
            if kind == "run" or kind == "run_to_car" then direction = p.plan.direction end
            if kind == "release_hostage" then freed = true end
        elseif kind == "sign" then
            p.signFailed = true
        elseif kind ~= "say" and kind ~= "stop_shooting" then
            p.failure = kind
            options[id] = nil
        end
        return true, nil
    end

    function api.tick(f: Frame): ({ Action }, string?)
        out = {}
        if final ~= nil then return out, nil end
        -- Even a broken first frame can arrive after the host has made some of the cast.
        if type(f) == "table" and type(f.people) == "table" then
            for _, p in people do
                local r = f.people[p.plan.id]
                if type(r) == "table" and r.exists == true then p.made = true end
            end
        end
        local t = sample(clock, last)
        if t == nil or brokenClock then
            finish("invalid_clock")
            return out, "invalid_clock"
        end
        noTime = if t == now then noTime + 1 else 0
        now, last = t, t
        if noTime > 600 then
            finish("stalled_clock")
            return out, "stalled_clock"
        end
        if not Types.frame(f, ids) or (arrived and not f.arrived and f.player.alive and f.player.on_duty and not f.player.left) then
            finish("invalid_frame")
            return out, "invalid_frame"
        end
        units = f.backup or units
        local player = f.player
        local threats: { [string]: boolean } = {}
        local full = false
        for _, p in people do
            local id = p.plan.id
            local r = f.people[id]
            if r ~= nil then
                if f.arrived or arrived then
                    threats[id] = observe(p, r, now - started)
                    if #p.page.entries >= 1024 then full = true end
                elseif r.exists then p.made = true end
            end
        end
        Record.shots(force, now - started, f, threats)
        if not player.alive or not player.on_duty or player.left then
            finish(if not player.alive then "death" elseif not player.on_duty then "off_duty" else "left")
            return out, nil
        end
        if full or #force >= 4096 then
            finish("record_full")
            return out, "record_full"
        end
        if now >= hardEnd then
            finish(if arrived then complete() or "timeout" else "timeout")
            return out, nil
        end
        if not dispatched then
            dispatch("dispatch")
            dispatched = true
        end
        if not f.arrived then
            if not updated and now - started >= L.wait_s then
                updated = true
                dispatch("update")
            end
            return out, nil
        end
        if not arrived then
            arrived = true
            dispatch("arrival")
        end
        local selected = order
        order = nil
        table.clear(options)
        for _, p in people do
            if p.status ~= nil then continue end
            local id = p.plan.id
            local r = f.people[id]
            local acted = false
            if selected ~= nil and selected.id == id and now < p.deadline and p.failure == nil
                and table.find(choices(p, r, f), selected.choice) then
                handle(p, f, selected.choice)
                acted = true
            end
            if not acted then advance(p, r, f) end
            options[id] = choices(p, r, f)
        end
        local outcome = complete()
        if outcome ~= nil then finish(outcome) end
        return out, nil
    end

    function api.close(): { Action }
        out = {}
        finish("cancelled")
        return out
    end

    function api.result(): Result?
        local value = final
        return if value ~= nil then Record.copy(value) else nil
    end

    return api
end

function Armed.new(clock: Types.Clock, random: () -> number): Engine
    local serial = 0
    local function token(): number
        serial += 1
        return serial
    end
    local function begin(id: string, facts: Facts): (Case?, string?)
        if type(id) ~= "string" or type(random) ~= "function" then return nil, "invalid_input" end
        local start = sample(clock, 0)
        if start == nil then return nil, "invalid_clock" end
        local ok, scene, why = pcall(Intent.plan, id, facts, random)
        if not ok then return nil, "invalid_random" end
        if scene == nil then return nil, why end
        return make(scene, clock, start, token), nil
    end
    return { begin = begin }
end

return Armed
