--!strict
-- The talk at the window: the game's own list menu, and what each row does. One talk at a time.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Schema = require("lfr/records/schema")
local Checks = require("lfr/stop/checks")
local Lines = require("lfr/stop/lines")
local Assigned = require("lfr/voice/assigned")
local Person = require("lfr/stop/person")
local Portrait = require("lfr/cad/portrait")
local GameUI = require("game_ui")

local t = Text.t

local Talk = {}

local AGAIN_S = 0.4 -- before the list comes back after a row was picked: the game closes it first
local TONES = { "neutral", "friendly", "firm" } -- as the officer's lines name them
local TONE_ROWS = { "talk.row.tone.neutral", "talk.row.tone.friendly", "talk.row.tone.firm" }
local MAX_ROWS = 12
-- What you can say you stopped them for: what one sees from a patrol car. With "Back" it fills the list.
local REASONS = {
    "lfr.offense.speeding", "lfr.offense.reckless_driving", "lfr.offense.careless_driving", "lfr.offense.red_light",
    "lfr.offense.stop_sign", "lfr.offense.wrong_way", "lfr.offense.unsafe_lane_change", "lfr.offense.no_signal",
    "lfr.offense.following_close", "lfr.offense.pedestrian_yield", "lfr.offense.headlights",
}

export type Case = {
    person: Types.Person,
    voice_record: string?, -- optional local casting key for a returning driver
    binding: Assigned.Binding, -- scoped to this stop, never stored
    reason: string?, -- the offense you stopped them for, where there was one
    chosen: string?, -- the reason when it is known only because you picked it
    found: { string }, -- the offenses you know of
    met: boolean, -- you have talked
    papers: boolean, -- you have seen them
    warned: boolean,
    warned_for: string?, -- the offense the warning was about, nil for a general one
    cited: { { id: string, fine: number } },
    charges: { string }, -- the offenses they were booked for
    proof: { [string]: { string } }, -- how you know of an offense, for the court: "observation", "record", "measurement"
    check_warrant: (() -> boolean)?, -- still confirmed for this person and stop
    booked: boolean,
    said: number, -- how often you spoke, and how often of these in the friendly tone
    friendly: number,
    again: string?, -- "good" or "bad": they remember you
    before: { stops: number, warnings: number, citations: number, arrests: number }?, -- what the records have on them
    on_meet: (() -> ())?, -- before the first word
    on_act: (() -> ())?, -- after a warning or a citation
    on_arrest: (({ string }) -> ())?, -- you arrest them for these offenses. The talk is over by then
    checks: Checks.Checks?, -- the tests and searches
    out: boolean, -- the driver stands next to the car
    on_out: (() -> ())?, -- you tell them to step out. The talk is over by then
    ran: { [string]: boolean }, -- "plate", "name": what you have run by computer or radio
    resume: string?, -- the page to open the next talk on
    play: ((scene: string, done: (completed: boolean) -> ()) -> ())?, -- acts a test or a search out
    acting: boolean, -- one is being acted out: the list waits
    can_calm: (() -> boolean)?, -- they look as if they might run, see stop/chase
    on_calm: (() -> ())?,
}

local tone = 1
local case: Case? = nil
local finish: (() -> ())? = nil
local open = false -- our list is on the screen
local wait: number? = nil -- until it comes back
local page = "main"
local at = 1 -- the row to stand on

function Talk.new_case(person: Types.Person, seen: { string }): Case
    return { person = person, binding = Assigned.new(), reason = seen[1], chosen = nil, found = table.clone(seen), met = false, papers = false, warned = false,
        warned_for = nil, cited = {}, charges = {}, proof = {}, check_warrant = nil, booked = false, said = 0, friendly = 0, again = nil, before = nil, on_meet = nil, on_act = nil,
        on_arrest = nil, checks = nil, out = false, on_out = nil, ran = {}, resume = nil, play = nil, acting = false,
        can_calm = nil, on_calm = nil }
end

-- How you know of an offense. What the tests and searches find has its own, see stop/checks.
function Talk.prove(c: Case, id: string, how: string)
    local list = c.proof[id] or {}
    c.proof[id] = list
    if table.find(list, how) == nil then
        table.insert(list, how)
    end
end

local function learn(c: Case, ids: { string }, how: string)
    for _, id in ids do
        Talk.prove(c, id, how)
        if table.find(c.found, id) == nil then
            table.insert(c.found, id)
        end
    end
