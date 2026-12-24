--!strict
-- The yellow lamps at the back of the light bar. The game has them: flash pattern 2 is white to the front and yellow to
-- the back (seen in game, 2026-12-24). While the bar is on, the blinker calls that pattern; it can also be set by hand.
-- This module only says what is wanted, duty/lights does it.
--
-- The pattern has a second number, 0 to 2. Whether that picks the side is not known yet: left and right send 1 and 2.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local Native = require("lfr/world/native")

local Arrow = { name = "arrow", start = nil :: any, tick = nil :: any, stop = nil :: any }

Arrow.PATTERN = 2
Arrow.SIDE = { split = 0, left = 1, right = 2 } :: { [string]: number }

local SETTINGS = { "auto", "left", "right", "split", "off" }
local LEFT, RIGHT = 0xE91D4563, 0xF9C8D7FC -- the game's light groups of the two indicators
local LATCH_S = 1.5 -- a blinker is dark half of the time
local READ_S = 0.1

local setting = "auto"
local clock, next_read = 0.0, 0.0
local left_until, right_until = -1.0, -1.0

function Arrow.setting(): string
    return setting
end

local function group_on(car: string, group: number): boolean
    local _, state = Native.call("VEHICLE::_GET_LIGHTS_STATE", "h,u32->b", car, group)
    local _, flag = Native.call("VEHICLE::_GET_LIGHTS_FLAG", "h,u32->b", car, group)
    return state == true or flag == true
end

-- "left", "right", "split" or nil. `bar` = the light bar is on already.
function Arrow.wanted(car: string, bar: boolean): string?
    if setting ~= "auto" then
        return if setting == "off" then nil else setting
    elseif not bar then
        return nil
    end
    if clock >= next_read then
        next_read = clock + READ_S
        if group_on(car, LEFT) then
            left_until = clock + LATCH_S
        end
        if group_on(car, RIGHT) then
            right_until = clock + LATCH_S
        end
    end
    local l, r = clock < left_until, clock < right_until
    return if l and r then "split" elseif l then "left" elseif r then "right" else nil
end

function Arrow.start()
    local saved = Store.get("arrow_way")
    if type(saved) == "string" and table.find(SETTINGS, saved) ~= nil then
        setting = saved
    end
    Events.on("arrow.next", function()
        setting = SETTINGS[(table.find(SETTINGS, setting) or 0) % #SETTINGS + 1]
        Store.set("arrow_way", setting)
        Log.info("arrow: " .. setting)
        Events.emit("arrow.changed")
    end)
end

function Arrow.tick(dt: number)
    clock += dt
end

return Arrow :: typeof(Arrow) & Types.Module
