--!strict
-- Our own menu and HUD in the game: the kit in ui/kit draws them, this module feeds it and gives it the buttons.
-- The F4 menu does the same things and needs none of this, so whatever goes wrong here, that one is left.
--
-- While the menu is open, and until its buttons are let go afterwards, the game and the keys of the mod get nothing.
-- Drawing happens apart from the ticks: `draw` only replays what the last tick made, and calls nothing in the game.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Keybinds = require("lfr/core/keybinds")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Store = require("lfr/core/store")
local Text = require("lfr/core/text")
local Agencies = require("lfr/data/agencies")
local Assignment = require("lfr/duty/assignment")
local Talk = require("lfr/stop/talk")
local Native = require("lfr/world/native")
local Input = require("lfr/ui/panel_input")
local Rows = require("lfr/ui/panel_rows")
local Kit = require("lfr/ui/kit/kit")
local Hud = require("lfr/ui/kit/hud")

local t = Text.t

local Panel = { name = "panel", start = nil :: any, tick = nil :: any, stop = nil :: any }

local SAVED = "hud_layout"
local REFRESH_S = 0.1
local UNSEEN_S = 1 -- a menu that is not drawn for this long closes: nobody can see it, and it holds the buttons
local VISE_MENU_S = 0.25 -- since VISE last drew its own menu
local LINE_MIN_S, LINE_CHAR_S = 2.5, 0.06 -- how long a line of speech stays
local LINE_MAX_S = 30 -- a line that is spoken goes when it is said, or after this
local MAX_LINES = 6

local now = State.now
local kit: Kit.State? = nil
local facts: Rows.Facts = { vehicle = false, lights = false, stage = nil }
local refresh = 0.0
local quiet = false -- the menu has the buttons in this tick
local broken = false

-- written while drawing, read in the ticks
local screen: any = nil
local view_w, view_h = 0, 0
local drawn_at = -math.huge
local vise_menu_at = -math.huge
local draw_error: string? = nil

-- What people say, the first one is on the screen. voice: from voice/voice, when somebody is heard saying it.
type Line = { speaker: string, text: string, preview: boolean, voice: { over: boolean, spoken: boolean }?,
    radio: { current: boolean, expires: number }? }
local lines: { Line } = {}
local line_left = 0.0

function Panel.vise_menu()
    vise_menu_at = now.clock
end
vise.ui.on_menu(Panel.vise_menu)

function Panel.vise_menu_open(): boolean
    return now.clock - vise_menu_at < VISE_MENU_S
end

-- From the drawing handler in lfr.luau.
function Panel.draw(ui: any)
    local k = kit
    if k == nil or broken then
        return
    end
    local ok, err = pcall(function()
        screen = ui
        view_w, view_h = ui.viewport_size()
        if Kit.draw(k, ui, now.computer) then
            drawn_at = now.clock
        end
    end)
    if not ok then
        broken, draw_error = true, tostring(err)
    end
end

-- True while the keys of the mod have to keep still.
function Panel.has_buttons(): boolean
    return quiet
end

local function is_open(): boolean
    return kit ~= nil and kit.menu.opened
end

local function save_layout(k: Kit.State)
    local out = {}
    for id, p in k.hud do
        out[id] = { x = p.x, y = p.y, scale = p.scale, visible = p.visible }
    end
    Store.set(SAVED, out)
end

local function load_layout(k: Kit.State)
    local saved = Store.get(SAVED)
    if type(saved) ~= "table" then
        return
    end
    for id, p in saved do
        if type(id) == "string" and type(p) == "table" then
            for _, field in { "x", "y", "scale", "visible" } do
                Kit.setWidget(k, id, field, p[field]) -- refuses what does not fit
            end
        end
    end
end

local function reset_layout()
    local k = kit
    if k ~= nil then
        for id, p in Hud.defaults() do
            for field, value in p :: any do
                Kit.setWidget(k, id, field, value)
            end
        end
        Store.set(SAVED, nil)
    end
end

local function look()
    local me = now.player.ped
    local vehicle = if me ~= nil then Native.vehicle(me) else nil
    facts.vehicle = vehicle ~= nil
    facts.lights = now.duty.on and vehicle ~= nil and vehicle == now.lights.car
end

local SIDES: { [number]: string } = { [0] = "off", "left", "right", "out" }

