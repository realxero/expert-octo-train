--!strict
-- Your patrol car: open, with the key in it, and marked on the map. Where one like it is parked around you, you get that
-- very car. Otherwise it is made close to you (duty/parking), as a copy of a real car of your department where one is
-- known, else as one of the game's own police versions. One at a time, and once you have it, it is brought to you
-- instead of a new one. After the shift it belongs to the game again.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Agencies = require("lfr/data/agencies")
local Cars = require("lfr/data/cars")
local Garage = require("lfr/duty/garage")
local Parking = require("lfr/duty/parking")
local RealCars = require("lfr/duty/real_cars")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Parts = require("lfr/world/car_parts")
local Icons = require("lfr/world/icons")

local Car: Types.Module = { name = "car" }

-- A new car can only be found in the game's list of vehicles around you, which ends at about 50 m. For a road farther
-- away it is made in the air over you, held there, and put on the road when it is ready.
local NEAR_M = 40
local OVER_M = 25
local GROUND_M = 60 -- a car farther away than this is held in place, the ground under it may not be loaded
local FOUND_M = 8
local FOUND_HEIGHT_M = 50
local KEYS_M = 15
local LOAD_S, MAKE_S = 10, 6
local FACTORY_S = 0.2 -- the game puts its standard parts on at the start and would undo ours
local PRESET_S = 0.5
local PARTS_A_TICK = 8
local FIT_S = 1.2 -- the game fits parts some time after it was asked to: look only then what is missing
local ROUNDS = 3
local ICON_S, ICON_SIZE = 0.5, 1.25
local OPENINGS = 3 -- so often a car that locked itself is opened again

local duty, kit = State.now.duty, State.now.kit

type Order = {
    step: string, -- "model", "park", "make", "find", then "factory", "preset", "parts", "lights"
    car: Types.Choice,
    look: Types.Look?, -- the real car to copy
    model: string,
    waited: number,
    ticks: number,
    search: Parking.Search?,
    spot: Parking.Spot?,
    known: { [string]: boolean },
    made: string?,
    at: Parking.Spot?, -- where the game was asked to make it
    over: boolean, -- in the air
    remove: { number },
    add: { number },
    round: number, -- how often the parts were looked through
    asked: boolean, -- parts were put on or off in this step
    cleared: boolean, -- what does not belong on it is off
    move: string?, -- the car you have already, to be brought here
    guess: boolean, -- the paint may be another department's
}
local order: Order? = nil
local blip: number? = nil
local held: string? = kit.car -- frozen until you come close. After a reload: maybe, so it is let go in any case
local next_icon = 0.0
local openings = 0
local swap_in: number? = nil -- another car was chosen: bring it once the choice has settled
local SWAP_S = 1.5

local function say(id: string, values: any)
    Events.emit("notice", { topic = "car", id = id, values = values })
end

local function flat(x: number, y: number, ox: number, oy: number): number
    return math.sqrt((x - ox) ^ 2 + (y - oy) ^ 2)
end

local function close(x: number, y: number, z: number, ox: number, oy: number, oz: number, m: number): boolean
    return flat(x, y, ox, oy) <= m and math.abs(z - oz) <= FOUND_HEIGHT_M
end

local function drop_icon()
    Icons.remove(blip)
    blip = nil
end

local function done_with(o: Order)
    order = nil
    Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", o.model)
end

local function failed(o: Order, why: string, id: string)
    Log.info("car: " .. why)
    done_with(o)
    say(id, nil)
end

-- Open, with the key in it, and not stolen: no hotwiring and no key cloning. Only when you get it, never again and again:
-- said to a car whose trunk, hood or door is open, it slams them shut (seen in game, 2026-12-24).
local function make_yours(car: string)
    Native.call("VEHICLE::SET_VEHICLE_DOORS_LOCKED", "h,i32->", car, 1) -- 1 = open
    Native.call("VEHICLE::_SET_VEHICLE_NEEDS_KEYS", "h,b->", car, false)
    Native.call("VEHICLE::_SET_VEHICLE_NEVER_UNLOCKS", "h,b->", car, false) -- the trainer's second "no hotwire" switch
    Native.call("VEHICLE::SET_VEHICLE_NEEDS_TO_BE_HOTWIRED", "h,b->", car, false)
    Native.call("VEHICLE::SET_VEHICLE_HAS_BEEN_OWNED_BY_PLAYER", "h,b->", car, true)
    Native.call("VEHICLE::SET_VEHICLE_IS_STOLEN", "h,b->", car, false)
end

