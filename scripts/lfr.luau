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
local CareerOffice = require("lfr/career/office")
local CourtOffice = require("lfr/court/office")
if type(kept) == "table" then
    CourtOffice.restore(kept.filings)
end
vise.hot.keep(function(): any
    local out = State.keep()
    CareerOffice.checkpoint()
    out.filings = CourtOffice.keep()
    out.unsaved = Store.keep()
    return out
end)

local Log = require("lfr/core/log")
local Keybinds = require("lfr/core/keybinds")
local Runner = require("lfr/core/runner")
local PatrolTest = require("lfr/core/patrol_test")
local VERSION = require("lfr/version")

-- Our own menu and HUD. Handlers for drawing are only taken while the script loads.
local Panel = require("lfr/ui/panel")
local Cad = require("lfr/cad/cad")
local Focus = require("lfr/contacts/focus")
local Winch = require("lfr/services/winch")
Focus.busy = function(): boolean
    return Panel.has_buttons() or Panel.vise_menu_open() or Cad.has_buttons() or State.now.computer
end
vise.ui.on_hud(function()
    Winch.draw(vise.ui)
    Cad.draw(vise.ui) -- first, the HUD stays readable over it
    Panel.draw(vise.ui)
end)

-- The order matters: a module may use what the ones above it prepared this tick.
Runner.add(require("lfr/world/player"))
Runner.add(require("lfr/world/in_hand").cleanup) -- final sweep after the scene owners stop
Runner.add(require("lfr/core/device"))
Runner.add(require("lfr/ui/notices"))
Runner.add(require("lfr/community/packs"))
Runner.add(require("lfr/duty/assignment"))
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
Runner.add(require("lfr/voice/voice")) -- before the panel, which asks who is still speaking
Runner.add(require("lfr/duty/handheld")) -- after the voices, it waits until all is said
Runner.add(require("lfr/duty/glow"))
Runner.add(require("lfr/duty/arrow"))
Runner.add(require("lfr/duty/travel"))
Runner.add(require("lfr/stop/yield"))
Runner.add(require("lfr/stop/radar"))
Runner.add(require("lfr/stop/stop"))
Runner.add(require("lfr/stop/lookup"))
Runner.add(require("lfr/calls/calls"))
Runner.add(require("lfr/contacts/street"))
Runner.add(require("lfr/backup/backup"))
Runner.add(require("lfr/services/host"))
Runner.add(require("lfr/services/k9"))
Runner.add(require("lfr/services/pickup"))
Runner.add(require("lfr/services/route_probe"))
Runner.add(CourtOffice) -- after the stop and the calls, whose cases it gets
Runner.add(CareerOffice) -- after all that counts toward a shift
Runner.add(require("lfr/test/stage")) -- test builds only, see there
Runner.add(require("lfr/ui/f4_menu"))
Runner.add(Panel)
Runner.add(Cad) -- after the menu, which can open it
Runner.add(PatrolTest)
Runner.add({ name = "keybinds", tick = function(dt: number) -- last, so every module already listens
    if Panel.has_buttons() then
        Keybinds.tick_quiet("menu")
    elseif Cad.has_buttons() then
        Keybinds.tick_quiet("computer")
    else
        Keybinds.tick(dt)
    end
end })

local v = vise.version()
Log.info(string.format("version %s on %s, %s", VERSION, tostring((v :: any).version or "VISE"),
    if resumed then "reloaded" else "fresh start"))

vise.on_tick(function(dt: number)
    -- a stall (loading, alt-tab) must not count as minutes of game time
    local step = if dt > 0 and dt < 0.5 then dt else 1 / 60
    State.now.clock += step
    PatrolTest.interval = dt -- measure before the stall correction
    Runner.tick(step)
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