local function radar_car(r: Types.RadarReading?): Hud.RadarCar?
    if r == nil then
        return nil
    end
    local fast = r.limit ~= nil and r.line ~= nil and r.mph > r.line -- traffic that is only above the sign stays plain
    return { mph = r.mph, over = if fast and r.limit ~= nil then r.mph - r.limit else nil, speeding = r.over,
        limit = r.limit, posted = r.posted }
end

-- A crossing car may have a different limit, or none at all.
local function radar(): Hud.Radar?
    local r = now.radar
    if not r.on then
        return nil
    end
    return { limit = r.limit, posted = r.posted, front = radar_car(r.front), rear = radar_car(r.rear) }
end

local function call_stage(call: string?): string?
    return if call == nil then nil elseif now.call.talking then t("panel.call.talking")
        elseif call == "offered" then t("panel.call.offered", { key = Keybinds.label("accept", now.pad) })
        elseif call == "en_route" then t("panel.call.en_route") else t("panel.call.on_scene")
end

local function snapshot(): Hud.Snapshot?
    if not (Settings.get("hud") and now.duty.on and now.player.visible and now.player.ped ~= nil) then
        return nil
    end
    local agency = Agencies.get(now.duty.agency)
    local stage = facts.stage
    local call = now.call.stage -- a traffic stop on the way to one comes first
    return {
        visible = true,
        vehicle = facts.lights,
        unit = Assignment.unit(agency),
        pursuit = stage == "chase",
        status = t(if stage ~= nil then "panel.busy" elseif call ~= nil and call ~= "offered" then "panel.on_call"
            elseif now.custody.on or not now.call.automatic or not Settings.get("callouts") then "panel.radio.busy" else "panel.on_duty"),
        lights = if now.lights.red_blue then "on" else "off",
        siren = if now.lights.siren then "on" else "off",
        direction = SIDES[now.lights.yellow],
        stopActive = stage ~= nil or call ~= nil,
        stopTitle = if stage == nil and call ~= nil then t(if call == "offered" then "panel.call.new" else "panel.call") else nil,
        stopStage = if stage == nil then call_stage(call) elseif Talk.is_on() then t("panel.stage.talking")
            elseif stage == "parked" then t("panel.stage.parked")
            elseif stage == "chase" then t("panel.stage.chase")
            elseif stage == "arrest" then t("panel.stage.arrest")
            elseif stage == "transport" then t("panel.stage.transport") else t("panel.stage.pulling_over"),
        radar = radar(),
        subtitle = if lines[1] ~= nil then { speaker = lines[1].speaker, text = lines[1].text } else nil,
    }
end

