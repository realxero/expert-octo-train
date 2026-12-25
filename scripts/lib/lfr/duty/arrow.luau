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
-- VISE's own Hazard Lights switch both sides on with the same calls, so both give the same answers, and go on doing so. A side
-- that is left behind for longer than this lacks one of its two answers, or its button was pressed.
local PAIR_S = 1
local PRESS_S = 0.6 -- from the button to the blinker

local with_blinker = true
local clock, next_read = 0.0, 0.0
local lit_until = -1.0
-- The blinkers as they were last read: two answers for each, and either can stay behind when the other side is already on.
-- rose: one of the two came on since the last look. new: and it had been dark for longer than between two flashes.
type Read = { state: boolean, flag: boolean, on: boolean, rose: boolean, new: boolean, seen: number, state_at: number, flag_at: number }
local reads: { [string]: Read } = {}
local source: string? = nil -- what the bar follows: "left", "right", "both" or "hazards"
local pair: number? = nil -- since when both sides give the same answers
local whole = "" -- those answers
local by_button = false -- the side we follow came right after its button
local pressed = { left = -math.huge, right = -math.huge }
local menu, menu_until = false, -1.0

function Arrow.with_blinker(): boolean
    return with_blinker
end

local function ask(car: string, group: number): (boolean, boolean)
    local _, state = Native.call("VEHICLE::_GET_LIGHTS_STATE", "h,u32->b", car, group)
    local _, flag = Native.call("VEHICLE::_GET_LIGHTS_FLAG", "h,u32->b", car, group)
    return state == true, flag == true
end

local function group_on(car: string, group: number): boolean
    local state, flag = ask(car, group)
    return state or flag
end

local function look(car: string, name: string, group: number): Read
    local state, flag = ask(car, group)
    local before = reads[name]
    local rose = (state and not (before ~= nil and before.state)) or (flag and not (before ~= nil and before.flag))
    local seen = if before ~= nil then before.seen else -math.huge
    local now = { state = state, flag = flag, on = state or flag, rose = rose, new = rose and clock - seen > LATCH_S,
        seen = if state or flag then clock else seen,
        state_at = if state then clock elseif before ~= nil then before.state_at else -math.huge,
        flag_at = if flag then clock elseif before ~= nil then before.flag_at else -math.huge }
    reads[name] = now
    return now
end

local function bits(r: Read): string
    return (if r.state then "1" else "0") .. (if r.flag then "1" else "0")
end

-- The answers, whatever moment of a flash it is.
local function lately(r: Read): string
    local since = clock - LATCH_S + READ_S / 2
    return (if r.state_at > since then "1" else "0") .. (if r.flag_at > since then "1" else "0")
end

-- VISE calls this for every picture while its menu is open. There D-pad left and right switch the marked row, the Hazard
-- Lights too, and are no blinkers. Drawing code: no game functions here.
function Arrow.menu_is_open()
    menu = true
end
vise.ui.on_menu(Arrow.menu_is_open)

local function watch_buttons()
    local input = vise.input
    if menu then
        menu, menu_until = false, clock + PRESS_S
    end
    if clock < menu_until then
        pressed.left, pressed.right = -math.huge, -math.huge
    elseif input.pad_connected() and not input.pad_is_down("LB") and not input.pad_is_down("RB") then
        pressed.left = if input.pad_is_down("DPAD_LEFT") then clock else pressed.left
        pressed.right = if input.pad_is_down("DPAD_RIGHT") then clock else pressed.right
    end
end

-- Both sides came on at one moment: the hazard lights, unless only one of them was asked for or is there in full.
local function both_or_one(l: Read, r: Read): string
    local left, right = clock - pressed.left <= PRESS_S, clock - pressed.right <= PRESS_S
    if left ~= right then
        return if left then "left" else "right"
    elseif l.state and l.flag and not (r.state and r.flag) then
        return "left"
    elseif r.state and r.flag and not (l.state and l.flag) then
        return "right"
    end
    return "both"
end

local SIDE_OF: { [string]: number } = { left = Lamps.LEFT, right = Lamps.RIGHT, both = Lamps.BOTH, hazards = Lamps.BOTH }

-- Follows the car's blinkers, also while nobody asks for them. The one that came on last counts: left and right one after
-- the other is a change of side. The hazard lights are a group of their own, or both sides on alike for a while.
function Arrow.watch(car: string)
    if not with_blinker then
        return
    end
    watch_buttons()
    if clock < next_read then
        return
    end
    next_read = clock + READ_S
    local l, r, h = look(car, "left", LEFT), look(car, "right", RIGHT), look(car, "hazards", HAZARDS)
    local came = if l.new and r.new then both_or_one(l, r) elseif l.new then "left" elseif r.new then "right" elseif h.new then "hazards"
        elseif l.rose and r.rose then both_or_one(l, r) elseif l.rose then "left" elseif r.rose then "right"
        elseif h.rose then "hazards" else nil
    local new = l.new or r.new or h.new
    local on: { [string]: boolean } = { left = l.on, right = r.on, both = l.on and r.on, hazards = h.on }
    local rose: { [string]: boolean } = { left = l.rose, right = r.rose, both = l.rose and r.rose, hazards = h.rose }
    local old = source
    if came ~= nil and (old == nil or new or not rose[old]) then -- the one we follow rising again is only its next flash
        source = came
        by_button = (came == "left" or came == "right") and clock - (pressed :: any)[came] <= PRESS_S
    end
    local left, right = lately(l), lately(r)
    if left == right and left ~= "00" and l.on == r.on then
        pair, whole = pair or clock, left
    else
        pair = nil
    end
    if pair ~= nil and clock - pair >= PAIR_S and not by_button and (source == "left" or source == "right") then
        source = "both"
    end
    local now = source
    if now ~= nil and on[now] then
        lit_until = clock + LATCH_S
    elseif clock >= lit_until then
        -- One that stayed behind does not take over, it has to come on again. After the hazard lights a side can go on, though,
        -- and then it still gives all of its answers.
        source = if now ~= "both" or (left == whole) == (right == whole) then nil elseif left == whole then "left" else "right"
        lit_until = if source ~= nil then clock + LATCH_S else lit_until
        by_button = false
    end
    if source ~= old then
        Log.info(string.format("arrow: %s (state and flag: left %s, right %s, hazards %s%s)", source or "off", bits(l), bits(r), bits(h),
            if by_button then ", button" else ""))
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
    lit_until, source, pair, by_button = -1, nil, nil, false
    Log.info("arrow: hazard lights " .. tostring(on))
end

-- Another car: what the last one did is over.
function Arrow.forget()
    lit_until, next_read, source, pair, by_button = -1, 0, nil, nil, false
    table.clear(reads)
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
