--!strict
-- The computer in the patrol car: plates, names, the call you are on and whom you have dealt with. Only in your own patrol
-- car while it stands. Anywhere else you ask dispatch over the radio (stop/lookup).
--
-- It takes the buttons the same way as the menu does (ui/panel): while it is open, and until its buttons are let go, the
-- game and the keys of the mod get nothing. Drawing only replays what the last tick made.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Agencies = require("lfr/data/agencies")
local Assignment = require("lfr/duty/assignment")
local Native = require("lfr/world/native")
local Input = require("lfr/ui/panel_input")
local Panel = require("lfr/ui/panel")
local Paint = require("lfr/ui/kit/paint")
local Portrait = require("lfr/cad/portrait")
local Lookup = require("lfr/stop/lookup")
local Pages = require("lfr/cad/pages")
local Screen = require("lfr/cad/screen")

local t = Text.t

local Cad = { name = "cad", start = nil :: any, tick = nil :: any, stop = nil :: any }

local STANDS_MPS, ROLLS_MPS = 1, 3 -- it opens below the first, and closes above the second
local REFRESH_S = 0.25
local UNSEEN_S = 1 -- as the menu
local LOADS_S = 1.5 -- to wait until the menu that opened it lets go of its buttons

local now = State.now
local asked = 0.0 -- the time left to open
local open, draining, quiet, broken = false, false, false, false
local refresh = 0.0

local tab, inside = 1, false
local path: { { to: string, at: number, first: number } } = {} -- the files that are open, one over the other, and where the marker was before
local at, first = 1, 1
local view: Pages.View = { title = "", rows = {} }
local shown: { Paint.Command } = {}

-- written while drawing, read in the ticks
local view_w, view_h = 0, 0
local drawn_at = -math.huge
local can_draw = false
local draw_error: string? = nil

-- From the drawing handler in lfr.luau, before the HUD: that stays readable next to it.
function Cad.draw(ui: any)
    if broken then
        return
    end
    local ok, err = pcall(function()
        can_draw = Paint.supported(ui)
        if can_draw then
            view_w, view_h = ui.viewport_size()
            if open and Paint.draw(ui, shown) then
                drawn_at = now.clock
            end
        end
    end)
    if not ok then
        broken, draw_error = true, tostring(err)
    end
end

-- True while the keys of the mod have to keep still.
function Cad.has_buttons(): boolean
    return quiet
end

local function tell(id: string)
    Events.emit("notice", { topic = "cad", id = id })
end

-- The patrol car you sit in, or nil.
local function my_car(): string?
    local me = now.player.ped
    local car = if me ~= nil then Native.vehicle(me) else nil
    return if car ~= nil and (car == now.kit.car or car == now.lights.car) then car else nil
end

local function speed(car: string): number
    local ok, mps = Native.call("ENTITY::GET_ENTITY_SPEED", "h->f32", car)
    return if ok and type(mps) == "number" then mps else 0
end

local function game_clock(): string?
    local ok, h = Native.call("CLOCK::GET_CLOCK_HOURS", "->i32")
    local ok_m, m = Native.call("CLOCK::GET_CLOCK_MINUTES", "->i32")
    return if ok and ok_m and type(h) == "number" and type(m) == "number" then string.format("%02d:%02d", h, m) else nil
end

local function can_stand_on(r: Pages.Row): boolean
    return r.kind ~= "head"
end

