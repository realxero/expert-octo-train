--!nonstrict
-- What the bar shows for the game's own blinkers. The car is a stand-in with the two answers the game gives for each light
-- group: the state is the lamp itself, dark between two flashes, and the flag stays on for good on both sides once a blinker
-- was used (both seen in the log and the video of 2026-12-25).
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
        if SIDE[a] then flag[a] = true end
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

local function run(s)
    for _ = 1, math.ceil(s / 0.05) do
        time += 0.05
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
-- As the game does it: the flag of both sides stays.
local function on(group) state[group], flag[group] = true, true end
local function off(group) state[group], flag[LEFT], flag[RIGHT] = false, true, true end
local function bar() return State.now.lights.yellow end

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
end

T.test("blinkers: the light goes off with the blinker, within a second, although the flags of both sides stay", function()
    for _, dark in { false, true } do
        for _, p in { { LEFT, 1 }, { RIGHT, 2 } } do
            fresh()
            flashing = dark
            on(p[1]) run(3)
            T.equal(bar(), p[2])
            off(p[1]) run(1)
            T.equal(bar(), 0)
            T.truthy(flag[LEFT] and flag[RIGHT])
            run(3)
            T.equal(bar(), 0)
            T.equal(shows, { p[2] }) -- nothing for the other side, nothing outward
        end
    end
end)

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
    on(LEFT) run(0.2) off(RIGHT) run(2) -- the old one goes a moment later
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

T.test("both blinkers on, as VISE's own hazard lights do it: outward, and dark when they are switched off", function()
    for _, side in { LEFT, RIGHT } do
        for _, dark in { false, true } do
            for _, lights in { false, true } do
                fresh(lights)
                flashing = dark
                on(side) run(2)
                T.equal(bar(), if side == LEFT then 1 else 2)
                on(LEFT) on(RIGHT) run(3)
                T.equal(bar(), 3)
                off(LEFT) off(RIGHT) run(2)
                T.equal(bar(), 0)
                on(side) run(2)
                T.equal(bar(), if side == LEFT then 1 else 2)
            end
        end
    end
end)

T.test("both blinkers, then only one goes on: that side again", function()
    for _, side in { LEFT, RIGHT } do
        fresh()
        on(LEFT) on(RIGHT) run(2)
        T.equal(bar(), 3)
        off(if side == LEFT then RIGHT else LEFT) run(2)
        T.equal(bar(), if side == LEFT then 1 else 2)
        T.equal(table.find(shows, 0), nil)
    end
end)

T.test("outward on purpose: our own hazard lights, from dark and from a side, and off again", function()
    for _, first in { false, LEFT, RIGHT } do
        fresh()
        if first then on(first) run(1.5) end
        Events.emit("key.hazards")
        run(2)
        T.equal(bar(), 3)
        Events.emit("key.hazards")
        run(2)
        T.equal(bar(), 0)
        T.truthy(flag[HAZARDS])
        Events.emit("key.hazards") run(2) -- the flag that stayed does not make it an "off" again
        T.equal(bar(), 3)
        Events.emit("key.hazards") run(2)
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
    off(LEFT) run(1)
    on(RIGHT) run(2)
    Events.emit("key.siren") run(4)
    T.equal(bar(), 2)
end)

T.test("blinkers: a side, off and the other one, all of it while the siren is on", function()
    fresh(true)
    Events.emit("key.siren") run(3)
    on(LEFT) run(1.5) off(LEFT) run(1)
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
