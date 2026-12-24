--!nonstrict
-- A copy of a real police car, with a stand-in that behaves like the game does: the police versions take no paint, a part
-- can need another one first, now and then the game forgets one, and everything takes its time.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Parts = require("lfr/world/car_parts")
local Places = require("lfr/duty/places")
local Agencies = require("lfr/data/agencies")
local Cars = require("lfr/data/cars")
local Departments = require("lfr/data/department_looks")
local RealCars = require("lfr/duty/real_cars")
local Garage = require("lfr/duty/garage")
local Car = require("lfr/duty/car")

local ME = T.handle(1)
local PAINT, LIVERY = 0xFDB508CB, 0x805D8F10
local TAKES_S = 0.6
local clock, next_car = 0, 10
local at, models, on, pending, presets, forgot, cars
local calls = {}

local function fresh()
    at, models, on, pending, presets, forgot, cars = { [ME] = { 0, 0, 0 } }, {}, {}, {}, {}, {}, {}
    table.clear(calls)
    State.now.player.ped, State.now.player.visible = ME, true
end

local paints, liveries = {}, {}
for _, row in Departments do
    paints[row.paint], liveries[row.livery] = true, true
end
local civilian = {}
for _, preset in Cars.civilian do civilian[preset] = true end

local function settle()
    for i = #pending, 1, -1 do
        local p = pending[i]
        if clock >= p.when then
            table.remove(pending, i)
            p.go()
        end
    end
end

Native.exists = function(h) return at[h] ~= nil end
Native.position = function(h) return table.unpack(at[h] or {}) end
Native.model = function(h) return models[h] end
Native.vehicle = function() return nil end
Native.driver = function() return nil end
Native.is_dead = function() return false end
Nearby.vehicles = function() return cars end
Parts.all = function(car) return table.clone(on[car]) end
Parts.paint = function(car)
    for _, p in on[car] do if paints[p] then return p end end
    return nil
end
Parts.livery = function(car)
    for _, p in on[car] do if liveries[p] then return p end end
    return nil
end
Parts.is_emergency = function() return false end
Parts.missing_lights = function() return {} end
Parts.rgb = function() return "" end
Parts.remove = function(car, p)
    table.insert(pending, { when = clock + TAKES_S, go = function()
        local i = table.find(on[car], p)
        if i ~= nil then table.remove(on[car], i) end
    end })
end
Parts.add = function(car, p)
    if paints[p] and not civilian[presets[car]] then
        return -- the police kit takes no paint
    end
    local list = on[car]
    table.insert(pending, { when = clock + TAKES_S, go = function()
        if p % 7 == 0 and not forgot[p] then
            forgot[p] = true -- lost the first time
        elseif table.find(list, p) == nil then
            table.insert(list, p)
        end
    end })
end
Native.call = function(name, _, h, a, b, c)
    calls[name] = (calls[name] or 0) + 1
    if name == "STREAMING::HAS_MODEL_LOADED" then return true, true
    elseif name == "PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING" then
        return true, false
    elseif name == "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD" then
        return true, nil
    elseif name == "VISE::_CREATE_VEHICLE" then
        next_car += 1
        local new = T.handle(next_car)
        at[new], models[new], on[new] = { a, b, c }, "0x" .. string.upper(string.sub(h, 3)), { 0x111, 0x222, 0x333 }
        table.insert(cars, new)
        return true, 1
    elseif name == "VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH" then
        presets[h] = a
        on[h] = { 0x111, 0x444 }
    elseif name == "ENTITY::SET_ENTITY_COORDS_NO_OFFSET" then
        at[h] = { a, b, c }
    end
    return true, nil
end
local Parking = require("lfr/duty/parking")
Parking.search = function() return {} end
Parking.step = function() return true, { x = 12, y = 0, z = 0, heading = 0 } end

Car.start()
RealCars.start()
T.test("the looks are read one a tick", function()
    fresh()
    for _ = 1, #Departments do
        RealCars.tick(0.01)
        vise.wait(0)
    end
    T.truthy(#RealCars.of("vcpd") >= 2)
end)

local function bring(agency)
    State.now.duty.on, State.now.duty.agency = true, agency
    Events.emit("car.bring")
    for i = 1, 260 do
        clock += 0.05
        settle()
        Car.tick(0.05)
        if i % 8 == 0 then vise.wait(0) end
    end
end

T.test("every department look is complete: a known model with a civilian version, paint, livery, whole parts", function()
    T.truthy(#Departments >= 15)
    for _, row in Departments do
        T.truthy(Agencies.get(row.agency))
        T.truthy(Cars.civilian[string.sub(row.model, -8)])
        vise.wait(0)
        T.equal(#row.parts % 8, 0)
        T.truthy(#row.parts // 8 > 100)
        T.expect(row.parts):to_contain(string.format("%08X", row.paint))
        T.expect(row.parts):to_contain(string.format("%08X", row.livery))
    end
end)

T.test("a copy has every part of the real car and nothing else, and the paint", function()
    for _, agency in { "pgpd", "vcpd", "vbpd", "klpd", "mcso", "lxso", "abpd", "capd", "hpd" } do
        fresh()
        bring(agency)
        local car = State.now.kit.car
        T.truthy(car)
        local look = Garage.chosen(agency).look
        T.truthy(look)
        T.truthy(civilian[presets[car]])
        T.equal(Parts.paint(car), look.paint)
        T.equal(Parts.livery(car), look.livery)
        T.equal(#on[car], #look.parts)
        for _, part in look.parts do
            T.truthy(table.find(on[car], part))
        end
        State.now.kit.car = nil
    end
end)

T.test("a car of ours is brought again without the repair that wipes its look", function()
    fresh()
    bring("pgpd")
    local car = State.now.kit.car
    bring("pgpd")
    T.equal(State.now.kit.car, car)
    T.equal(calls["VEHICLE::SET_VEHICLE_FIXED"], nil)
    T.truthy(calls["VEHICLE::SET_VEHICLE_ENGINE_HEALTH"])
end)
