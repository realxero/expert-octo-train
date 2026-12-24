--!nonstrict
-- The start of a shift at a station. The game's answers come from small stand-ins here: a wardrobe, a weapon rack and
-- a road. They replace Native.call, which every module goes through.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Places = require("lfr/duty/places")
local Garage = require("lfr/duty/garage")
local Agencies = require("lfr/data/agencies")
local Uniforms = require("lfr/data/uniforms")
local Models = require("lfr/data/officer_models")
local Cars = require("lfr/data/cars")
local Uniform = require("lfr/duty/uniform")
local Gear = require("lfr/duty/gear")
local Car = require("lfr/duty/car")

local ME, OFFICER, CAR, OLD_CAR = T.handle(1), T.handle(5), T.handle(7), T.handle(8)
local duty, kit = State.now.duty, State.now.kit
local world -- what the stand-ins hold
local calls -- native -> number of calls
local notices = {}
Events.on("notice", function(e) table.insert(notices, e.id) end)

local answers = {}
Native.call = function(name, _, ...)
    calls[name] = (calls[name] or 0) + 1
    local f = answers[name]
    if f == nil then
        return true, nil
    end
    return true, f(...)
end
Native.exists = function(h) return world.gone[h] ~= true end
Native.delete = function(h) world.gone[h] = true end
Native.let_go = function(h) world.let_go[h] = true end
Native.is_dead = function() return false end
Native.model = function(h) return world.models[h] end
Native.vehicle = function() return world.driving end
Native.position = function(h)
    local p = world.at[h] or { 0, 0, 0 }
    return p[1], p[2], p[3]
end
Nearby.people = function() return world.people end
Nearby.vehicles = function() return world.cars end

local function tag(name) return vise.joaat(name) end
-- item -> its tags
local WARDROBE = {
    ["0x00000001000000A1"] = { "head" },
    ["0x00000001000000A2"] = { "watches" },
    ["0x00000001000000A3"] = { "tshirts", "tops" },
    ["0x00000001000000A4"] = { "pants" },
    ["0x00000001000000A5"] = { "shoes" },
    ["0x00000001000000A6"] = { "hats" },
    ["0x00000001000000B1"] = { "heads" },
    ["0x00000001000000B2"] = { "hair" },
    ["0x00000001000000B3"] = { "shirts" },
    ["0x00000001000000B4"] = { "pants" },
    ["0x00000001000000B5"] = { "boots" },
    ["0x00000001000000B6"] = { "badges" },
    ["0x00000001000000B7"] = { "something_new" },
}

local function fresh()
    calls, notices = {}, {}
    world = { frozen = {}, parts = {}, drivers = {}, gone = {}, let_go = {}, models = {}, at = {}, people = {}, cars = {}, driving = nil, looks = {}, next = 100,
        rack = {}, room = {}, hand = nil, spawned = nil, factory = {},
        worn = {
            [ME] = { "0x00000001000000A1", "0x00000001000000A2", "0x00000001000000A3", "0x00000001000000A4",
                "0x00000001000000A5", "0x00000001000000A6" },
            [OFFICER] = { "0x00000001000000B1", "0x00000001000000B2", "0x00000001000000B3", "0x00000001000000B4",
                "0x00000001000000B5", "0x00000001000000B6", "0x00000001000000B7" },
        } }
    State.now.player.ped, State.now.player.visible = ME, true
end

answers["MISC::_REQUEST_OUTFIT_COLLECTION"] = function()
    world.next += 1
    world.looks[world.next] = {}
    return world.next
end
answers["MISC::_RELEASE_OUTFIT_COLLECTION"] = function(look)
    T.truthy(world.looks[look] ~= nil) -- never twice
    world.looks[look] = nil
end
answers["MISC::_COPY_PED_OUTFIT_TO_COLLECTION"] = function(ped, look)
    world.looks[look] = table.clone(world.worn[ped])
    return true
