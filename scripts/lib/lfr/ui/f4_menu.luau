--!strict
-- Our pages in VISE's F4 menu, under Extensions & Custom Menus: the shift, the patrol car, the lights and the settings.
-- A script can have several pages there, but no pages inside a page.
--
-- Between a click and us there is one file that holds only the newest click, and VISE looks at our rows once a second. So
-- a click can get lost, and a row can be old when it is clicked. VISE's own ON/OFF switches keep what was clicked and
-- never take our word for it, so a lost or refused click leaves them wrong. (Read in VISE 0.9.0 and 0.9.9,
-- plugin_menu_registry.hpp and trainer.cpp.) That is why a setting is a button here, and why its id says what the click
-- does: "uniform.off" stands there while the uniform is on. A second click on an old row asks for the same thing again
-- and changes nothing.
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local List = require("lfr/data/settings")
local Garage = require("lfr/duty/garage")
local Arrow = require("lfr/duty/arrow")
local Siren = require("lfr/duty/siren")
local Keybinds = require("lfr/core/keybinds")
local MenuBridge = require("menu_bridge")

local t = Text.t

local POLL_S = 0.1
local RETRY_S = 1 -- when VISE did not take the rows

-- made while the script loads: it remembers the last click from before, so that one is not repeated
local bridge: any = MenuBridge.new()

-- state: only for ON/OFF rows. last: the row as it was last made
type Row = { id: string, help: string, label: () -> string, state: (() -> boolean)?, last: any?, encoded: string? }
type Page = { id: string, title: string, help: string, rows: { Row }, clicks: any, header: string }

local pages: { Page } = {}
local next_poll, retry = 0.0, 0.0
local stale = true -- the rows have to be looked at again
local taken: string? = nil -- the rows as VISE last took them
local failing = false

-- link: how we reach VISE, for the tests
local F4Menu = { name = "f4_menu", start = nil :: any, tick = nil :: any, stop = nil :: any, link = {
    bridge = bridge,
    poll = function(): any
        return bridge:poll()
    end,
    sync = function(json: string): any
        return vise.menu.sync(json)
    end,
} }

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

-- All rows with what is true now, as VISE wants them. The names of the ON/OFF rows only change in signs, not in letters:
-- VISE makes the id of a row for the player's own key bindings from its letters and digits.
local function make(row: Row): any
    local id, help = row.id, row.help
    local state = row.state
    local on = if state ~= nil then state() else nil
    if on ~= nil then
        id ..= if on then ".off" else ".on"
        -- Switches always have a fixed title and help. Their id is a complete cache key.
        if row.last ~= nil and row.last.id == id then return row.last end
    end
    local label = row.label()
    if on ~= nil then
        label = t(if on then "menu.is_on" else "menu.is_off", { name = label })
        help = t(if on then "menu.is_on.help" else "menu.is_off.help", { help = help })
    end
    return { id = id, type = "action", label = MenuBridge.sanitize_text(label, 80),
        description = MenuBridge.sanitize_text(help, 240) }
end

-- The second answer: what went wrong with a row. That row stays as it was, or away, and the others are still right.
local function document(): (string, string?)
    local menus, wrong = {}, nil :: string?
    for _, page in pages do
        local items = {}
        for _, row in page.rows do
            local ok, item = pcall(make :: any, row)
            if ok then
                -- The bridge escapes strings in Luau. Re-encoding every unchanged
                -- help paragraph on one click can consume the whole tick budget.
                local old = row.last
                if old == nil or old.id ~= item.id or old.label ~= item.label or old.description ~= item.description then
                    row.encoded = MenuBridge.encode_json(item)
                    row.last = item
                end
            else
                wrong = row.id .. ": " .. tostring(item)
            end
            local encoded = row.encoded
            if encoded ~= nil then
                table.insert(items, encoded)
            end
        end
        -- Only static punctuation is joined here. The bridge escapes every value.
        table.insert(menus, page.header .. table.concat(items, ",") .. ']}')
    end
    return '{"menus":[' .. table.concat(menus, ",") .. ']}', wrong
end

-- Nothing counts as shown before VISE took it. Until then we try again.
local function publish()
    local ok, json, wrong = pcall(document :: any)
    local done: any = json
    if ok and json ~= taken then
        ok, done = pcall(F4Menu.link.sync :: any, json)
        ok = ok and done == true
    end
    if ok then
        taken = json
        if wrong == nil then
            if failing then
                Log.info("f4_menu: VISE has the rows again")
            end
            stale, failing = false, false
            return
        end
        done = wrong
    end
    retry = RETRY_S
    if not failing then
        failing = true
        Log.info("f4_menu: the rows are not up to date: " .. tostring(done))
    end
end

local function changed()
    stale, retry = true, 0 -- something new: do not sit out the wait for a row that went wrong
end

