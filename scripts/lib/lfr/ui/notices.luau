--!strict
-- Short messages in the game's own hint box, one after the other and never on a loading screen.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Keybinds = require("lfr/core/keybinds")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local GameUI = require("game_ui")

local t = Text.t

local Notices: Types.Module = { name = "notices" }

local SHOW_S = 5
local GAP_S = 1.5 -- before the next one may replace it
local MAX_WAITING = 5

local waiting: { { title: string, body: string } } = {}
local gap = 0.0

local function show(title: string, body: string)
    if #waiting >= MAX_WAITING then
        table.remove(waiting, 1)
    end
    table.insert(waiting, { title = title, body = body })
end

function Notices.start()
    Events.on("duty.changed", function(e: any)
        if not e.on then
            show(t("duty.off.title"), t("duty.off.body"))
        elseif e.agency ~= nil then
            show(t("duty.on.title"), t("duty.on.body", { agency = e.agency.name }))
        else
            show(t("duty.on.title"), t("duty.on.body_no_agency"))
        end
    end)
    Events.on("duty.refused", function(why: any)
        show(t("duty.refused.title"), t(why))
    end)
    Events.on("module.failed", function(name: any)
        show(t("module.failed.title"), t("module.failed.body", { name = name }))
    end)
    if not State.now.duty.on then
        show(t("ready.title"), t("ready.body", { key = Keybinds.label("duty", vise.input.pad_connected()) }))
    end
end

function Notices.tick(dt: number)
    gap = math.max(0, gap - dt)
    if gap > 0 or #waiting == 0 or not State.now.player.visible or State.now.player.ped == nil then
        return
    end
    local n = table.remove(waiting, 1)
    if n == nil then
        return
    end
    gap = GAP_S
    local id, err = GameUI.hint(n.title, n.body, SHOW_S)
    Log.info("notice: " .. n.title .. ": " .. n.body)
    if not id then
        Log.once("notices.hint", "notices: the game showed no hint box: " .. tostring(err))
    end
end

return Notices