end
answers["VISE::_GET_OUTFIT_COLLECTION_ITEM"] = function(look, i)
    return world.looks[look][i + 1] or "0x0000000000000000"
end
answers["MISC::_REMOVE_OUTFIT_COLLECTION_ITEMS_WITH_TAG"] = function(look, wanted)
    for i, item in world.looks[look] do
        for _, name in WARDROBE[item] do
            if tag(name) == wanted then
                table.remove(world.looks[look], i)
                return true
            end
        end
    end
    return false
end
answers["MISC::_INSERT_OUTFIT_COLLECTION_ITEM"] = function(look, item)
    table.insert(world.looks[look], item)
    return true
end
answers["VISE::_LOAD_OUTFIT_COLLECTION"] = function(look) return world.looks[look] ~= nil end
answers["MISC::_GET_APPEARANCE_OF_OUTFIT_COLLECTION"] = function(look) return look end
answers["MISC::_HAS_OUTFIT_REQUEST_LOADED"] = function() return true end
answers["INVENTORY::_APPLY_INVENTORY_ITEM_TO_PED"] = function(ped, look)
    world.worn[ped] = table.clone(world.looks[look])
    return true
end
answers["PED::IS_PED_MALE"] = function() return true end
answers["ENTITY::GET_ENTITY_FORWARD_VECTOR"] = function() return 0, 1, 0 end
answers["VISE::_CREATE_PED"] = function(model)
    world.models[OFFICER], world.people = model, { OFFICER }
    return 1
end

local PISTOL, TASER, BATON = 0x5875B5DC, 0xF591E1D5, 0x304358ED
answers["WEAPON::HAS_PED_GOT_WEAPON"] = function(_, w) return world.rack[w] == true end
answers["VISE::_GIVE_ITEM_TO_PED"] = function(_, w, _, fit)
    T.truthy(fit == 0 or fit == 3) -- never swap one of theirs out
    if world.room[w] == nil or world.room[w] == fit then
        world.rack[w] = true
    end
    return 1
end
answers["WEAPON::SET_CURRENT_PED_WEAPON"] = function(_, w)
    world.hand = if world.rack[w] then w else nil
end
answers["WEAPON::_GET_CURRENT_PED_WEAPON_GUID"] = function() return world.hand ~= nil end
answers["WEAPON::_GET_WEAPONTYPE_OF_PED_WEAPON_GUID"] = function()
    return world.hand % 1000 - 2000 -- a type, which is not the item's own hash, and signed
end
answers["WEAPON::_REMOVE_PED_WEAPONS_OF_TYPE"] = function(_, kind)
    for name, item in { weapon_melee_baton = BATON, weapon_special_stungun = TASER } do
        if kind % 4294967296 == vise.joaat(name) then
            world.rack[item] = nil
        end
    end
end
answers["WEAPON::_REMOVE_WEAPON_FROM_PED_BY_GUID"] = function()
    world.rack[world.hand], world.hand = nil, nil
    return 1
end

answers["ENTITY::FREEZE_ENTITY_POSITION"] = function(h, on) world.frozen[h] = on end
answers["ENTITY::SET_ENTITY_COORDS_NO_OFFSET"] = function(h, x, y, z) world.at[h] = { x, y, z } end
answers["STREAMING::HAS_MODEL_LOADED"] = function() return true end
answers["PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING"] = function(_, _, _, at, heading)
    if world.no_road then
        return false
    end
    buffer.writef32(at, 0, world.road or 20)
    buffer.writef32(heading, 0, 0)
    return true
end
answers["PATH::GET_POSITION_BY_SIDE_OF_ROAD"] = function() return false end
answers["VISE::_CREATE_VEHICLE"] = function(model, x, y, z)
    world.spawned = { x, y, z }
    world.at[CAR], world.models[CAR] = { x, y, z }, "0x" .. string.upper(string.sub(model, 3))
    table.insert(world.cars, CAR)
    return 1
