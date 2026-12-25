--!strict
local Paint = require("lfr/ui/kit/paint")
local Menu = require("lfr/ui/kit/menu")
local Hud = require("lfr/ui/kit/hud")
local Pages = require("lfr/ui/kit/pages")
local Kit = {}
export type State = {menu: Menu.State, hud: Hud.Config, menuCommands: {Paint.Command}, hudCommands: {Paint.Command}, width: number, height: number,
    layout: Menu.Layout?, bounds: {[string]: Paint.Box}, placementDirty: boolean}

function Kit.new(pages: Menu.Pages?, root: string?): State
    return {menu = Menu.new(pages or Pages.make(), root or "root"), hud = Hud.defaults(),
        menuCommands = {}, hudCommands = {}, width = 0, height = 0, layout = nil, bounds = {}, placementDirty = true}
end

function Kit.close(state: State)
    Menu.close(state.menu)
    state.menuCommands = {}
end

-- Host must confirm input isolation before opening. No input is captured here.
function Kit.open(state: State, ui: any, inputIsolated: boolean): boolean
    if not state.layout or not inputIsolated or not Paint.supported(ui) then Kit.close(state); return false end
    Menu.open(state.menu)
    return true
end

function Kit.resize(state: State, w: number, h: number)
    if w == state.width and h == state.height then return end
    state.width, state.height = w, h
    state.layout = Menu.layout(w, h)
    state.placementDirty = true
    state.menuCommands, state.hudCommands = {}, {}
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
        if id and key and Kit.setWidget(state, id, key, intent.value) then return nil end
    end
    return intent
end

-- Host calls when menu state or external values change, not on every frame.
function Kit.prepareMenu(state: State, external: Menu.Values)
    local commands: {Paint.Command} = {}
    if state.layout then Menu.prepare(state.menu, state.layout, valuesFor(state, external), commands) end
    state.menuCommands = commands
end

-- Host calls when snapshot or widget settings change; geometry is cached.
function Kit.prepareHud(state: State, snapshot: Hud.Snapshot?)
    if state.placementDirty then
        state.bounds = Hud.bounds(state.hud, state.width, state.height)
        state.placementDirty = false
    end
    local commands: {Paint.Command} = {}
    Hud.prepare(state.hud, state.width, state.height, snapshot, commands, state.bounds)
    state.hudCommands = commands
end

-- Only replay cached commands. A mismatched viewport or missing text API is
-- a failed draw; host must close and release any menu input lease on failure.
function Kit.draw(state: State, ui: any): boolean
    if not Paint.supported(ui) then return false end
    local w, h = ui.viewport_size()
    if w ~= state.width or h ~= state.height or Paint.scale(w, h) <= 0 then return false end
    -- The menu takes visual precedence to avoid overlaying the HUD.
    if state.menu.opened then
        if #state.menuCommands == 0 then return false end
        return Paint.draw(ui, state.menuCommands)
    end
    return Paint.draw(ui, state.hudCommands)
end

return Kit