local function page_values(k: Kit.State): any
    local page = k.menu.stack[#k.menu.stack].page
    return Rows.values(k.menu.pages[page], facts)
end

local function open()
    local k = kit
    if k == nil then
        return
    elseif is_open() then
        Kit.close(k)
        return
    elseif not now.player.visible or now.player.ped == nil or Native.is_dead(now.player.ped) or Talk.is_on() or now.call.talking
        or now.computer or Panel.vise_menu_open() then
        return -- another menu has the buttons, or there is nobody to play
    end
    if broken or now.clock - drawn_at > UNSEEN_S or not Kit.open(k, screen, Input.block()) then
        Events.emit("notice", { topic = "panel", id = "panel.failed" })
        Log.info(string.format("panel: did not open, screen %d x %d, %s", view_w, view_h, draw_error or "no error"))
        return
    end
    look()
    Rows.context(k.menu.pages, facts)
    drawn_at, refresh, quiet = now.clock, 0, true
    Input.settle()
end

local function must_close(): string?
    local me = now.player.ped
    if me == nil or not now.player.visible then
        return "no player"
    elseif Native.is_dead(me) then
        return "dead"
    elseif Panel.vise_menu_open() then
        return "VISE's menu is open"
    elseif Talk.is_on() or now.call.talking then
        return "a talk is open"
    elseif now.clock - drawn_at > UNSEEN_S then
        return "it is not drawn"
    end
    return nil
end

local function run_menu(k: Kit.State, dt: number)
    Input.block()
    local pressed = Input.poll(dt)
    if is_open() then
        local why = must_close()
        if why ~= nil then
            Log.info("panel: closed, " .. why)
            Kit.close(k)
        end
        for _, action in pressed do
            if not is_open() then
                break
            end
            local intent = Kit.input(k, action, page_values(k))
            refresh = 0
            if intent ~= nil and intent.kind == "hud_layout" then
                save_layout(k)
            elseif intent ~= nil then
                if Rows.closes(intent.id) then
                    Kit.close(k)
                end
                Rows.act(intent.id, intent.value)
            end
        end
    end
    quiet = Kit.blockInputTick(k, Input.any_held())
end

-- Start the reading clock when this caption reaches the screen. A voice
-- already finished behind another caption must not erase it on the next tick.
local function begin_line()
    local line = lines[1]
    refresh = 0
    if line == nil then
        line_left = 0
        return
    end
    line_left = math.max(LINE_MIN_S, #line.text * LINE_CHAR_S)
    if line.voice ~= nil and line.voice.over then line.voice = nil end
end

local function prune_radio()
    for i = #lines, 1, -1 do
        local l = lines[i]
        local tag, voice = l.radio, l.voice
        if tag ~= nil and (not tag.current or now.clock >= tag.expires) and (voice == nil or not voice.spoken or voice.over) then
            table.remove(lines, i)
            if i == 1 then begin_line() end
        end
    end
end

local function run_lines(dt: number)
    prune_radio()
    local line = lines[1]
    if line == nil then
        return
    end
    line_left -= dt
    local voice = line.voice
    local gone = line_left <= 0
    if voice ~= nil and (voice.spoken or not voice.over) then -- else nobody said it, and it stays as long as it takes to read
        gone = voice.over or line_left <= math.max(LINE_MIN_S, #line.text * LINE_CHAR_S) - LINE_MAX_S
    end
    if gone then
        table.remove(lines, 1)
        begin_line()
    end
end

function Panel.start()
    local k = Kit.new(Rows.pages(reset_layout), "root")
    load_layout(k)
    kit = k
    Events.on("key.menu", open)
    Events.on("key.hud", function()
        Settings.set("hud", not Settings.get("hud"))
    end)
    Events.on("stop.stage", function(stage: any)
        facts.stage, refresh = stage, 0
    end)
    Events.on("speech", function(e: any)
        if not now.subtitles then
            return
        end
        prune_radio()
        -- A voice test has the HUD to itself or gives way immediately, even while its audio is loading.
        local first = lines[1]
        if first ~= nil and first.preview then
            table.clear(lines)
        elseif first ~= nil and e.preview then
            return
        end
        local parts = string.split(e.body, "\n")
        local reply_only = #lines == MAX_LINES - 1 and e.radio == nil and Text.exchange(parts)
        for i, part in parts do
            if i == 1 and reply_only then continue end
            local tag = if type(e.radio) == "table" then e.radio[i] else nil
            if tag ~= nil and (not tag.current or now.clock >= tag.expires) then continue end
            if #lines < MAX_LINES then
                local who, said = string.match(part, "^([^:]+): (.+)$")
                local text = said or part
                -- the driver goes by the name on the licence once you have seen it, which is the title
                local driver = who == nil or who .. ": " == t("talk.driver", { line = "" })
                table.insert(lines, { speaker = if driver then e.title else who :: string, text = text, preview = e.preview == true,
                    radio = tag, voice = if e.voices ~= nil then e.voices[i] else nil })
                if #lines == 1 then begin_line() end
            end
        end
        refresh = 0
    end)
    Events.on("module.failed", function(name: any)
        if name == Panel.name then -- no more ticks: give the buttons back
            quiet, broken, now.subtitles = false, true, false
            Kit.close(k)
        end
    end)
end

function Panel.tick(dt: number)
    local k = kit
    if k == nil then
        return
    end
    if broken then
        if draw_error ~= nil then
            Log.once("panel.draw", "panel: drawing failed, the menu and the HUD are off: " .. draw_error)
        end
        Kit.close(k)
    end
    if view_w ~= k.width or view_h ~= k.height then
        Kit.resize(k, view_w, view_h)
        refresh = 0
    end
    quiet = false
    if Kit.inputBusy(k) then
        run_menu(k, dt)
    end
    run_lines(dt)
    refresh -= dt
    if refresh <= 0 then
        refresh = REFRESH_S
        look()
        local shown = snapshot()
        if shown == nil or not k.hud.subtitle.visible then
            table.clear(lines)
            line_left = 0
        end
        now.subtitles = shown ~= nil and not broken and k.hud.subtitle.visible and now.clock - drawn_at < UNSEEN_S
        Kit.prepareHud(k, shown)
        if is_open() then
            Kit.prepareMenu(k, page_values(k))
        end
    end
end

return Panel :: typeof(Panel) & Types.Module
