--!strict
-- Sobriety tests and searches at a traffic stop: what you can do, what you are told, and what comes to light.
--
-- What a driver has had or carries, and when a search is allowed, is decided in lfr/evidence. This part only offers what is
-- allowed there: a search needs their yes, a reason you have seen yourself, or an arrest. Whatever is found is checked at once.
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Data = require("lfr/data/evidence")
local Offenses = require("lfr/data/offenses")
local Personalities = require("lfr/data/personalities")
local Evidence = require("lfr/evidence/evidence")
local Assigned = require("lfr/voice/assigned")

local t = Text.t

local Checks = {}

export type Checks = {
    case: Evidence.Case,
    binding: Assigned.Binding?,
    tests: { [string]: Evidence.TestResult }, -- those done
    asked: { [string]: string }, -- the answer for "person" and "vehicle"
    searched: { [string]: boolean },
    indicated: boolean?, -- completed exterior pass at this car only
    vehicle_items: { string }?, -- descriptions for this authorized scene only
    weapon: boolean, -- you saw one
}
-- after: when it has been acted out and the result is known
export type Row = { text: string, enabled: boolean, act: (after: () -> ()) -> () }
-- Acts a scene out, see data/scenes, then calls back. say: you say a line of that stage, see stop/lines.
export type Stage = { play: (scene: string, done: (completed: boolean) -> ()) -> (), say: (stage: string) -> () }

-- All of them next to the car: the game's scenes for them are of two people who stand.
local TESTS = {
    { id = "eye", name = "check.eye" },
    { id = "breath", name = "check.breath" },
    { id = "walk_turn", name = "check.walk_turn" },
    { id = "one_leg", name = "check.one_leg" },
}
local ASK = { { id = "person", name = "check.ask.person" }, { id = "vehicle", name = "check.ask.vehicle" } }
local REASONS: { [string]: string } = {
    consent = "check.agreed", probable_cause = "check.reason", safety_concern = "check.weapon",
}

Checks.random = math.random :: () -> number -- the tests put theirs here

local engine: Evidence.Engine? = nil

-- Reads the content. Without it the stop goes on, only without tests and searches.
function Checks.start()
    local made, err = Evidence.new(function() return vise.time.now() end, function() return Checks.random() end, Data, Offenses,
        Personalities)
    engine = made
    if made == nil then
        Log.info("checks: no tests and searches: " .. tostring(err))
    end
end

-- Draws what there is to find on a driver and in the car. nil: no tests and searches with this one.
-- A staged traffic incident can choose its starting profile. The same
-- clue, refusal, testing and evidence rules still decide what is provable.
function Checks.new(personality: string, profile: string?): Checks?
    local e = engine
    if e == nil then
        return nil
    end
    local case, err = e.begin(personality, true, profile) -- you saw them drive
    if case == nil then
        Log.info("checks: none for this driver: " .. tostring(err))
        return nil
    end
    return { case = case, tests = {}, asked = {}, searched = {}, weapon = false }
end

-- What you notice at the window: signs on the driver, and things in the car.
function Checks.look(k: Checks): ({ string }, { string })
    local signs: { string }, things: { string } = {}, {}
    local seen = k.case.observe(true)
    if seen ~= nil then
        for _, clue in seen.clues do
            table.insert(signs, clue.label)
        end
        for _, item in seen.items do
            table.insert(things, item.label)
            if item.opened_alcohol then
                k.case.inspect(item.slot, true) -- plain to see
            end
            k.weapon = k.weapon or item.check == "carry"
        end
    end
    return signs, things
end

-- The offenses that have come to light so far.
function Checks.found(k: Checks): { string }
    local ids: { string } = {}
    for _, finding in k.case.findings() do
        if not finding.improper and table.find(ids, finding.offense_id) == nil then
            table.insert(ids, finding.offense_id)
        end
    end
    return ids
end

-- For the court: the same with how each was found.
function Checks.findings(k: Checks): { Evidence.Finding }
    return k.case.findings()