-- The old one goes when the new one is there, unless you are in it.
local function replace(me: string, car: string, id: string, real: boolean)
    local old, old_real = kit.car, kit.car_real
    kit.car, kit.car_id, kit.car_real = car, id, real
    next_icon, openings = 0, 0
    if old ~= nil and old ~= car and Native.exists(old) then
        if old_real or Native.vehicle(me) == old or State.now.custody.car == old then
            Native.freeze(old, false)
            Native.let_go(old)
        else
            Native.delete(old)
        end
    end
end

-- A real one stands here: nothing looks more like the department's car.
local function claim(me: string, car: string, id: string)
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", car, true, true)
    make_yours(car)
    RealCars.mine(car)
    replace(me, car, id, true)
    local x, y = Native.position(car)
    Log.info(string.format("car: took the parked one at %.0f, %.0f, %s", x or 0, y or 0, id))
    say("car.claimed", nil)
end

local function drives(car: string): boolean
    local ok, good = Native.call("VEHICLE::IS_VEHICLE_DRIVEABLE", "h,b,b->b", car, false, false)
    return not ok or good ~= false
end

local function bring()
    local me = State.now.player.ped
    if not duty.on or me == nil then
        say("car.off_duty", nil)
        return
    elseif order ~= nil then
        say("car.busy", nil)
        return
    end
    RealCars.look(math.huge) -- what is parked here may be the department's own
    local car, sure = Garage.chosen(duty.agency)
    local look, model = car.look, car.model
    local have = kit.car
    if have ~= nil and (kit.car_id ~= car.id or not Native.exists(have) or Native.vehicle(me) == have or not drives(have)) then
        have = nil
    end
    local there = if look ~= nil and not (have ~= nil and kit.car_real) then RealCars.find(look, me) else nil
    if there ~= nil then
        claim(me, there, car.id)
        return
    end
    order = { step = "model", car = car, look = look, model = model, waited = 0, ticks = 0, search = nil, spot = nil, known = {},
        made = nil, at = nil, over = false, remove = {}, add = {}, round = 0, asked = false, cleared = false, move = have,
        guess = not sure }
    if have ~= nil then
        (order :: Order).step = "park"
        return
    end
    Native.call("STREAMING::REQUEST_MODEL", "u64->", model)
end

