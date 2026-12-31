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
    slot: string, label: string, location: string, check: string, source: string, improper: boolean, reason: string, opened_alcohol: boolean,
}
export type ClueView = { id: string, label: string }
export type Observation = { clues: { ClueView }, items: { ItemView } }
export type TestResult = { id: string, status: string, result: string?, bac: number?, over_limit: boolean? }
export type Finding = { offense_id: string, evidence: string, source: string, improper: boolean, conviction: boolean }
export type SearchResult = { permission: Permission, items: { ItemView }, improper: boolean, already_done: boolean }
export type ConsentResult = { target: string, status: string, permission: Permission }
export type Inspection = { slot: string, check: string, detail: string, offense_id: string?, improper: boolean, source: string }
export type Grounds = {
    person_probable_cause: boolean, vehicle_probable_cause: boolean, dui_suspected: boolean, reasons: { string },
}
export type Case = {
    grounds: () -> Grounds,
    observe: (boolean) -> (Observation?, string?),
    permission: (string, Authority, string?) -> Permission,
    askConsent: (string, Authority) -> (ConsentResult?, string?),
    revokeConsent: (string) -> (boolean, string?),
    acceptsTest: (string) -> boolean,
    testScene: (string) -> string?,
    vehicleProps: (Authority) -> { string }?,
    test: (string) -> (TestResult?, string?),
    search: (string, Authority, string?) -> (SearchResult?, string?),
    inspect: (string, boolean) -> (Inspection?, string?),
    findings: () -> { Finding },
    line: (string) -> (Content.Line?, string?),
    summary: () -> string,
    risk: () -> { impaired: boolean, illegal_item: boolean },
    vehicle_scent: () -> boolean?,
    close: () -> (string, string?),
}
export type Engine = { begin: (string, boolean, string?) -> (Case?, string?) }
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
    local observedClues: { ClueView } = {}
    local visibleOpenAlcohol = false
    local recovered: { [string]: boolean } = {}
    local itemFindings: { [string]: Finding } = {}
    local lineCursor = table.clone(hidden.line_variant)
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
    local duiFinding: Finding? = nil
    local case = {}

    local function addFinding(id: string, evidence: string, source: string, bad: boolean): Finding
        local finding: Finding = { offense_id = id, evidence = evidence, source = source, improper = bad, conviction = false }
        table.insert(findings, finding)
        return finding
    end

    -- All grounds derive from public observations/results, never the hidden scenario.
    local function roadsideClues(): { string }
        local failed: { string } = {}
        for _, id in ipairs({ "eye", "walk_turn", "one_leg" }) do
            local result = tests[id]
            if result ~= nil and result.status == "completed" and result.result == "clues_present" then
                table.insert(failed, id)
            end
        end
        return failed
    end

    local function duiBasis(failed: { string }): (boolean, boolean)
        local breath = tests.breath
        return drivingObserved and #failed >= model.dui_min_roadside_tests and #observedClues >= model.dui_min_observed_clues,
            drivingObserved and breath ~= nil and breath.status == "completed" and breath.over_limit == true
    end

    local function refreshDui()
        local failed = roadsideClues()
        local roadside, breathHigh = duiBasis(failed)
        if not roadside and not breathHigh then return end
        local evidence: { string } = { "Driving observed by host" }
        if #observedClues > 0 then
            local labels: { string } = {}
            for _, clue in ipairs(observedClues) do table.insert(labels, clue.label) end
            table.insert(evidence, "Observed: " .. table.concat(labels, ", "))
        end
        if #failed > 0 then table.insert(evidence, "Roadside clues: " .. table.concat(failed, ", ")) end
        local breath = tests.breath
        if breath ~= nil then
            if breath.status == "completed" and breath.bac ~= nil then
                table.insert(evidence, string.format("Breath BAC %.3f (%s limit)", breath.bac, breath.over_limit and "at/above" or "below"))
            elseif breath.status == "refused" then
                table.insert(evidence, "Breath test refused (not independent grounds)")
            end
        end
        local source = if roadside then "roadside" else "breath"
        local detail = table.concat(evidence, "; ") .. "."
        local prior = duiFinding
        if prior ~= nil then
            prior.evidence = detail
            prior.source = source
        else
            duiFinding = addFinding(model.dui_offense_id, detail, source, false)
        end
    end

    function case.grounds(): Grounds
        local roadside, breathHigh = duiBasis(roadsideClues())
        local suspected = roadside or breathHigh
        local result: Grounds = {
            person_probable_cause = suspected, vehicle_probable_cause = suspected or visibleOpenAlcohol,
            dui_suspected = suspected, reasons = {},
        }
        if roadside then table.insert(result.reasons, "dui_roadside") end
        if breathHigh then table.insert(result.reasons, "dui_breath") end
        if visibleOpenAlcohol then table.insert(result.reasons, "visible_open_container") end
        for i = 1, discoveredCount do
            local slot = "item." .. tostring(i)
            local checked = inspections[slot]
            if recovered[slot] and checked ~= nil and checked.offense_id ~= nil and not checked.improper then
                result.person_probable_cause = true
                result.vehicle_probable_cause = true
                table.insert(result.reasons, "confirmed_illegal_item:" .. slot)
            end
        end
        return result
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
            source = source, improper = not permission.allowed, reason = permission.reason, opened_alcohol = def.opened_alcohol,
        }
        seenItems[publicSlot] = view
        return table.clone(view)
    end

    -- Only call with a genuine view of the person/car. A refusal/innocent behavior is not authority.
    function case.observe(lawfulView: boolean): (Observation?, string?)
        if closed then return nil, "closed" end
        if lawfulView ~= true then return nil, "no_lawful_view" end
        if not observed then
            observed = true
            for _, clue in ipairs(hidden.clues) do table.insert(observedClues, { id = clue.id, label = clue.label }) end
        end
        local out: Observation = { clues = {}, items = {} }
        for _, clue in ipairs(observedClues) do table.insert(out.clues, table.clone(clue)) end
        for _, slot in ipairs(slotOrder) do
            local item = bySlot[slot]
            if item.visible then
                local view = discover(slot, "observation", permit(true, "plain_view", item.definition.location))
                visibleSlots[view.slot] = true
                if view.opened_alcohol and not view.improper then visibleOpenAlcohol = true end
                table.insert(out.items, view)
            end
        end
        refreshDui()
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
        local grounds = case.grounds()
        if (scope == "person" and (auth.person_probable_cause == true or grounds.person_probable_cause))
            or (scope == "vehicle" and (auth.vehicle_probable_cause == true or grounds.vehicle_probable_cause)) then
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

    -- Agreeing to try is not a test result. The officer still has to
    -- observe the test. Retrying never rolls a new answer or outcome.
    function case.acceptsTest(testId: string): boolean
        return not closed and hidden.refused[testId] == false
    end

    -- Visual preparation cannot allocate a public slot, establish recovery,
    -- reveal an offense, consume a test or alter a finding.
    function case.testScene(testId: string): string?
        if not case.acceptsTest(testId) then return nil end
        return if testId == "eye" and hidden.failed[testId] then "eye_signs" else testId
    end

    function case.vehicleProps(auth: Authority): { string }?
        if not case.permission("search_vehicle", auth).allowed then return nil end
        local labels: { string } = {}
        for _, slot in slotOrder do
            local def = bySlot[slot].definition
            if def.location ~= "vehicle" then continue end
            if def.check == "carry" or def.check == "substance" or def.check == "container" then
                table.insert(labels, 1, def.label)
            else
                table.insert(labels, def.label)
            end
        end
        return labels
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
        elseif hidden.failed[testId] then
            result.result = "clues_present"
        else
            result.result = "no_clues"
        end
        tests[testId] = result
        refreshDui()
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
                -- Observation is not a recovery. The FIRST recovery fixes provenance.
                -- A later search has its own permission and cannot contaminate or launder it.
                if not recovered[view.slot] then
                    recovered[view.slot] = true
                    view.source = action
                    view.improper = result.improper
                    view.reason = permission.reason
                    seenItems[view.slot] = table.clone(view)
                    -- An inspection of a merely observed item may precede recovery.
                    -- Update its provenance once, to the actual first recovery.
                    local checked = inspections[view.slot]
                    if checked ~= nil then
                        checked.source = action .. ":" .. view.slot
                        checked.improper = view.improper
                        local finding = itemFindings[view.slot]
                        if finding ~= nil then
                            finding.source = checked.source
                            finding.improper = checked.improper
                        end
                    end
                end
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
        local result: Inspection = {
            slot = slot, check = def.check, detail = def.verification, source = source,
            offense_id = def.offense_id, improper = view.improper,
        }
        if def.offense_id ~= nil then
            itemFindings[slot] = addFinding(def.offense_id, def.verification, result.source, result.improper)
        end
        inspections[slot] = result
        return table.clone(result), nil
    end

    -- What the driver knows and you do not: only for how likely they are to run. Never show it or write it down.
    -- A completed exterior pass can indicate a scent, never a slot, quantity, or charge.
    function case.vehicle_scent(): boolean?
        if closed then return nil end
        for _, item in hidden.items do
            local def = item.definition
            if def.location == "vehicle" and def.category == "drugs" then return true end
        end
        return false
    end

    function case.risk(): { impaired: boolean, illegal_item: boolean }
        local illegal = false
        for _, item in ipairs(hidden.items) do
            local category = item.definition.category
            illegal = illegal or (item.definition.offense_id ~= nil and (category == "drugs" or category == "weapon"))
        end
        return { impaired = hidden.bac >= 0.08 or hidden.drug_impaired, illegal_item = illegal }
    end

    function case.findings(): { Finding }
        local out: { Finding } = {}
        for _, finding in ipairs(findings) do table.insert(out, table.clone(finding)) end
        return out
    end

    -- Rotate from the seeded initial choice, separately per situation, without RNG.
    function case.line(situation: string): (Content.Line?, string?)
        local variants = model.lines[situation]
        local n = lineCursor[situation]
        if variants == nil or n == nil then return nil, "unknown_situation" end
        lineCursor[situation] = n % #variants + 1
        return table.clone(variants[n]), nil
    end

    function case.summary(): string
        -- Bounded, ASCII, versioned, no unseen item IDs, no character names.
        local parts: { string } = { "e1" }
        if observed then
            table.insert(parts, "clues=" .. tostring(#observedClues))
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
    function engine.begin(personalityId: string, drivingObserved: boolean, requested: string?): (Case?, string?)
        local personality = validated.personalities[personalityId]
        if personality == nil then return nil, "unknown_personality" end
        if type(drivingObserved) ~= "boolean" then return nil, "driving_observed_required" end
        local okClock, started = pcall(clock)
        if not okClock or not finite(started) then return nil, "invalid_clock" end
        local ok, hidden = pcall(Facts.generate, validated, personality, random, requested)
        if not ok then return nil, tostring(hidden) end
        return makeCase(validated, hidden, clock, started, drivingObserved), nil
    end
    return engine, nil
end

return Evidence
