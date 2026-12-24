--!strict
-- Our page in VISE's F4 menu, under Extensions & Custom Menus: duty, the patrol car and the settings.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local List = require("lfr/data/settings")
local Garage = require("lfr/duty/garage")
local Arrow = require("lfr/duty/arrow")
local Keybinds = require("lfr/core/keybinds")
local MenuBridge = require("menu_bridge")

local t = Text.t

local F4Menu: Types.Module = { name = "f4_menu" }

local POLL_S = 0.1
local ARROW: { [string]: string } = { auto = "arrow.auto", left = "arrow.left", right = "arrow.right", split = "arrow.split", off = "arrow.off" }

-- made while the script loads: it remembers the last click from before, so that one is not repeated
local bridge: any = MenuBridge.new()
local page: any = nil
local next_poll = 0.0

-- The rows show what is true now, also after a change that was refused.
local function refresh()
    page:set_toggle("duty", State.now.duty.on)
    page:set_label("car_next", t("menu.car_next", { car = Garage.chosen(State.now.duty.agency).name }))
    page:set_label("arrow", t("menu.arrow", { way = t(ARROW[Arrow.setting()]) }))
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
    local function action(id: string, label: string, help: string, event: string)
        page:add_action(id, label, help, function()
            Events.emit(event)
        end)
    end
    action("car_bring", t("menu.car_bring"), t("menu.car_bring.help"), "car.bring")
    action("car_next", t("menu.car_next", { car = Garage.chosen(State.now.duty.agency).name }), t("menu.car_next.help"),
        "car.next")
    action("car_copy", t("menu.car_copy"), t("menu.car_copy.help"), "car.copy")
    local function keys(id: string): { [string]: string }
        return { keys = Keybinds.label(id, false) .. " / " .. Keybinds.label(id, true) }
    end
    action("lights", t("menu.lights"), t("menu.lights.help", keys("lights")), "key.lights")
    action("siren", t("menu.siren"), t("menu.siren.help", keys("siren")), "key.siren")
    action("pattern", t("menu.pattern"), t("menu.pattern.help"), "key.light_pattern")
    action("arrow", t("menu.arrow", { way = t(ARROW[Arrow.setting()]) }), t("menu.arrow.help"), "arrow.next")
    action("travel", t("menu.travel"), t("menu.travel.help"), "station.travel")
    for _, s in List do
        page:add_toggle(s.id, t("setting." .. s.id), t("setting." .. s.id .. ".help"), Settings.get(s.id), function(on: boolean)
            Settings.set(s.id, on)
        end)
    end
    action("station_here", t("menu.station_here"), t("menu.station_here.help"), "station.move_here")
    bridge:sync(true)
    Events.on("duty.changed", refresh)
    Events.on("car.chosen", refresh)
    Events.on("arrow.changed", refresh)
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
