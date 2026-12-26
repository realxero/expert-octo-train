--!strict
-- Per-contact evidence. No game calls, storage or convictions. The host owns the
-- stop and establishes actual scope/authority; these are fictional gameplay rules.
local Content = require("lfr/evidence/content")
local Facts = require("lfr/evidence/facts")
local Evidence = {}

export type Authority = {
    lawful_contact: boolean?, protective_frisk: boolean?, person_probable_cause: boolean?, vehicle_probable_cause: boolean?,
    lawful_arrest: boolean?, vehicle_incident_to_arrest: boolean?, plain_view_access: boolean?, plain_view_incriminating: boolean?,
}
export type Permission = { allowed: boolean, reason: string, scope: string }
export type ItemView = {
    slot: string, label: string, location: string, check: string, source: string, improper: boolean, reason: string,
}
export type ClueView = { id: string, label: string }
export type Observation = { clues: { ClueView }, items: { ItemView } }
export type TestResult = { id: string, status: string, result: string?, bac: number?, over_limit: boolean? }
export type Finding = { offense_id: string, evidence: string, source: string, improper: boolean, conviction: boolean }
export type SearchResult = { permission: Permission, items: { ItemView }, improper: boolean, already_done: boolean }
export type ConsentResult = { target: string, status: string, permission: Permission }
export type Inspection = { slot: string, check: string, detail: string, offense_id: string?, improper: boolean, source: string }
export type Case = {
    observe: (boolean) -> (Observation?, string?),
    permission: (string, Authority, string?) -> Permission,
    askConsent: (string, Authority) -> (ConsentResult?, string?),
    revokeConsent: (string) -> (boolean, string?),
    test: (string) -> (TestResult?, string?),
    search: (string, Authority, string?) -> (SearchResult?, string?),
    inspect: (string, boolean) -> (Inspection?, string?),
    findings: () -> { Finding },
    line: (string) -> (Content.Line?, string?),
    summary: () -> string,
    close: () -> (string, string?),
}
export type Engine = { begin: (string, boolean) -> (Case?, string?) }
type Clock = () -> number

local function finite(v: any): boolean
    return type(v) == "number" and v >= 0 and v < math.huge
end

local function permit(allowed: boolean, reason: string, scope: string): Permission
    return { allowed = allowed, reason = reason, scope = scope }
end

