--!nonstrict
-- What the bar shows for the game's own blinkers, press by press. The car is a stand-in with the two answers the game gives
-- for each light group (VISE's notes: two different bits), and each can stay behind when a side goes off. Which of them
-- really does in the game is not known; that is why every kind is tried here.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")
local Lights = require("lfr/duty/lights")
local Lamps = require("lfr/duty/lamps")
local Arrow = require("lfr/duty/arrow")

local LEFT, RIGHT, HAZARDS = 0xE91D4563, 0xF9C8D7FC, 0x45497C0D
local SIDE = { [LEFT] = true, [RIGHT] = true, [HAZARDS] = true }
local state, flag = {}, {}
local flashing = false -- the state is dark every other moment
local time, writes, shows, next_car, car = 0, {}, {}, 10, nil

Native.exists = function() return true end
Native.vehicle = function() return car end
Native.position = function() return 0, 0, 0 end
Native.model = function() return nil end
Parts.is_emergency = function() return true end
Native.call = function(name, _, _, a, b)
    if name == "VEHICLE::_GET_LIGHTS_STATE" then return true, state[a] == true and not (flashing and SIDE[a] and time % 0.8 >= 0.4)
    elseif name == "VEHICLE::_GET_LIGHTS_FLAG" then return true, flag[a] == true
    elseif name == "VEHICLE::_SET_LIGHTS_STATE" then
        if SIDE[a] then table.insert(writes, { a, b }) end
        state[a] = b
    elseif name == "VEHICLE::_HAS_NAMED_VEHICLE_CONTROL_INPUT" then return true, true
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, 0
    end
    return true, nil
end
vise.events.on("lfr:lamps", function(text)
    local s = string.match(text, "^hello2 (%x+)$")
    if s then vise.events.emit("lfr:lamps.answer", "ready2 " .. s) return end
    local token, id, side, _, hex = string.match(text, "^v2 (%x+) (%x+) (%d) (%d) (%x+)$")
    if side ~= "0" then
        vise.events.emit("lfr:lamps.answer", "yes2 " .. token .. " " .. id .. " " .. hex)
        if shows[#shows] ~= tonumber(side) then table.insert(shows, tonumber(side)) end
    end
end)

local menu = false -- VISE's menu is open
local function run(s)
    for _ = 1, math.ceil(s / 0.05) do
        time += 0.05
        if menu and Arrow.menu_is_open ~= nil then Arrow.menu_is_open() end -- VISE calls it for every picture of the menu
        for _, m in { Lamps, Lights, Arrow } do m.tick(0.05) end
    end
    T.wait(1)
end
-- A new car, all dark. `lights`: with the emergency lights on.
local function fresh(lights)
    table.clear(state) table.clear(flag)
    flashing = false
    next_car += 1
    car = T.handle(next_car)
    run(0.5)
    if lights then Events.emit("key.lights") end
    run(2)
    table.clear(writes) table.clear(shows)
end
local function on(group) state[group], flag[group] = true, true end
local function off(group) state[group], flag[group] = false, false end
local function bar() return State.now.lights.yellow end
-- VISE's own Hazard Lights (its trainer.cpp): the same calls for both sides, said again twice a second. Which of the two
-- answers they change is not known, so every kind is tried: "both", only the "state", only the "flag".
local KINDS = { "both", "state", "flag" }
local function hold(group, kind, lit)
    if kind ~= "flag" then state[group] = lit end
    if kind ~= "state" then flag[group] = lit end
end
local function vise_hazards(kind, seconds)
    for _ = 1, math.ceil(seconds / 0.5) do
        hold(LEFT, kind, true) hold(RIGHT, kind, true)
        run(0.5)
    end
end
-- The D-pad, as the script sees it, and the game's answer to it.
local function press(button, group, lit)
    T.pad_hold(button)
    T.wait(60)
    run(0.1)
    T.pad_release(button)
    T.wait(60)
    if group ~= nil then (if lit then on else off)(group) end
end

State.now.player.ped, State.now.player.visible, State.now.duty.on = T.handle(1), true, true
for _, m in { Lamps, Lights, Arrow } do m.start() end

for _, lights in { false, true } do
    local with = if lights then "emergency lights on" else "emergency lights off"
    T.test("blinkers, " .. with .. ": a side, off, the other one, both ways round", function()
        for _, p in { { LEFT, RIGHT, 1, 2 }, { RIGHT, LEFT, 2, 1 } } do
            fresh(lights)
            on(p[1]) run(2)
            T.equal(bar(), p[3])
            off(p[1]) run(2)
            T.equal(bar(), 0)
            on(p[2]) run(2)
            T.equal(bar(), p[4])
            T.equal(shows, { p[3], p[4] })
        end
    end)
    for _, left_behind in { "state", "flag" } do
        T.test("blinkers, " .. with .. ": the first side's " .. left_behind .. " stays behind: the other one, never outward", function()
            for _, p in { { LEFT, RIGHT, 1, 2 }, { RIGHT, LEFT, 2, 1 } } do
                fresh(lights)
                on(p[1]) run(2)
                off(p[1])
                ;(if left_behind == "state" then state else flag)[p[1]] = true
                run(0.4)
                on(p[2]) run(3)
                T.equal(bar(), p[4])
                T.equal(shows, { p[3], p[4] })
                off(p[2]) run(2)
                T.equal(bar(), 0) -- and the old one does not come back
                on(p[1]) run(2)
                T.equal(bar(), p[3]) -- until it is pressed again
            end
        end)
    end
end

T.test("blinkers: the same side again and again", function()
    fresh()
    for _ = 1, 4 do
        on(LEFT) run(1.5)
        T.equal(bar(), 1)
        off(LEFT) run(1.5)
        T.equal(bar(), 0)
    end
    T.equal(shows, { 1 })
end)

T.test("blinkers: quick changes, the last press counts and nothing outward on the way", function()
    for _, gap in { 0.1, 0.15, 0.25, 0.4, 0.7, 0.9 } do
        fresh()
        for _ = 1, 3 do
            on(LEFT) run(gap) off(LEFT) run(gap)
            on(RIGHT) run(gap) off(RIGHT) run(gap)
        end
        on(LEFT) run(2)
        T.equal(bar(), 1, tostring(gap))
        T.equal(table.find(shows, 3), nil, tostring(gap))
    end
end)

T.test("blinkers: straight over to the other side without an off", function()
    fresh()
    on(LEFT) run(1) on(RIGHT) off(LEFT) run(1)
    T.equal(bar(), 2)
    on(LEFT) run(0.7) off(RIGHT) run(2) -- the old one goes a moment later
    T.equal(bar(), 1)
    T.equal(shows, { 1, 2, 1 })
end)

T.test("blinkers: a state that goes dark with every flash", function()
    fresh()
    flashing = true
    state[LEFT] = true run(4)
    T.equal(bar(), 1)
    state[LEFT] = false
    state[RIGHT] = true run(4)
    T.equal(bar(), 2)
    T.equal(shows, { 1, 2 })
    state[RIGHT] = false run(2)
    T.equal(bar(), 0)
end)

T.test("VISE hazards: from either side to outward, and dark when they are switched off", function()
    for _, kind in KINDS do
        for _, side in { LEFT, RIGHT } do
            for _, dark in { false, true } do
                if dark and kind == "flag" then continue end
                fresh()
                flashing = dark
                hold(side, kind, true) run(2)
                T.equal(bar(), if side == LEFT then 1 else 2)
                vise_hazards(kind, 2)
                T.equal(bar(), 3, kind)
                vise_hazards(kind, 5)
                T.equal(bar(), 3, kind)
                hold(LEFT, kind, false) hold(RIGHT, kind, false) run(2)
                T.equal(bar(), 0, kind)
                hold(side, kind, true) run(2)
                T.equal(bar(), if side == LEFT then 1 else 2, kind)
            end
        end
    end
end)

T.test("VISE hazards: with the emergency lights on, too", function()
    fresh(true)
    on(LEFT) run(2)
    vise_hazards("both", 2.5)
    T.equal(bar(), 3)
    off(LEFT) off(RIGHT) run(2)
    T.equal(bar(), 0)
end)

T.test("VISE hazards: switched off, and the blinker from before goes on: that side again", function()
    for _, side in { LEFT, RIGHT } do
        fresh()
        on(side) run(2)
        vise_hazards("both", 3)
        T.equal(bar(), 3)
        off(if side == LEFT then RIGHT else LEFT) run(2)
        T.equal(bar(), if side == LEFT then 1 else 2)
        T.equal(table.find(shows, 0), nil)
    end
end)

T.test("VISE hazards: switched off, and only one answer stays behind: dark", function()
    for _, left_behind in { state, flag } do
        fresh()
        on(LEFT) run(2)
        vise_hazards("both", 3)
        off(LEFT) off(RIGHT)
        left_behind[LEFT] = true run(3)
        T.equal(bar(), 0)
        T.equal(shows, { 1, 2, 3 }) -- the new side for a moment, outward, and nothing after it
        on(RIGHT) run(3)
        T.equal(bar(), 2)
    end
end)

T.test("D-pad: a side, off, the other one, although nothing the game says about the first one changed", function()
    for _, p in { { "DPAD_LEFT", LEFT, 1, "DPAD_RIGHT", RIGHT, 2 }, { "DPAD_RIGHT", RIGHT, 2, "DPAD_LEFT", LEFT, 1 } } do
        fresh()
        press(p[1], p[2], true) run(2)
        T.equal(bar(), p[3])
        press(p[1]) run(2) -- off, and both answers stay
        press(p[4], p[5], true) run(4)
        T.equal(bar(), p[6])
        T.equal(shows, { p[3], p[6] })
    end
end)

T.test("D-pad: the same, both of them flashing dark together, pressed at any moment of a flash", function()
    for _, p in { { "DPAD_LEFT", LEFT, 1, "DPAD_RIGHT", RIGHT, 2 }, { "DPAD_RIGHT", RIGHT, 2, "DPAD_LEFT", LEFT, 1 } } do
        for moment = 0, 7 do
            fresh()
            flashing = true
            T.pad_hold(p[1]) T.wait(60) run(0.1) T.pad_release(p[1]) T.wait(60)
            state[p[2]] = true run(2)
            T.equal(bar(), p[3])
            press(p[1]) run(2 + moment / 10) -- off, and it goes on flashing for the game
            press(p[4])
            state[p[5]] = true run(4)
            T.equal(bar(), p[6], tostring(moment))
            T.equal(shows, { p[3], p[6] }, tostring(moment))
        end
    end
end)

T.test("D-pad: a side, off, the other one while the siren is on, and nothing about the first one changed", function()
    fresh(true)
    Events.emit("key.siren") run(3)
    press("DPAD_LEFT", LEFT, true) run(2)
    press("DPAD_LEFT") run(2)
    press("DPAD_RIGHT", RIGHT, true) run(2)
    Events.emit("key.siren") run(4)
    T.equal(bar(), 2)
    T.equal(shows, { 2 })
end)

T.test("D-pad: the other side brings the first one back for the game: the one pressed counts", function()
    fresh()
    press("DPAD_LEFT", LEFT, true) run(2)
    press("DPAD_LEFT", LEFT, false) run(2)
    T.equal(bar(), 0)
    press("DPAD_RIGHT")
    on(LEFT) on(RIGHT) run(4) -- at one moment, and the same answers
    T.equal(bar(), 2)
    T.equal(shows, { 1, 2 })
end)

T.test("D-pad, then VISE hazards: a button pressed for the first side does not keep outward away", function()
    fresh()
    press("DPAD_LEFT", LEFT, true) run(2)
    vise_hazards("both", 2.5)
    T.equal(bar(), 3)
end)

T.test("VISE hazards switched on with the D-pad in VISE's menu: outward, from dark and from either side", function()
    for _, first in { false, LEFT, RIGHT } do
        for _, button in { "DPAD_LEFT", "DPAD_RIGHT" } do
            fresh()
            if first then on(first) run(2) end
            menu = true run(0.5)
            press(button)
            vise_hazards("both", 2.5)
            T.equal(bar(), 3, button)
            menu = false run(2)
            T.equal(bar(), 3, button)
        end
    end
    fresh() -- and afterwards the buttons count again
    press("DPAD_LEFT", LEFT, true) run(2)
    press("DPAD_RIGHT") on(RIGHT) run(3)
    T.equal(bar(), 2)
end)

T.test("no D-pad: one answer of the first side comes back with the other side: the one with both counts", function()
    for _, back in { state, flag } do
        fresh()
        on(LEFT) run(2) off(LEFT) run(2)
        back[LEFT] = true
        on(RIGHT) run(4)
        T.equal(bar(), 2)
        T.equal(shows, { 1, 2 })
    end
end)

T.test("outward on purpose: our own hazard lights, from dark and from a side, and off again", function()
    for _, first in { false, LEFT, RIGHT } do
        fresh()
        if first then on(first) run(1.5) end
        Events.emit("key.hazards")
        flag[LEFT], flag[RIGHT] = false, false -- the game's own part of it
        run(2)
        T.equal(bar(), 3)
        Events.emit("key.hazards")
        run(2)
        T.equal(bar(), 0)
        on(RIGHT) run(2)
        T.equal(bar(), 2)
    end
end)

T.test("outward on purpose: both sides at one moment, as VISE's own hazard switch does it", function()
    fresh()
    on(LEFT) on(RIGHT) run(2)
    T.equal(bar(), 3)
    off(LEFT) off(RIGHT) run(2)
    T.equal(bar(), 0)
    on(LEFT) run(2)
    T.equal(bar(), 1)
end)

T.test("blinkers: changed while the siren is on: the right side afterwards", function()
    fresh(true)
    on(LEFT) run(2)
    T.equal(bar(), 1)
    Events.emit("key.siren") run(3)
    T.equal(bar(), 0)
    off(LEFT) flag[LEFT] = true run(1)
    on(RIGHT) run(2)
    Events.emit("key.siren") run(4)
    T.equal(bar(), 2)
end)

T.test("blinkers: a side, off and the other one, all of it while the siren is on", function()
    fresh(true)
    Events.emit("key.siren") run(3)
    on(LEFT) run(1.5) off(LEFT) flag[LEFT] = true run(1)
    on(RIGHT) run(2)
    Events.emit("key.siren") run(4)
    T.equal(bar(), 2)
    T.equal(shows, { 2 })
end)

T.test("blinkers: a car that has one on already", function()
    fresh()
    on(RIGHT)
    next_car += 1
    car = T.handle(next_car)
    run(2)
    T.equal(bar(), 2)
end)

T.test("blinkers: following them never writes to the car's own blinkers", function()
    fresh()
    for _, g in { LEFT, RIGHT, LEFT } do on(g) run(1) off(g) run(1) end
    T.equal(#writes, 0)
    T.equal(T.log_count(" error: "), 0)
end)
