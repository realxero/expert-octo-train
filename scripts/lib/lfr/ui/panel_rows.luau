--!strict
-- What stands in our own menu, and what each row does. A row asks with the same events as the F4 menu and the keys, and
-- shows what the module that owns the thing says.
local State = require("lfr/core/state")
local Services = require("lfr/services/host")
local Pickup = require("lfr/services/pickup")
local K9 = require("lfr/services/k9")
local Backup = require("lfr/backup/backup")
local Assignment = require("lfr/duty/assignment")
local Packs = require("lfr/community/packs")
local PatrolTest = require("lfr/core/patrol_test")
local Events = require("lfr/core/events")
local Keybinds = require("lfr/core/keybinds")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local List = require("lfr/data/settings")
local Keys = require("lfr/data/keys")
local Arrow = require("lfr/duty/arrow")
local Garage = require("lfr/duty/garage")
local Career = require("lfr/career/office")
local CareerData = require("lfr/career/data")
local Siren = require("lfr/duty/siren")
local Chase = require("lfr/stop/chase")
local Lookup = require("lfr/stop/lookup")
local Stage = require("lfr/test/stage")
local Voice = require("lfr/voice/voice")
local Assigned = require("lfr/voice/assigned")
local Menu = require("lfr/ui/kit/menu")
local KitPages = require("lfr/ui/kit/pages")

local t = Text.t

-- What the panel knows and the rows need.
export type Facts = {
    vehicle: boolean, -- you sit in one
    lights: boolean, -- and it is the one whose light bar is ours
    stage: string?, -- of the traffic stop
}

-- value: of a switch. text: what a button is set to. enabled: nil = always. closes: the menu goes away with it.
type Action = {
    act: (any) -> (),
    value: ((Facts) -> any)?,
    text: ((Facts) -> string)?,
    enabled: ((Facts) -> boolean)?,
    closes: boolean?,
}

local Rows = {}

local SIDES = { [0] = "arrow.off", "arrow.left", "arrow.right", "arrow.both" }
local BACKUP: { [string]: string } = { requested = "backup.stage.requested", en_route = "backup.stage.en_route", on_scene = "backup.stage.on_scene" }
local standard: { Menu.Row } = {}
local actions: { [string]: Action } = {}
local updates: { [Menu.Page]: () -> () } = {} -- pages that say something new each time

local function keys(id: string): { [string]: string }
    local key, pad = Keybinds.label(id, false), Keybinds.label(id, true)
    return { keys = if key == pad then key else key .. " / " .. pad }
end

local function on_duty(_: Facts): boolean
    return State.now.duty.on
end

local function has_lights(facts: Facts): boolean
    return facts.lights
end

local function emit(event: string): (any) -> ()
    return function()
        Events.emit(event)
    end
end

local function row(page: Menu.Page, id: string, kind: string, label: string, help: string, action: Action)
    actions[id] = action
    table.insert(page.rows, { id = id, kind = kind, label = label, help = help })
end

local function later(page: Menu.Page, id: string, label: string)
    table.insert(page.rows, { id = id, kind = "button", label = label, help = t("panel.later.help"), enabled = false })
end

local function setting(page: Menu.Page, id: string)
    if Settings.locked(id) then
        table.insert(page.rows, { id = "setting." .. id, kind = "switch", label = t("setting." .. id),
            help = t("setting." .. id .. ".locked"), enabled = false })
        return
    end
    row(page, "setting." .. id, "switch", t("setting." .. id), t("setting." .. id .. ".help"), {
        value = function() return Settings.get(id) end,
        act = function(on: any) Settings.set(id, on == true) end,
    })
end

