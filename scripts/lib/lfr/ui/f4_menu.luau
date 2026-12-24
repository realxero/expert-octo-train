--!strict
-- Our pages in VISE's F4 menu, under Extensions & Custom Menus: the shift, the patrol car, the lights and the settings.
-- A script can have several pages there, but no pages inside a page.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local List = require("lfr/data/settings")
local Garage = require("lfr/duty/garage")
local Arrow = require("lfr/duty/arrow")
local Siren = require("lfr/duty/siren")
local Keybinds = require("lfr/core/keybinds")
local MenuBridge = require("menu_bridge")

local t = Text.t

local F4Menu: Types.Module = { name = "f4_menu" }

local POLL_S = 0.1

-- made while the script loads: it remembers the last click from before, so that one is not repeated
local bridge: any = MenuBridge.new()
local shift: any, car: any, lights: any, options: any = nil, nil, nil, nil
local next_poll = 0.0

-- Which page a setting is on. The others are on the settings page.
local PAGE_OF: { [string]: string } = { any_car = "car", patrol_car = "car", glow = "lights" }

local function page_of(id: string): any
    local page = PAGE_OF[id]
    return if page == "car" then car elseif page == "lights" then lights else options
end

local function keys(id: string): { [string]: string }
    local key, pad = Keybinds.label(id, false), Keybinds.label(id, true)
    return { keys = if key == pad then key else key .. " / " .. pad }
end

local function car_label(): string
    return t("menu.car_next", { car = Garage.label(State.now.duty.agency) })
end

local function arrow_label(): string
    return t("menu.arrow", { way = t(if Arrow.with_blinker() then "arrow.auto" else "arrow.off") })
end

local SIDES = { [0] = "arrow.off", "arrow.left", "arrow.right", "arrow.both" }

local function yellow_label(): string
    return t("menu.yellow", { way = t(SIDES[Arrow.by_hand]) })
end

local function siren_label(): string
    return t("menu.siren_tone", { tone = t(Siren.tone()) })
end

-- The rows show what is true now, also after a change that was refused.
local function refresh()
    shift:set_toggle("duty", State.now.duty.on)
    car:set_label("car_next", car_label())
    lights:set_label("arrow", arrow_label())
    lights:set_label("yellow", yellow_label())
    lights:set_label("siren_tone", siren_label())
    for _, s in List do
        page_of(s.id):set_toggle(s.id, Settings.get(s.id))
    end
    bridge:sync(false)
end

local function action(page: any, id: string, label: string, help: string, event: string)
    page:add_action(id, label, help, function()
        Events.emit(event)
    end)
end

function F4Menu.start()
    shift = bridge:add_menu("lfr_1", t("page.shift"), t("page.shift.help"))
    car = bridge:add_menu("lfr_2", t("page.car"), t("page.car.help"))
    lights = bridge:add_menu("lfr_3", t("page.lights"), t("page.lights.help"))
    options = bridge:add_menu("lfr_4", t("page.settings"), t("page.settings.help"))

    shift:add_toggle("duty", t("key.duty"), t("menu.duty.help"), State.now.duty.on, function(on: boolean)
        if on ~= State.now.duty.on then
            Events.emit("duty.toggle")
        end
        refresh()
    end)
    action(shift, "travel", t("menu.travel"), t("menu.travel.help"), "station.travel")
    action(shift, "station_here", t("menu.station_here"), t("menu.station_here.help"), "station.move_here")

    action(car, "car_bring", t("menu.car_bring"), t("menu.car_bring.help"), "car.bring")
    action(car, "car_next", car_label(), t("menu.car_next.help"), "car.next")
    action(car, "car_copy", t("menu.car_copy"), t("menu.car_copy.help"), "car.copy")

    action(lights, "lights", t("menu.lights"), t("menu.lights.help", keys("lights")), "key.lights")
    action(lights, "code3", t("menu.code3"), t("menu.code3.help", keys("code3")), "key.code3")
    action(lights, "chirp", t("menu.chirp"), t("menu.chirp.help", keys("chirp")), "key.chirp")
    action(lights, "siren", t("menu.siren"), t("menu.siren.help", keys("siren")), "key.siren")
    action(lights, "pattern", t("menu.pattern"), t("menu.pattern.help"), "key.light_pattern")
    action(lights, "siren_tone", siren_label(), t("menu.siren_tone.help", keys("siren_sound")), "siren.next")
    action(lights, "yellow", yellow_label(), t("menu.yellow.help"), "lights.yellow")
    action(lights, "arrow", arrow_label(), t("menu.arrow.help"), "arrow.next")

    for _, s in List do
        page_of(s.id):add_toggle(s.id, t("setting." .. s.id), t("setting." .. s.id .. ".help"), Settings.get(s.id),
            function(on: boolean)
                Settings.set(s.id, on)
            end)
    end
    bridge:sync(true)
    Events.on("duty.changed", refresh)
    Events.on("car.chosen", refresh)
    Events.on("arrow.changed", refresh)
    Events.on("siren.changed", refresh)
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
