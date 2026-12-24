--!nonstrict
-- The light bar, the siren and the yellow arrow, with a stand-in for the car.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")
local Lights = require("lfr/duty/lights")
local Arrow = require("lfr/duty/arrow")

local ME, CAR = T.handle(1), T.handle(2)
local car = { bar = 0, siren = false, muted = false, left = false, right = false }
local driving, police, glow, chirps = CAR, true, {}, 0
local notices = {}
Events.on("notice", function(e) table.insert(notices, e.id) end)

Native.exists = function() return true end
Native.vehicle = function() return driving end
Native.position = function() return 0, 0, 0 end
Native.model = function() return "0xBF0A70C52349C98F" end -- vise-validate: model-hash
Parts.is_emergency = function() return police end
Native.call = function(name, _, _, a, b, c)
    if name == "AUDIO::BLIP_SIREN" then chirps += 1
    elseif name == "VEHICLE::_SET_EMERGENCY_VEHICLE_SIREN_STATE" then car.bar = a
    elseif name == "VEHICLE::_SET_VEHICLE_SPECIAL_LIGHTS" then car.siren = a
    elseif name == "VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS" then car.muted = a
    elseif name == "VEHICLE::IS_VEHICLE_SIREN_ON" then return true, car.siren or car.bar > 0
    elseif name == "VEHICLE::IS_VEHICLE_SIREN_AUDIO_ON" then return true, car.siren and not car.muted
    elseif name == "VEHICLE::_GET_LIGHTS_STATE" then return true, if a == 0xE91D4563 then car.left else car.right
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then return true, a, b, c
    elseif name == "GRAPHICS::DRAW_LIGHT_WITH_RANGE" then table.insert(glow, a)
    end
    return true, nil
end

local function run(module, s)
    for _ = 1, math.ceil(s / 0.05) do module.tick(0.05) end
end
local function loud() return car.siren and not car.muted end

State.now.player.ped, State.now.player.visible = ME, true
Lights.start()
Arrow.start()

T.test("lights: off duty the keys do nothing", function()
    Events.emit("key.lights")
    T.equal(car.bar, 0)
    T.equal(notices, {})
    State.now.duty.on = true
end)

T.test("lights: the bar without the siren, and it stays silent", function()
    Events.emit("key.lights")
    T.equal(car.bar, 1)
    T.equal(loud(), false)
    car.muted = false -- the game forgets it
    run(Lights, 2)
    T.equal(car.muted, true)
    T.equal(notices, {}) -- you see it, no message needed
end)

T.test("lights: siren on and off, the bar stays", function()
    Events.emit("key.siren")
    run(Lights, 3)
    T.equal(car.bar, 1)
    T.equal(loud(), true)
    Events.emit("key.siren")
    run(Lights, 1)
    T.equal(car.bar, 1)
    T.equal(loud(), false)
end)

T.test("lights: the next pattern, and off", function()
    Events.emit("key.light_pattern")
    run(Lights, 1)
    T.equal(car.bar, 2)
    Events.emit("key.siren")
    Events.emit("key.lights") -- while the siren is still starting: only the bar
    run(Lights, 2)
    T.equal(car.bar, 2)
    T.equal(loud(), false)
    Events.emit("key.lights")
    T.equal(car.bar, 0)
    T.equal(car.siren, false)
end)

T.test("lights: both together, both off again", function()
    Events.emit("key.code3")
    run(Lights, 2)
    T.equal(car.bar, 2)
    T.equal(loud(), true)
    Events.emit("key.code3")
    run(Lights, 2)
    T.equal(car.bar, 0)
    T.equal(loud(), false)
end)

T.test("lights: a chirp, after which a lit bar is silent again", function()
    Events.emit("key.lights")
    Events.emit("key.chirp")
    T.equal(chirps, 1)
    T.equal(car.muted, false)
    run(Lights, 1)
    T.equal(car.muted, true)
    Events.emit("key.lights")
end)

T.test("lights: on foot the buttons do nothing, not even a message", function()
    driving = nil
    Events.emit("key.lights")
    T.equal(notices, {})
    driving = CAR
end)

T.test("lights: a car without any says so", function()
    driving, police = T.handle(3), false
    Events.emit("key.lights")
    T.equal(notices[#notices], "lights.none")
    driving, police = CAR, true
end)

T.test("lights: the end of the shift switches them off", function()
    Events.emit("key.lights")
    T.equal(car.bar, 2)
    Events.emit("duty.changed", { on = false })
    T.equal(car.bar, 0)
end)

T.test("arrow: lamps run to the side of the blinker, both ways for both", function()
    T.equal(Arrow.lit("right", 2), { 1, 2, 3 })
    T.equal(Arrow.lit("left", 2), { 8, 7, 6 })
    T.equal(Arrow.lit("split", 1), { 4, 5, 3, 6 })
    T.equal(#Arrow.lit("right", 9), 8)
    T.equal(#Arrow.lit("right", 12), 0)
end)

T.test("arrow: comes with the blinker and goes with it", function()
    run(Arrow, 1)
    T.equal(#glow, 0)
    car.left = true
    run(Arrow, 1)
    T.truthy(#glow > 5)
    car.left = false
    run(Arrow, 2)
    table.clear(glow)
    run(Arrow, 1)
    T.equal(#glow, 0)
end)

T.test("arrow: set by hand it stays on after you get out", function()
    Events.emit("arrow.next")
    T.equal(Arrow.setting(), "left")
    driving, State.now.kit.car = nil, CAR
    table.clear(glow)
    run(Arrow, 1)
    T.truthy(#glow > 5)
end)