local function voice_controls(page: Menu.Page)
    -- The backup F4 menu exposes the saved switches. Show a single choice here.
    row(page, "voice.npc", "choice", t("voice.npc"), t("voice.npc.help"), {
        value = function()
            return if Settings.get("native_npc_only") then 3 elseif Assigned.enabled() then 4
                elseif Settings.get("native_replies") then 2 else 1
        end,
        act = function(i: any)
            if i ~= 1 and i ~= 2 and i ~= 3 and i ~= 4 then return end
            if i ~= 3 then Settings.set("native_replies", i == 2) end
            Settings.set("assigned_replies", i == 4)
            Settings.set("native_npc_only", i == 3)
            if i == 4 and not Assigned.available() then
                Events.emit("notice", { topic = "voice", id = "voice.no_assignments", slow = true })
            end
        end,
    })
    page.rows[#page.rows].options = { t("voice.npc.local"), t("voice.npc.mixed"), t("voice.npc.game"), t("voice.npc.assigned") }
    local levels: { string } = {}
    for n = 0, 100, 10 do
        table.insert(levels, tostring(n) .. "%")
    end
    row(page, "voice.volume", "choice", t("voice.volume"), t("voice.volume.help"), {
        value = function() return Voice.volume() / 10 + 1 end,
        act = function(i: any)
            if type(i) == "number" then
                Voice.set_volume((i - 1) * 10)
            end
        end,
    })
    page.rows[#page.rows].options = levels
    row(page, "voice.sample", "button", t("voice.sample"), t("voice.sample.help"), {
        enabled = on_duty,
        text = function() return Voice.sample_label() end,
        act = function() Voice.sample() end,
    })
end

local function fill_duty(page: Menu.Page)
    row(page, "duty", "switch", t("key.duty"), t("menu.duty.help"), {
        value = function() return State.now.duty.on end,
        act = emit("duty.toggle"),
    })
    row(page, "travel", "button", t("menu.travel"), t("menu.travel.help"), { act = emit("station.travel"), closes = true })
    row(page, "station_here", "button", t("menu.station_here"), t("menu.station_here.help"), { act = emit("station.move_here") })
    local function preference(field: string, label: string, help: string)
        local shown: string? = nil
        row(page, "patrol." .. field, "choice", label, help, {
            enabled = function()
                shown = State.now.duty.agency
                return State.now.duty.on and Assignment.editable(shown)
            end,
            value = function() return Assignment.current(State.now.duty.agency, field) end,
            act = function(i: any)
                if State.now.duty.on and shown == State.now.duty.agency then Assignment.set(shown, field, i) end
            end,
        })
        page.rows[#page.rows].options = Assignment.options(field)
    end
    preference("number", t("patrol.id"), t("patrol.id.help"))
    preference("beat", t("patrol.beat"), t("patrol.beat.help"))
    local shown: string? = nil
    row(page, "patrol.reset", "button", t("patrol.reset"), t("patrol.reset.help"), {
        enabled = function()
            shown = State.now.duty.agency
            return State.now.duty.on and Assignment.editable(shown)
        end,
        act = function()
            if State.now.duty.on and shown == State.now.duty.agency then Assignment.reset(shown) end
        end,
    })
end

local function fill_car(page: Menu.Page)
    row(page, "car_bring", "button", t("menu.car_bring"), t("menu.car_bring.help"), { act = emit("car.bring"), enabled = on_duty })
    row(page, "car_next", "button", t("panel.car_next"), t("menu.car_next.help"), {
        text = function() return Garage.label(State.now.duty.agency) end,
        act = emit("car.next"),
    })
    row(page, "car_copy", "button", t("menu.car_copy"), t("menu.car_copy.help"), { act = emit("car.copy"), enabled = on_duty })
    setting(page, "patrol_car")
    setting(page, "any_car")
end

local function fill_lights(page: Menu.Page)
    row(page, "lights_on", "switch", t("panel.lights_on"), t("menu.lights.help", keys("lights")), {
        value = function() return State.now.lights.red_blue end,
        enabled = has_lights,
        -- the key for the lights only stops the siren while that is on
        act = function(on: any) Events.emit(if not on and State.now.lights.siren then "key.code3" else "key.lights") end,
    })
    row(page, "siren_on", "switch", t("panel.siren_on"), t("menu.siren.help", keys("siren")), {
        value = function() return State.now.lights.siren end, enabled = has_lights, act = emit("key.siren"),
    })
    row(page, "pattern", "button", t("menu.pattern"), t("menu.pattern.help"), { enabled = has_lights, act = emit("key.light_pattern") })
    row(page, "chirp", "button", t("menu.chirp"), t("menu.chirp.help", keys("chirp")), { enabled = has_lights, act = emit("key.chirp") })
    row(page, "siren_tone", "button", t("panel.siren_tone"), t("menu.siren_tone.help", keys("siren_sound")), {
        text = function() return t(Siren.tone()) end, act = emit("siren.next"),
    })
    row(page, "yellow", "button", t("panel.yellow"), t("menu.yellow.help"), {
        text = function() return t(SIDES[Arrow.by_hand]) end, enabled = has_lights, act = emit("lights.yellow"),
    })
    row(page, "arrow", "switch", t("panel.arrow"), t("menu.arrow.help"), {
        value = function() return Arrow.with_blinker() end, act = emit("arrow.next"),
    })
    row(page, "bar_swap", "button", t("menu.bar_swap"), t("menu.bar_swap.help"), { enabled = has_lights, act = emit("bar.swap") })
    setting(page, "glow")
end

local function fill_stop(page: Menu.Page)
    row(page, "stop_start", "button", t("panel.stop_start"), t("panel.stop_start.help", keys("stop")), {
        enabled = function(facts: Facts) return State.now.duty.on and facts.vehicle and facts.stage == nil end,
        act = emit("key.stop"), closes = true,
    })
    row(page, "stop_end", "button", t("panel.stop_end"), t("panel.stop_end.help", keys("stop")), {
        enabled = function(facts: Facts) return facts.stage ~= nil end,
        act = emit("key.stop"), closes = true,
    })
end

-- Capture the unit that was displayed. A later occupant of this slot must not inherit its orders.
local function unit_controls(page: Menu.Page)
    local slot = 1
    local names: { string } = {}
    row(page, "backup_slot", "choice", t("unit.select"), t("unit.select.help"), {
        enabled = function() return State.now.duty.on and State.now.backup.units > 0 end,
        value = function() return slot end,
        act = function(value: any)
            if type(value) == "number" and value % 1 == 0 and value >= 1 and value <= Backup.MAX then slot = value end
        end,
    })
    page.rows[#page.rows].options = names
    updates[page] = function()
        for i = 1, Backup.MAX do
            local unit = Backup.view(i)
            names[i] = tostring(i) .. " / " .. (if unit then unit.agency else t("unit.free"))
        end
    end
    updates[page]()
    local function order(name: string, label: string, help: string)
        local token: number? = nil
        row(page, "unit." .. name, "button", label, help, {
            enabled = function()
                local u = Backup.view(slot)
                token = nil
                if not State.now.duty.on or u == nil then return false end
                if name ~= "dismiss" and (not u.ready or u.held ~= (name == "regroup")) then return false end
                token = u.token
                return true
            end,
            text = function()
                local u = Backup.view(slot)
                if u == nil then return "" end
                return u.agency .. " " .. (if u.held then t("unit.held") else t(BACKUP[u.stage]))
            end,
            act = function()
                local target = token
                token = nil
                local selected = Backup.view(slot)
                if selected ~= nil and target == selected.token then Events.emit("backup.command", { token = target, order = name }) end
            end,
        })
    end
    order("hold", t("unit.hold"), t("unit.hold.help"))
    order("regroup", t("unit.regroup"), t("unit.regroup.help"))
    order("dismiss", t("unit.dismiss"), t("unit.dismiss.help"))
end

local function fill_radio(page: Menu.Page)
    local call = State.now.call
    row(page, "call_request", "button", t("panel.radio.request"), t("panel.radio.request.help"), {
        enabled = function(facts: Facts) return State.now.duty.on and facts.stage == nil and call.stage == nil and not State.now.custody.on and Settings.get("callouts") end,
        act = emit("call.request"), closes = true,
    })
    row(page, "call_accept", "button", t("panel.radio.accept"), t("panel.radio.accept.help", keys("accept")), {
        enabled = function() return call.stage == "offered" end, act = emit("key.accept"), closes = true,
    })
    row(page, "call_decline", "button", t("panel.radio.decline"), t("panel.radio.decline.help", keys("decline")), {
        enabled = function() return call.stage ~= nil end, act = emit("key.decline"), closes = true,
    })
    row(page, "radio_plate", "button", t("panel.radio.plate"), t("panel.radio.plate.help"), {
        enabled = function() return State.now.duty.on and Lookup.busy() == nil end, act = function() Events.emit("radio.run", "plate") end, closes = true,
    })
    row(page, "radio_name", "button", t("panel.radio.name"), t("panel.radio.name.help"), {
        enabled = function() return Lookup.holds() ~= nil and Lookup.busy() == nil end, act = function() Events.emit("radio.run", "name") end, closes = true,
    })
    local function status(id: string, help: string, on: boolean)
        row(page, id, "button", t(id), t(help), {
            enabled = function() return State.now.duty.on and Settings.get("callouts") end,
            text = function() return if call.automatic == on then t("panel.radio.current") else "" end,
            act = function() Events.emit("call.availability", on) end,
        })
    end
    status("panel.radio.available", "panel.radio.available.help", true)
    status("panel.radio.busy", "panel.radio.busy.help", false)
    setting(page, "callouts")
    local backup = State.now.backup
    row(page, "backup_request", "button", t("panel.radio.backup"), t("panel.radio.backup.help", keys("backup")), {
        text = function() return tostring(backup.units) .. " / " .. tostring(Backup.MAX) end,
        enabled = function() return State.now.duty.on and backup.units < Backup.MAX end,
        act = emit("backup.request"), closes = true,
    })
    row(page, "backup_full", "button", t("panel.radio.full"), t("panel.radio.full.help"), {
        enabled = function() return State.now.duty.on and backup.units < Backup.MAX end,
        act = emit("backup.full"), closes = true,
    })
    row(page, "backup_dismiss", "button", t("panel.radio.dismiss"), t("panel.radio.dismiss.help"), {
        enabled = function() return backup.units > 0 end, act = emit("backup.dismiss"), closes = true,
    })
    unit_controls(page)
end

-- What can be sent for besides patrol cars.
local function fill_services(page: Menu.Page)
    local function service(id: string, label: string, help: string, chase: boolean)
        row(page, "service_" .. id, "button", label, help, {
            text = function()
                local stage = Services.stage(id)
                return if stage ~= nil then t(stage) else ""
            end,
            enabled = function() return State.now.duty.on and (not chase or State.now.stop.chase == "vehicle" or Services.stage(id) ~= nil) end,
            act = function() Events.emit("services.request", id) end, closes = true,
        })
    end
    service("tow", t("services.tow"), t("services.tow.help"), false)
    service("ems", t("services.ems"), t("services.ems.help"), false)
    service("fire", t("services.fire"), t("services.fire.help"), false)
    service("coroner", t("services.coroner"), t("services.coroner.help"), false)
    service("helicopter", t("services.helicopter"), t("services.helicopter.help"), false)
    row(page, "service_k9", "button", t("k9.title"), t("k9.help"), {
        text = function() return t(K9.label()) end,
        enabled = function() return K9.busy() or (State.now.duty.on and State.now.stop.driver ~= nil) end,
        act = emit("k9.request"), closes = true,
    })
    row(page, "service_pickup", "button", t("pickup.title"), t("pickup.help"), {
        text = function() return if Pickup.active() then t("pickup.cancel") else "" end,
        enabled = function() return Pickup.available() end, act = emit("pickup.request"), closes = true,
    })
    if Stage.shown then
        service("roadblock", t("services.roadblock"), t("services.roadblock.help"), true)
        service("spike_strip", t("services.spike_strip"), t("services.spike_strip.help"), true)
    end
    row(page, "services_dismiss", "button", t("services.dismiss"), t("services.dismiss.help"), {
        enabled = function() return Services.busy() or Pickup.active() end, act = emit("services.dismiss"), closes = true,
    })
    row(page, "casualties", "button", t("services.find"), t("services.find.help"), {
        enabled = on_duty, act = function() Services.search() end,
        text = function() return if Services.stage("list") ~= nil then t("services.searching") else "" end,
    })
    local fixed = #page.rows
    local previous: { string }? = nil
    updates[page] = function()
        local shown = Services.options()
        if previous == shown then return end
        previous = shown
        while #page.rows > fixed do
            actions[page.rows[#page.rows].id] = nil
            table.remove(page.rows)
        end
        for i, label in shown do
            row(page, "casualty_" .. i, "button", label, t("services.choose.help"), {
                enabled = on_duty, closes = true, act = function() Services.choose(i, shown) end,
            })
        end
    end
end

-- The career. Its rows are for reading, so their text is made again while you look at them.
local function fill_career(page: Menu.Page, pages: Menu.Pages)
    local function info(on: Menu.Page, id: string, label: string, help: string): Menu.Row
        local r: Menu.Row = { id = id, kind = "info", label = label, help = help, value = "" }
        table.insert(on.rows, r)
        return r
    end
    local rank = info(page, "career_rank", t("panel.career.rank"), "")
    local xp = info(page, "career_xp", t("panel.career.xp"), "")
    local shift = info(page, "career_shift", t("panel.career.shift"), t("panel.career.shift.help"))
    local report: Menu.Page = { title = t("panel.career.last"), rows = {} }
    local awards: Menu.Page = { title = t("panel.career.awards"), rows = {} }
    pages.career_last, pages.career_awards = report, awards
    table.insert(page.rows, { id = "career_last", kind = "folder", page = "career_last", label = report.title, help = t("panel.career.last.help") })
    local folder: Menu.Row = { id = "career_awards", kind = "folder", page = "career_awards", label = awards.title, help = t("panel.career.awards.help") }
    table.insert(page.rows, folder)
    setting(page, "career")
    updates[page] = function()
        local book, status = Career.book(), Career.status()
        rank.value, rank.help = t("panel.career.loading"), t("panel.career.rank.help")
        xp.value, xp.help, shift.value, folder.value = "", "", t("panel.career.shift.off"), nil
        if book == nil then
            if status == "unreadable" then
                rank.value, rank.help = t("panel.career.unreadable"), t("panel.career.unreadable.help")
            end
            return
        end
        if book.title ~= nil then
            rank.value = string.upper(book.title)
            xp.value = if book.next_xp ~= nil then string.format("%d / %d", book.xp or 0, book.next_xp) else tostring(book.xp)
            xp.help = if book.next_title ~= nil then t("panel.career.xp.help", { title = book.next_title }) else t("panel.career.xp.top")
        else
            rank.value, rank.help = t("panel.career.sandbox"), t("panel.career.sandbox.help")
        end
        if book.on then
            shift.value = t("panel.career.shift.time", { minutes = math.floor(book.seconds / 60) })
        end
        folder.value = t("panel.career.awards.count", { count = book.count, all = #CareerData.commendations })
    end
    updates[report] = function()
        table.clear(report.rows)
        for i, line in Career.last() do
            info(report, "career_line_" .. i, line, line)
        end
        if #report.rows == 0 then
            info(report, "career_line_0", t("panel.career.last.none"), "")
        end
    end
    for _, a in CareerData.commendations do
        info(awards, a.id, a.title, a.text_en)
    end
    updates[awards] = function()
        local book = Career.book()
        for _, r in awards.rows do
            r.value = if book ~= nil and book.awards[r.id] then t("panel.career.earned") else "--"
        end
    end
end

-- Test builds only, see test/stage.
local function fill_test(page: Menu.Page)
    local titles: { string } = {}
    for _, call in Stage.calls do
        table.insert(titles, call.title)
    end
    row(page, "test_which", "choice", t("test.which"), t("test.which.help"), {
        value = function() return Stage.chosen end,
        act = function(i: any)
            if type(i) == "number" and Stage.calls[i] ~= nil then Stage.chosen = i end
        end,
    })
    page.rows[#page.rows].options = titles
    row(page, "test_call", "button", t("test.call"), t("test.call.help"), {
        enabled = function(facts: Facts)
            return State.now.duty.on and facts.stage == nil and State.now.call.stage == nil and not State.now.custody.on
        end,
        act = emit("test.call"), closes = true,
    })
    row(page, "test_chase", "switch", t("test.chase"), t("test.chase.help"), {
        value = function() return Chase.sure end,
        enabled = function(facts: Facts) return State.now.duty.on and facts.stage == nil and Settings.get("runners") end,
        act = function(on: any) Chase.sure = on == true end,
    })
    local function thing(kind: string, label: string, help: string)
        row(page, "test_" .. kind, "button", label, help, {
            enabled = on_duty, act = function() Events.emit("test.make", kind) end, closes = true,
        })
    end
    thing("hurt", t("test.hurt"), t("test.hurt.help"))
    thing("dead", t("test.dead"), t("test.dead.help"))
    thing("car", t("test.car"), t("test.car.help"))
    thing("fire", t("test.fire"), t("test.fire.help"))
    row(page, "test_mark", "button", t("test.mark"), t("test.mark.help"), { act = emit("test.mark"), closes = true })
    row(page, "test_clear", "button", t("test.clear"), t("test.clear.help"), {
        enabled = function() return Stage.busy() end, act = emit("test.clear"), closes = true,
    })
end

local function fill_packs(options: Menu.Page, pages: Menu.Pages)
    local page: Menu.Page = { title = t("packs.title"), rows = {} }
    pages.packs = page
    table.insert(options.rows, { id = "packs", kind = "folder", page = "packs", label = page.title, help = t("packs.help") })
    for _, pack in Packs.list() do
        local key = pack.key
        local label = t(if pack.fleet then "packs.fleet" else "packs.calls", { name = pack.title })
        row(page, "packs." .. key, "switch", label, t("packs.item", { info = pack.info }), {
            enabled = function() return Packs.editable() end,
            value = function() return Packs.enabled(key) end,
            act = function(on: any) Packs.set(key, on) end,
        })
    end
    if #page.rows == 0 then
        table.insert(page.rows, { id = "packs.empty", kind = "button", label = t("packs.empty"),
            help = t("packs.empty.help"), enabled = false })
    end
end

-- reset_hud: puts the parts of the HUD back where they were at first.
function Rows.pages(reset_hud: () -> ()): Menu.Pages
    table.clear(actions)
    table.clear(updates)
    local pages: Menu.Pages = {}
    local root: Menu.Page = { title = t("panel.root"), rows = {} }
    pages.root = root
    local function add(id: string, title: string, help: string): Menu.Page
        local page: Menu.Page = { title = title, rows = {} }
        pages[id] = page
        table.insert(root.rows, { id = id, kind = "folder", page = id, label = title, help = help })
        return page
    end
    fill_duty(add("duty_page", t("panel.duty"), t("page.shift.help")))
    fill_car(add("car_page", t("panel.car"), t("page.car.help")))
    fill_lights(add("lights_page", t("panel.lights"), t("page.lights.help")))
    fill_stop(add("stop_page", t("panel.stop"), t("panel.stop.help")))
    local radio = add("radio_page", t("panel.radio"), t("panel.radio.help"))
    fill_radio(radio)
    fill_services(add("services_page", t("panel.services"), t("panel.services.help")))
    row(root, "computer", "button", t("key.computer"), t("panel.computer.help", keys("computer")), {
        enabled = function(facts: Facts) return State.now.duty.on and facts.vehicle end, act = emit("key.computer"), closes = true,
    })

    local options = add("settings_page", t("panel.settings"), t("page.settings.help"))
    table.insert(options.rows, { id = "hud", kind = "folder", page = "hud", label = t("panel.hud"), help = t("panel.hud.help") })
    local own_keys: Menu.Page = { title = t("panel.keys"), rows = {} }
    pages.keys_page = own_keys
    table.insert(options.rows, { id = "keys_page", kind = "folder", page = "keys_page", label = t("panel.keys"), help = t("panel.keys.help") })
    for _, choice in Keys.choices do
        local id = choice.id
        row(own_keys, "keys." .. id, "button", t("key." .. id), t("panel.keys.row.help"), {
            text = function() return Keybinds.label(id, false) end,
            act = function() Keybinds.next_key(id) end,
        })
    end
    local elsewhere: { [string]: boolean } = { patrol_car = true, any_car = true, glow = true, callouts = true, career = true,
        native_replies = true, native_npc_only = true, assigned_replies = true }
    for _, s in List do
        if not elsewhere[s.id] then
            setting(options, s.id)
            if s.id == "voices" then
                voice_controls(options)
            end
        end
    end
    fill_packs(options, pages)
    row(options, "patrol.test", "switch", t("patrol.test"), t("patrol.test.help"), {
        value = function() return PatrolTest.running() end,
        act = function(on: any) PatrolTest.set(on == true) end,
    })
    local career = add("career_page", t("panel.career"), t("panel.career.help"))
    table.insert(pages.duty_page.rows, root.rows[#root.rows])
    table.remove(root.rows)
    fill_career(career, pages)
    row(root, "street_contact", "button", t("panel.contact"), t("panel.contact.help"), {
        enabled = function(facts: Facts)
            local now = State.now
            return now.duty.on and not facts.vehicle and facts.stage == nil and not now.custody.on
                and not now.call.talking and now.call.stage == nil and now.stop.driver == nil
        end,
        act = emit("contact.request"), closes = true,
    })
    if Stage.shown then
        fill_test(add("test_page", t("panel.test"), t("panel.test.help")))
    end
    -- the pages for the parts of the HUD come with the kit
    for id, page in KitPages.make() do
        if id == "hud" or string.sub(id, 1, 4) == "hud." then
            pages[id] = page
        end
    end
    row(pages.hud, "hud_reset", "button", t("panel.hud_reset"), t("panel.hud_reset.help"), { act = function() reset_hud() end })
    standard = table.clone(root.rows)
    return pages
end

-- Capture at open. Leaving a vehicle or getting a new call must never move
-- another action under a finger already on the confirm button.
function Rows.context(pages: Menu.Pages, facts: Facts)
    local root, now = pages.root, State.now
    for _, r in root.rows do
        if string.sub(r.id, 1, 8) == "instant." then actions[r.id] = nil end
    end
    table.clear(root.rows)
    local driver, offered, licence = now.stop.driver, now.call.token, Lookup.holds()
    local function quick(page: Menu.Page, id: string, valid: () -> boolean)
        if #root.rows >= 2 or not valid() then return end
        local original = actions[id]
        local can = original.enabled
        if can ~= nil and not can(facts) then return end
        for _, r in page.rows do
            if r.id ~= id then continue end
            row(root, "instant." .. id, "button", r.label, r.help or "", {
                closes = true, text = original.text,
                enabled = function(f: Facts) return now.duty.on and valid() and (can == nil or can(f)) end,
                act = function(value: any)
                    if now.duty.on and valid() and (can == nil or can(facts)) then original.act(value) end
                end,
            })
            break
        end
    end
    local radio, services = pages.radio_page, pages.services_page
    local function offer(): boolean return now.call.stage == "offered" and now.call.token == offered end
    local function chasing(): boolean return now.stop.chase ~= nil and driver ~= nil and driver == now.stop.driver end
    if now.duty.on then
        if chasing() then
            quick(radio, "backup_request", function() return chasing() and now.backup.units < Backup.MAX end)
            quick(services, "service_helicopter", function() return chasing() and now.stop.chase == "vehicle" and Services.stage("helicopter") == nil end)
        elseif not facts.vehicle then
            for _, hint in Services.shortcuts() do
                row(root, "instant." .. hint.service, "button", hint.label, t("services.quick.help"), {
                    enabled = function(f: Facts) return now.duty.on and not f.vehicle and now.stop.chase == nil and Services.stage(hint.service) == nil end,
                    act = hint.dispatch, closes = true,
                })
            end
            quick(services, "service_pickup", function() return not Pickup.active() and now.stop.driver == driver and not facts.vehicle end)
        end
        quick(radio, "call_accept", offer)
        quick(radio, "call_decline", offer)
        local pursuit = now.stop.chase ~= nil
        if #root.rows < 2 and K9.available() then
            quick(services, "service_k9", function()
                return not K9.busy() and (now.stop.chase ~= nil) == pursuit and now.stop.driver == driver
            end)
        end
        if driver ~= nil and not now.custody.on and not pursuit then
            quick(radio, "radio_name", function() return licence ~= nil and Lookup.holds() == licence and now.stop.driver == driver end)
            quick(radio, "radio_plate", function() return now.stop.driver == driver and not now.call.priority end)
        end
        if now.call.priority then
            quick(radio, "backup_request", function() return now.call.priority and now.backup.units < Backup.MAX and now.stop.chase == nil end)
        end
    end
    for _, r in standard do
        if r.id == "computer" and (not now.duty.on or not facts.vehicle) then continue end
        if r.id == "street_contact" and (facts.vehicle or not now.duty.on or driver ~= nil or now.custody.on or now.call.stage ~= nil) then continue end
        if not now.duty.on and (r.id == "radio_page" or r.id == "stop_page" or r.id == "services_page" or r.id == "lights_page") then continue end
        table.insert(root.rows, r)
    end
end

-- What is true now for the rows of one page, as the kit wants it.
function Rows.values(page: Menu.Page, facts: Facts): Menu.Values
    local update = updates[page]
    if update ~= nil then
        update()
    end
    local values: Menu.Values = {}
    for _, r in page.rows do
        local action = actions[r.id]
        if action ~= nil then
            local enabled, value, text = action.enabled, action.value, action.text
            values[r.id .. ".enabled"] = enabled == nil or enabled(facts)
            if value ~= nil then
                values[r.id] = value(facts)
            end
            if text ~= nil then
                values[r.id .. ".text"] = text(facts)
            end
        end
    end
    return values
end

-- True when the menu has to close before the row does its work.
function Rows.closes(id: string): boolean
    local action = actions[id]
    return action ~= nil and action.closes == true
end

function Rows.act(id: string, value: any)
    local action = actions[id]
    if action ~= nil then
        action.act(value)
    end
end

return Rows
