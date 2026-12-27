--!strict
-- What you can say to somebody who resists: CALM DOWN over them, and the game's own list. Whether it helps is decided in
-- lfr/pursuit.
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Pursuit = require("lfr/pursuit/pursuit")
local Prompt = require("lfr/stop/prompt")
local GameUI = require("game_ui")

local t = Text.t

local Calm = {}

local ROWS: { [string]: string } = { ask_again = "calm.ask_again", talk_down = "calm.talk_down", warn = "calm.warn", wait = "calm.wait",
    call_backup = "calm.call_backup" }
local SAY: { [string]: string } = { ask_again = "calm.say.ask_again", talk_down = "calm.say.talk_down", warn = "calm.say.warn",
    wait = "calm.say.wait" }
local open = false

-- You say it aloud. Backup you call for instead.
function Calm.say(id: string, title: string)
    local line = SAY[id]
    if line ~= nil then
        Events.emit("speech", { title = title, body = t("talk.you", { line = t(line) }) })
    elseif id == "call_backup" then
        Events.emit("backup.request")
    end
end

local function show(case: Pursuit.Case, title: string)
    local choices = case.status().choices
    local rows: { any } = {}
    for i, choice in choices do
        rows[i] = { text = t(ROWS[choice.id]), enabled = true }
    end
    if #rows == 0 then
        return
    end
    local ok, err = GameUI.menu(rows, {
        highlight = 1,
        on_select = function(i: number)
            local choice = choices[i]
            if open and choice ~= nil then
                open = false
                Calm.say(choice.id, title)
                case.choose(choice.id)
            end
        end,
        on_cancel = function() open = false end,
    })
    open = ok == true
    if not ok then
        Log.once("calm.menu", "chase: the game did not open the list: " .. tostring(err))
    end
end

function Calm.stop(p: Prompt.Prompt)
    Prompt.drop(p)
    if open then
        open = false
        GameUI.close_menu()
    end
end

-- Every tick while they resist. near: you stand next to them.
function Calm.tick(p: Prompt.Prompt, ped: string, case: Pursuit.Case, title: string, near: boolean, dt: number)
    if open or not near or #case.status().choices == 0 then
        Prompt.drop(p)
        return
    end
    Prompt.offer(p, ped, t("calm.prompt"), dt, function()
        if not open then
            Prompt.drop(p)
            show(case, title)
        end
    end)
end

return Calm
