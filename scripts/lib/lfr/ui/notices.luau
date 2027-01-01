--!strict
-- Short messages in the game's small tip box (top left), one after the other and never on a loading screen.
-- Not GameUI.hint: that one is a dark panel over the lower part of the screen (seen in game, 2026-12-23).
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Store = require("lfr/core/store")
local Events = require("lfr/core/events")
local Keybinds = require("lfr/core/keybinds")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local GameUI = require("game_ui")

local t = Text.t

local Notices: Types.Module = { name = "notices" }

local SHOW_S = 5
local GAP_S = 1.5 -- before the next one may replace it
local SLOW_GAP_S = 4 -- for what takes longer to read
local MAX_WAITING = 5

type Radio = { current: boolean, expires: number }
type Tip = { topic: string, title: string, body: string, gap: number, radio: { [number]: Radio }? }
local waiting: { Tip } = {}
local gap = 0.0
local warned = false

-- A new message replaces a waiting one on the same topic, so quick on-off-on does not queue up old news.
local function discard(topic: string)
    for i = #waiting, 1, -1 do
        if waiting[i].topic == topic then
            table.remove(waiting, i)
        end
    end
end

-- The game's boxes refuse a text with a line break in it, so several lines become sentences in a row.
local function one_line(text: string): string
    local lines: { string } = {}
    for line in string.gmatch(text, "%C+") do
        table.insert(lines, line)
    end
    for i = 1, #lines - 1 do
        if string.find(lines[i], "[%.!%?:,]$") == nil then
            lines[i] ..= "."
        end
    end
    return table.concat(lines, " ")
end

-- Keep line numbers until display. One service in a radio exchange can
-- change its status while the other lines are still current.
local function readable(n: Tip): string?
    local tags = n.radio
    if tags == nil then return n.body end
    local keep: { string } = {}
    for i, part in string.split(n.body, "\n") do
        local tag = tags[i]
        if tag == nil or (tag.current and State.now.clock < tag.expires) then table.insert(keep, part) end
    end
    return if #keep > 0 then one_line(table.concat(keep, "\n")) else nil
end

local function priority(topic: string): number
    return if topic == "duty" then 3 elseif topic == "speech" then 2 else 1
end

local function show(topic: string, title: string, body: string, gap_s: number?, radio: { [number]: Radio }?)
    if topic ~= "speech" and radio == nil then discard(topic) end
    local tip: Tip = { topic = topic, title = one_line(title), body = if radio then body else one_line(body), gap = gap_s or GAP_S, radio = radio }
    if readable(tip) == nil then return end
    if #waiting >= MAX_WAITING then
        -- Under pressure retire a stale status or an ordinary tip before
        -- losing an answer. Preserve the order of the remaining messages.
        local at, rank = 1, math.huge
        for i, old in waiting do
            local r = if readable(old) == nil then 0 else priority(old.topic)
            if r < rank then at, rank = i, r end
        end
        if priority(topic) < rank then return end
        table.remove(waiting, at)
    end
    table.insert(waiting, tip)
end

function Notices.start()
    Events.on("duty.changed", function(e: any)
        if not e.on then
            discard("call.availability")
            show("duty", t("duty.off.title"), t("duty.off.body"))
        elseif e.agency ~= nil then
            show("duty", t("duty.on.title"), t("duty.on.body", { agency = e.agency.name }))
        else
            show("duty", t("duty.on.title"), t("duty.on.body_no_agency"))
        end
    end)
    Events.on("setting.changed", function(e: any)
        if e.id == "callouts" and not e.value then discard("call.availability") end
    end)
    Events.on("duty.refused", function(why: any)
        show("duty", t("duty.refused.title"), t(why))
    end)
    Events.on("notice", function(e: any)
        show(e.topic, t("mod.name"), t(e.id, e.values), if e.slow then SLOW_GAP_S else nil)
        if e.id == "duty.confirm" then
            -- The decision expires, so it must precede ordinary tips.
            local last = table.remove(waiting)
            if last ~= nil then table.insert(waiting, 1, last) end
            gap = 0
        end
    end)
    Events.on("speech", function(e: any)
        if not State.now.subtitles then
            local tags = if type(e.radio) == "table" then e.radio else nil
            local topic = if tags then "speech.service" elseif e.title == t("call.radio") or e.preview then "speech.radio" else "speech"
            show(topic, e.title, e.body, SLOW_GAP_S, tags)
        end
    end)
    Events.on("module.failed", function(name: any)
        show("module." .. tostring(name), t("module.failed.title"), t("module.failed.body", { name = name }))
    end)
    if not State.now.duty.on then
        show("ready", t("ready.title"), t("ready.body", { key = Keybinds.label("duty", vise.input.pad_connected()) }))
    end
end

function Notices.tick(dt: number)
    gap = math.max(0, gap - dt)
    if gap > 0 or not State.now.player.visible or State.now.player.ped == nil then
        return
    end
    -- Check the queue just before display. Never show a stale success or enqueue a warning every retry.
    local interrupted = Store.interrupted()
    if interrupted ~= warned and (#waiting == 0 or waiting[1].topic ~= "duty") then
        warned = interrupted
        table.insert(waiting, 1, { topic = "storage", title = t("mod.name"),
            body = t(if interrupted then "save.interrupted" else "save.recovered"), gap = SLOW_GAP_S })
    elseif #waiting == 0 then
        return
    end
    local n = table.remove(waiting, 1)
    while n ~= nil do
        local body = readable(n)
        if body ~= nil then
            n.body = body
            break
        end
        n = table.remove(waiting, 1)
    end
    if n == nil then return end
    gap = n.gap
    local id, err = GameUI.notice("tip", n.title, n.body, { seconds = SHOW_S })
    if not id then
        Log.once("notices.tip", "notices: no tip box, using the hint box: " .. tostring(err))
        id, err = GameUI.hint(n.title, n.body, SHOW_S)
    end
    Log.info("notice: " .. n.title .. ": " .. n.body)
    if not id then
        Log.once("notices.hint", "notices: the game showed no hint box: " .. tostring(err))
    end
end

return Notices
