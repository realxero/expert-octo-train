--!strict
-- Your patrol car: made at the side of the nearest road, with the game's own police paint and equipment, unlocked and
-- marked on the map. One at a time. After the shift it belongs to the game again.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Garage = require("lfr/duty/garage")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Icons = require("lfr/world/icons")

local Car: Types.Module = { name = "car" }

local ROAD_M = 50 -- a new car farther away than this would not be in the game's list of vehicles around you
local ROAD_HEIGHT_M = 12
local FREE_M = 5 -- to the next car
local STEP_M = 7 -- how far to move back when the place is taken
local FOUND_M = 8
local LOAD_S, MAKE_S = 10, 6
local FACTORY_TICKS = 5 -- the game puts its standard parts on in the first ticks and would undo ours
local ICON_S, ICON_SIZE = 0.5, 1.25

local duty, kit = State.now.duty, State.now.kit

type Spot = { x: number, y: number, z: number, heading: number }
type Order = {
    step: string, -- "model", "make", "find", "parts"
    car: Types.Car,
    model: string,
    waited: number,
    ticks: number,
    spot: Spot?,
    known: { [string]: boolean },
    made: string?,
}
local order: Order? = nil
local blip: number? = nil
local next_icon = 0.0

local function say(id: string)
    Events.emit("notice", { topic = "car", id = id })
end

local node, head = buffer.create(32), buffer.create(16)

local function read_point(): (number, number, number)
    return buffer.readf32(node, 0), buffer.readf32(node, 4), buffer.readf32(node, 8)
end

local function close(x: number, y: number, z: number, ox: number, oy: number, oz: number, m: number): boolean
    return math.sqrt((x - ox) ^ 2 + (y - oy) ^ 2) <= m and math.abs(z - oz) <= ROAD_HEIGHT_M
end

-- The side of the nearest road, in the direction of the traffic and with room for a car.
local function parking(me: string): Spot?
    local px, py, pz = Native.position(me)
    if px == nil or py == nil or pz == nil then
        return nil
    end
    buffer.fill(node, 0, 0)
    buffer.fill(head, 0, 0)
    local ok, found = Native.call("PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING", "v3,buf,buf,i32->b", px, py, pz, node, head, 1)
    local x, y, z = read_point()
    local h = buffer.readf32(head, 0) -- radians
    if not ok or found ~= true or h ~= h or not close(x, y, z, px, py, pz, ROAD_M) then
        return nil
    end
    buffer.fill(node, 0, 0)
    local ok_side, side = Native.call("PATH::GET_POSITION_BY_SIDE_OF_ROAD", "v3,i32,buf->b", x, y, z, 0, node)
    local sx, sy, sz = read_point()
    if ok_side and side == true and close(sx, sy, sz, x, y, z, 15) then
        x, y, z = sx, sy, sz
    else
        x, y = x + math.cos(h) * 3, y + math.sin(h) * 3 -- to the right of the lane
    end
    local taken: { { number } } = {}
    for _, car in Nearby.vehicles(me) do
        local cx, cy = Native.position(car)
        if cx ~= nil and cy ~= nil then
            table.insert(taken, { cx, cy })
        end
    end
    for _ = 1, 5 do
        local free = true
        for _, c in taken do
            free = free and math.sqrt((c[1] - x) ^ 2 + (c[2] - y) ^ 2) > FREE_M
        end
        if free then
            break
        end
        x, y = x + math.sin(h) * STEP_M, y - math.cos(h) * STEP_M
    end
    return { x = x, y = y, z = z + 0.5, heading = h }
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
    say(id)
end

local function bring()
    local me = State.now.player.ped
    if not duty.on or me == nil then
        say("car.off_duty")
        return
    elseif order ~= nil then
        say("car.busy")
        return
    end
    local car = Garage.chosen(duty.agency)
    local model = vise.mm3_64(car.model)
    order = { step = "model", car = car, model = model, waited = 0, ticks = 0, spot = nil, known = {}, made = nil }
    Native.call("STREAMING::REQUEST_MODEL", "u64->", model)
end

local function step_make(o: Order, me: string)
    local spot = o.spot or parking(me)
    if spot == nil then
        failed(o, "no road close by", "car.no_road")
        return
    end
    o.spot = spot
    table.clear(o.known)
    for _, car in Nearby.vehicles(me) do
        o.known[car] = true
    end
    local ok, taken = Native.call("VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", o.model, spot.x, spot.y, spot.z, spot.heading)
    if ok and taken == 1 then
        o.step, o.waited = "find", 0
    elseif not ok or taken ~= 0 or o.waited > MAKE_S then -- 0: busy, ask again
        failed(o, "the game made no car", "car.failed")
    end
end

-- The old one goes when the new one is there, unless you are in it.
local function replace(me: string, car: string)
    local old = kit.car
    kit.car = car
    if old ~= nil and old ~= car and Native.exists(old) then
        if Native.vehicle(me) == old then
            Native.let_go(old)
        else
            Native.delete(old)
        end
    end
end

local function step_find(o: Order, me: string)
    local spot = o.spot
    for _, car in Nearby.vehicles(me) do
        if not o.known[car] and Native.model(car) == "0x" .. string.upper(string.sub(o.model, 3)) then
            local x, y, z = Native.position(car)
            if spot ~= nil and x ~= nil and y ~= nil and z ~= nil and close(x, y, z, spot.x, spot.y, spot.z, FOUND_M) then
                Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", car, true, true)
                o.made, o.step, o.ticks = car, "parts", 0
                return
            end
        end
    end
    if o.waited > MAKE_S then
        failed(o, "the new car was not found", "car.failed")
    end
end

local function step_parts(o: Order, me: string)
    o.ticks += 1
    local car = o.made
    if o.ticks < FACTORY_TICKS or car == nil then
        return
    end
    Native.call("VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH", "h,u32->", car, o.car.preset)
    Native.call("VEHICLE::SET_VEHICLE_DOORS_LOCKED", "h,i32->", car, 1) -- 1 = open
    Native.call("VEHICLE::SET_VEHICLE_NEEDS_TO_BE_HOTWIRED", "h,b->", car, false)
    replace(me, car)
    done_with(o)
    next_icon = 0
    local x, y = Native.position(car)
    Log.info(string.format("car: %s at %.0f, %.0f", o.car.name, x or 0, y or 0))
    say("car.ready")
end

local function step(o: Order, me: string, dt: number)
    o.waited += dt
    if o.step == "model" then
        local ok, loaded = Native.call("STREAMING::HAS_MODEL_LOADED", "u64->b", o.model)
        if ok and loaded == true then
            o.step, o.waited = "make", 0
        elseif o.waited > LOAD_S then
            failed(o, "the model did not load", "car.failed")
        end
    elseif o.step == "make" then
        step_make(o, me)
    elseif o.step == "find" then
        step_find(o, me)
    else
        step_parts(o, me)
    end
end

-- On the map while you are not in it.
local function update_icon(me: string)
    local car = kit.car
    if car ~= nil and not Native.exists(car) then
        kit.car, car = nil, nil
    end
    if car == nil or Native.vehicle(me) == car then
        drop_icon()
        return
    end
    local x, y, z = Native.position(car)
    if x == nil or y == nil or z == nil then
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
    drop_icon()
    if kit.car ~= nil then
        Native.let_go(kit.car)
        kit.car = nil
    end
end

function Car.start()
    Events.on("car.bring", bring)
    Events.on("car.next", function()
        local car = Garage.next(duty.agency)
        Log.info("car: chosen " .. car.id)
        Events.emit("car.chosen")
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