end

-- You searched without a right to, whatever came of it.
function Checks.improper(k: Checks): boolean
    return string.find(k.case.summary(), "|improper=1", 1, true) ~= nil
end

-- For stop/chase alone: what makes them more likely to run.
function Checks.risk(k: Checks): { impaired: boolean, illegal_item: boolean }
    return k.case.risk()
end

-- For the log. Nothing in it that you have not found.
function Checks.summary(k: Checks): string
    return k.case.summary()
end

local function speak(k: Checks, title: string, officer: string, driver: string)
    local you = k.case.line(officer)
    local they = k.case.line(driver)
    if you ~= nil and they ~= nil then
        -- Only two completed, uneventful search replies express thanks.
        -- A question about the result, agreement or refusal stays verbatim.
        local thanks = driver == "nothing_driver" and (they.id == "lfr.evidence.line.nothing_driver.01"
            or they.id == "lfr.evidence.line.nothing_driver.03")
        Events.emit("speech", { title = title, binding = k.binding, reply = if thanks then "thanks" else nil,
            body = t("talk.you", { line = you.text_en }) .. "\n" .. t("talk.driver", { line = they.text_en }) })
    end
end

local function tell(topic: string, id: string, values: { [string]: any })
    Events.emit("notice", { topic = topic, id = id, values = values, slow = true })
end

local function outcome(r: Evidence.TestResult): string
    if r.status == "refused" then
        return t("check.refused")
    elseif r.bac ~= nil then
        return string.format("%.3f", r.bac)
    end
    return t(if r.result == "clues_present" then "check.signs" else "check.no_signs")
end

local function test(k: Checks, id: string, name: string, title: string, stage: Stage, after: () -> ())
    local function result(r: Evidence.TestResult?)
        if r ~= nil then
            k.tests[id] = r
            tell("check." .. id, if r.bac ~= nil then "check.breath.told" else "check.told", { what = t(name), state = outcome(r) })
        end
        after()
    end
    -- Only a refusal is an immediate answer. A preview picks the eye
    -- movement without recording clues or a breath reading.
    local scene = k.case.testScene(id)
    if scene == nil then
        local r = k.case.test(id)
        if r ~= nil then speak(k, title, id, "test_refuse") end
        result(r)
        return
    end
    speak(k, title, id, id .. "_driver")
    stage.play(scene, function(completed: boolean)
        if completed then
            result((k.case.test(id)))
        else
            tell("check." .. id, "check.interrupted", { what = t(name) })
            after()
        end
    end)
end

local function ask(k: Checks, target: string, title: string)
    local r = k.case.askConsent(target, { lawful_contact = true })
    if r ~= nil then
        k.asked[target] = r.status
        speak(k, title, "consent_" .. target, if r.status == "granted" then "consent_agree" else "consent_refuse")
    end
end

local function authority(k: Checks, arrested: boolean): Evidence.Authority
    return { lawful_contact = true, protective_frisk = k.weapon, lawful_arrest = arrested, vehicle_probable_cause = k.indicated == true }
end

