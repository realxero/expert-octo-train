--!strict
-- The talk with the people at a callout: the game's own list, and what each row does. One talk at a time.
-- What is true was drawn when you took the call. You find out by hearing everybody; only then can you act on it.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Plans = require("lfr/data/fieldwork")
local Content = require("lfr/callouts/content")
local Lookup = require("lfr/stop/lookup")
local Person = require("lfr/stop/person")
local Portrait = require("lfr/cad/portrait")
local Ambient = require("lfr/voice/ambient")
local Assigned = require("lfr/voice/assigned")
local GameUI = require("game_ui")

local t = Text.t

local Interview = {}

local AGAIN_S = 0.4 -- before the list comes back after a row was picked: the game closes it first

export type Case = {
    call: Content.Callout,
    scene: Content.Scene,
    truth: string, -- the outcome that fits what happened
    offense: string?, -- what it proves, nil = nothing
    people: { [string]: Types.Person },
    variant: number, -- both witnesses tell the same version, even if you ask again
    bindings: { [string]: Assigned.Binding },
    greeted: { [string]: boolean }, -- only the first successful contact with this person
    opened: { [string]: boolean },
    heard: { [string]: boolean }, -- complete statements, including any follow-up
    shown: { [string]: boolean }, -- whose license you have seen
}
-- What you decide: "cite" or "clear".
type Done = (string) -> ()

local case: Case? = nil
local slot = ""
local speaker: string? = nil
local done: Done? = nil
local open = false
local generation = 0 -- one callback per live list, never one from the last person
local present: (() -> boolean)? = nil
local wait: number? = nil
local at = 1

local shared = State.now.call

local function cited_offense(o: Content.Outcome): string?
    local u = o.record_updates[1]
    return if u ~= nil and u.disposition == "citation" then u.offense_ids[1] else nil
end

