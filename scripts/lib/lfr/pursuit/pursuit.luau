--!strict
-- Host-independent pursuit state machine. Requests are not proof of game actions.
local Content = require("lfr/pursuit/content")
local Intent = require("lfr/pursuit/intent")
local Pursuit = {}

export type Frame = {
    distance: number, driver_speed: number, officer_speed: number, visible: boolean,
    driver_confirmed: boolean?, -- positive seat readback, required to resume driving after a foot pursuit
    damage: number, in_vehicle: boolean, -- at the wheel of the driver's own vehicle, not a passenger
    caught: boolean?, surrendered: boolean?, flight_observed: boolean?, obstruction_observed: boolean?,
    lawful_order: boolean?, aware: boolean?, vehicle_eluding_context: boolean?, lawful_duty: boolean?, identity_confirmed: boolean?,
}
export type ChoiceView = { id: string, possible: { string } }
export type Snapshot = {
    state: string, moment: string?, action: string, resistance: string?, outcome: string?,
    state_deadline: number?, choices: { ChoiceView }, terminal: boolean,
}
export type Finding = { offense_id: string, evidence: string, conviction: boolean }
export type Values = { street: string?, direction: string?, vehicle: string? }
export type Case = {
    advance: (string, boolean) -> (Snapshot?, string?),
    signs: (boolean) -> { Content.Sign },
    choose: (string) -> (Snapshot?, string?),
    tick: (Frame) -> (Snapshot, string?),
    status: () -> Snapshot,
    close: (string) -> (Snapshot, string?),
    findings: () -> { Finding },
    line: (string, string, Values?) -> (Content.Line?, string?),
    summary: () -> string,
}
export type Engine = { begin: (string, Intent.Facts) -> (Case?, string?) }
type Clock = () -> number

local TERMINAL: { [string]: boolean } = {ended=true, vehicle_lost=true, foot_lost=true, foot_caught=true}
local CLOSE_REASONS: { [string]: boolean } = {called_off=true, off_duty=true, death=true, reload=true, ownership_lost=true, stop_complete=true}
local FRAME_FLAGS = {"driver_confirmed", "caught", "surrendered", "flight_observed", "obstruction_observed", "lawful_order",
    "aware", "vehicle_eluding_context", "lawful_duty", "identity_confirmed"}

local function finite(v: any, hi: number): boolean
    return type(v) == "number" and v >= 0 and v <= hi
end
local function validFrame(v: any): boolean
    if type(v) ~= "table" or not finite(v.distance, 1000000) or not finite(v.driver_speed, 1000)
        or not finite(v.officer_speed, 1000) or not finite(v.damage, 1) or type(v.visible) ~= "boolean"
        or type(v.in_vehicle) ~= "boolean" then return false end
    for _, key in ipairs(FRAME_FLAGS) do
        if v[key] ~= nil and type(v[key]) ~= "boolean" then return false end
    end
    return true
end

