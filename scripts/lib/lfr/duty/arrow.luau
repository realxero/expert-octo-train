--!strict
-- What the light bar shows as a turn signal: the car's own blinker and hazard lights say it, or the menu.
-- This module only says what is wanted, duty/lights does it.
--
-- For the running yellow light there is a plugin, see duty/lamps. Without it, or in a car it does not know, there is only
-- the game's flash pattern 2, white to the front and yellow to the back, without a left or a right.
local Types = require("lfr/core/types")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local Native = require("lfr/world/native")
local Lamps = require("lfr/duty/lamps")

local Arrow = { name = "arrow", start = nil :: any, tick = nil :: any, stop = nil :: any }

Arrow.PATTERN = 2
Arrow.by_hand = Lamps.OFF -- the side chosen in the menu, until it is taken back or the lights go off

local SAVED = "yellow_with_blinker"
-- The game's light groups of the two blinkers and of the hazard lights. In the game's own code the hazards switch the
-- blinkers off and the other way round.
local LEFT, RIGHT, HAZARDS = 0xE91D4563, 0xF9C8D7FC, 0x45497C0D
local LATCH_S = 0.8 -- should the game report a blinker as dark between two flashes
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

-- Which side.
function Arrow.wanted(car: string): number
    if Arrow.by_hand ~= Lamps.OFF then
        return Arrow.by_hand
    elseif not with_blinker then
        return Lamps.OFF
    end
    if clock >= next_read then
        next_read = clock + READ_S
        local now = if group_on(car, HAZARDS) then Lamps.BOTH
            else (if group_on(car, LEFT) then Lamps.LEFT else 0) + (if group_on(car, RIGHT) then Lamps.RIGHT else 0)
        if now ~= Lamps.OFF then
            lit, lit_until = now, clock + LATCH_S
        end
    end
    return if clock < lit_until then lit else Lamps.OFF
end

-- The hazard lights on or off, the bar follows them.
function Arrow.hazards(car: string)
    local on = not group_on(car, HAZARDS)
    for _, group in { LEFT, RIGHT } do
        if on and group_on(car, group) then
            Native.call("VEHICLE::_SET_LIGHTS_STATE", "h,u32,b,i32,i32->", car, group, false, 0, 0)
        end
    end
    Native.call("VEHICLE::_SET_LIGHTS_STATE", "h,u32,b,i32,i32->", car, HAZARDS, on, 0, 0)
    lit_until = -1
    Log.info("arrow: hazard lights " .. tostring(on))
end

-- Another car: what the last one did is over.
function Arrow.forget()
    lit_until, next_read = -1, 0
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