end

local function title(c: Case): string
    return if c.papers then c.person.name else t("talk.title")
end

-- about: the name of an offense, else the first one you know of. At the start only the reason for the stop counts: what
-- you see at the window you did not know before.
local function say(c: Case, stage: string, about: string?)
    local first = Person.offense((if stage == "approach" then c.reason else c.found[1]) or "")
    local offense = about or (if first ~= nil then first.name else nil)
    local again = if stage == "repeat_encounter" then c.again else nil
    local officer = Lines.pick("officer", stage, { tone = TONES[tone], offense = offense, again = again }, math.random)
    local driver, reply, fragment = Lines.pick("driver", stage,
        { personality = c.person.personality, offense = offense, again = again }, math.random)
    c.said += 1
    c.friendly += if TONES[tone] == "friendly" then 1 else 0
    local parts = {}
    if officer ~= nil then
        table.insert(parts, t("talk.you", { line = officer }))
    end
    if driver ~= nil then
        table.insert(parts, t("talk.driver", { line = driver }))
    end
    if #parts > 0 then
        Events.emit("speech", { title = title(c), body = table.concat(parts, "\n"),
            voice_record = c.voice_record, binding = c.binding, farewell = stage == "release",
            reply = if driver ~= nil then reply else nil, fragment = fragment })
    end
end

-- You alone say something.
local function say_only(c: Case, stage: string)
    local line = Lines.pick("officer", stage, { tone = TONES[tone] }, math.random)
    if line ~= nil then
        Events.emit("speech", { title = title(c), body = t("talk.you", { line = line }) })
    end
end

-- An order to the driver, and what they say to it: "step_out", "step_out_gun" or "hands_up".
function Talk.order(c: Case, stage: string)
    say(c, stage)
end

local function stage_for(c: Case): Checks.Stage
    return {
        play = function(scene: string, done: (completed: boolean) -> ())
            if c.play == nil then
                done(false)
                return
            end
            c.acting = true
            c.play(scene, function(completed: boolean)
                c.acting = false
                done(completed)
            end)
        end,
        say = function(stage: string) say_only(c, stage) end,
    }
end

local function notice(id: string, values: { [string]: any }?)
    Events.emit("notice", { topic = id, id = id, values = values, slow = true })
end

local function is_cited(c: Case, id: string): boolean
    for _, x in c.cited do
        if x.id == id then
            return true
        end
    end
    return false
end

-- You say why you stopped them. It comes first from now on, also for a warning. Another reason takes the place of the one
-- you picked before, unless you have already acted on that.
local function choose(c: Case, id: string)
    local old = c.chosen
    if old ~= nil and old ~= id and old ~= c.warned_for and not is_cited(c, old) then
        table.remove(c.found, table.find(c.found, old))
    end
    local i = table.find(c.found, id)
    if i ~= nil then
        table.remove(c.found, i)
    end
    c.chosen = if i == nil or old == id then id else nil
    table.insert(c.found, 1, id)
    c.reason = id
    if c.proof[id] == nil then -- saying so adds nothing to what the radar measured
        Talk.prove(c, id, "observation")
    end
    Log.info("stop: the reason is " .. id)
end

-- The records keep only so many things for one stop.
local function room(c: Case): number
    return Schema.MAX_ACTIONS - #c.cited - (if c.warned_for ~= nil then 1 else 0)
end

local function citable(c: Case): { Types.Offense }
    local list: { Types.Offense } = {}
    if room(c) <= 0 then
        return list
    end
    for _, id in c.found do
        local offense = Person.offense(id)
        if offense ~= nil and offense.citation and not is_cited(c, id) and #list < MAX_ROWS - 1 then
            table.insert(list, offense)
        end
    end
    return list
end

-- What you can arrest them for.
local function chargeable(c: Case): { Types.Offense }
    local most = room(c)
    local list = {}
    for _, id in c.found do
        local offense = Person.offense(id)
        if offense ~= nil and offense.arrest and not is_cited(c, id) and #list < most then
            table.insert(list, offense)
        end
    end
    return list
end

-- What they did in front of you. Added to these charges as far as the records take it.
function Talk.charge(c: Case, charges: { string }, ids: { string })
    learn(c, ids, "observation")
    for _, id in ids do
        local offense = Person.offense(id)
        if offense ~= nil and offense.arrest and table.find(charges, id) == nil and #charges < room(c) then
            table.insert(charges, id)
            Log.info("arrest: also for " .. id)
        end
    end