end
answers["VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH"] = function(car, preset)
    world.factory[car] = preset
    world.parts[car] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 900 }
end
local Parts = require("lfr/world/car_parts")
local OfficerAgency = require("lfr/data/officer_agencies")
local RealCars = require("lfr/duty/real_cars")
Parts.all = function(car) return table.clone(world.parts[car] or {}) end
Parts.livery = function(car) -- parts from 900 on are liveries here
    for _, p in world.parts[car] or {} do
        if p >= 900 then return p end
    end
    return nil
end
Parts.is_emergency = function(car) return world.parts[car] ~= nil end
Parts.remove = function(car, p) table.remove(world.parts[car], table.find(world.parts[car], p)) end
Parts.add = function(car, p) table.insert(world.parts[car], p) end
Native.driver = function(car) return world.drivers[car] end
local function police_car(h, livery, model)
    world.parts[h] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 50, livery }
    world.models[h] = "0x" .. string.upper(string.sub(vise.mm3_64(model), 3))
    world.at[h] = { 3, 0, 0 }
    table.insert(world.cars, h)
end

local function run(module, seconds)
    for _ = 1, math.ceil(seconds / 0.05) do
        module.tick(0.05)
    end
end

local function shift(on, agency, station)
    duty.on, duty.agency = on, if on then agency else nil
    Events.emit("duty.changed", { on = on, agency = Agencies.get(duty.agency), station = station == true })
end

fresh()
Uniform.start()
Gear.start()
Car.start()
RealCars.start()

T.test("every agency with a station has a uniform the officers module knows, and an icon", function()
    for _, place in Agencies.places do
        local agency = Agencies.get(place.agency)
        T.truthy(agency)
        T.truthy(agency.kind == "police" or agency.kind == "sheriff")
        local uniform = Uniforms[place.agency]
        T.truthy(uniform)
        T.truthy(Models[uniform.m])
        T.truthy(uniform.f == nil or Models[uniform.f])
    end
end)

T.test("stations: the nearest one, and a corrected spot is saved", function()
    local place, d = Places.nearest(-2660, -3540)
    T.equal(place.id, "hamlet")
    T.truthy(d < 5)
    local x, y, z = place.x, place.y, place.z
    Places.move(place, x + 3, y, z)
    T.near(select(2, Places.nearest(x + 3, y)), 0)
    Places.move(place, x, y, z)
end)

T.test("uniform: officer's clothes, own head and watch, officer deleted, nothing left in memory but the own look", function()
    fresh()
    shift(true, "hpd")
    run(Uniform, 3)
    local worn = table.clone(world.worn[ME])
    table.sort(worn)
    T.equal(worn, { "0x00000001000000A1", "0x00000001000000A2", "0x00000001000000B3", "0x00000001000000B4",
        "0x00000001000000B5", "0x00000001000000B6" })
    T.truthy(world.gone[OFFICER])
    T.equal(kit.dressed, ME)
    local left = 0
    for _ in world.looks do left += 1 end
    T.equal(left, 1)
end)

