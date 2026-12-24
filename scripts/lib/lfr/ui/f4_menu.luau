--!strict
-- Our page in VISE's F4 menu, under Extensions & Custom Menus: duty and the settings.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local List = require("lfr/data/settings")
local MenuBridge = require("menu_bridge")

local t = Text.t

local F4Menu: Types.Module = { name = "f4_menu" }

local POLL_S = 0.1

-- made while the script loads: it remembers the last click from before, so that one is not repeated
local bridge: any = MenuBridge.new()
local page: any = nil
local next_poll = 0.0

-- The rows show what is true now, also after a change that was refused.
local function refresh()
    page:set_toggle("duty", State.now.duty.on)
    for _, s in List do
        page:set_toggle(s.id, Settings.get(s.id))
    end
    bridge:sync(true)
end

function F4Menu.start()
    page = bridge:add_menu("lfr", t("mod.name"), t("menu.help"))
    page:add_toggle("duty", t("key.duty"), t("menu.duty.help"), State.now.duty.on, function(on: boolean)
        if on ~= State.now.duty.on then
            Events.emit("duty.toggle")
        end
        refresh()
    end)
    for _, s in List do
        page:add_toggle(s.id, t("setting." .. s.id), t("setting." .. s.id .. ".help"), Settings.get(s.id), function(on: boolean)
            Settings.set(s.id, on)
        end)
    end
    bridge:sync(true)
    Events.on("duty.changed", refresh)
    Events.on("setting.changed", refresh)
end

function F4Menu.tick(dt: number)
    next_poll -= dt
    if next_poll <= 0 then
        next_poll = POLL_S
        bridge:poll()
    end
end

return F4Menu