end

-- What the tests and searches brought to light. The answer: what you did not know yet.
local function learn_checks(c: Case): { Types.Offense }
    local new: { Types.Offense } = {}
    if c.checks ~= nil then
        for _, id in Checks.found(c.checks) do
            local offense = Person.offense(id)
            if offense ~= nil and table.find(c.found, id) == nil then
                table.insert(c.found, id)
                table.insert(new, offense)
            end
        end
    end
    return new
end

-- The search of somebody under arrest. What is found on them is added to the charges.
function Talk.search_prisoner(c: Case, charges: { string }, retry: () -> ())
    local k = c.checks
    if k == nil then
        return
    end
    Checks.search_prisoner(k, title(c), stage_for(c), function()
        if Checks.can_search_prisoner(k) then
            retry()
            return
        end
        for _, offense in learn_checks(c) do
            -- A test used to make the arrest can also be in the findings
            -- returned after the prisoner search. Never book it twice.
            if offense.arrest and table.find(charges, offense.id) == nil and #charges < room(c) then
                table.insert(charges, offense.id)
                Log.info("arrest: also for " .. offense.id)
                notice("arrest.added", { offense = offense.name })
            end
        end
    end)
end

function Talk.wanted(c: Case): boolean
    return c.check_warrant ~= nil and c.check_warrant()
end

local function arrest(c: Case, offenses: { Types.Offense })
    if #offenses == 0 and not Talk.wanted(c) then -- the warrant row may already be on screen
        page, at = "main", 1
        return
    end
    local ids = {}
    for _, offense in offenses do
        table.insert(ids, offense.id)
    end
    say(c, "arrest", if offenses[1] ~= nil then offenses[1].name else t("talk.warrant"))
    Talk.close()
    if c.on_arrest ~= nil then
        c.on_arrest(ids)
    end
end

-- What a check shows is worse than what the missing card showed, and takes its place.
local LESS: { [string]: string } = {
    ["lfr.offense.no_license"] = "lfr.offense.license_not_carried",
    ["lfr.offense.no_insurance_coverage"] = "lfr.offense.no_insurance_proof",
}

local function has_worse(c: Case, id: string): boolean
    for worse, less in LESS do
        if less == id and table.find(c.found, worse) ~= nil then
            return true
        end
    end
    return false
end

local function ask_papers(c: Case)
    say(c, "id_request")
    c.papers = true
    local p = c.person
    Portrait.offer(p, State.now.stop.driver)
    local no_license = p.license == "license.none" or p.license == "license.not_carried"
    local no_insurance = p.insurance == "insurance.none" or p.insurance == "insurance.no_proof"
    notice("talk.papers", { name = p.name, age = p.age, license = t(if no_license then "paper.none" else "paper.shown"),
        registration = t(p.registration), insurance = t(if no_insurance then "paper.none" else "paper.shown") })
    -- a card that is missing looks the same whether there is one at home or none at all: only a check tells
    for _, says in { if no_license then "license.not_carried" else "", p.registration, if no_insurance then "insurance.no_proof" else "" } do
        local id = Person.proves(says)
        if id ~= nil and not has_worse(c, id) then
            learn(c, { id }, "record")
        end
    end
end

-- What came back for the plate or the name, as the records say it.
function Talk.checked(c: Case, what: string, says: { string })
    c.ran[what] = true
    local new = false
    for _, s in says do
        if s == "warrant.active" and Talk.wanted(c) and not State.now.custody.on then
            notice("talk.can_arrest", { offense = t("talk.warrant") })
        end
        local id = if s == "license.not_carried" or s == "insurance.no_proof" then nil else Person.proves(s) -- on file it is in order
        local offense = Person.offense(id or "")
        if id ~= nil then
            Talk.prove(c, id, "record")
        end
        if id ~= nil and offense ~= nil and table.find(c.found, id) == nil then
            local less = LESS[id]
            local i = table.find(c.found, less or "")
            if less ~= nil and i ~= nil and less ~= c.warned_for and not is_cited(c, less) then
                table.remove(c.found, i)
            end
            table.insert(c.found, id)
            new = true
            if offense.arrest and not State.now.custody.on then
                notice("talk.can_arrest", { offense = offense.name })
            end
        end
    end
    if (new or what == "name") and case == c and open then -- refresh even when a warrant was cleared
        open = false
        GameUI.close_menu()
        wait = AGAIN_S
    end