local function step_park(o: Order, me: string)
    local search = o.search or Parking.search(me)
    o.search = search
    if search == nil then
        failed(o, "no position", "car.no_road")
        return
    end
    local done, spot = Parking.step(search)
    local old = o.move
    if not done then
        return
    elseif old == nil then
        o.spot, o.step, o.waited = spot, "make", 0
    elseif spot == nil or not Native.exists(old) then
        failed(o, "no place for it", "car.no_road")
    else
        Native.freeze(old, true)
        Native.place(old, spot.x, spot.y, spot.z)
        Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", old, spot.heading)
        -- not SET_VEHICLE_FIXED: in this game it can put the car back to its factory look (VISE's trainer)
        for _, name in { "VEHICLE::SET_VEHICLE_ENGINE_HEALTH", "VEHICLE::SET_VEHICLE_BODY_HEALTH", "VEHICLE::SET_VEHICLE_PETROL_TANK_HEALTH" } do
            Native.call(name, "h,f32->", old, 1)
        end
        held, next_icon = old, 0 -- let go by the icon's turn once you are near
        done_with(o)
        Log.info(string.format("car: brought to %.0f, %.0f", spot.x, spot.y))
        say("car.ready", nil)
    end
end

local function step_make(o: Order, me: string)
    local spot = o.spot
    local x, y, z = Native.position(me)
    if spot == nil or x == nil or y == nil or z == nil then
        failed(o, "no place for it", "car.no_road")
        return
    end
    o.over = o.over or flat(x, y, spot.x, spot.y) > NEAR_M
    local at = if o.over then { x = x, y = y, z = z + OVER_M, heading = spot.heading } else spot
    o.at = at
    table.clear(o.known)
    for _, car in Nearby.vehicles(me) do
        o.known[car] = true
    end
    local ok, taken = Native.call("VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", o.model, at.x, at.y, at.z, at.heading)
    if ok and taken == 1 then
        o.step, o.waited = "find", 0
    elseif not ok or taken ~= 0 or o.waited > MAKE_S then -- 0: busy, ask again
        failed(o, "the game made no car", "car.failed")
    end
end

local function plain(model: string): string
    return "0x" .. string.upper(string.sub(model, 3))
end

local function step_find(o: Order, me: string)
    local at = o.at
    local around = Nearby.vehicles(me)
    for _, car in around do
        if not o.known[car] and Native.model(car) == plain(o.model) then
            local x, y, z = Native.position(car)
            if at ~= nil and x ~= nil and y ~= nil and z ~= nil and close(x, y, z, at.x, at.y, at.z, FOUND_M) then
                Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", car, true, true)
                Native.freeze(car, true)
                o.made, o.step, o.ticks, o.waited = car, "factory", 0, 0
                RealCars.mine(car)
                return
            end
        end
    end
    if o.waited > MAKE_S then
        if o.over then
            failed(o, string.format("the new car was not found among %d", #around), "car.failed")
        else
            Log.info(string.format("car: not found among %d at the road, trying over you", #around))
            o.over, o.step, o.waited = true, "make", 0
        end
    end
end

-- The version the car starts from. A copy starts from the civilian one, see data/cars.
local function step_factory(o: Order, car: string)
    if o.waited < FACTORY_S then
        return
    end
    local preset = if o.look ~= nil then Cars.civilian[string.upper(string.sub(o.model, -8))] else o.car.preset
    if preset ~= nil then
        Native.call("VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH", "h,u32->", car, preset)
    end
    o.step, o.waited = "preset", 0
end

local function step_preset(o: Order, car: string)
    if o.waited < PRESET_S then
        return
    end
    local livery = o.car.livery
    if o.look == nil and livery ~= nil then
        local now = Parts.livery(car)
        if now ~= nil and now ~= livery then
            table.insert(o.remove, now)
        end
        table.insert(o.add, livery)
    end
    o.step, o.waited = "parts", 0
end

local function hand_over(o: Order, me: string, car: string)
    local spot = o.spot
    if spot ~= nil and o.over then
        Native.place(car, spot.x, spot.y, spot.z)
        Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", car, spot.heading)
    end
    held = car -- let go by the icon's turn once you are near
    make_yours(car)
    replace(me, car, o.car.id, false)
    done_with(o)
    local look = o.look
    Log.info(string.format("car: %s at %.0f, %.0f, livery %08X%s", o.car.name, if spot then spot.x else 0,
        if spot then spot.y else 0, Parts.livery(car) or 0,
        if look ~= nil then string.format(", wanted %08X", look.livery) else ""))
    local agency = Agencies.get(duty.agency)
    if o.guess and agency ~= nil then
        say("car.other_paint", { agency = agency.short })
    else
        say("car.ready", nil)
    end
end

-- What the copy still lacks, in the order of the real car: a part can need one that comes before it.
local function missing(look: Types.Look, car: string): { number }
    local has: { [number]: boolean } = {}
    for _, part in Parts.all(car) do
        has[part] = true
    end
    local list: { number } = {}
    for _, part in look.parts do
        if not has[part] then
            table.insert(list, part)
        end
    end
    return list
end

local function foreign(look: Types.Look, car: string): { number }
    local wanted: { [number]: boolean } = {}
    for _, part in look.parts do
        wanted[part] = true
    end
    local list: { number } = {}
    for _, part in Parts.all(car) do
        if not wanted[part] then
            table.insert(list, part)
        end
    end
    return list
end

-- Puts the waiting parts on and off, a few each tick. True once that is done and the game had its time.
local function fitted(o: Order, car: string): boolean
    for _ = 1, PARTS_A_TICK do
        local off = table.remove(o.remove, 1)
        local on = if off == nil then table.remove(o.add, 1) else nil
        if off ~= nil then
            Parts.remove(car, off)
        elseif on ~= nil then
            Parts.add(car, on)
        end
        if off ~= nil or on ~= nil then
            o.waited, o.asked = 0, true
        end
    end
    return not o.asked or o.waited >= FIT_S
end

local function names(list: { number }): string
    local out: { string } = {}
    for i, part in list do
        if i > 6 then
            table.insert(out, "...")
            break
        end
        table.insert(out, string.format("%08X", part))
    end
    return table.concat(out, " ")
end

-- As VISE's own garage and Sorry Officer! do it: put the parts on, look which ones are really there, and put the others
-- on again. What does not belong on the car goes off after that, so a part never loses the one it hangs on.
local function step_parts(o: Order, car: string)
    if not fitted(o, car) then
        return
    end
    local look = o.look
    if look ~= nil then
        local lacks = missing(look, car)
        if #lacks > 0 and o.round < ROUNDS then
            o.round += 1
            o.add = lacks
            return
        elseif not o.cleared then
            o.cleared, o.round = true, ROUNDS - 1 -- one more look after this
            o.remove = foreign(look, car)
            if #o.remove > 0 then
                Log.info(string.format("car: %d parts of the civilian version off", #o.remove))
                return
            end
        end
        Log.info(string.format("car: %d parts of the real car, %d missing: %s", #look.parts, #lacks, names(lacks)))
        Log.info(string.format("car: paint %08X, wanted %08X", Parts.paint(car) or 0, look.paint or 0))
    end
    -- some real cars have no light bar, yours gets one
    o.add = Parts.missing_lights(car)
    if #o.add > 0 then
        Log.info(string.format("car: %d light and siren parts added", #o.add))
    end
    o.step, o.waited, o.asked = "lights", 0, false
end

local function step(o: Order, me: string, dt: number)
    o.waited += dt
    if o.step == "model" then
        local ok, loaded = Native.call("STREAMING::HAS_MODEL_LOADED", "u64->b", o.model)
        if ok and loaded == true then
            o.step, o.waited = "park", 0
        elseif o.waited > LOAD_S then
            failed(o, "the model did not load", "car.failed")
        end
    elseif o.step == "park" then
        step_park(o, me)
    elseif o.step == "make" then
        step_make(o, me)
    elseif o.step == "find" then
        step_find(o, me)
    elseif o.made == nil or not Native.exists(o.made) then
        failed(o, "the new car is gone", "car.failed")
    elseif o.step == "factory" then
        step_factory(o, o.made)
    elseif o.step == "preset" then
        step_preset(o, o.made)
    elseif o.step == "parts" then
        step_parts(o, o.made)
    elseif fitted(o, o.made) then
        hand_over(o, me, o.made)
    end
end

-- The game can lock a car that was parked for a while. Looking does nothing to it, so that is all that is done as long as
-- it is open.
local function keep_open(car: string)
    local _, needs_key = Native.call("VEHICLE::_VEHICLE_IS_KEY_LOCKED", "h->b", car)
    local _, lock = Native.call("VEHICLE::GET_VEHICLE_DOOR_LOCK_STATUS", "h->i32", car)
    Log.once("car.keys." .. car, string.format("car: needs a key %s, lock %s", tostring(needs_key), tostring(lock)))
    if openings < OPENINGS and (needs_key == true or (type(lock) == "number" and lock > 1)) then
        openings += 1
        Log.info(string.format("car: it had locked itself (%s, %s), opened", tostring(needs_key), tostring(lock)))
        make_yours(car)
    end
end

-- On the map while you are not in it.
local function update_icon(me: string)
    local car = kit.car
    if car ~= nil and not Native.exists(car) then
        kit.car, kit.car_id, kit.car_real, car = nil, nil, false, nil
    end
    if car == nil then
        held = nil
        drop_icon()
        return
    end
    local x, y, z = Native.position(car)
    if x == nil or y == nil or z == nil then
        return
    end
    local mx, my = Native.position(me)
    local m = if mx ~= nil and my ~= nil then flat(x, y, mx, my) else math.huge
    if held == car and m < GROUND_M then
        Native.freeze(car, false)
        held = nil
    end
    if m < KEYS_M and Native.vehicle(me) ~= car then
        keep_open(car)
    end
    if Native.vehicle(me) == car then
        drop_icon()
        return
    end
    if blip == nil then
        blip = Icons.add("car", ICON_SIZE, x, y, z, nil)
    else
        Native.call("MAP::SET_BLIP_COORDS", "i32,v3->b", blip, x, y, z)
    end
end

-- Whatever was made and not handed over yet goes away again.
local function cancel()
    local o = order
    if o ~= nil then
        done_with(o)
        if o.made ~= nil then
            Native.delete(o.made)
        end
    end
end

local function let_go()
    cancel()
    swap_in = nil
    drop_icon()
    if kit.car ~= nil then
        Native.freeze(kit.car, false)
        Native.let_go(kit.car)
        kit.car, kit.car_id, kit.car_real, held = nil, nil, false, nil
    end
end

function Car.start()
    Events.on("car.bring", bring)
    Events.on("car.next", function()
        local car = Garage.next(duty.agency)
        Log.info("car: chosen " .. car.id)
        Events.emit("car.chosen")
        local me = State.now.player.ped
        if duty.on and kit.car ~= nil and me ~= nil and Native.vehicle(me) == nil then
            swap_in = SWAP_S
        end
    end)
    Events.on("duty.changed", function(e: any)
        if not e.on then
            let_go()
        elseif e.station and Settings.get("patrol_car") then
            bring()
        end
    end)
end

function Car.tick(dt: number)
    local me = State.now.player.ped
    if me == nil or not State.now.player.visible then
        return
    end
    if order ~= nil then
        step(order, me, dt)
    elseif swap_in ~= nil then
        swap_in -= dt
        if swap_in <= 0 then
            swap_in = nil
            bring()
        end
    end
    next_icon -= dt
    if next_icon <= 0 then
        next_icon = ICON_S
        update_icon(me)
    end
end

function Car.stop(reason: string)
    if reason == "removed" then
        let_go()
    elseif reason ~= "shutdown" then
        cancel()
        drop_icon()
    end
end

return Car
