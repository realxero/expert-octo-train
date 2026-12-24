--!strict
-- The yellow lamps at the back of the light bar. The game has them: flash pattern 2 is white to the front and yellow to
-- the back. While the bar is on, the blinker calls that pattern, and the menu can switch it on for the moment.
-- This module only says what is wanted, duty/lights does it.
--
-- There is no left or right: the pattern has a second number, but all its values look the same (seen in game, 2026-12-24).
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local Native = require("lfr/world/native")

local Arrow = { name = "arrow", start = nil :: any, tick = nil :: any, stop = nil :: any }

Arrow.PATTERN = 2
Arrow.by_hand = false -- switched on in the menu, until the next change of the lights

local SAVED = "yellow_with_blinker"
local LEFT, RIGHT = 0xE91D4563, 0xF9C8D7FC -- the game's light groups of the two indicators
local LATCH_S = 1.5 -- a blinker is dark half of the time
local READ_S = 0.1

local with_blinker = true
local clock, next_read = 0.0, 0.0
local lit_until = -1.0

function Arrow.with_blinker(): boolean
    return with_blinker
end

local function group_on(car: string, group: number): boolean
    local _, state = Native.call("VEHICLE::_GET_LIGHTS_STATE", "h,u32->b", car, group)
    local _, flag = Native.call("VEHICLE::_GET_LIGHTS_FLAG", "h,u32->b", car, group)
    return state == true or flag == true
end

-- `bar` = the light bar is on already.
function Arrow.wanted(car: string, bar: boolean): boolean
    if Arrow.by_hand then
        return true
    elseif not bar or not with_blinker then
        return false
    end
    if clock >= next_read then
        next_read = clock + READ_S
        if group_on(car, LEFT) or group_on(car, RIGHT) then
            lit_until = clock + LATCH_S
        end
    end
    return clock < lit_until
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