end

local function cite(c: Case, offense: Types.Offense)
    if room(c) <= 0 or is_cited(c, offense.id) then
        return
    end
    local fine = Person.fine(offense, math.random)
    table.insert(c.cited, { id = offense.id, fine = fine })
    Log.info(string.format("stop: citation %s, %d", offense.id, fine))
    say(c, "citation", offense.name)
    if c.on_act ~= nil then
        c.on_act()
    end
    notice("talk.cited", { offense = offense.name, fine = fine })
end

type Row = { text: string, enabled: boolean, act: (Case) -> () }

local function main_rows(c: Case): { Row }
    local reason = Person.offense(c.reason or "")
    local rows: { Row } = {
        { text = t("talk.row.papers"), enabled = not c.papers, act = ask_papers },
        { text = t("talk.row.question"), enabled = true, act = function(x: Case) say(x, "questioning") end },
        { text = if reason ~= nil then t("talk.row.reason", { offense = reason.name }) else t("talk.row.reason.none"), enabled = true,
            act = function() page, at = "reason", 1 end },
        { text = t("talk.row.warning"), enabled = not c.warned and room(c) > 0, act = function(x: Case)
            if x.warned or room(x) <= 0 then
                return
            end
            local about = Person.offense(x.found[1] or "")
            x.warned = true
            x.warned_for = if about ~= nil and about.warning then about.id else nil
            say(x, "warning")
            if x.on_act ~= nil then
                x.on_act()
            end
        end },
        { text = t("talk.row.citation"), enabled = #citable(c) > 0, act = function() page, at = "citation", 1 end },
        { text = t("talk.row.checks"), enabled = c.checks ~= nil, act = function() page, at = "checks", 1 end },
        { text = t("talk.row.arrest"), enabled = c.on_arrest ~= nil and (Talk.wanted(c) or #chargeable(c) > 0),
            act = function() page, at = "arrest", 1 end },
        { text = t("talk.row.radio"), enabled = true, act = function() page, at = "radio", 1 end },
        { text = t(TONE_ROWS[tone]), enabled = true, act = function() tone = tone % #TONES + 1 end },
        { text = t("talk.row.release"), enabled = true, act = function(x: Case)
            say(x, "release")
            local done = finish
            Talk.close()
            if done ~= nil then
                (done :: () -> ())()
            end
        end },
    }
    local label, change = Assigned.option(c.binding, State.now.stop.driver)
    if label and change then
        table.insert(rows, (#rows), { text = label, enabled = true, act = function() change() end })
    end
    local calm = c.on_calm
    if calm ~= nil and c.can_calm ~= nil and c.can_calm() then
        table.insert(rows, #rows, { text = t("chase.row.calm"), enabled = true, act = function() calm() end })
    end
    return rows
end

local function citation_rows(c: Case): { Row }
    local rows: { Row } = {}
    for _, offense in citable(c) do
        table.insert(rows, { text = offense.name, enabled = true, act = function(x: Case)
            page, at = "main", 1
            cite(x, offense)
        end })
    end
    table.insert(rows, { text = t("talk.row.back"), enabled = true, act = function() page, at = "main", 1 end })
    return rows
end

local function arrest_rows(c: Case): { Row }
    local rows: { Row } = {}
    local list = chargeable(c)
    if Talk.wanted(c) then -- it is served whatever you book them for
        table.insert(rows, { text = t("talk.warrant"), enabled = true, act = function(x: Case) arrest(x, {}) end })
    end
    if #list > 1 then
        table.insert(rows, { text = t("talk.row.arrest.all"), enabled = true, act = function(x: Case) arrest(x, list) end })
    end
    for _, offense in list do
        table.insert(rows, { text = offense.name, enabled = true, act = function(x: Case) arrest(x, { offense }) end })
    end
    table.insert(rows, { text = t("talk.row.back"), enabled = true, act = function() page, at = "main", 1 end })
    return rows
end

local function step_out(c: Case)
    c.resume = "checks"
    Talk.close()
    if c.on_out ~= nil then
        c.on_out()
    end
end

local function check_rows(c: Case): { Row }
    local rows: { Row } = {}
    if c.checks ~= nil then
        for _, r in Checks.rows(c.checks, c.out, title(c), stage_for(c), if c.on_out ~= nil then function() step_out(c) end else nil) do
            table.insert(rows, { text = r.text, enabled = r.enabled, act = function(x: Case)
                r.act(function()
                    for _, offense in learn_checks(x) do
                        if offense.arrest then
                            notice("talk.can_arrest", { offense = offense.name })
                        end
                    end
                end)
            end })
        end
    end
    table.insert(rows, { text = t("talk.row.back"), enabled = true, act = function() page, at = "main", 1 end })
    return rows
end

-- Dispatch answers over the radio, see stop/lookup.
local function radio_rows(c: Case): { Row }
    local function ask(what: string): () -> ()
        return function()
            page, at = "main", 1
            Events.emit("radio.run", what)
        end
    end
    return {
        { text = t("talk.row.radio.plate"), enabled = true, act = ask("plate") },
        { text = t("talk.row.radio.name"), enabled = c.papers, act = ask("name") },
        { text = t("talk.row.back"), enabled = true, act = function() page, at = "main", 1 end },
    }
end

local function reason_rows(c: Case): { Row }
    local rows: { Row } = {}
    for _, id in REASONS do
        local offense = Person.offense(id)
        if offense ~= nil then
            table.insert(rows, { text = offense.name, enabled = not is_cited(c, id), act = function(x: Case)
                page, at = "main", 1
                choose(x, id)
            end })
        end
    end
    table.insert(rows, { text = t("talk.row.back"), enabled = true, act = function() page, at = "main", 1 end })
    return rows
end

local function show(c: Case): boolean
    local rows: { Row } = if page == "citation" then citation_rows(c) elseif page == "arrest" then arrest_rows(c)
        elseif page == "reason" then reason_rows(c) elseif page == "checks" then check_rows(c)
        elseif page == "radio" then radio_rows(c) else main_rows(c)
    local list: { any } = {}
    for i, row in rows do
        list[i] = { text = row.text, enabled = row.enabled }
    end
    local function picked(i: number)
        open = false
        local row = rows[i]
        if case == c and row ~= nil then
            wait, at = AGAIN_S, i
            if row.enabled then
                row.act(c)
            end
        end
    end
    local function back()
        open = false
        if page ~= "main" then
            page, at, wait = "main", 1, AGAIN_S
        else
            Talk.close()
        end
    end
    local ok, err = GameUI.menu(list, { highlight = math.min(at, #rows), on_select = picked, on_cancel = back })
    open = ok == true
    if not ok then
        Log.once("talk.menu", "stop: the game did not open the list: " .. tostring(err))
    end
    return open
end

function Talk.is_on(): boolean
    return case ~= nil
end

-- They are on record from now on.
function Talk.meet(c: Case)
    if not c.met then
        c.met = true
        if c.on_meet ~= nil then
            c.on_meet()
        end
    end
end

-- done: called once when you let the driver go. False when the game did not open the list.
function Talk.start(c: Case, done: () -> ()): boolean
    case, finish, page, at, wait = c, done, c.resume or "main", 1, nil
    c.resume = nil
    learn(c, c.person.visible, "observation")
    local signs: { string }, things: { string } = {}, {}
    if c.checks ~= nil then
        signs, things = Checks.look(c.checks)
        learn_checks(c)
    end
    if not show(c) then
        Talk.close()
        return false
    end
    if not c.met then
        Talk.meet(c)
        say(c, if c.again ~= nil then "repeat_encounter" else "approach")
        local names = {}
        for _, id in c.person.visible do
            local offense = Person.offense(id)
            if offense ~= nil then
                table.insert(names, offense.name)
            end
        end
        table.move(signs, 1, #signs, #names + 1, names)
        if #names > 0 then
            notice("talk.seen", { offenses = table.concat(names, ", ") })
        end
        if #things > 0 then
            notice("talk.in_car", { items = table.concat(things, ", ") })
        end
    end
    return true
end

function Talk.close()
    if open then
        open = false
        GameUI.close_menu()
    end
    case, finish, wait = nil, nil, nil
end

function Talk.tick(dt: number)
    local c = case
    if c == nil or wait == nil or c.acting then
        return
    end
    wait -= dt
    if wait <= 0 then
        wait = nil
        if not show(c) then
            Talk.close()
        end
    end
end

return Talk
