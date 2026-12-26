--!nonstrict
-- Which way round a light bar is, and the game's lamp groups given back after a turn signal.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Store = require("lfr/core/store")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")
local Lights = require("lfr/duty/lights")
local Lamps = require("lfr/duty/lamps")
local Arrow = require("lfr/duty/arrow")
local BarSide = require("lfr/duty/bar_side")

local MONTAGNE, BUFFALO = "0xAB8A9425D879B1C4", "0x006FB8715D528CAE" -- vise-validate: model-hash
local LEFT = 0xE91D4563
local ROOF, SECOND = 0xC84B7B84, 0xAF0295EA
local model, next_car, car = MONTAGNE, 20, nil
local bones = {} -- joaat of the lamp -> its place to the right of the car, in metres
local state, held = {}, {} -- the lamp groups: lit, and switched by hand
local needs = false -- what the release has to be called with
local pattern, how, writes = 0, nil, {}

Native.exists = function() return true end
Native.vehicle = function() return car end
Native.position = function() return 0, 0, 0 end
Native.model = function() return model end
Parts.is_emergency = function() return true end
local names = {}
Native.call = function(name, _, c, a, b)
    if name == "VEHICLE::_GET_LIGHTS_STATE" then return true, state[a] == true
    elseif name == "VEHICLE::_GET_LIGHTS_FLAG" then return true, held[a] == true
    elseif name == "VEHICLE::_SET_LIGHTS_STATE" then state[a], held[a] = b, true
    elseif name == "VEHICLE::_SET_LIGHTS_TO_CONTROL_INPUT_STATE" then
        table.insert(writes, a)
        if b == needs then held[a] = nil end
    elseif name == "VEHICLE::_SET_EMERGENCY_VEHICLE_SIREN_STATE" then
        pattern = a
        -- as seen in the game: a group that is switched by hand does not follow the pattern
        if not held[ROOF] then state[ROOF] = a == 1 end
    elseif name == "VEHICLE::IS_VEHICLE_SIREN_ON" then return true, pattern > 0
    elseif name == "VEHICLE::IS_VEHICLE_SIREN_AUDIO_ON" then return true, false
    elseif name == "VEHICLE::_HAS_NAMED_VEHICLE_CONTROL_INPUT" then return true, true
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, 0
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then
        if bones[a] == nil then return true, -1 end
        table.insert(names, a)
        return true, #names
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then return true, 100 + bones[names[a]], 0, 0
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS" then return true, a - 100, 0, 0
    end
    return true, nil
end
-- The plugin: takes the two groups while it runs, and leaves them off and switched by hand, as 1.2.1 did.
vise.events.on("lfr:lamps", function(text)
    local s = string.match(text, "^hello2 (%x+)$")
    if s then vise.events.emit("lfr:lamps.answer", "ready2 " .. s) return end
    local token, id, side, digit, hex = string.match(text, "^v2 (%x+) (%x+) (%d) (%d) (%x+)$")
    held[ROOF], held[SECOND], state[ROOF], state[SECOND] = true, true, side ~= "0", false
    if side ~= "0" then
        how = tonumber(digit)
        vise.events.emit("lfr:lamps.answer", "yes2 " .. token .. " " .. id .. " " .. hex)
    end
end)

local function run(s)
    for _ = 1, math.ceil(s / 0.05) do
        for _, m in { Lamps, Lights, Arrow } do m.tick(0.05) end
    end
    T.wait(1)
end
local function fresh(m)
    model = m
    table.clear(state) table.clear(held) table.clear(writes)
    pattern, how = 0, nil
    next_car += 1
    car = T.handle(next_car)
    run(1.5)
end

State.now.player.ped, State.now.player.visible, State.now.duty.on = T.handle(1), true, true
for _, m in { Lamps, Lights, Arrow } do m.start() end

T.test("bar side: the Montagne is not turned, the others are, and the plugin is told", function()
    for _, p in { { MONTAGNE, 1 }, { BUFFALO, 3 }, { "0xBF0A70C52349C98F", 3 } } do -- vise-validate: model-hash
        fresh(p[1])
        state[LEFT] = true run(2)
        T.equal(how, p[2], p[1])
        state[LEFT] = false run(1.5)
    end
end)

