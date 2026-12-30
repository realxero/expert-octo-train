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
table.clear(require("lfr/data/department_looks")) -- they have a test of their own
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
Native.is_dead = function(h) return world.dead == h end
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
    buffer.writef32(at, 4, world.road_y or 0)
    buffer.writef32(heading, 0, 0)
    return true
end
answers["PATH::GET_POSITION_BY_SIDE_OF_ROAD"] = function() return false end
answers["VISE::_CREATE_VEHICLE"] = function(model, x, y, z)
    local new = world.make or CAR
    world.spawned = { x, y, z }
    world.at[new], world.models[new] = { x, y, z }, "0x" .. string.upper(string.sub(model, 3))
    table.insert(world.cars, new)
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
        if p >= 900 and p ~= 0xA50A3F46 then return p end
    end
    return nil
end
local OTHER = 0xA50A3F46
local function is_paint(p) return (p >= 40 and p < 50) or p == OTHER end
Parts.paint = function(car)
    for _, p in world.parts[car] or {} do
        if is_paint(p) then return p end
    end
    return nil
end
Parts.rgb = function() return "" end
Parts.missing_lights = function() return world.dark or {} end
Parts.is_emergency = function(car) return world.parts[car] ~= nil end
Parts.remove = function(car, p) table.remove(world.parts[car], table.find(world.parts[car], p)) end
Parts.add = function(car, p)
    if is_paint(p) and Parts.paint(car) ~= nil then Parts.remove(car, Parts.paint(car)) end -- it replaces the old one
    table.insert(world.parts[car], p)
end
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

T.test("uniform: officer's clothes, own head and watch, officer deleted, only that look and the own one stay in memory", function()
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
    T.equal(left, 2)
end)

