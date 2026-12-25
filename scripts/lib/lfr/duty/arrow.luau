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
-- The game answers two questions about a group. _GET_LIGHTS_STATE: is it on. _GET_LIGHTS_FLAG: was it ever switched, and that
-- stays yes after the blinker went off, on both sides (seen, 2026-12-25: the bar went on for a minute). So only the first counts.
local LATCH_S = 0.6 -- should the game report a blinker as dark between two flashes: it is, for 0.4 s (measured in a video)
local READ_S = 0.1
local PAIR_S = 0.25 -- both sides on for longer than this are hazard lights, and no change from one side to the other

local with_blinker = true
local clock, next_read = 0.0, 0.0
local lit_until = -1.0
local source: string? = nil -- what the bar follows: "left", "right" or "both"
local pair: number? = nil -- since when both sides are on

function Arrow.with_blinker(): boolean
    return with_blinker
end

local function group_on(car: string, group: number): boolean
    local _, state = Native.call("VEHICLE::_GET_LIGHTS_STATE", "h,u32->b", car, group)
    return state == true
end

local SIDE_OF: { [string]: number } = { left = Lamps.LEFT, right = Lamps.RIGHT, both = Lamps.BOTH }

-- Follows the car's blinkers, also while nobody asks for them.
function Arrow.watch(car: string)
    if not with_blinker or clock < next_read then
        return
    end
    next_read = clock + READ_S
    local l, r, h = group_on(car, LEFT), group_on(car, RIGHT), group_on(car, HAZARDS)
    pair = if l and r then pair or clock else nil
    local old = source
    if h or (pair ~= nil and clock - pair >= PAIR_S) then
        source = "both"
    elseif l ~= r then
        source = if l then "left" else "right"
    end -- both for a moment: the old one until it is clear
    if l or r or h then
        lit_until = clock + LATCH_S
    elseif clock >= lit_until then
        source = nil
    end
    if source ~= old then
        Log.info(string.format("arrow: %s (left %s, right %s, hazards %s)", source or "off", tostring(l), tostring(r), tostring(h)))
    end
end

-- Which side.
function Arrow.wanted(car: string): number
    if Arrow.by_hand ~= Lamps.OFF then
        return Arrow.by_hand
    elseif not with_blinker then
        return Lamps.OFF
    end
    Arrow.watch(car)
    local now = source
    return if now ~= nil and clock < lit_until then SIDE_OF[now] else Lamps.OFF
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
    lit_until, source, pair = -1, nil, nil
    Log.info("arrow: hazard lights " .. tostring(on))
end

-- Another car: what the last one did is over.
function Arrow.forget()
    lit_until, next_read, source, pair = -1, 0, nil, nil
end

function Arrow.start()
    with_blinker = Store.get(SAVED) ~= false
    Events.on("arrow.next", function()
        with_blinker = not with_blinker
        Arrow.forget()
        Store.set(SAVED, with_blinker)
        Log.info("arrow: with the blinker " .. tostring(with_blinker))
        Events.emit("arrow.changed")
    end)
end

function Arrow.tick(dt: number)
    clock += dt
end

return Arrow :: typeof(Arrow) & Types.Module