T.test("bar side: directing traffic, the back only", function()
    for _, p in { { MONTAGNE, 0 }, { BUFFALO, 2 } } do
        fresh(p[1])
        Events.emit("key.lights") run(2)
        state[LEFT] = true run(2)
        T.equal(how, p[2], p[1])
        state[LEFT] = false run(1.5)
    end
end)

T.test("bar side: lamps that can be found say it themselves, lamps in one place say nothing", function()
    local six, twelve = vise.joaat("roof_siren6"), vise.joaat("roof_siren12")
    for _, p in { { MONTAGNE, 0.5, -0.5, true }, { BUFFALO, -0.5, 0.5, false }, { MONTAGNE, 0, 0, false }, { BUFFALO, 0, 0, true } } do
        bones[six], bones[twelve] = p[2], p[3]
        fresh(p[1])
        T.equal(BarSide.turned(car), p[4])
    end
    table.clear(bones)
end)

T.test("bar side: swapped in the menu, at once, for this model only, and saved", function()
    fresh(BUFFALO)
    state[LEFT] = true run(2)
    T.equal(how, 3)
    Events.emit("bar.swap") run(2)
    T.equal(how, 1)
    T.equal(State.now.lights.yellow, Lamps.LEFT)
    state[LEFT] = false run(1.5)
    T.equal(Store.get("bar_turned"), { ["5D528CAE"] = false })
    fresh(MONTAGNE)
    T.equal(BarSide.turned(car), false)
    fresh(BUFFALO) -- another car of that model
    T.equal(BarSide.turned(car), false)
    Events.emit("bar.swap")
    T.equal(BarSide.turned(car), true)
    Store.set("bar_turned", nil)
end)

T.test("bar side: two cars of one model can differ, so what is measured beats what was chosen for the model", function()
    local six, twelve = vise.joaat("roof_siren6"), vise.joaat("roof_siren12")
    Store.set("bar_turned", { ["D879B1C4"] = true })
    for _, at in { 0.67, -0.67 } do
        bones[six], bones[twelve] = at, -at
        fresh(MONTAGNE)
        T.equal(BarSide.turned(car), at > 0)
    end
    Events.emit("bar.swap") -- this one car
    T.equal(BarSide.turned(car), true)
    T.equal(Store.get("bar_turned"), { ["D879B1C4"] = true })
    fresh(MONTAGNE)
    T.equal(BarSide.turned(car), false)
    table.clear(bones)
    Store.set("bar_turned", nil)
end)

T.test("lamp groups: red and blue come on after a turn signal, whatever the release wants to be called with", function()
    for _, with in { false, true } do
        needs = with
        fresh(BUFFALO)
        state[LEFT] = true run(2)
        T.truthy(held[ROOF] and held[SECOND])
        state[LEFT] = false run(1.5)
        T.equal(held[ROOF], nil)
        T.equal(held[SECOND], nil)
        T.equal(state[ROOF], false)
        Events.emit("key.lights") run(1)
        T.equal(state[ROOF], true)
        Events.emit("key.lights") run(1)
        T.equal(state[ROOF], false)
    end
    needs = false
end)

T.test("lamp groups: the lights switched on while the turn signal runs, and while its last lamps still wait", function()
    for _, gap in { 0, 0.05, 0.7, 0.9 } do
        fresh(BUFFALO)
        state[LEFT] = true run(2)
        state[LEFT] = false run(gap)
        Events.emit("key.lights") run(3)
        T.equal(pattern, 1, tostring(gap))
        T.equal(state[ROOF], true, tostring(gap))
        T.equal(held[ROOF], nil, tostring(gap))
        Events.emit("key.lights") run(1)
    end
end)

T.test("lamp groups: directing traffic, then red and blue on the whole bar again", function()
    fresh(BUFFALO)
    Events.emit("key.lights") run(2)
    state[LEFT] = true run(2)
    state[LEFT] = false run(3)
    T.equal(state[ROOF], true)
    T.equal(held[ROOF], nil)
end)

T.test("lamp groups: a pattern that runs is left alone", function()
    fresh(MONTAGNE)
    Events.emit("key.lights") run(5)
    T.equal(#writes, 0)
end)

T.test("no errors", function()
    T.equal(T.log_count(" error: "), 0)
end)