T.test("uniform: own clothes come back after the shift", function()
    shift(false)
    run(Uniform, 1)
    T.equal(#world.worn[ME], 6)
    T.equal(world.worn[ME][3], "0x00000001000000A3")
    T.equal(kit.dressed, nil)
    T.equal(next(world.looks), nil)
end)

local UNIFORM_TOP, OWN_TOP = "0x00000001000000B3", "0x00000001000000A3"
local function die_and_return(as)
    T.wait(0) -- the steps a tick may take are counted
    world.dead = ME
    run(Uniform, 2)
    State.now.player.visible = false
    run(Uniform, 2)
    world.dead, world.worn[as] = nil, { "0x00000001000000A1" } -- the game brings you back with only a body
    State.now.player.ped = as
    run(Uniform, 1)
    T.equal(#world.worn[as], 1) -- not while the screen is dark
    State.now.player.visible = true
end

T.test("uniform: after a death in uniform it goes on again, and your own clothes are still kept", function()
    fresh()
    shift(true, "hpd")
    run(Uniform, 3)
    for _ = 1, 2 do
        die_and_return(ME)
        run(Uniform, 1)
        T.truthy(table.find(world.worn[ME], UNIFORM_TOP))
    end
    T.equal(calls["VISE::_CREATE_PED"], 1) -- the same uniform, no second officer
    for _ = 1, 2 do
        run(Uniform, 8)
        world.worn[ME] = { "0x00000001000000A1" } -- the game takes them off a little later
        run(Uniform, 3)
        T.truthy(table.find(world.worn[ME], UNIFORM_TOP))
        T.wait(0)
    end
    run(Uniform, 10)
    world.worn[ME] = { "0x00000001000000A1" } -- later on it is none of our business
    run(Uniform, 10)
    T.equal(#world.worn[ME], 1)
    shift(false)
    run(Uniform, 1)
    T.truthy(table.find(world.worn[ME], OWN_TOP))
    T.equal(next(world.looks), nil)
end)

T.test("uniform: the game made you anew after a death", function()
    fresh()
    local AGAIN = T.handle(11)
    shift(true, "hpd")
    run(Uniform, 3)
    world.dead = ME
    run(Uniform, 1)
    world.gone[ME] = true
    die_and_return(AGAIN)
    run(Uniform, 1)
    T.equal(kit.dressed, AGAIN)
    T.truthy(table.find(world.worn[AGAIN], UNIFORM_TOP))
    shift(false)
    run(Uniform, 1)
    T.truthy(table.find(world.worn[AGAIN], OWN_TOP))
    T.equal(next(world.looks), nil)
end)

T.test("uniform: the shift ends before you are back, or the uniform does not load again: never without clothes", function()
    fresh()
    shift(true, "hpd")
    run(Uniform, 3)
    die_and_return(ME)
    shift(false)
    run(Uniform, 1)
    T.truthy(table.find(world.worn[ME], OWN_TOP))
    T.equal(next(world.looks), nil)

    fresh()
    shift(true, "hpd")
    run(Uniform, 3)
    die_and_return(ME)
    world.people, world.gone[OFFICER] = {}, nil -- the first officer is gone, another one can be made
    local load, refused = answers["VISE::_LOAD_OUTFIT_COLLECTION"], false
    answers["VISE::_LOAD_OUTFIT_COLLECTION"] = function(look)
        if not refused then
            refused = true
            return false
        end
        return load(look)
    end
    run(Uniform, 0.2)
    T.truthy(table.find(world.worn[ME], OWN_TOP)) -- first your own
    run(Uniform, 3)
    T.truthy(table.find(world.worn[ME], UNIFORM_TOP)) -- then a new uniform
    answers["VISE::_LOAD_OUTFIT_COLLECTION"] = load
    shift(false)
    run(Uniform, 1)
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

T.test("gear: the game gives no taser to story characters: you are told once how to get one", function()
    fresh()
    world.room[TASER] = 9
    for i = 1, 2 do
        shift(true, "hpd")
        run(Gear, 6)
        T.equal(#kit.given, 2)
        T.equal(notices, { "gear.taser_officer" })
        shift(false)
        run(Gear, 6)
        T.equal(next(world.rack), nil)
    end
end)

T.test("gear: the taser comes with rounds and a full magazine", function()
    fresh()
    local owned, loaded = {}, {}
    local by_id = nil
    -- as in the game: it knows no kind for the taser by its type, only by the id of the one in the bag
    answers["WEAPON::GET_PED_AMMO_TYPE_FROM_WEAPON"] = function(_, w) return if w == TASER then 0 else w + 1 end
    answers["WEAPON::_GET_CURRENT_AMMO_TYPE_FROM_GUID"] = function(_, id) by_id = buffer.readu32(id, 0); return by_id + 1 end
    answers["WEAPON::GET_MAX_AMMO_BY_TYPE"] = function(_, out) buffer.writei32(out, 0, 200); return true end
    answers["WEAPON::SET_PED_AMMO_BY_TYPE"] = function(_, kind, n, why) if why ~= 0 then owned[kind] = n end end
    answers["WEAPON::GET_PED_AMMO_BY_TYPE"] = function(_, kind) return owned[kind] or 0 end
    answers["INVENTORY::_INVENTORY_GET_INVENTORY_ID_FROM_PED"] = function() return 1 end
    answers["INVENTORY::INVENTORY_GET_GUID_FROM_ITEMID"] = function(_, _, w, _, id) buffer.writeu32(id, 0, w); return true end
    answers["WEAPON::GET_MAX_AMMO_IN_CLIP"] = function() return 12 end
    answers["WEAPON::SET_AMMO_IN_CLIP"] = function(_, id, n) loaded[buffer.readu32(id, 0)] = n; return true end
    shift(true, "hpd")
    run(Gear, 4)
    T.equal(owned[TASER + 1], 20)
    T.equal(owned[PISTOL + 1], 120)
    T.equal(loaded[TASER], 12)
    T.equal(loaded[PISTOL], 12)
    shift(false)
    run(Gear, 6)
    answers["WEAPON::GET_PED_AMMO_TYPE_FROM_WEAPON"] = nil
    answers["WEAPON::_GET_CURRENT_AMMO_TYPE_FROM_GUID"] = nil
end)

T.test("gear: no place for the baton", function()
    fresh()
    world.room[BATON] = 9
    shift(true, "hpd")
    run(Gear, 6)
    T.equal(notices, { "gear.no_room" })
    shift(false)
    run(Gear, 6)
end)

local ES9 = 0x362C337E
local function two_places()
    local give = answers["VISE::_GIVE_ITEM_TO_PED"]
    answers["VISE::_GIVE_ITEM_TO_PED"] = function(ped, w, n, fit)
        local guns = 0
        for _, gun in { PISTOL, TASER, ES9 } do guns += if world.rack[gun] then 1 else 0 end
        return if guns >= 2 and w ~= BATON then 1 else give(ped, w, n, fit)
    end
    return function() answers["VISE::_GIVE_ITEM_TO_PED"] = give end
end

T.test("gear: with a handgun of your own you get the taser and no second pistol", function()
    fresh()
    world.rack[ES9] = true
    local restore = two_places()
    shift(true, "hpd")
    run(Gear, 6)
    T.truthy(world.rack[TASER] and world.rack[BATON])
    T.equal(world.rack[PISTOL], nil)
    T.equal(#notices, 0)
    shift(false)
    run(Gear, 6)
    T.truthy(world.rack[ES9])
    T.equal(world.rack[TASER], nil)
    restore()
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
    run(Car, 3)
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
    run(Car, 3)
    T.equal(kit.car, nil)
    world.cars, world.at[OLD_CAR] = { OLD_CAR }, { 23, 0, 0 }
    Events.emit("car.bring")
    run(Car, 3)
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
    run(Car, 3)
    T.equal(notices[2], "car.no_road")
    shift(false)
end)

T.test("car: a new one replaces the old one", function()
    fresh()
    kit.car, kit.car_real = OLD_CAR, false
    shift(true, "hpd", false)
    Events.emit("car.bring")
    run(Car, 3)
    T.equal(kit.car, CAR)
    T.truthy(world.gone[OLD_CAR])
    shift(false)
end)

T.test("car: the old one is not removed while a prisoner sits in it", function()
    fresh()
    kit.car, kit.car_real = OLD_CAR, false
    State.now.custody.car = OLD_CAR
    shift(true, "hpd", false)
    Events.emit("car.bring")
    run(Car, 3)
    T.equal(kit.car, CAR)
    T.truthy(not world.gone[OLD_CAR])
    State.now.custody.car = nil
    shift(false)
end)

T.test("car: a road far away: made over you, parked there, held until you come", function()
    fresh()
    world.road = 200
    shift(true, "hpd", true)
    run(Car, 4)
    T.near(world.spawned[3], 25)
    T.near(world.at[CAR][1], 203)
    T.equal(world.frozen[CAR], true)
    world.at[ME] = { 170, 0, 0 }
    run(Car, 3)
    T.equal(world.frozen[CAR], false)
    shift(false)
end)

T.test("car: no road, but open ground: parked there, and not under a roof", function()
    fresh()
    world.no_road = true
    answers["MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD"] = function(x, _, _, z)
        buffer.writef32(z, 0, if x > 0 then 9 else -1) -- a building to the right
        return true
    end
    shift(true, "hpd", true)
    run(Car, 4)
    answers["MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD"] = nil
    T.equal(notices, { "car.ready" })
    T.truthy(world.spawned[1] < -1)
    T.truthy(math.sqrt(world.spawned[1] ^ 2 + world.spawned[2] ^ 2) < 12)
    shift(false)
end)

T.test("car: a motorway or a bridge overhead is not for parking when there is open ground", function()
    fresh()
    answers["PATH::GET_NTH_CLOSEST_VEHICLE_NODE_ID_WITH_HEADING"] = function() return 5 end
    answers["PATH::_GET_ROAD_NODE_SPEED_LIMIT"] = function() return 29 end
    answers["MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD"] = function(_, _, _, z)
        buffer.writef32(z, 0, -1)
        return true
    end
    shift(true, "hpd", true)
    run(Car, 4)
    T.truthy(math.sqrt(world.spawned[1] ^ 2 + world.spawned[2] ^ 2) < 12)
    shift(false)
    -- without open ground it is still better than nothing
    fresh()
    answers["MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD"] = nil
    shift(true, "hpd", true)
    run(Car, 4)
    T.equal(notices, { "car.ready" })
    shift(false)
    answers["PATH::GET_NTH_CLOSEST_VEHICLE_NODE_ID_WITH_HEADING"], answers["PATH::_GET_ROAD_NODE_SPEED_LIMIT"] = nil, nil
end)

T.test("car: open, with the key in it", function()
    fresh()
    shift(true, "hpd", true)
    run(Car, 3)
    T.truthy(calls["VEHICLE::_SET_VEHICLE_NEEDS_KEYS"])
    T.truthy(calls["VEHICLE::SET_VEHICLE_HAS_BEEN_OWNED_BY_PLAYER"])
    shift(false)
end)

T.test("car: nothing is done to it while you stand next to it: that slams an open trunk shut", function()
    fresh()
    shift(true, "hpd", true)
    run(Car, 3)
    world.at[ME] = world.at[CAR]
    run(Car, 1)
    table.clear(calls)
    run(Car, 5)
    for _, name in { "SET_VEHICLE_DOORS_LOCKED", "_SET_VEHICLE_NEEDS_KEYS", "_SET_VEHICLE_NEVER_UNLOCKS", "SET_VEHICLE_NEEDS_TO_BE_HOTWIRED",
        "SET_VEHICLE_HAS_BEEN_OWNED_BY_PLAYER", "SET_VEHICLE_IS_STOLEN" } do
        T.equal(calls["VEHICLE::" .. name], nil)
    end
    -- it locked itself: opened again, but not for ever
    answers["VEHICLE::GET_VEHICLE_DOOR_LOCK_STATUS"] = function() return 2 end
    run(Car, 5)
    T.equal(calls["VEHICLE::SET_VEHICLE_DOORS_LOCKED"], 3)
    answers["VEHICLE::GET_VEHICLE_DOOR_LOCK_STATUS"] = nil
    shift(false)
end)

T.test("car: one without a light bar gets one", function()
    fresh()
    world.dark = { 777 }
    shift(true, "hpd", true)
    run(Car, 3)
    T.truthy(table.find(world.parts[CAR], 777))
    shift(false)
end)

local function at_station(id)
    for _, p in Places.list do
        if p.id == id then
            world.at[ME] = { p.x, p.y, p.z }
            return p
        end
    end
    return nil
end

local function lot(id, cars)
    local p = at_station(id)
    for i, c in cars do
        local h = T.handle(c.h)
        police_car(h, c.livery, "stanierg2")
        if c.paint then table.insert(world.parts[h], c.paint) end
        world.at[h] = { p.x + 4 * i, p.y, p.z }
    end
    world.road, world.road_y = p.x + 10, p.y
end

T.test("real cars: the police Coquette in front of the station can be chosen", function()
    fresh()
    shift(true, "capd", true)
    lot("capri", { { h = 95, livery = 990 } })
    world.models[T.handle(95)] = "0x" .. string.upper(string.sub(vise.mm3_64("coquette4"), 3))
    RealCars.look(math.huge)
    local found = false
    for _, look in RealCars.of("capd") do
        found = found or look.livery == 990
    end
    T.truthy(found)
    shift(false)
end)

T.test("car: the most common one parked at the station is yours, that very car", function()
    fresh()
    lot("port_gellhorn", { { h = 21, livery = 905 }, { h = 22, livery = 901 }, { h = 23, livery = 901 } })
    shift(true, "pgpd", true)
    run(Car, 1)
    T.equal(kit.car, T.handle(22)) -- the closer one of the two
    T.equal(kit.car_real, true)
    T.equal(notices, { "car.claimed" })
    T.equal(calls["VISE::_CREATE_VEHICLE"], nil)
    T.truthy(calls["VEHICLE::_SET_VEHICLE_NEEDS_KEYS"])
    T.equal(#RealCars.of("pgpd"), 2)
    T.equal(#require("lfr/core/store").get("real_cars").pgpd, 2) -- kept, so the next shift can start with them
    shift(false)
    T.truthy(world.let_go[T.handle(22)])
    T.equal(world.gone[T.handle(22)], nil)
end)

T.test("car: none like it here: a copy is made", function()
    fresh()
    local p = at_station("port_gellhorn")
    world.road, world.road_y = p.x + 10, p.y
    shift(true, "pgpd", true)
    run(Car, 6)
    T.equal(kit.car, CAR)
    T.equal(kit.car_real, false)
    T.equal(Parts.livery(CAR), 901)
    T.truthy(table.find(world.parts[CAR], 50))
    T.equal(table.find(world.parts[CAR], 11), nil)
    shift(false)
end)

T.test("car: once you have it, it is brought to you instead of a new one, unless it is a wreck", function()
    fresh()
    lot("port_gellhorn", { { h = 24, livery = 901 }, { h = 25, livery = 901 } })
    shift(true, "pgpd", true)
    run(Car, 1)
    local mine = kit.car
    world.at[ME], world.road, world.road_y, world.cars = { 500, 500, 0 }, 510, 500, {}
    Events.emit("car.bring")
    run(Car, 3)
    T.equal(kit.car, mine)
    T.near(world.at[mine][1], 513)
    T.equal(world.frozen[mine], false)
    T.equal(calls["VISE::_CREATE_VEHICLE"], nil)
    answers["VEHICLE::IS_VEHICLE_DRIVEABLE"] = function(h) return h ~= mine end
    Events.emit("car.bring")
    run(Car, 6)
    answers["VEHICLE::IS_VEHICLE_DRIVEABLE"] = nil
    T.equal(kit.car, CAR)
    T.truthy(world.let_go[mine]) -- the game's own car is given back, never deleted
    T.equal(world.gone[mine], nil)
    shift(false)
end)

T.test("cars: the same livery on white and on black are two cars, and another choice comes by itself", function()
    fresh()
    lot("vice_beach_north", { { h = 41, livery = 907, paint = 41 }, { h = 42, livery = 907, paint = 40 }, { h = 43, livery = 907, paint = 40 } }) -- 41 black, 40 white
    shift(true, "vbpd", true)
    run(Car, 2)
    T.equal(Parts.paint(kit.car), 40) -- there are more white ones
    T.expect(Garage.label("vbpd")):to_contain("(1 / ")
    Events.emit("car.next")
    run(Car, 4)
    T.equal(kit.car, T.handle(41))
    T.truthy(world.let_go[T.handle(42)])
    T.equal(world.gone[T.handle(42)], nil)
    shift(false)
end)

T.test("garage: every police car, when the setting is on", function()
    T.expect(Garage.label("hpd")):to_contain("(1 / 1)")
    Settings.set("any_car", true)
    T.expect(Garage.label("hpd")):to_contain("/ " .. #Cars.list .. ")")
    Settings.set("any_car", false)
end)

T.test("car: no real car known or parked: you are told that the paint may be wrong", function()
    fresh()
    shift(true, "lhp", true)
    run(Car, 3)
    T.equal(notices, { "car.other_paint" })
    shift(false)
end)

T.test("real cars: an officer at the wheel shows whose paint it is", function()
    fresh()
    police_car(OLD_CAR, 902, "bison1800")
    world.drivers[OLD_CAR] = OFFICER
    for model, agency in OfficerAgency do
        if agency == "abpd" then world.models[OFFICER] = model end
    end
    run(RealCars, 5)
    T.equal(#RealCars.of("abpd"), 1)
    T.equal(RealCars.of("abpd")[1].livery, 902)
    T.equal(Garage.chosen("abpd").look.livery, 902)
end)

T.test("real cars: a known paint stays with its department, whoever drives it", function()
    fresh()
    local h = T.handle(31)
    police_car(h, 0x7F8BC244, "lowline")
    world.drivers[h] = OFFICER
    for model, agency in OfficerAgency do
        if agency == "wspd" then world.models[OFFICER] = model end
    end
    run(RealCars, 2)
    for _, look in RealCars.of("wspd") do
        T.truthy(look.livery ~= 0x7F8BC244)
    end
    T.equal(Garage.chosen("lcso").look.livery, 0x7F8BC244)
end)

T.test("real cars: copy the one next to you, never your own", function()
    fresh()
    police_car(OLD_CAR, 903, "granger")
    Events.emit("car.copy")
    T.equal(notices, { "car.off_duty" })
    shift(true, "wspd", false)
    world.cars = {}
    police_car(T.handle(61), 904, "granger")
    RealCars.mine(T.handle(61))
    Events.emit("car.copy")
    T.equal(notices[2], "car.nothing_to_copy")
    police_car(OLD_CAR, 903, "granger")
    Events.emit("car.copy")
    T.equal(notices[3], "car.copied")
    Events.emit("car.bring")
    run(Car, 4)
    T.equal(kit.car, OLD_CAR) -- it stands right there, so it is yours
    shift(false)
end)

T.test("garage: only the cars your department drives, and it remembers yours", function()
    T.equal(Garage.chosen("hpd").id, "stanier_2")
    T.equal(Garage.next("hpd").id, "stanier_2") -- the only one known to be theirs
    T.equal(Garage.chosen("bvpd").livery, 0x16451492)
    T.equal(Garage.chosen("uscg").id, "coast_guard")
    T.equal(Garage.chosen("lhp").id, Cars.default) -- nothing known: all of them
    local second = Garage.next("lhp").id
    T.truthy(second ~= Cars.default)
    T.equal(Garage.chosen("lhp").id, second)
    for _ = 1, #Cars.list - 1 do Garage.next("lhp") end
    T.equal(Garage.chosen("lhp").id, Cars.default)
end)

T.test("state: the kit survives a reload", function()
    local kept = State.keep()
    T.truthy(kept.kit)
    T.truthy(State.restore({ duty = { on = false }, kit = { dressed = ME, own_look = 12, uniform_look = 13, armed = ME, given = { 1 }, car = CAR } }))
    T.equal(kit.own_look, 12)
    T.equal(kit.uniform_look, 13)
    T.equal(kit.car, CAR)
end)
