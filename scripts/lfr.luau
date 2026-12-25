--!strict
-- Leonida First Responder: play as a police officer in GTA VI (VISE Luau mod). GPL-3.0, see LICENSE and NOTICE.md.
--
-- This file only loads the modules, in order, and runs their ticks. Features live in lib/lfr/, one job per module:
-- a module owns its part of the state (lib/lfr/core/types) and tells the others what happened with events
-- (lib/lfr/core/events).
local State = require("lfr/core/state")
local Store = require("lfr/core/store")
local kept: any = vise.hot.take()
local resumed = State.restore(kept) -- before the modules load, they may look at the state
if type(kept) == "table" then
    Store.restore(kept.unsaved) -- and at the saved data, which the old version may not have written yet
end
vise.hot.keep(function(): any
    local out = State.keep()
    out.unsaved = Store.keep()
    return out
end)

local Log = require("lfr/core/log")
local Keybinds = require("lfr/core/keybinds")
local Runner = require("lfr/core/runner")
local VERSION = require("lfr/version")

local hud_loaded, Hud = pcall(require, "lfr/ui/hud")
local Native = require("lfr/world/native")
local hud_snapshot: any = nil
local hud_ui = vise.ui
-- The optional pixel text API is not in the pinned VISE declarations.
local hud_ready = hud_loaded and hud_ui ~= nil and hud_ui.on_hud ~= nil
    and hud_ui.draw_rect ~= nil and (hud_ui :: any).draw_text_px ~= nil and hud_ui.viewport_size ~= nil
if hud_ready then
    hud_ready = pcall(hud_ui.on_hud, function()
        if hud_ready then
            local ok = pcall(function() Hud.draw(hud_ui, hud_snapshot) end)
            if not ok then
                hud_ready = false
                hud_snapshot = nil
            end
        end
    end)
end

-- The order matters: a module may use what the ones above it prepared this tick.
Runner.add(require("lfr/world/player"))
Runner.add(require("lfr/core/device"))
Runner.add(require("lfr/ui/notices"))
Runner.add(require("lfr/duty/duty"))
Runner.add(require("lfr/duty/officers"))
Runner.add(require("lfr/duty/bystanders"))
Runner.add(require("lfr/duty/stations"))
Runner.add(require("lfr/duty/gates"))
Runner.add(require("lfr/duty/body"))
Runner.add(require("lfr/duty/uniform"))
Runner.add(require("lfr/duty/gear"))
Runner.add(require("lfr/duty/real_cars"))
Runner.add(require("lfr/duty/car"))
Runner.add(require("lfr/duty/lamps"))
Runner.add(require("lfr/duty/lights"))
Runner.add(require("lfr/duty/siren"))
Runner.add(require("lfr/duty/glow"))
Runner.add(require("lfr/duty/arrow"))
Runner.add(require("lfr/duty/travel"))
Runner.add(require("lfr/stop/yield"))
Runner.add(require("lfr/stop/stop"))
Runner.add(require("lfr/ui/f4_menu"))
Runner.add({ name = "keybinds", tick = Keybinds.tick }) -- last, so every module already listens

local v = vise.version()
Log.info(string.format("version %s on %s, %s", VERSION, tostring((v :: any).version or "VISE"),
    if resumed then "reloaded" else "fresh start"))

vise.on_tick(function(dt: number)
    -- a stall (loading, alt-tab) must not count as minutes of game time
    local step = if dt > 0 and dt < 0.5 then dt else 1 / 60
    State.now.clock += step
    Runner.tick(step)
    if hud_ready then
        local ok, snap = pcall(function()
            local now = State.now
            local player = now.player
            local ped = player and player.ped
            local vehicle = if ped ~= nil and now.duty and now.duty.on and player.visible then Native.vehicle(ped) else nil
            return Hud.capture(now, vehicle)
        end)
        if ok then
            hud_snapshot = snap
        else
            hud_snapshot = nil
            hud_ready = false
        end
    end

    Store.tick(step)
    Log.flush()
end)

vise.on_unload(function(reason: string)
    Runner.stop(reason)
    if reason ~= "reload" then
        Store.flush() -- on a reload the save file already belongs to the new version, see Store.keep above
    end
    Log.flush(16)
end)