function Interview.new_case(call: Content.Callout, scene: Content.Scene, random: () -> number): Case
    local truth = call.outcomes[math.min(#call.outcomes, math.floor(random() * #call.outcomes) + 1)]
    local people: { [string]: Types.Person } = {}
    for _, p in call.people_involved do
        local who = Person.make(random)
        who.personality = p.personality_id
        people[p.id] = who
    end
    return { call = call, scene = scene, truth = truth.id, offense = cited_offense(truth), people = people,
        variant = random(), bindings = {}, greeted = {}, opened = {}, heard = {}, shown = {} }
end

-- The outcome for what you decided.
function Interview.outcome(c: Case, decision: string): string?
    if c.call.id == "lfr.callout.gator_queue" then
        return if decision == "clear" then c.truth else nil
    end
    for _, o in c.call.outcomes do
        if (cited_offense(o) ~= nil) == (decision == "cite") then
            return o.id
        end
    end
    return nil
end

function Interview.heard_all(c: Case): boolean
    for id in c.people do
        if not c.heard[id] then
            return false
        end
    end
    return true
end

local function title(c: Case): string
    return if c.shown[slot] then c.people[slot].name else c.scene.titles[slot]
end

-- Called after the live speaker is bound. A greeting never satisfies an
-- interview question or discloses the selected outcome.
function Interview.greet(c: Case, who: string, ped: string)
    if case ~= c or slot ~= who or not open or shared.with ~= ped or c.greeted[who] then return end
    c.greeted[who] = true
    local greetings = c.scene.greetings
    local g = if greetings then greetings[who] else nil
    if g == nil or not Ambient.enabled() then return end
    Events.emit("speech", { title = title(c), body = g.text_en, reply = g.reply, introduction = true })
end

local function detail(c: Case): Content.Question?
    local questions = c.scene.inquiry
    return if questions ~= nil then questions[slot] else nil
end

local function compare(c: Case)
    if Interview.heard_all(c) then
        Events.emit("notice", { topic = "call.summary", id = "call.summary", values = { summary = c.scene.summary[c.truth] }, slow = true })
    end
end

local function ask(c: Case)
    local q = detail(c)
    if q ~= nil and not c.opened[slot] then
        c.opened[slot] = true
        local values = { who = c.scene.titles[slot], topic = q.topic }
        shared.pending[slot] = t("call.pending_detail", values)
        Events.emit("speech", { title = title(c), binding = c.bindings[slot],
            body = t("talk.you", { line = t("call.ask") }) .. "\n" .. q.opening })
        Events.emit("notice", { topic = "call.summary", id = "call.check_detail", values = values })
        return
    end
    for _, s in c.scene.statements do
        if s.person_id == slot and s.outcome_id == c.truth and #s.text_en > 0 then
            local variant = math.min(#s.text_en, 1 + math.floor(c.variant * #s.text_en))
            local line = s.text_en[variant]
            local question = if q ~= nil then q.question else t("call.ask")
            -- Only the second confirmed-sale account ends with the clerk
            -- wishing both people a good day. Keep the entire statement.
            local goodbye = s.outcome_id == "lfr.callout.plastic_date.outcome.01" and slot == "clerk"
                and variant == 2 and not c.heard[slot] and shared.with ~= nil
            Events.emit("speech", { title = title(c), binding = c.bindings[slot],
                body = t("talk.you", { line = question }) .. "\n" .. line,
                reply = if goodbye then "bye" else nil, fragment = if goodbye then true else nil })
            if not c.heard[slot] then
                c.heard[slot] = true
                shared.pending[slot] = nil
                compare(c)
            end
            return
        end
    end
    Log.once("call.statement", "calls: no statement for " .. c.call.id .. " " .. slot)
end

local function show_license(c: Case)
    c.shown[slot] = true
    local p = c.people[slot]
    Portrait.offer(p, State.now.call.with)
    Events.emit("notice", { topic = "call.id", id = "call.id", values = { name = p.name, age = p.age,
        license = t(if p.license == "license.none" or p.license == "license.not_carried" then "paper.none" else "paper.shown") }, slow = true })
    Lookup.hold(p)
end

local function decide(decision: string)
    local fn = done
    Interview.close()
    if fn ~= nil then
        fn(decision)
    end
end

type Row = { text: string, enabled: boolean, act: (Case) -> () }

local function rows_of(c: Case): { Row }
    local q = detail(c)
    local question = if c.heard[slot] then t("call.row.repeat") elseif q ~= nil and c.opened[slot] then q.question else t("call.row.ask")
    local rows: { Row } = {
        { text = question, enabled = true, act = ask },
        { text = t("call.row.id"), enabled = not c.shown[slot], act = show_license },
    }
    if slot == c.scene.subject then
        local all = Interview.heard_all(c)
        local offense = if all and c.offense ~= nil then Person.offense(c.offense) else nil
        local plan = Plans[c.call.id]
        if c.call.id == "lfr.callout.gator_queue" then
            for i, suffix in { ".close", ".other" } do
                table.insert(rows, { text = t(plan.key .. suffix), enabled = all, act = function()
                    if c.truth == c.call.outcomes[i].id then
                        decide("clear")
                    else
                        Events.emit("notice", { topic = "call.field", id = "field.wrong", slow = true })
                    end
                end })
            end
        else
            table.insert(rows, { text = if offense ~= nil then t("call.row.cite", { offense = offense.name }) else t("call.row.cite.none"),
                enabled = offense ~= nil, act = function() decide("cite") end })
            table.insert(rows, { text = t(if plan ~= nil then plan.key .. ".close" else "call.row.clear"), enabled = all,
                act = function() decide("clear") end })
        end
    end
    if Interview.heard_all(c) then
        table.insert(rows, { text = t("call.row.compare"), enabled = true, act = compare })
    end
    local label, change = Assigned.option(c.bindings[slot], speaker)
    if label and change then table.insert(rows, { text = label, enabled = true, act = function() change() end }) end
    table.insert(rows, { text = t("call.row.leave"), enabled = true, act = function() Interview.close() end })
    return rows
end

local function show(c: Case): boolean
    generation += 1
    local ticket = generation
    local rows = rows_of(c)
    local list: { any } = {}
    for i, row in rows do
        list[i] = { text = row.text, enabled = row.enabled }
    end
    local function picked(i: number)
        if not open or case ~= c or ticket ~= generation then return end
        local row = rows[i]
        if row == nil or not row.enabled then return end
        open = false
        local here = present
        if here == nil or not here() then
            Interview.close()
            return
        end
        wait, at = AGAIN_S, i
        row.act(c)
    end
    local function back()
        if not open or case ~= c or ticket ~= generation then return end
        open = false
        Interview.close()
    end
    local ok, err = GameUI.menu(list, { highlight = math.min(at, #rows), on_select = picked, on_cancel = back })
    open = ok == true
    if not open then
        Log.once("call.menu", "calls: the game did not open the list: " .. tostring(err))
    end
    return open
end

function Interview.is_on(): boolean
    return case ~= nil
end

-- With whom.
function Interview.slot(): string?
    return if case ~= nil then slot else nil
end

function Interview.start(c: Case, who: string, decided: Done, here: () -> boolean, actor: string?): boolean
    if case ~= nil or c.people[who] == nil or not here() then return false end
    speaker = actor
    c.bindings[who] = c.bindings[who] or Assigned.new()
    case, slot, done, at, wait, present = c, who, decided, 1, nil, here
    if not show(c) then
        Interview.close()
        return false
    end
    shared.talking = true
    return true
end

function Interview.close()
    if open then
        open = false
        GameUI.close_menu()
    end
    case, done, wait, present, speaker = nil, nil, nil, nil, nil
    shared.talking = false
end

function Interview.tick(dt: number)
    local c = case
    if c == nil or wait == nil then
        return
    end
    wait -= dt
    if wait <= 0 then
        wait = nil
        local here = present
        if here == nil or not here() or not show(c) then
            Interview.close()
        end
    end
end

return Interview