-- VISE's helper hides an error in what a click does, so it is caught and written down here.
local function on_click(page: Page, id: string, act: () -> ())
    page.clicks:add_action(id, id, "", function()
        local ok, err = pcall(act :: any)
        if not ok then
            Log.info("f4_menu: " .. id .. " failed: " .. tostring(err))
        end
    end)
end

local function add_page(id: string, title: string, help: string): Page
    local header = MenuBridge.encode_json({ id = id, title = title, description = help })
    local page: Page = { id = id, title = title, help = help, rows = {}, clicks = bridge:add_menu(id, title, help),
        header = string.sub(header, 1, -2) .. ',"items":[' }
    table.insert(pages, page)
    return page
end

local function action(page: Page, id: string, label: () -> string, help: string, event: string)
    table.insert(page.rows, { id = id, label = label, help = help, state = nil })
    on_click(page, id, function()
        Events.emit(event)
    end)
end

local function switch(page: Page, id: string, name: string, help: string, get: () -> boolean, set: (boolean) -> ())
    table.insert(page.rows, { id = id, label = function() return t(name) end, help = help, state = get })
    for word, on in { on = true, off = false } :: { [string]: boolean } do
        on_click(page, id .. "." .. word, function()
            if get() ~= on then
                set(on)
            end
        end)
    end
end

function F4Menu.start()
    local function text(id: string): () -> string
        return function()
            return t(id)
        end
    end
    local shift = add_page("lfr_1", t("page.shift"), t("page.shift.help"))
    local car = add_page("lfr_2", t("page.car"), t("page.car.help"))
    local lights = add_page("lfr_3", t("page.lights"), t("page.lights.help"))
    local options = add_page("lfr_4", t("page.settings"), t("page.settings.help"))

    switch(shift, "duty", "key.duty", t("menu.duty.help"), function()
        return State.now.duty.on
    end, function()
        Events.emit("duty.toggle")
    end)
    action(shift, "travel", text("menu.travel"), t("menu.travel.help"), "station.travel")
    action(shift, "station_here", text("menu.station_here"), t("menu.station_here.help"), "station.move_here")

    action(car, "car_bring", text("menu.car_bring"), t("menu.car_bring.help"), "car.bring")
    action(car, "car_next", car_label, t("menu.car_next.help"), "car.next")
    action(car, "car_copy", text("menu.car_copy"), t("menu.car_copy.help"), "car.copy")

    action(lights, "lights", text("menu.lights"), t("menu.lights.help", keys("lights")), "key.lights")
    action(lights, "code3", text("menu.code3"), t("menu.code3.help", keys("code3")), "key.code3")
    action(lights, "chirp", text("menu.chirp"), t("menu.chirp.help", keys("chirp")), "key.chirp")
    action(lights, "siren", text("menu.siren"), t("menu.siren.help", keys("siren")), "key.siren")
    action(lights, "pattern", text("menu.pattern"), t("menu.pattern.help"), "key.light_pattern")
    action(lights, "siren_tone", siren_label, t("menu.siren_tone.help", keys("siren_sound")), "siren.next")
    action(lights, "yellow", yellow_label, t("menu.yellow.help"), "lights.yellow")
    action(lights, "arrow", arrow_label, t("menu.arrow.help"), "arrow.next")
    action(lights, "bar_swap", text("menu.bar_swap"), t("menu.bar_swap.help"), "bar.swap")

    table.insert(options.rows, { id = "menu_key", help = t("menu.menu_key.help"), state = nil, label = function()
        return t("menu.menu_key", { key = Keybinds.label("menu", false) })
    end })
    on_click(options, "menu_key", function()
        Keybinds.next_key("menu")
    end)

    -- Which page a setting is on. The others are on the settings page.
    local page_of: { [string]: Page } = { any_car = car, patrol_car = car, glow = lights }
    for _, s in List do
        if Settings.locked(s.id) then
            local id = s.id .. ".locked"
            table.insert(options.rows, { id = id, help = t("setting." .. id), label = function()
                return t("menu.is_locked", { name = t("setting." .. s.id) })
            end })
            on_click(options, id, function()
                Events.emit("notice", { topic = "body", id = "body.locked" })
            end)
            continue
        end
        switch(page_of[s.id] or options, s.id, "setting." .. s.id, t("setting." .. s.id .. ".help"), function()
            return Settings.get(s.id)
        end, function(on: boolean)
            Settings.set(s.id, on)
        end)
    end
    publish()
    for _, event in { "duty.changed", "car.chosen", "arrow.changed", "siren.changed", "setting.changed", "keys.changed" } do
        Events.on(event, changed)
    end
end

function F4Menu.tick(dt: number)
    next_poll -= dt
    if next_poll <= 0 then
        next_poll = POLL_S
        local ok, err = pcall(F4Menu.link.poll :: any)
        if not ok then
            Log.once("f4_menu.poll", "f4_menu: no clicks from VISE: " .. tostring(err))
        end
    end
    retry = math.max(0, retry - dt)
    if stale and retry <= 0 then
        publish()
    end
end

return F4Menu
