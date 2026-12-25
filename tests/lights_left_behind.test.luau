--!nonstrict
-- Lights on a police car you leave for another one, and lamp groups when the mod goes away: no tick comes after that.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")
local Lights = require("lfr/duty/lights")
local Siren = require("lfr/duty/siren")

local ME, FIRST, SECOND = T.handle(1), T.handle(2), T.handle(3)
local GROUP = 0xC84B7B84 -- one of the bar's own lamp groups
local cars, gone, driving = {}, {}, FIRST

local function fresh()
    cars = {
        [FIRST] = { bar = 0, siren = false, muted = false, groups = {} },
        [SECOND] = { bar = 0, siren = false, muted = false, groups = {} },
    }
    gone = {}
end

Native.exists = function(e) return not gone[e] end
Native.vehicle = function() return driving end
Native.position = function() return 0, 0, 0 end
Native.model = function() return "0xBF0A70C52349C98F" end -- vise-validate: model-hash
Parts.is_emergency = function() return true end
Siren.custom = function() return false end
Native.call = function(name, _, c, a, b)
    local car = cars[c]
    if car == nil then return true, nil end
    T.equal(gone[c], nil, name .. " on a car that is gone")
    if name == "VEHICLE::_SET_EMERGENCY_VEHICLE_SIREN_STATE" then car.bar = a
    elseif name == "VEHICLE::_SET_VEHICLE_SPECIAL_LIGHTS" then car.siren = a
    elseif name == "VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS" then car.muted = a
    elseif name == "VEHICLE::IS_VEHICLE_SIREN_ON" then return true, car.siren or car.bar > 0
    elseif name == "VEHICLE::IS_VEHICLE_SIREN_AUDIO_ON" then return true, car.siren and not car.muted
    elseif name == "VEHICLE::_GET_LIGHTS_STATE" then return true, car.groups[a] == true
    elseif name == "VEHICLE::_SET_LIGHTS_STATE" then car.groups[a] = b
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, 0
    elseif name == "VEHICLE::_HAS_NAMED_VEHICLE_CONTROL_INPUT" then return true, true
    end
    return true, nil
end

local function run(s)
    for _ = 1, math.ceil(s / 0.05) do Lights.tick(0.05) end
end

State.now.player.ped, State.now.player.visible, State.now.duty.on = ME, true, true
Lights.start()

T.test("lights: getting into another police car switches the first one off", function()
    fresh()
    driving = FIRST
    run(0.1)
    Events.emit("key.siren")
    run(3)
    T.truthy(cars[FIRST].bar > 0 and cars[FIRST].siren)
    cars[FIRST].groups[GROUP] = true
    driving = SECOND
    run(1)
    T.equal(cars[FIRST].bar, 0)
    T.equal(cars[FIRST].siren, false)
    T.equal(cars[FIRST].groups[GROUP], false)
    T.equal(cars[SECOND].bar, 0)
    Events.emit("key.lights") -- and the new one works as always
    run(1)
    T.truthy(cars[SECOND].bar > 0)
    T.equal(cars[FIRST].bar, 0)
end)

T.test("lights: on foot next to it the bar stays as you left it", function()
    fresh()
    driving = FIRST
    run(0.5)
    Events.emit("key.lights")
    run(1)
    driving = nil
    run(3)
    T.truthy(cars[FIRST].bar > 0)
end)

T.test("lights: the first car is gone before you sit in the second", function()
    gone[FIRST] = true
    driving = SECOND
    run(1)
    T.equal(T.log_count(" error: "), 0)
end)

T.test("lights: the first car goes away while its last lamps still wait", function()
    fresh()
    driving = FIRST
    run(0.5)
    Events.emit("key.lights")
    run(1)
    driving = SECOND
    run(0.1)
    gone[FIRST] = true
    run(1)
end)

T.test("lights: when the mod goes away the lamp groups go off at once", function()
    for _, why in { "removed", "reload" } do
        fresh()
        driving = FIRST
        run(0.5)
        if cars[FIRST].bar == 0 then Events.emit("key.lights") end
        run(1)
        cars[FIRST].groups[GROUP] = true
        Lights.stop(why)
        T.equal(cars[FIRST].bar, 0, why)
        T.equal(cars[FIRST].groups[GROUP], false, why)
    end
end)

T.test("lights: the mod goes away just after the bar went off, or after a change of car", function()
    fresh()
    driving = FIRST
    run(0.5)
    Events.emit("key.lights")
    run(1)
    cars[FIRST].groups[GROUP] = true
    Events.emit("key.lights")
    Lights.stop("removed")
    T.equal(cars[FIRST].groups[GROUP], false)
    fresh()
    run(0.5)
    Events.emit("key.lights")
    run(1)
    cars[FIRST].groups[GROUP] = true
    driving = SECOND
    run(0.05)
    Lights.stop("removed")
    T.equal(cars[FIRST].groups[GROUP], false)
end)

T.test("lights: at the shutdown of the game nothing is asked of it", function()
    fresh()
    driving = FIRST
    run(0.5)
    Events.emit("key.lights")
    run(1)
    local lit = cars[FIRST].bar
    Lights.stop("shutdown")
    T.equal(cars[FIRST].bar, lit)
end)
