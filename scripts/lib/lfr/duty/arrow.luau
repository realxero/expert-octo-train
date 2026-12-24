--!strict
-- The yellow lamps at the back of the light bar. The game has them: flash pattern 2 is white to the front and yellow to
-- the back. While the bar is on, the blinker calls that pattern, and the menu can switch it on for the moment.
-- This module only says what is wanted, duty/lights does it.
--
-- That pattern has no left or right. For one side alone there is a plugin, see duty/lamps.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local Native = require("lfr/world/native")
local Lamps = require("lfr/duty/lamps")

local Arrow = { name = "arrow", start = nil :: any, tick = nil :: any, stop = nil :: any }

Arrow.PATTERN = 2
Arrow.by_hand = Lamps.OFF -- the side chosen in the menu, until the next change of the lights

local SAVED = "yellow_with_blinker"
local LEFT, RIGHT = 0xE91D4563, 0xF9C8D7FC -- the game's light groups of the two indicators
local LATCH_S = 1.5 -- a blinker is dark half of the time
local READ_S = 0.1

local with_blinker = true
local clock, next_read = 0.0, 0.0
local lit_until = -1.0
local lit = Lamps.OFF

function Arrow.with_blinker(): boolean
    return with_blinker
end

local function group_on(car: string, group: number): boolean
    local _, state = Native.call("VEHICLE::_GET_LIGHTS_STATE", "h,u32->b", car, group)
    local _, flag = Native.call("VEHICLE::_GET_LIGHTS_FLAG", "h,u32->b", car, group)
    return state == true or flag == true
end

-- Which side. `bar` = the light bar is on already.
function Arrow.wanted(car: string, bar: boolean): number
    if Arrow.by_hand ~= Lamps.OFF then
        return Arrow.by_hand
    elseif not bar or not with_blinker then
        return Lamps.OFF
    end
    if clock >= next_read then
        next_read = clock + READ_S
        local now = (if group_on(car, LEFT) then Lamps.LEFT else 0) + (if group_on(car, RIGHT) then Lamps.RIGHT else 0)
        if now ~= Lamps.OFF then
            lit, lit_until = now, clock + LATCH_S
        end
    end
    return if clock < lit_until then lit else Lamps.OFF
end

function Arrow.start()
    with_blinker = Store.get(SAVED) ~= false
    Events.on("arrow.next", function()
        with_blinker = not with_blinker
        Store.set(SAVED, with_blinker)
        Log.info("arrow: with the blinker " .. tostring(with_blinker))
        Events.emit("arrow.changed")
    end)
end

function Arrow.tick(dt: number)
    clock += dt
end

return Arrow :: typeof(Arrow) & Types.Module
