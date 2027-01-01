--!strict
-- Single control owner for a live incident. Nothing here pauses the world.
-- Game callbacks record intent. Each subsequent tick supplies the still valid
-- choices, distance and actor before the caller can act on a selection.
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Text = require("lfr/core/text")
local Prompt = require("lfr/stop/prompt")
local GameUI = require("game_ui")

local Cues = {}
local t, shared = Text.t, State.now.call
local TASK: string = "incident"
export type Control = {
    prompt: Prompt.Prompt, title: string, stage: string, ticket: number, open: boolean,
    pressed: boolean, selected: string?, hint: string?,
}

function Cues.new(title: string): Control
    return { prompt = Prompt.new(), title = title, stage = "", ticket = 0, open = false, pressed = false }
end

function Cues.hide(c: Control)
    c.ticket += 1
    c.stage, c.selected, c.pressed = "", nil, false
    Prompt.drop(c.prompt)
    if c.open then
        c.open, shared.talking = false, false
        GameUI.close_menu()
    end
end

function Cues.close(c: Control)
    Cues.hide(c)
    c.hint = nil
    shared.pending[TASK] = nil
end

function Cues.tell(key: string, line: string?)
    Events.emit("notice", { topic = "armed", id = key, values = { line = line }, slow = true })
end

function Cues.hint(c: Control, id: string)
    if c.hint == id then return end
    c.hint = id
    shared.pending[TASK] = t(id)
    Cues.tell(id, nil)
end

function Cues.speak(c: Control, ped: string?, line: string, reply: string?, farewell: boolean?)
    local was = shared.with
    shared.with = ped
    -- A reaction can accompany a full caption in Game only. Other voice
    -- modes still read the full line. Officers never borrow an NPC cue.
    local cue = if ped ~= nil then reply else nil
    Events.emit("speech", { title = c.title, body = if ped == nil then t("talk.you", { line = line }) else line,
        reply = cue, fragment = if cue ~= nil then true else nil, farewell = if ped ~= nil then farewell else nil })
    shared.with = was
end

function Cues.ask(c: Control, me: string, key: string, enabled: boolean, dt: number, choices: { string }?): string?
    local stage = key .. (if choices ~= nil then table.concat(choices, "/") else "")
    if not enabled or (choices ~= nil and #choices == 0) then
        Cues.hide(c)
        return nil
    end
    if c.stage ~= stage then
        Cues.hide(c)
        c.stage = stage
    end
    if c.open then return nil end
    if c.selected ~= nil then
        local pick = c.selected
        Cues.hide(c)
        if choices ~= nil and table.find(choices, pick) then return pick end
        return nil
    end
    local ticket = c.ticket
    if not c.pressed then
        Prompt.offer(c.prompt, me, t(key), dt, function()
            if c.ticket == ticket then c.pressed = true end
        end)
        return nil
    end
    Cues.hide(c)
    if choices == nil then return key end
    if shared.talking then return nil end
    c.stage = stage
    ticket = c.ticket
    local rows: { any } = {}
    for _, name in choices do table.insert(rows, { text = t("incident.order." .. name), enabled = true }) end
    local function done(i: number?)
        if not c.open or c.ticket ~= ticket then return end
        c.open, shared.talking = false, false
        if i ~= nil then c.selected = choices[i] end
    end
    local yes = GameUI.menu(rows, { highlight = 1, on_select = function(i: number) done(i) end, on_cancel = function() done(nil) end })
    c.open, shared.talking = yes == true, yes == true
    return nil
end

return Cues