local function makeCase(model: Content.Model, plan: Intent.Plan, clock: Clock, started: number): Case
    local state, action = "contact", "cooperate"
    local lastClock = started
    local deadline = started -- idle contact has no time limit
    local moment = 0
    local stageWheel = false
    local consumed = false
    local pendingUntil = 0
    local pendingIntent = false
    local incidentOutcome: string? = nil
    local resistance: string? = nil
    local outcome: string? = nil
    local chaseStart: number? = nil
    local incidentMoment: string? = nil
    local incidentMode: string? = nil
    local unseenSince: number? = nil
    local stationarySince: number? = nil
    local badSince: number? = nil
    local usedChoices: { [string]: boolean } = {}
    local found: { Finding } = {}
    local foundIds: { [string]: boolean } = {}
    local cursors = table.clone(plan.variants)
    local lastLines: { [string]: number } = {}
    local case = {}

    local function enter(nextState: string, nextAction: string, now: number)
        state, action = nextState, nextAction
        deadline = now + (model.limits[nextState] or 0)
        if nextState == "vehicle_fleeing" then deadline = math.min(deadline, (chaseStart or now) + plan.vehicle_seconds) end
        if nextState == "foot_running" then deadline = math.min(deadline, now + plan.foot_seconds) end
        if nextState == "resisting" then deadline = math.min(deadline, now + model.behavior.resistance_compliance_seconds) end
        local begin = chaseStart
        if begin ~= nil and nextState ~= "contact" then deadline = math.min(deadline, begin + model.max_chase) end
    end

    local function finish(reason: string, now: number, terminalState: string?)
        if TERMINAL[state] then return end
        outcome = reason
        if incidentMode ~= nil and incidentOutcome == nil then incidentOutcome = reason end
        resistance = nil
        enter(terminalState or "ended", "none", now)
    end

    local function time(): number?
        local ok, now = pcall(clock)
        if not ok or not finite(now, 1e12) or now < lastClock then
            finish("invalid_clock", lastClock, nil)
            return nil
        end
        lastClock = now
        return now
    end

    local function isVehicle(): boolean
        return string.sub(state, 1, 8) == "vehicle_"
    end
    local function isFoot(): boolean
        return string.sub(state, 1, 5) == "foot_"
    end
    local function lose(frame: Frame, now: number, reason: string)
        -- Timeout/loss is never allowed to turn known visual contact into "lost".
        if frame.visible then finish(reason, now, nil); return end
        finish(reason, now, if isVehicle() then "vehicle_lost" elseif isFoot() then "foot_lost" else "ended")
    end

    local function surrenderTimeout(frame: Frame, now: number, reason: string)
        if frame.visible then finish("surrendered", now, nil)
        else lose(frame, now, reason) end
    end

    function case.status(): Snapshot
        local choices: { ChoiceView } = {}
        if state == "pending" or state == "resisting" then
            for _, choice in ipairs(model.choices) do
                if not usedChoices[choice.id] then
                    local possible: { string } = if state == "pending"
                        then {"complies", if choice.trigger then "triggers" else "delays"}
                        else {"complies", "continues_resisting"}
                    table.insert(choices, {id=choice.id, possible=possible})
                end
            end
        elseif not TERMINAL[state] and (isVehicle() or isFoot()) then
            table.insert(choices, {id="call_backup", possible={"request_backup"}})
            table.insert(choices, {id="call_off", possible={"called_off"}})
        end
        local momentName: string? = nil
        if moment > 0 then momentName = model.moments[moment].id end
        local terminal = TERMINAL[state] == true
        return {state=state, moment=momentName, action=action, resistance=resistance, outcome=outcome,
            state_deadline=if terminal or state == "contact" then nil else deadline, choices=choices, terminal=terminal}
    end

    -- The host enters stages when they actually happen, not when a menu row is selected.
    -- Skipped stages never trigger later; duplicate stage events never redraw or restart.
    function case.advance(stage: string, inVehicle: boolean): (Snapshot?, string?)
        if TERMINAL[state] then return nil, "closed" end
        if type(inVehicle) ~= "boolean" then return nil, "invalid_vehicle_context" end
        local now = time()
        if now == nil then return nil, "invalid_clock" end
        if state ~= "contact" then
            if moment > 0 and model.moments[moment].id == stage then return case.status(), nil end
            return nil, "busy"
        end
        local index = 0
        for i, m in ipairs(model.moments) do if m.id == stage then index = i; break end end
        if index == 0 then return nil, "unknown_moment" end
        if index < moment then return nil, "stale_moment" end
        if index == moment then return case.status(), nil end
        moment = index
        stageWheel = inVehicle
        -- Every stage has the same ordinary response window, so status itself
        -- cannot disclose the hidden plan before actual behavior.
        pendingIntent = not consumed and plan.moment == moment
        if pendingIntent then consumed = true; incidentMoment = stage
        elseif plan.moment < moment then consumed = true end
        usedChoices = {}
        outcome = nil
        resistance = nil
        enter("pending", "await_response", now)
        pendingUntil = math.min(deadline, now + plan.delay)
        return case.status(), nil
    end

    function case.signs(lawfulView: boolean): { Content.Sign }
        local out: { Content.Sign } = {}
        if lawfulView == true and moment > 0 and (state == "contact" or state == "pending") and plan.signs[moment] then
            table.insert(out, table.clone(model.signs[model.moments[moment].sign]))
        end
        return out
    end

    -- Choices use fixed per-choice rolls; no reroll, no repeated deadline extension.
    -- "call_backup" is a request for the host to dispatch backup, not proof it arrived.
    function case.choose(choiceId: string): (Snapshot?, string?)
        if not TERMINAL[state] and (isVehicle() or isFoot()) then
            if choiceId ~= "call_backup" and choiceId ~= "call_off" then return nil, "no_choice" end
            local now = time()
            if now == nil then return nil, "invalid_clock" end
            if choiceId == "call_off" then finish("called_off", now, nil)
            elseif now >= deadline then return nil, "tick_required" end
            -- Host handles the actual backup request; no state or deadline change.
            return case.status(), nil
        end
        if state ~= "pending" and state ~= "resisting" then return nil, "no_choice" end
        local now = time()
        if now == nil then return nil, "invalid_clock" end
        if now >= deadline or (state == "pending" and now >= pendingUntil) then return nil, "tick_required" end
        if usedChoices[choiceId] then return nil, "choice_used" end
        local selected: Content.Choice? = nil
        for _, choice in ipairs(model.choices) do if choice.id == choiceId then selected = choice; break end end
        if selected == nil then return nil, "unknown_choice" end
        usedChoices[choiceId] = true
        if plan.responses[choiceId] < selected.calm then
            outcome = "complied"
            if state == "resisting" then incidentOutcome = "complied" end
            -- A warning can be noticed at the preceding moment. A successful
            -- calming choice there suppresses the future intent without moving it.
            if not consumed and plan.moment == moment + 1 and plan.signs[moment] then consumed = true end
            pendingIntent = false
            resistance = nil
            enter("contact", "cooperate", now)
        elseif state == "pending" then
            if selected.trigger then pendingUntil = now
            else pendingUntil = math.min(deadline, pendingUntil + selected.delay) end
        end
        return case.status(), nil
    end

    local function addFinding(id: string, evidence: string)
        if not foundIds[id] then
            foundIds[id] = true
            table.insert(found, {offense_id=id, evidence=evidence, conviction=false})
        end
    end

    -- Only actual behavior independently confirmed by the host, not intent,
    -- speed, signs, an animation request, or a refusal on its own.
    local function observeConduct(frame: Frame)
        if frame.identity_confirmed ~= true then return end
        if isVehicle() and frame.flight_observed == true and frame.lawful_order == true
            and frame.aware == true and frame.vehicle_eluding_context == true then
            addFinding(model.vehicle_offense, "Host confirmed driver identity, lawful stop order, awareness, intentional vehicle flight and applicable circumstances.")
        end
        if (state == "resisting" or isFoot()) and frame.obstruction_observed == true and frame.lawful_duty == true then
            addFinding(model.obstruction_offense, "Host confirmed identity, lawful execution of duty and specific nonviolent obstructive conduct.")
        end
    end

    local function startIntent(frame: Frame, now: number)
        outcome = nil
        if plan.kind == "resist" then
            incidentMode = "resist"
            local behavior = if moment == 3 then "refusing_exit" elseif moment == 4 then "struggling" else "pulling_away"
            resistance = behavior
            enter("resisting", behavior, now)
        else
            chaseStart = now
            -- Even a misreported prisoner-in-car frame cannot start a drive-off at custody stages.
            local atWheel = moment <= 3 and stageWheel and frame.in_vehicle
            incidentMode = if atWheel then "vehicle" else "foot"
            if atWheel then
                enter("vehicle_fleeing", "drive_off", now)
                if frame.driver_speed <= model.behavior.stop_speed then stationarySince = now end
            else enter("foot_running", "run", now) end
        end
    end

    function case.tick(frame: Frame): (Snapshot, string?)
        if TERMINAL[state] then return case.status(), nil end
        local now = time()
        if now == nil then return case.status(), "invalid_clock" end
        local b = model.behavior
        if not validFrame(frame) then
            local firstBad = badSince
            if firstBad == nil then badSince = now
            elseif now - firstBad >= b.invalid_frame_grace_seconds then finish("invalid_frame", now, nil) end
            -- Bad telemetry cannot establish loss, surrender, stationary time
            -- or conduct. Deadlines remain absolute; the next valid tick applies
            -- an expired state deadline. The chase-wide cap applies even here.
            unseenSince = nil
            stationarySince = nil
            local begin = chaseStart
            if begin ~= nil and now >= begin + model.max_chase then finish("chase_timeout", now, nil) end
            return case.status(), "invalid_frame"
        end
        badSince = nil
        if state == "contact" then return case.status(), nil end
        if state == "pending" then
            if now >= pendingUntil or now >= deadline then
                if pendingIntent then
                    pendingIntent = false
                    startIntent(frame, now)
                else
                    outcome = "complied"
                    enter("contact", "cooperate", now)
                end
            end
            return case.status(), nil
        end

        observeConduct(frame)
        -- Host-confirmed capture/surrender takes precedence. A visible driver in
        -- a surrender-intent state also resolves at its deadline (not custody).
        if frame.caught == true then
            finish("caught", now, if isFoot() then "foot_caught" else "ended")
            return case.status(), nil
        end
        if frame.surrendered == true then finish("surrendered", now, nil); return case.status(), nil end

        if state == "resisting" then
            if now >= deadline then
                outcome = "complied"; incidentOutcome = "complied"; resistance = nil; enter("contact", "cooperate", now)
            end
            return case.status(), nil
        end
        local begin = chaseStart
        if begin ~= nil and now >= begin + model.max_chase then
            if state == "vehicle_stopped" or state == "foot_giving_up" then surrenderTimeout(frame, now, "chase_timeout")
            else lose(frame, now, "chase_timeout") end
            return case.status(), nil
        end
        if frame.visible then unseenSince = nil elseif unseenSince == nil then unseenSince = now end
        local unseen = unseenSince
        if unseen ~= nil and now - unseen >= b.lost_visibility_seconds and frame.distance >= b.lost_distance then
            lose(frame, now, "lost"); return case.status(), nil
        end

        if isFoot() and frame.in_vehicle and frame.driver_confirmed == true then
            -- Keep the original chase clock and findings. A seat change must
            -- not inherit a foot surrender deadline or a previous stall.
            stationarySince = nil
            incidentMode = "vehicle"
            enter("vehicle_fleeing", "drive_off", now)
            return case.status(), nil
        end
        if isVehicle() and not frame.in_vehicle then
            -- Host confirmed the actual exit. A bail request alone is not an exit,
            -- and a driver stepping out during surrender does not restart a chase.
            if state == "vehicle_bailing" or state == "vehicle_fleeing" then
                incidentMode = "vehicle_foot"
                enter("foot_running", "run", now)
                return case.status(), nil
            elseif state ~= "vehicle_stopped" then
                enter("vehicle_stopped", "surrender", now)
                return case.status(), nil
            end
        end
        if state == "vehicle_fleeing" then
            if frame.driver_speed <= b.stop_speed then
                if stationarySince == nil then stationarySince = now end
            else stationarySince = nil end
            local stationary = stationarySince
            local stuck = stationary ~= nil and now - stationary >= b.stationary_seconds
            -- Traffic alone must not end a pursuit. A full minute without
            -- movement counts as immobilized. A timed finish is a surrender.
            local leaves = plan.bail or (begin ~= nil and now - begin < b.early_flight_seconds)
            if now >= deadline then
                enter("vehicle_slowing", "slow_down", now)
            elseif stuck then
                if leaves then enter("vehicle_bailing", "exit_vehicle", now)
                else enter("vehicle_stopped", "surrender", now) end
            elseif leaves and frame.damage >= b.bail_damage then
                enter("vehicle_bailing", if frame.driver_speed <= b.stop_speed then "exit_vehicle" else "slow_to_exit", now)
            elseif frame.damage >= b.bail_damage then enter("vehicle_slowing", "slow_down", now)
            elseif plan.risk and frame.distance <= b.risk_distance and frame.driver_speed >= frame.officer_speed + b.risk_relative_speed then
                action = "take_risks" -- abstract request only, no driving tactics
            else action = "drive_off" end
        elseif state == "vehicle_bailing" then
            if now >= deadline then enter("vehicle_slowing", "slow_down", now)
            else action = if frame.driver_speed <= b.stop_speed then "exit_vehicle" else "slow_to_exit" end
        elseif state == "vehicle_slowing" then
            if frame.driver_speed <= b.stop_speed then enter("vehicle_stopped", "surrender", now)
            elseif now >= deadline then
                if frame.visible then enter("vehicle_stopped", "stop", now)
                else lose(frame, now, "state_timeout") end
            end
        elseif state == "vehicle_stopped" then
            if now >= deadline then surrenderTimeout(frame, now, "state_timeout")
            else action = if frame.in_vehicle and frame.driver_speed > b.stop_speed then "stop" else "surrender" end
        elseif state == "foot_running" then
            if now >= deadline then enter("foot_tiring", "tire", now) end
        elseif state == "foot_tiring" then
            if now >= deadline then
                if plan.hide and not frame.visible then enter("foot_hiding", "hide", now)
                else enter("foot_giving_up", "surrender", now) end
            end
        elseif state == "foot_hiding" then
            if frame.visible then enter("foot_giving_up", "surrender", now)
            elseif now >= deadline then lose(frame, now, "state_timeout") end
        elseif state == "foot_giving_up" then
            if now >= deadline then surrenderTimeout(frame, now, "state_timeout") end
        end
        return case.status(), nil
    end

    function case.close(reason: string): (Snapshot, string?)
        if TERMINAL[state] then return case.status(), nil end
        if not CLOSE_REASONS[reason] then return case.status(), "unknown_close_reason" end
        local now = time()
        if now == nil then return case.status(), "invalid_clock" end
        finish(reason, now, nil)
        return case.status(), nil
    end

    function case.findings(): { Finding }
        local out: { Finding } = {}
        for _, finding in ipairs(found) do table.insert(out, table.clone(finding)) end
        return out
    end

    local function value(v: any): string?
        -- Never cut a multibyte label or leak an unresolved placeholder.
        if type(v) ~= "string" or #v == 0 or #v > 48 or string.find(v, "[{}%c]") or not string.find(v, "%S") then
            return nil
        end
        return v
    end

    function case.line(speaker: string, situation: string, values: Values?): (Content.Line?, string?)
        if type(speaker) ~= "string" or #speaker > 16 or type(situation) ~= "string" or #situation > 24 then return nil, "unknown_line_group" end
        local key = speaker .. ":" .. situation
        local variants, n = model.lines[key], cursors[key]
        if variants == nil or n == nil then return nil, "unknown_line_group" end
        local supplied: any = if type(values) == "table" then values else {}
        -- Skip any incomplete template. Validation guarantees two complete
        -- alternatives per radio group, even with no usable values.
        for offset = 0, #variants - 1 do
            local index = (n + offset - 1) % #variants + 1
            if index ~= lastLines[key] then
                local picked = variants[index]
                local usable = true
                local filled = string.gsub(picked.text_en, "{([^{}]+)}", function(token: string): string
                    local replacement = value(supplied[token])
                    if replacement == nil then usable = false; return "" end
                    return replacement
                end)
                if usable and #filled <= 160 then
                    local out = table.clone(picked)
                    out.text_en = filled
                    cursors[key] = index % #variants + 1
                    lastLines[key] = index
                    return out, nil
                end
            end
        end
        return nil, "no_eligible_line"
    end

    function case.summary(): string
        -- All tokens are bounded enums or numbers; no raw input, hidden intent or handles.
        local parts: { string } = {"p1"}
        if incidentMode ~= nil and incidentMoment ~= nil then
            table.insert(parts, "moment=" .. incidentMoment)
            table.insert(parts, "mode=" .. incidentMode)
        end
        if incidentMode ~= nil and incidentOutcome ~= nil then table.insert(parts, "end=" .. incidentOutcome) end
        if foundIds[model.vehicle_offense] then table.insert(parts, "+fleeing") end
        if foundIds[model.obstruction_offense] then table.insert(parts, "+resist_nonviolent") end
        local begin = chaseStart
        if begin ~= nil then
            table.insert(parts, "s=" .. tostring(math.floor(math.clamp(lastClock - begin, 0, model.max_chase))))
        end
        return table.concat(parts, "|")
    end

    return case
end

function Pursuit.new(clock: Clock, random: Intent.Random, data: any, offenses: any, personalities: any): (Engine?, string?)
    if type(clock) ~= "function" or type(random) ~= "function" then return nil, "clock/random required" end
    local model, err = Content.load(data, offenses, personalities)
    if model == nil then return nil, err end
    local validated: Content.Model = model
    local engine = {}
    function engine.begin(personality: string, facts: Intent.Facts): (Case?, string?)
        local ok, now = pcall(clock)
        if not ok or not finite(now, 1e12) then return nil, "invalid_clock" end
        local generated, plan = pcall(Intent.generate, validated, personality, facts, random)
        if not generated then return nil, tostring(plan) end
        return makeCase(validated, plan, clock, now), nil
    end
    return engine, nil
end

return Pursuit