-- Makes the page anew. The marker stays on its row, or on the nearest one it can stand on.
local function prepare()
    refresh = REFRESH_S
    local file = path[#path]
    view = Pages.view(Pages.TABS[tab], if file ~= nil then file.to else nil)
    local rows = view.rows
    at = math.clamp(at, 1, math.max(1, #rows))
    while at < #rows and not can_stand_on(rows[at]) do
        at += 1
    end
    local top = at
    while top > 1 and not can_stand_on(rows[top - 1]) do -- its heading shows too
        top -= 1
    end
    first = math.clamp(first, math.max(1, at - Screen.ROWS + 1), top)
    first = math.min(first, math.max(1, #rows - Screen.ROWS + 1))
    local agency = Agencies.get(now.duty.agency)
    shown = Screen.commands(view_w, view_h, { tab = tab, view = view, inside = inside, at = at, first = first,
        unit = Assignment.unit(agency), clock = game_clock() })
end

local function close(why: string?)
    if open then
        open, now.computer, shown = false, false, {}
        if why ~= nil then
            Log.info("cad: closed, " .. why)
        end
    end
end

local function try_open(dt: number)
    if asked <= 0 then
        return
    elseif Panel.has_buttons() then -- the menu it was opened from
        asked -= dt
        return
    end
    asked = 0
    local me = now.player.ped
    if me == nil or not now.player.visible or Native.is_dead(me) then
        return
    elseif not now.duty.on then
        tell("car.off_duty")
        return
    end
    local car = my_car()
    if car == nil then
        tell("cad.not_in_car")
        return
    elseif speed(car) > STANDS_MPS then
        tell("cad.driving")
        return
    end
    if broken or not can_draw or Screen.scale(view_w, view_h) <= 0 or not Input.block() then
        tell("cad.failed")
        Log.info(string.format("cad: did not open, screen %d x %d, %s", view_w, view_h, draw_error or "no error"))
        return
    end
    open, draining, now.computer = true, true, true
    drawn_at = now.clock
    path, inside, at, first = {}, false, 1, 1
    -- what you most likely came for
    tab = if now.stop.driver ~= nil then 2 elseif now.call.stage ~= nil then 1 else tab
    Input.settle()
    prepare()
end

local function must_close(): string?
    local me = now.player.ped
    if me == nil or not now.player.visible or not now.duty.on then
        return "no officer on duty"
    elseif Native.is_dead(me) then
        return "dead"
    elseif broken or now.clock - drawn_at > UNSEEN_S then
        return "it is not drawn"
    elseif Panel.vise_menu_open() then
        return "VISE's menu is open"
    end
    local car = my_car()
    if car == nil then
        return "you left the car"
    elseif speed(car) > ROLLS_MPS then
        return "the car drives"
    end
    return nil
end

local function move(step: number)
    local rows = view.rows
    local to = at + step
    while rows[to] ~= nil and not can_stand_on(rows[to]) do
        to += step
    end
    if rows[to] ~= nil then
        at = to
    elseif step < 0 then
        first = 1
    end
end

local function back()
    local file = table.remove(path)
    if file ~= nil then
        at, first = file.at, file.first
    elseif inside then
        inside, at, first = false, 1, 1
    else
        close()
    end
end

local function press(action: string)
    if action == "back" then
        back()
    elseif action == "left" then
        if inside then
            back()
        end
    elseif not inside then
        if action == "up" or action == "down" then
            tab = math.clamp(tab + (if action == "up" then -1 else 1), 1, #Pages.TABS)
        else
            inside, at, first = true, 1, 1
        end
    elseif action == "up" then
        move(-1)
    elseif action == "down" then
        move(1)
    else
        local r = view.rows[at]
        if r == nil or r.enabled == false then
            return
        elseif r.kind == "link" and r.to ~= nil then
            table.insert(path, { to = r.to, at = at, first = first })
            at, first = 1, 1
        elseif r.kind == "action" and r.act ~= nil and action == "select" then
            r.act()
        end
    end
end

function Cad.start()
    Events.on("key.computer", function()
        if open then
            close()
        else
            asked = LOADS_S
        end
    end)
    Events.on("module.failed", function(name: any)
        if name == Cad.name then -- no more ticks: give the buttons back
            close("it failed")
            broken, draining, quiet = true, false, false
        end
    end)
end

function Cad.tick(dt: number)
    if not now.duty.on then
        Portrait.reset()
    elseif not open and not broken and can_draw and now.player.visible then
        Portrait.tick(Lookup.holds(), now.player.ped, view_w, view_h, dt)
    end
    quiet = false
    if broken and draw_error ~= nil then
        Log.once("cad.draw", "cad: drawing failed, the computer is off: " .. draw_error)
    end
    try_open(dt)
    if not draining then
        return
    end
    quiet = true
    Input.block()
    for _, action in Input.poll(dt) do
        if open then
            press(action)
            refresh = 0
        end
    end
    if open then
        local why = must_close()
        refresh -= dt
        if why ~= nil then
            close(why)
        elseif refresh <= 0 then
            prepare()
        end
    end
    if not open and not Input.any_held() then
        draining = false
    end
end

function Cad.stop(_reason: string)
    Portrait.reset()
    close()
end

return Cad :: typeof(Cad) & Types.Module