local function finds(k: Checks, r: Evidence.SearchResult, title: string)
    local names: { string }, innocent: { string }, offenses: { string } = {}, {}, {}
    for _, item in r.items do
        table.insert(names, item.label)
        local checked = if item.check ~= "none" then k.case.inspect(item.slot, true) else nil
        if checked ~= nil then
            table.insert(if checked.offense_id ~= nil then offenses else innocent, t("check.item", { item = item.label, detail = checked.detail }))
        end
    end
    local odd = #innocent + #offenses > 0
    speak(k, title, if odd then "found" else "nothing", if odd then "found_driver" else "nothing_driver")
    if #names > 0 then
        tell("check.list", "check.list", { items = table.concat(names, ", ") })
    end
    table.move(offenses, 1, #offenses, #innocent + 1, innocent) -- what matters last: the oldest message goes first when there are many
    for i, line in innocent do
        tell("check.item." .. i, "check.line", { line = line })
    end
end

-- What is there is told after the search was acted out.
local function search(k: Checks, action: string, title: string, arrested: boolean, stage: Stage, after: () -> ())
    local may = authority(k, arrested)
    if k.searched[action] or not k.case.permission(action, may).allowed then
        after()
        return
    end
    local scene = if arrested then "prisoner" elseif action == "search_vehicle" then "vehicle" else "person"
    stage.say(if arrested then "search_prisoner" elseif action == "search_vehicle" then "search_vehicle" else "search_person")
    if action == "search_vehicle" then k.vehicle_items = k.case.vehicleProps(may) end
    stage.play(scene, function(completed: boolean)
        k.vehicle_items = nil
        -- Only a completed, still authorized search recovers the items.
        local current = authority(k, arrested)
        if not completed or not k.case.permission(action, current).allowed then
            local label = if action == "search_vehicle" then "check.vehicle" elseif action == "pat_down" then "check.frisk"
                else "check.person"
            tell("check." .. action, "check.interrupted", { what = t(label) })
        else
            local r = k.case.search(action, current)
            if r ~= nil then
                k.searched[action] = true
                finds(k, r, title)
            end
        end
        after()
    end)
end

-- Once they are in cuffs: that alone allows it.
function Checks.can_search_prisoner(k: Checks): boolean
    return not k.searched.search_person
end

function Checks.search_prisoner(k: Checks, title: string, stage: Stage, after: () -> ())
    search(k, "search_person", title, true, stage, after)
end

local function row(what: string, state: string?, enabled: boolean, act: (() -> ()) -> ()): Row
    return { text = if state ~= nil then t("check.row", { what = t(what), state = state }) else t(what), enabled = enabled, act = act }
end

-- out: the driver stands next to the car
local function search_row(k: Checks, action: string, name: string, out: boolean, title: string, stage: Stage): Row
    local may = k.case.permission(action, authority(k, false))
    local open = out and may.allowed and not k.searched[action]
    local state = if k.searched[action] then "check.done"
        elseif not may.allowed then "check.no_reason"
        elseif not out then "check.out_first"
        elseif action == "search_vehicle" and may.reason == "probable_cause" and k.indicated then "check.indication"
        else REASONS[may.reason]
    return row(name, if state ~= nil then t(state) else nil, open, function(after: () -> ()) search(k, action, title, false, stage, after) end)
end

-- The page in the list at the window. title: who speaks. step_out: tells the driver to get out, nil when they cannot be told.
function Checks.rows(k: Checks, out: boolean, title: string, stage: Stage, step_out: (() -> ())?): { Row }
    local rows: { Row } = {
        row("check.step_out", if out then t("check.done") else nil, not out and step_out ~= nil, function()
            if step_out ~= nil then
                step_out()
            end
        end),
    }
    for _, x in TESTS do
        local r = k.tests[x.id]
        local state = if r ~= nil then outcome(r) elseif not out then t("check.out_first") else nil
        table.insert(rows, row(x.name, state, r == nil and out, function(after: () -> ()) test(k, x.id, x.name, title, stage, after) end))
    end
    for _, x in ASK do
        local answer = k.asked[x.id]
        table.insert(rows, row(x.name, if answer ~= nil then t(if answer == "granted" then "check.agreed" else "check.refused") else nil,
            answer == nil, function(after: () -> ())
                ask(k, x.id, title)
                after()
            end))
    end
    local full = k.searched.search_person or k.case.permission("search_person", authority(k, false)).allowed
    local frisk = not full and k.weapon
    table.insert(rows, if frisk then search_row(k, "pat_down", "check.frisk", out, title, stage)
        else search_row(k, "search_person", "check.person", out, title, stage))
    table.insert(rows, search_row(k, "search_vehicle", "check.vehicle", out, title, stage))
    return rows
end

return Checks
