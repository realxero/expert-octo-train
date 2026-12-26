--!strict
-- The talk at the window: the game's own list menu, and what each row does. One talk at a time.
local Types = require("lfr/core/types")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Schema = require("lfr/records/schema")
local Lines = require("lfr/stop/lines")
local Person = require("lfr/stop/person")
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
    reason: string?, -- the offense you stopped them for, where there was one
    chosen: string?, -- the reason when it is known only because you picked it
    found: { string }, -- the offenses you know of
    met: boolean, -- you have talked
    papers: boolean, -- you have seen them
    warned: boolean,
    warned_for: string?, -- the offense the warning was about, nil for a general one
    cited: { { id: string, fine: number } },
    charges: { string }, -- the offenses they were booked for
    said: number, -- how often you spoke, and how often of these in the friendly tone
    friendly: number,
    again: string?, -- "good" or "bad": they remember you
    before: { stops: number, warnings: number, citations: number, arrests: number }?, -- what the records have on them
    on_meet: (() -> ())?, -- before the first word
    on_act: (() -> ())?, -- after a warning or a citation
    on_arrest: (({ string }) -> ())?, -- you arrest them for these offenses. The talk is over by then
}

local tone = 1
local case: Case? = nil
local finish: (() -> ())? = nil
local open = false -- our list is on the screen
local wait: number? = nil -- until it comes back
local page = "main"
local at = 1 -- the row to stand on

function Talk.new_case(person: Types.Person, seen: { string }): Case
    return { person = person, reason = seen[1], chosen = nil, found = table.clone(seen), met = false, papers = false, warned = false,
        warned_for = nil, cited = {}, charges = {}, said = 0, friendly = 0, again = nil, before = nil, on_meet = nil, on_act = nil,
        on_arrest = nil }
end

local function learn(c: Case, ids: { string })
    for _, id in ids do
        if table.find(c.found, id) == nil then
            table.insert(c.found, id)
        end
    end
end

-- about: the name of an offense, else the first one you know of. At the start only the reason for the stop counts: what
-- you see at the window you did not know before.
local function say(c: Case, stage: string, about: string?)
    local first = Person.offense((if stage == "approach" then c.reason else c.found[1]) or "")
    local offense = about or (if first ~= nil then first.name else nil)
    local again = if stage == "repeat_encounter" then c.again else nil
    local officer = Lines.pick("officer", stage, { tone = TONES[tone], offense = offense, again = again }, math.random)
    local driver = Lines.pick("driver", stage, { personality = c.person.personality, offense = offense, again = again }, math.random)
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
        Events.emit("speech", { title = if c.papers then c.person.name else t("talk.title"), body = table.concat(parts, "\n") })
    end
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
    Log.info("stop: the reason is " .. id)
end

local function citable(c: Case): { Types.Offense }
    local list = {}
    for _, id in c.found do
        local offense = Person.offense(id)
        if offense ~= nil and offense.citation and not is_cited(c, id) and #list < MAX_ROWS - 1 then
            table.insert(list, offense)
        end
    end
    return list
end

-- What you can arrest them for. The records keep only so many things for one stop.
local function chargeable(c: Case): { Types.Offense }
    local room = Schema.MAX_ACTIONS - #c.cited - (if c.warned_for ~= nil then 1 else 0)
    local list = {}
    for _, id in c.found do
        local offense = Person.offense(id)
        if offense ~= nil and offense.arrest and not is_cited(c, id) and #list < room then
            table.insert(list, offense)
        end
    end
    return list
end

local function arrest(c: Case, offenses: { Types.Offense })
    local ids = {}
    for _, offense in offenses do
        table.insert(ids, offense.id)
    end
    say(c, "arrest", offenses[1].name)
    Talk.close()
    if c.on_arrest ~= nil then
        c.on_arrest(ids)
    end
end

local function ask_papers(c: Case)
    say(c, "id_request")
    c.papers = true
    local p = c.person
    notice("talk.papers", { name = p.name, age = p.age, license = t(p.license), registration = t(p.registration),
        insurance = t(p.insurance) })
    if c.before ~= nil then
        notice("talk.before", c.before)
    end
    learn(c, p.papers)
    for _, id in p.papers do
        local offense = Person.offense(id)
        if offense ~= nil and offense.arrest then
            notice("talk.can_arrest", { offense = offense.name })
            break
        end
    end
end

local function cite(c: Case, offense: Types.Offense)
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
    return {
        { text = t("talk.row.papers"), enabled = not c.papers, act = ask_papers },
        { text = t("talk.row.question"), enabled = true, act = function(x: Case) say(x, "questioning") end },
        { text = if reason ~= nil then t("talk.row.reason", { offense = reason.name }) else t("talk.row.reason.none"), enabled = true,
            act = function() page, at = "reason", 1 end },
        { text = t("talk.row.warning"), enabled = not c.warned, act = function(x: Case)
            local about = Person.offense(x.found[1] or "")
            x.warned = true
            x.warned_for = if about ~= nil and about.warning then about.id else nil
            say(x, "warning")
            if x.on_act ~= nil then
                x.on_act()
            end
        end },
        { text = t("talk.row.citation"), enabled = #citable(c) > 0, act = function() page, at = "citation", 1 end },
        { text = t("talk.row.arrest"), enabled = c.on_arrest ~= nil and #chargeable(c) > 0,
            act = function() page, at = "arrest", 1 end },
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
    if #list > 1 then
        table.insert(rows, { text = t("talk.row.arrest.all"), enabled = true, act = function(x: Case) arrest(x, list) end })
    end
    for _, offense in list do
        table.insert(rows, { text = offense.name, enabled = true, act = function(x: Case) arrest(x, { offense }) end })
    end
    table.insert(rows, { text = t("talk.row.back"), enabled = true, act = function() page, at = "main", 1 end })
    return rows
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
        elseif page == "reason" then reason_rows(c) else main_rows(c)
    local list: { any } = {}
    for i, row in rows do
        list[i] = { text = row.text, enabled = row.enabled }
    end
    local function picked(i: number)
        open = false
        local row = rows[i]
        if case == c and row ~= nil then
            wait, at = AGAIN_S, i
            row.act(c)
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

-- done: called once when you let the driver go. False when the game did not open the list.
function Talk.start(c: Case, done: () -> ()): boolean
    case, finish, page, at, wait = c, done, "main", 1, nil
    learn(c, c.person.visible)
    if not show(c) then
        Talk.close()
        return false
    end
    if not c.met then
        c.met = true
        if c.on_meet ~= nil then
            c.on_meet()
        end
        say(c, if c.again ~= nil then "repeat_encounter" else "approach")
        local names = {}
        for _, id in c.person.visible do
            local offense = Person.offense(id)
            if offense ~= nil then
                table.insert(names, offense.name)
            end
        end
        if #names > 0 then
            notice("talk.seen", { offenses = table.concat(names, ", ") })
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
    if c == nil or wait == nil then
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
