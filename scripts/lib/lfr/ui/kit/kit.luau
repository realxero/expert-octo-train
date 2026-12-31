--!strict
local Theme = require("lfr/ui/kit/theme")
local Paint = require("lfr/ui/kit/paint")
local Menu = require("lfr/ui/kit/menu")
local Hud = require("lfr/ui/kit/hud")
local Pages = require("lfr/ui/kit/pages")
local Kit = {}
export type State = {menu: Menu.State, hud: Hud.Config, menuCommands: {Paint.Command}, hudCommands: {Paint.Command}, captionCommands: {Paint.Command}, mode: string, width: number, height: number,
    layout: Menu.Layout?, bounds: {[string]: Paint.Box}, placementDirty: boolean, blocking: boolean}

function Kit.new(pages: Menu.Pages?, root: string?): State
    return {menu = Menu.new(pages or Pages.make(), root or "root"), hud = Hud.defaults(),
        menuCommands = {}, hudCommands = {}, captionCommands = {}, mode = "full", width = 0, height = 0, layout = nil, bounds = {}, placementDirty = true, blocking = false}
end

function Kit.close(state: State)
    Menu.close(state.menu)
    state.menuCommands = {}
end

-- Host must confirm input isolation before opening. No input is captured here.
function Kit.open(state: State, ui: any, inputIsolated: boolean): boolean
    if not state.layout or not inputIsolated or not Paint.supported(ui) then Kit.close(state); return false end
    Menu.open(state.menu)
    state.blocking = true
    return true
end

-- Host continues polling during the close/release interval. These are pure
-- ownership signals; the native blocker and input poll belong to the host tick.
function Kit.inputBusy(state: State): boolean
    return state.menu.opened or state.blocking
end

-- Call once per tick after polling and dispatching menu edges. Block the
-- closing tick and the first confirmed release tick as well. Unknown while
-- disconnected/unreadable must not be mistaken for a confirmed release.
function Kit.blockInputTick(state: State, anyHeld: boolean?): boolean
    local block = Kit.inputBusy(state)
    if state.menu.opened then
        state.blocking = true
    elseif state.blocking and anyHeld == false then
        state.blocking = false
    end
    return block
end

function Kit.resize(state: State, w: number, h: number)
    if w == state.width and h == state.height then return end
    state.width, state.height = w, h
    state.layout = Menu.layout(w, h)
    state.placementDirty = true
    state.menuCommands, state.hudCommands, state.captionCommands = {}, {}, {}
    if not state.layout then Kit.close(state) end
end

local function valuesFor(state: State, external: Menu.Values): Menu.Values
    local values: Menu.Values = {}
    for k, v in pairs(external) do values[k] = v end
    for id, p in pairs(state.hud) do
        local prefix = "hud."..id.."."
        values[prefix.."visible"], values[prefix.."x"], values[prefix.."y"], values[prefix.."scale"] = p.visible, p.x, p.y, p.scale
    end
    return values
end

function Kit.setWidget(state: State, id: string, field: string, value: any): boolean
    if not Hud.set(state.hud, id, field, value) then return false end
    state.placementDirty = true
    return true
end

function Kit.input(state: State, action: string, external: Menu.Values): Menu.Intent?
    local layout = state.layout
    if not layout then return nil end
    local intent = Menu.input(state.menu, action, layout.capacity, valuesFor(state, external))
    if not state.menu.opened then Kit.close(state) end
    if intent then
        local id, key = string.match(intent.id, "^hud%.([%w_]+)%.([%w_]+)$")
        if id and key then
            if Kit.setWidget(state, id, key, intent.value) then
                -- The local change is already applied; the host may persist it.
                local applied: Menu.Intent = {id = intent.id, kind = "hud_layout", value = intent.value}
                return applied
            end
            return nil
        end
    end
    return intent
end

local function refreshBounds(state: State, mode: string)
    if state.placementDirty or state.mode ~= mode then
        state.mode = mode
        state.bounds = Hud.bounds(state.hud, state.width, state.height, mode)
        state.placementDirty = false
    end
end

-- Host calls when menu state or external values change, not on every frame.
-- HUD settings include an always-visible sample preview using actual geometry.
function Kit.prepareMenu(state: State, external: Menu.Values)
    local commands: {Paint.Command} = {}
    local layout = state.layout
    if layout and state.menu.opened then
        Menu.prepare(state.menu, layout, valuesFor(state, external), commands)
        local page = state.menu.stack[#state.menu.stack].page
        local part = string.match(page, "^hud%.([%w_]+)$")
        if page == "hud" or (part and state.hud[part]) then
            local s = layout.scale
            local x = layout.x+layout.width+Theme.previewGap*s
            local reserved = 0
            if #state.captionCommands > 0 then reserved = (Theme.captionHeight + Theme.previewGap)*s end
            local panel = Paint.box(x, layout.y, state.width-layout.x-x, state.height-2*layout.y-reserved)
            local sample = Hud.bounds(state.hud, state.width, state.height)
            Hud.preview(state.hud, state.width, state.height, sample, panel, part, commands, s)
        end
    end
    state.menuCommands = commands
end

-- Host calls when snapshot or widget settings change; geometry is cached.
function Kit.prepareHud(state: State, snapshot: Hud.Snapshot?)
    refreshBounds(state, Hud.mode(state.hud, snapshot))
    local captions: {Paint.Command} = {}
    local commands: {Paint.Command} = {}
    Hud.prepare(state.hud, state.width, state.height, snapshot, commands, state.bounds, false, captions)
    state.captionCommands = captions
    state.hudCommands = commands
end

-- Only replay cached commands. A mismatched viewport or missing text API is
-- a failed draw; host must close and release any menu input lease on failure.
function Kit.draw(state: State, ui: any, computer: boolean?): boolean
    if not Paint.supported(ui) then return false end
    local w, h = ui.viewport_size()
    if w ~= state.width or h ~= state.height or Paint.scale(w, h) <= 0 then return false end
    -- CAD can open after this tick's HUD preparation. Pick a cached list at draw time.
    if computer then return Paint.draw(ui, state.captionCommands) end
    if state.menu.opened then
        if #state.menuCommands == 0 then return false end
        return Paint.draw(ui, state.menuCommands) and Paint.draw(ui, state.captionCommands)
    end
    return Paint.draw(ui, state.hudCommands)
end

return Kit