local function makeCase(model: Content.Model, hidden: Facts.Hidden, clock: Clock, started: number, drivingObserved: boolean): Case
    local closed = false
    local observed = false
    local seenItems: { [string]: ItemView } = {}
    local visibleSlots: { [string]: boolean } = {}
    local publicByHidden: { [string]: string } = {}
    local hiddenByPublic: { [string]: string } = {}
    local badRecovery: { [string]: string } = {}
    local discoveredCount = 0
    local bySlot: { [string]: Facts.HiddenItem } = {}
    local slotOrder: { string } = {}
    for i, item in ipairs(hidden.items) do
        local slot = "item." .. tostring(i)
        bySlot[slot] = item
        table.insert(slotOrder, slot)
    end
    local consent: { [string]: string } = {}
    local tests: { [string]: TestResult } = {}
    local searches: { [string]: SearchResult } = {}
    local inspections: { [string]: Inspection } = {}
    local findings: { Finding } = {}
    local improper = false
    local case = {}

    local function addFinding(id: string, evidence: string, source: string, bad: boolean)
        table.insert(findings, { offense_id = id, evidence = evidence, source = source, improper = bad, conviction = false })
    end

    local function discover(slot: string, source: string, permission: Permission): ItemView
        local publicSlot = publicByHidden[slot]
        if publicSlot ~= nil then return table.clone(seenItems[publicSlot]) end
        discoveredCount = discoveredCount + 1
        publicSlot = "item." .. tostring(discoveredCount)
        publicByHidden[slot] = publicSlot
        hiddenByPublic[publicSlot] = slot
        local def = bySlot[slot].definition
        local view: ItemView = {
            slot = publicSlot, label = def.label, location = def.location, check = def.check,
            source = source, improper = not permission.allowed, reason = permission.reason,
        }
        seenItems[publicSlot] = view
        return table.clone(view)
    end

    -- Only call with a genuine view of the person/car. A refusal/innocent behavior is not authority.
    function case.observe(lawfulView: boolean): (Observation?, string?)
        if closed then return nil, "closed" end
        if lawfulView ~= true then return nil, "no_lawful_view" end
        observed = true
        local out: Observation = { clues = {}, items = {} }
        for _, clue in ipairs(hidden.clues) do table.insert(out.clues, { id = clue.id, label = clue.label }) end
        for _, slot in ipairs(slotOrder) do
            local item = bySlot[slot]
            if item.visible then
                local view = discover(slot, "observation", permit(true, "plain_view", item.definition.location))
                visibleSlots[view.slot] = true
                table.insert(out.items, view)
            end
        end
        return out, nil
    end

    function case.permission(action: string, auth: Authority, slot: string?): Permission
        local scope = ""
        if action == "consent_person" or action == "pat_down" or action == "search_person" then scope = "person"
        elseif action == "consent_vehicle" or action == "search_vehicle" then scope = "vehicle"
        elseif action == "plain_view" then scope = "visible_item"
        else return permit(false, "unknown_action", scope) end
        if closed then return permit(false, "closed", scope) end
        if type(auth) ~= "table" or auth.lawful_contact ~= true then return permit(false, "no_lawful_contact", scope) end
        if action == "consent_person" or action == "consent_vehicle" then
            return permit(true, "request_only", scope)
        end
        if action == "plain_view" then
            if slot ~= nil and visibleSlots[slot] and auth.plain_view_access == true and auth.plain_view_incriminating == true then
                return permit(true, "plain_view", scope)
            end
            return permit(false, "no_plain_view_authority", scope)
        end
        if consent[scope] == "granted" then return permit(true, "consent", scope) end
        if auth.lawful_arrest == true and (scope == "person" or auth.vehicle_incident_to_arrest == true) then
            return permit(true, "after_arrest", scope)
        end
        if (scope == "person" and auth.person_probable_cause == true)
            or (scope == "vehicle" and auth.vehicle_probable_cause == true) then
            return permit(true, "probable_cause", scope)
        end
        if action == "pat_down" and auth.protective_frisk == true then return permit(true, "safety_concern", scope) end
        return permit(false, "no_authority", scope)
    end

    function case.askConsent(target: string, auth: Authority): (ConsentResult?, string?)
        if target ~= "person" and target ~= "vehicle" then return nil, "unknown_target" end
        local permission = case.permission("consent_" .. target, auth, nil)
        if not permission.allowed then return nil, permission.reason end
        if consent[target] == nil then
            if hidden.consent[target] then consent[target] = "granted" else consent[target] = "refused" end
        end
        return { target = target :: string, status = consent[target], permission = permission }, nil
    end

    function case.revokeConsent(target: string): (boolean, string?)
        if closed then return false, "closed" end
        if consent[target] ~= "granted" then return false, "no_granted_consent" end
        consent[target] = "withdrawn"
        return true, nil
    end

    function case.test(testId: string): (TestResult?, string?)
        if closed then return nil, "closed" end
        if hidden.refused[testId] == nil then return nil, "unknown_test" end
        local prior = tests[testId]
        if prior ~= nil then return table.clone(prior), nil end
        local result: TestResult = { id = testId, status = "completed" }
        if hidden.refused[testId] then
            result.status = "refused"
        elseif testId == "breath" then
            result.bac = hidden.bac
            result.over_limit = hidden.bac >= 0.08
            if result.over_limit and drivingObserved then
                addFinding(model.dui_offense_id, string.format("Breath BAC %.3f; driving observed by host.", hidden.bac), "breath", false)
            end
        elseif hidden.failed[testId] then
            result.result = "clues_present"
        else
            result.result = "no_clues"
        end
        tests[testId] = result
        return table.clone(result), nil
    end

    local function copySearch(result: SearchResult, repeated: boolean): SearchResult
        local items: { ItemView } = {}
        for _, view in ipairs(result.items) do table.insert(items, table.clone(view)) end
        return { permission = table.clone(result.permission), items = items, improper = result.improper, already_done = repeated }
    end

    -- A deliberate improper search is allowed, never silently upgraded on retry.
    -- Plain view is limited to a previously observed slot, not a general search.
    function case.search(action: string, auth: Authority, slot: string?): (SearchResult?, string?)
        if closed then return nil, "closed" end
        if action ~= "pat_down" and action ~= "search_person" and action ~= "search_vehicle" and action ~= "plain_view" then
            return nil, "unknown_search"
        end
        local key = action
        if action == "plain_view" then
            if slot == nil or not visibleSlots[slot] then return nil, "not_in_view" end
            key = action .. ":" .. slot
        end
        local prior = searches[key]
        if prior ~= nil then return copySearch(prior, true), nil end
        local permission = case.permission(action, auth, slot)
        local result: SearchResult = { permission = permission, items = {}, improper = not permission.allowed, already_done = false }
        if result.improper then improper = true end
        for _, itemSlot in ipairs(slotOrder) do
            local def = bySlot[itemSlot].definition
            local matches = (action == "pat_down" and def.location == "person" and def.friskable)
                or (action == "search_person" and def.location == "person")
                or (action == "search_vehicle" and def.location == "vehicle")
                or (action == "plain_view" and slot ~= nil and itemSlot == hiddenByPublic[slot])
            if matches then
                local view = discover(itemSlot, action, permission)
                if result.improper and badRecovery[view.slot] == nil then badRecovery[view.slot] = action end
                table.insert(result.items, view)
            end
        end
        searches[key] = result
        return copySearch(result, false), nil
    end

    -- The host must complete the relevant independent check (identity, substance,
    -- ownership, eligibility, exceptions, etc.). Merely finding an object is not
    -- proof. Until then the view never exposes its hidden offense/category.
    function case.inspect(slot: string, contextConfirmed: boolean): (Inspection?, string?)
        if closed then return nil, "closed" end
        local view = seenItems[slot]
        if view == nil then return nil, "not_found" end
        local def = bySlot[hiddenByPublic[slot]].definition
        if def.check == "none" then return nil, "no_check" end
        if contextConfirmed ~= true then return nil, "check_not_confirmed" end
        local prior = inspections[slot]
        if prior ~= nil then return table.clone(prior), nil end
        local source = view.source .. ":" .. slot
        local badSource = badRecovery[slot]
        if badSource ~= nil and badSource ~= view.source then source = source .. "/" .. badSource end
        local result: Inspection = {
            slot = slot, check = def.check, detail = def.verification, source = source,
            offense_id = def.offense_id, improper = view.improper or badSource ~= nil,
        }
        if def.offense_id ~= nil then
            addFinding(def.offense_id, def.verification, result.source, result.improper)
        end
        inspections[slot] = result
        return table.clone(result), nil
    end

    function case.findings(): { Finding }
        local out: { Finding } = {}
        for _, finding in ipairs(findings) do table.insert(out, table.clone(finding)) end
        return out
    end

    -- This stable line selection does not consume RNG or change evidence.
    function case.line(situation: string): (Content.Line?, string?)
        local variants = model.lines[situation]
        local n = hidden.line_variant[situation]
        if variants == nil or n == nil then return nil, "unknown_situation" end
        return table.clone(variants[n]), nil
    end

    function case.summary(): string
        -- Bounded, ASCII, versioned, no unseen item IDs, no character names.
        local parts: { string } = { "e1" }
        if observed then
            table.insert(parts, "clues=" .. tostring(#hidden.clues))
            local count = 0
            for _ in pairs(visibleSlots) do count = count + 1 end
            table.insert(parts, "view=" .. tostring(count))
        end
        for _, target in ipairs({ "person", "vehicle" }) do
            local answer = consent[target]
            if answer ~= nil then table.insert(parts, "c" .. string.sub(target, 1, 1) .. "=" .. string.sub(answer, 1, 1)) end
        end
        for _, id in ipairs({ "eye", "walk_turn", "one_leg", "breath" }) do
            local result = tests[id]
            if result ~= nil then
                local value = "r"
                if result.status == "completed" then
                    if result.bac ~= nil then value = string.format("%.3f", result.bac)
                    elseif result.result == "clues_present" then value = "c"
                    else value = "n" end
                end
                local short = string.sub(id, 1, 1)
                table.insert(parts, short .. "=" .. value)
            end
        end
        for _, action in ipairs({ "pat_down", "search_person", "search_vehicle" }) do
            local result = searches[action]
            if result ~= nil then
                local code = "i"
                if not result.improper then
                    if result.permission.reason == "consent" then code = "c"
                    elseif result.permission.reason == "after_arrest" then code = "a"
                    elseif result.permission.reason == "probable_cause" then code = "p"
                    else code = "s" end
                end
                local key = "f"
                if action == "search_person" then key = "p" elseif action == "search_vehicle" then key = "v" end
                table.insert(parts, key .. "=" .. code .. tostring(#result.items))
            end
        end
        local visibleSearches = 0
        for key in pairs(searches) do
            if string.sub(key, 1, 11) == "plain_view:" then visibleSearches = visibleSearches + 1 end
        end
        if visibleSearches > 0 then table.insert(parts, "pv=" .. tostring(visibleSearches)) end
        if improper then table.insert(parts, "improper=1") end
        local summary = table.concat(parts, "|")
        for _, finding in ipairs(findings) do
            local token = "|+" .. string.sub(finding.offense_id, #"lfr.offense." + 1)
            if finding.improper then token = token .. "!" end
            if #summary + #token > 194 then return summary .. "|more" end
            summary = summary .. token
        end
        return summary
    end

    function case.close(): (string, string?)
        if closed then return case.summary(), nil end
        closed = true
        local ok, ending = pcall(clock)
        if not ok or not finite(ending) or ending < started then return case.summary(), "invalid_clock" end
        return case.summary(), nil
    end

    return case
end

function Evidence.new(clock: Clock, random: Facts.Random, data: any, offenses: any, personalities: any): (Engine?, string?)
    if type(clock) ~= "function" or type(random) ~= "function" then return nil, "clock/random required" end
    local model, err = Content.load(data, offenses, personalities)
    if model == nil then return nil, err end
    local validated: Content.Model = model
    local engine = {}
    function engine.begin(personalityId: string, drivingObserved: boolean): (Case?, string?)
        local personality = validated.personalities[personalityId]
        if personality == nil then return nil, "unknown_personality" end
        if type(drivingObserved) ~= "boolean" then return nil, "driving_observed_required" end
        local okClock, started = pcall(clock)
        if not okClock or not finite(started) then return nil, "invalid_clock" end
        local ok, hidden = pcall(Facts.generate, validated, personality, random)
        if not ok then return nil, tostring(hidden) end
        return makeCase(validated, hidden, clock, started, drivingObserved), nil
    end
    return engine, nil
end

return Evidence