T.test("uniform: own clothes come back after the shift", function()
    shift(false)
    run(Uniform, 1)
    T.equal(#world.worn[ME], 6)
    T.equal(world.worn[ME][3], "0x00000001000000A3")
    T.equal(kit.dressed, nil)
    T.equal(next(world.looks), nil)
end)

T.test("uniform: an officer nearby is copied and left alone", function()
    fresh()
    world.people, world.models[OFFICER] = { OFFICER }, Uniforms.hpd.m
    shift(true, "hpd")
    run(Uniform, 1)
    T.equal(kit.dressed, ME)
    T.equal(calls["VISE::_CREATE_PED"], nil)
    T.equal(world.gone[OFFICER], nil)
    shift(false)
    run(Uniform, 1)
end)

T.test("uniform: without a top or trousers you keep your own clothes, and it is tried once", function()
    fresh()
    world.worn[OFFICER] = { "0x00000001000000B1", "0x00000001000000B5" }
    shift(true, "hpd")
    run(Uniform, 5)
    T.equal(#world.worn[ME], 6)
    T.equal(notices, { "uniform.failed" })
    T.equal(calls["VISE::_CREATE_PED"], 1)
    T.equal(next(world.looks), nil)
    shift(false)
    run(Uniform, 1)
end)

T.test("uniform: ending the shift while it is being made leaves nothing behind", function()
    fresh()
    shift(true, "hpd")
    run(Uniform, 0.5)
    shift(false)
    run(Uniform, 3)
    T.equal(#world.worn[ME], 6)
    T.truthy(world.gone[OFFICER])
    T.equal(next(world.looks), nil)
end)

T.test("uniform: switched off in the menu", function()
    fresh()
    Settings.set("uniform", false)
    shift(true, "hpd")
    run(Uniform, 2)
    T.equal(calls["VISE::_CREATE_PED"], nil)
    shift(false)
    Settings.set("uniform", true)
end)

T.test("gear: handed out once, and only that is taken back", function()
    fresh()
    world.rack[PISTOL] = true -- their own
    shift(true, "hpd")
    run(Gear, 2)
    T.truthy(world.rack[TASER] and world.rack[BATON])
    T.equal(#kit.given, 2)
    T.equal(calls["VISE::_GIVE_ITEM_TO_PED"], 2)
    shift(false)
    run(Gear, 3)
    T.truthy(world.rack[PISTOL])
    T.equal(world.rack[TASER], nil)
    T.equal(world.rack[BATON], nil)
    T.equal(#kit.given, 0)
end)

T.test("gear: no room means no weapon, and you are told", function()
    fresh()
    world.room[TASER] = 9
    shift(true, "hpd")
    run(Gear, 6)
    T.equal(#kit.given, 2)
    T.equal(notices, { "gear.no_room" })
    shift(false)
    run(Gear, 5)
    T.equal(next(world.rack), nil)
end)

T.test("gear: the taser goes in behind the pistol when the place is taken", function()
    fresh()
    world.room[TASER] = 3
    shift(true, "hpd")
    run(Gear, 6)
    T.truthy(world.rack[TASER] and world.rack[PISTOL])
    T.equal(#notices, 0)
    shift(false)
    run(Gear, 5)
    T.equal(next(world.rack), nil)
end)

T.test("gear: a weapon that does not come to the hand is not removed blindly", function()
    fresh()
    shift(true, "hpd")
    run(Gear, 2)
    local real = answers["WEAPON::SET_CURRENT_PED_WEAPON"]
    world.hand = 0x12345678
    answers["WEAPON::SET_CURRENT_PED_WEAPON"] = function() end
    shift(false)
    run(Gear, 12)
    answers["WEAPON::SET_CURRENT_PED_WEAPON"] = real
    T.equal(calls["WEAPON::_REMOVE_WEAPON_FROM_PED_BY_GUID"], nil)
    T.equal(#kit.given, 0)
end)

T.test("car: waits at the station, with the police version on, off the lane", function()
    fresh()
    shift(true, "hpd", true)
    run(Car, 1)
    T.equal(kit.car, CAR)
    T.equal(world.factory[CAR], Garage.chosen("hpd").preset)
    T.equal(notices, { "car.ready" })
    T.near(world.spawned[1], 23)
    T.equal(world.frozen[CAR], false)
    shift(false)
    T.truthy(world.let_go[CAR])
    T.equal(kit.car, nil)
end)

T.test("car: not when the shift starts somewhere else, but from the menu", function()
    fresh()
    shift(true, "hpd", false)
    run(Car, 1)
    T.equal(kit.car, nil)
    world.cars, world.at[OLD_CAR] = { OLD_CAR }, { 23, 0, 0 }
    Events.emit("car.bring")
    run(Car, 1)
    T.equal(kit.car, CAR)
    T.near(world.spawned[2], -7) -- one place further back, that one was taken
    shift(false)
end)

T.test("car: no road, no duty, and a clear message each time", function()
    fresh()
    Events.emit("car.bring")
    T.equal(notices, { "car.off_duty" })
    shift(true, "hpd", false)
    world.no_road = true
    Events.emit("car.bring")
    run(Car, 1)
    T.equal(notices[2], "car.no_road")
    shift(false)
end)

T.test("car: a new one replaces the old one", function()
    fresh()
    kit.car = OLD_CAR
    shift(true, "hpd", false)
    Events.emit("car.bring")
    run(Car, 1)
    T.equal(kit.car, CAR)
    T.truthy(world.gone[OLD_CAR])
    shift(false)
end)

T.test("car: a road far away: made over you, parked there, held until you come", function()
    fresh()
    world.road = 200
    shift(true, "hpd", true)
    run(Car, 1)
    T.near(world.spawned[3], 25)
    T.near(world.at[CAR][1], 203)
    T.equal(world.frozen[CAR], true)
    world.at[ME] = { 170, 0, 0 }
    run(Car, 1)
    T.equal(world.frozen[CAR], false)
    shift(false)
end)

T.test("car: without a known car the one parked outside is copied, and nothing is remembered", function()
    fresh()
    police_car(OLD_CAR, 901, "bison1800")
    shift(true, "pgpd", true)
    run(Car, 2)
    T.equal(world.models[CAR], world.models[OLD_CAR])
    T.equal(Parts.livery(CAR), 901)
    T.truthy(table.find(world.parts[CAR], 50))
    T.equal(table.find(world.parts[CAR], 11), nil)
    T.equal(#RealCars.of("pgpd"), 0)
    shift(false)
end)

T.test("car: no real car known or parked: you are told that the paint may be wrong", function()
    fresh()
    shift(true, "wspd", true)
    run(Car, 1)
    T.equal(notices, { "car.other_paint" })
    shift(false)
end)

T.test("real cars: an officer at the wheel shows whose paint it is", function()
    fresh()
    police_car(OLD_CAR, 902, "bison1800")
    world.drivers[OLD_CAR] = OFFICER
    for model, agency in OfficerAgency do
        if agency == "kcso" then world.models[OFFICER] = model end
    end
    run(RealCars, 5)
    T.equal(#RealCars.of("kcso"), 1)
    T.equal(RealCars.of("kcso")[1].livery, 902)
    T.equal(Garage.chosen("kcso").look.livery, 902)
    -- parked at another department's station it is not taken for theirs
    world.drivers[OLD_CAR] = nil
    T.equal(RealCars.parked("wspd"), nil)
    T.truthy(RealCars.parked("kcso"))
end)

T.test("real cars: copy the one next to you", function()
    fresh()
    police_car(OLD_CAR, 903, "granger")
    Events.emit("car.copy")
    T.equal(notices, { "car.off_duty" })
    shift(true, "wspd", false)
    Events.emit("car.copy")
    T.equal(notices[2], "car.copied")
    Events.emit("car.bring")
    run(Car, 2)
    T.equal(Parts.livery(CAR), 903)
    shift(false)
end)

T.test("garage: each department remembers its own car", function()
    local first = Garage.chosen("hpd").id
    local second = Garage.next("hpd").id
    T.truthy(first ~= second)
    T.equal(Garage.chosen("lhp").id, Cars.default)
    T.equal(Garage.chosen("uscg").id, "coast_guard")
    for _ = 1, #Cars.list - 1 do Garage.next("hpd") end
    T.equal(Garage.chosen("hpd").id, first)
end)

T.test("state: the kit survives a reload", function()
    local kept = State.keep()
    T.truthy(kept.kit)
    T.truthy(State.restore({ duty = { on = false }, kit = { dressed = ME, own_look = 12, armed = ME, given = { 1 }, car = CAR } }))
    T.equal(kit.own_look, 12)
    T.equal(kit.car, CAR)
end)
