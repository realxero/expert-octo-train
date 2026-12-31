--!nonstrict
-- Where a car that is pulled over goes to stand, with a stand-in for the road: along y, with one crossing and one light.
local T = require("vise_test")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Driving = require("lfr/stop/driving")
local Roadside = require("lfr/stop/roadside")

local CAR, DRIVER = T.handle(3), T.handle(4)
local LEAD, CRUISE = T.handle(12), "TASK::SET_DRIVE_TASK_CRUISE_SPEED"
local car, street, calls, refuse = {}, {}, {}, {}
-- street. crossing: its y. red: the y of the line. heading: of the road at x, y. side: its x. None: the game does not know

local function count(name)
    local n = 0
    for _, c in calls do if c == name then n += 1 end end
    return n
end
local GO, WANDER, HALT = "TASK::TASK_VEHICLE_DRIVE_TO_COORD", "TASK::TASK_VEHICLE_DRIVE_WANDER", "VEHICLE::BRING_VEHICLE_TO_HALT"

Native.exists = function() return true end
Native.is_dead = function() return false end
Native.model = function(h) return if h == CAR then "0xE" else "0xD" end
Native.driver = function() return DRIVER end
local others, people = {}, {}
Nearby.people = function()
    local l = { DRIVER }
    for h in people do table.insert(l, h) end
    return l
end
Native.vehicle = function(h) return if h == DRIVER then CAR else nil end
Nearby.vehicles = function() local l = { CAR } for h in others do table.insert(l, h) end return l end
Native.position = function(h)
    if others[h] then return others[h][1], others[h][2], 0 end
    if people[h] then return people[h][1], people[h][2], 0 end
    return car.x, car.y, 0
end
Native.let_go = function() end
Native.call = function(name, _, ...)
    local a = { ... }
    table.insert(calls, name)
    if refuse[name] then return false end
    if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, car.fx, car.fy, 0
    elseif name == "ENTITY::GET_ENTITY_SPEED" then
        local other = others[a[1]]
        if other then return not other.unknown, other.v or 0 end
        return true, car.v
    elseif name == "VEHICLE::IS_VEHICLE_STOPPED_AT_TRAFFIC_LIGHTS" then
        return true, street.red ~= nil and car.y <= street.red and car.y >= street.red - 3
    elseif name == "PATH::GET_VEHICLE_NODE_PROPERTIES" then
        buffer.writeu32(a[5], 0, if street.everywhere or street.crossing and math.abs(a[2] - street.crossing) < 10 then 0x82 else 0x02)
        return true, true
    elseif name == "PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING" then
        if street.heading == nil then return true, false end
        buffer.writef32(a[4], 0, street.middle or a[1]); buffer.writef32(a[4], 4, a[2]); buffer.writef32(a[5], 0, street.heading(a[1], a[2]))
        return true, true
    elseif name == "PATH::_GET_POSITION_BY_SIDE_OF_ROAD_USING_HEADING" then
        if not street.directed then return true, false end
        local x, y, degrees = street.directed(a[1], a[2], a[4])
        buffer.writef32(a[5], 0, x); buffer.writef32(a[5], 4, y); buffer.writef32(a[6], 0, degrees)
        return true, true
    elseif name == "MISC::GET_MODEL_DIMENSIONS" then
        if street.truck then
            buffer.writef32(a[2], 0, -1.35); buffer.writef32(a[3], 0, 1.35)
            buffer.writef32(a[2], 4, -4.4); buffer.writef32(a[3], 4, 4.4)
        end
    elseif name == "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD" then
        if not street.ground then return true, false end
        buffer.writef32(a[4], 0, street.ground(a[1], a[2]))
        return true, true
    elseif name == "PATH::GET_POSITION_BY_SIDE_OF_ROAD" then
        if street.side == nil then return true, false end
        buffer.writef32(a[5], 0, street.side); buffer.writef32(a[5], 4, a[2])
        return true, true
    elseif name == "MISC::IS_POSITION_OCCUPIED" then return true, street.block and street.block(a[1], a[2]) or false
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD" then return true, street.wall == nil or a[2] < street.wall
    elseif name == "PATH::IS_POINT_ON_ROAD" then
        if street.road then return true, street.road(a[1], a[2]) end
        return true, not street.sidewalk
    elseif name == GO then
        car.goal, car.halt = { x = a[3], y = a[4] }, nil
        car.ordered, car.at_speed, car.ahead = a[6], car.v, a[4] - car.y
        if others[LEAD] then car.gap = others[LEAD][2] - car.y end
        car.flags, car.radius, car.straight = a[9], a[10], a[11]
    elseif name == CRUISE and not car.goal then
        T.equal(a[1], DRIVER)
        table.insert(car.cruises, a[2])
        if not street.ignore then car.top = a[2] end
    elseif name == WANDER then car.goal, car.top = nil, a[3]
    elseif name == HALT then car.halt = true
    elseif name == "VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT" then car.halt = nil
    elseif name == "VEHICLE::SET_VEHICLE_HANDBRAKE" then car.brake = a[2]
    elseif name == "VEHICLE::SET_VEHICLE_ENGINE_ON" then car.engine = a[2] end
    return true, nil
end

local function world(v, s)
    table.clear(calls); table.clear(refuse); table.clear(others); table.clear(people)
    street = s
    car = { x = 0, y = 15, fx = 0, fy = 1, v = v, top = v, engine = true, cruises = {} }
end
local function drive(dt)
    for _, o in others do
        if o.v then o[2] += o.v * dt end
    end
    if car.brake or car.halt or not car.engine then
        car.v = math.max(0, car.v - 8 * dt)
        car.y += car.v * dt
    elseif street.held or (street.red and car.y <= street.red and car.y >= street.red - 1) then
        car.v = 0
    elseif car.goal then
        local dx, dy = car.goal.x - car.x, car.goal.y - car.y
        local d = math.sqrt(dx * dx + dy * dy)
        car.v = if d < 1 then 0 else math.min(8, d * 2)
        if car.stuck then car.v = 0 end
        if d > 0.01 then car.x += dx / d * car.v * dt; car.y += dy / d * car.v * dt end
    else
        car.v = if street.gradual then math.max(car.top, car.v - 4 * dt) else car.top
        car.x += car.fx * car.v * dt; car.y += car.fy * car.v * dt
    end
end
local function run(t, s) -- what pull_over said last, and after how long
    for i = 1, math.ceil(s / 0.1) do
        if i % 10 == 0 then T.wait(0) end
        drive(0.1)
        local r = Driving.pull_over(t, 0.1)
        if r ~= nil then return r, i / 10 end
    end
    return nil, s
end

T.test("at a red light it waits, crosses, and stands at the side behind the crossing", function()
    world(0, { crossing = 35, red = 15.5, side = 3.5 })
    local t = Driving.take(CAR, DRIVER)
    T.equal(run(t, 6), nil); T.equal(car.y, 15); T.truthy(Driving.seeks(t))
    street.red = nil
    T.equal(run(t, 14), "parked")
    T.truthy(car.y > 45, "behind the crossing"); T.near(car.x, 3.5, 0.8); T.equal(count(HALT), 0)
    T.equal(Driving.seeks(t), false)
end)

T.test("at a red light, with no crossing shown by the game, it is not sent ahead, and never locks the car in its lane when red stays", function()
    world(0, { red = 15.5, side = 3.5 })
    local t = Driving.take(CAR, DRIVER)
    T.equal(run(t, 50), nil); T.equal(count(GO), 0)
    T.equal(run(t, 15), "failed"); T.equal(car.y, 15); T.equal(car.brake, nil)
end)

T.test("in the queue, far enough before the crossing, it pulls over at once", function()
    world(0, { crossing = 60, red = 15.5, side = 3 })
    Driving.take(CAR, DRIVER)
    T.equal(count(GO), 1); T.truthy(car.goal.y < 42)
end)

T.test("enough road before the crossing is used, and what is in a crossing is no place", function()
    world(5, { crossing = 60, side = 3 })
    T.equal(run(Driving.take(CAR, DRIVER), 12), "parked"); T.truthy(car.y < 42); T.near(car.x, 3, 0.8)
    world(5, { crossing = 20, side = 3 })
    local t = Driving.take(CAR, DRIVER)
    T.equal(count(GO), 0); T.equal(count(WANDER), 1)
    T.equal(run(t, 15), "parked"); T.truthy(car.y > 38); T.near(car.x, 3, 0.8)
end)

T.test("a car that turns gets no place until it is on the road, and a bend without a shoulder is skipped", function()
    world(4, { side = 3, heading = function() return 0 end })
    car.fx, car.fy = 0.8, 0.6
    local t = Driving.take(CAR, DRIVER)
    T.equal(count(GO), 0)
    car.fx, car.fy = 0, 1; run(t, 1); T.equal(count(GO), 1)
    world(4, { heading = function(_, y) return math.clamp((y - 15) * 0.03, 0, 1.5) end }) -- to the left
    T.equal(Roadside.look(CAR, 0, 15, 0, 0, 1, 12), nil)
end)

T.test("a side of the road that is the other one, or far off, is not taken: it never guesses", function()
    for _, side in { -4, 20 } do
        world(5, { side = side })
        T.equal(Roadside.look(CAR, 0, 15, 0, 0, 1, 12), nil)
        local t = Driving.take(CAR, DRIVER); T.equal(count(GO), 0)
        run(t, 7); T.equal(count(GO), 0)
        run(t, 3); T.equal(count(GO), 0); T.equal(count(HALT), 0)
    end
end)

T.test("the side of the oncoming traffic is not taken, also when the car is on its lane", function()
    local function along() return 0 end
    world(5, { side = 2, heading = along, middle = 6 }) -- the middle is 6 m right of the car, and 2 is left of it
    T.equal(Roadside.look(CAR, 0, 15, 0, 0, 1, 12), nil)
    world(5, { side = 11, heading = along, middle = 6 })
    local spot = Roadside.look(CAR, 0, 15, 0, 0, 1, 12)
    T.truthy(spot.y - 15 >= 11 / 0.30); T.near(spot.x, 11, 0.01)
end)

T.test("a place where another car stands is left out", function()
    world(5, { side = 4 })
    others[T.handle(9)] = { 4, 31 }
    T.truthy(Roadside.look(CAR, 0, 15, 0, 0, 1, 12).y > 35)
end)

T.test("late but on its way, or held up in the traffic: it gets there, and is not braked in the lane", function()
    world(5, { side = 4 })
    local t = Driving.take(CAR, DRIVER)
    car.stuck = true; T.equal(run(t, 14), nil)
    car.stuck = false; T.equal(run(t, 10), "parked"); T.near(car.x, 4, 0.8); T.equal(count(HALT), 0)
    world(5, { side = 4 }); t = Driving.take(CAR, DRIVER)
    car.stuck = true; T.equal(run(t, 40), nil); T.equal(count(HALT), 0)
end)

T.test("a road that only seems to run across, on a bridge above, does not keep a car from stopping", function()
    world(5, { side = 3, heading = function() return math.pi / 2 end })
    T.equal(run(Driving.take(CAR, DRIVER), 15), "parked"); T.near(car.x, 3, 0.8); T.equal(count(HALT), 0)
end)

T.test("no parking on a crossing, even after a timeout", function()
    world(5, { everywhere = true })
    local r, s = run(Driving.take(CAR, DRIVER), 60)
    T.equal(r, "failed"); T.truthy(s >= 55 and s < 60); T.equal(count(HALT), 0)
    T.equal(count(GO), 0); T.truthy(not car.brake)
    -- it did not get to its place in time and is in a crossing by now: on, and stand behind it
    world(5, { side = 3 })
    local t = Driving.take(CAR, DRIVER)
    car.goal = nil; car.top = 5; run(t, 1); street.crossing = car.y + 5
    T.equal(run(t, 30), "parked"); T.truthy(car.y > street.crossing + 10); T.equal(count(HALT), 0)
end)

T.test("too far left of its place it tries once more, including one that stood already", function()
    world(5, { side = 5 })
    local t = Driving.take(CAR, DRIVER)
    car.goal.x = 0
    T.equal(run(t, 20), "parked"); T.equal(count(GO), 2); T.near(car.x, 5, 0.8)
    world(0, { side = 5 })
    t = Driving.take(CAR, DRIVER); car.goal.x = 0
    T.equal(run(t, 20), "parked"); T.equal(count(GO), 2)
end)

T.test("a refused order ends the attempt without braking into traffic", function()
    world(5, { side = 3 }); refuse[GO] = true
    T.equal(run(Driving.take(CAR, DRIVER), 5), "failed"); T.equal(count(HALT), 0)
    world(5, { crossing = 20 }); refuse[WANDER] = true
    T.truthy(run(Driving.take(CAR, DRIVER), 35))
end)

T.test("a wall by the outer wheels, sidewalk or missing clearance answer vetoes the bay", function()
    for _, street_case in { { side = 3.5, wall = 4.2 }, { side = 3.5, sidewalk = true } } do
        world(7, street_case)
        Driving.take(CAR, DRIVER)
        T.equal(count(GO), 0); T.equal(count(WANDER), 1)
    end
    world(6, { side = 4 }); refuse["MISC::IS_POSITION_OCCUPIED"] = true
    Driving.take(CAR, DRIVER); T.equal(count(GO), 0)
end)

T.test("somebody walks into the approach, the car waits for a new one", function()
    world(5, { side = 3.5 })
    local t = Driving.take(CAR, DRIVER)
    T.equal(count(GO), 1)
    street.block = function(_, y) return y >= 22 and y < 27 end
    run(t, 0.5); T.equal(count(WANDER), 1); T.equal(count(HALT), 0)
    street.block = nil
    T.equal(run(t, 15), "parked"); T.equal(count(GO), 2)
end)

T.test("a driver who cranks right loses the target before reaching the wall", function()
    world(6, { side = 4 })
    local t = Driving.take(CAR, DRIVER)
    car.fx, car.fy = 0.8, 0.6
    run(t, 0.5); T.equal(count(WANDER), 1); T.equal(car.brake, false)
end)

local function level() return 0 end
local function kerb(x) return x >= -6 and x < 4.5 end

T.test("the road gives the other curb, but the heading-aware query returns this one", function()
    world(6, { side = -5, directed = function(x, y, radians)
        T.near(radians, 0, 0.001)
        return x + 3, y, 0
    end })
    local t = Driving.take(CAR, DRIVER)
    T.equal(run(t, 9), "parked")
    T.near(car.x, 3, 0.4)
    world(5, { side = -4, directed = function(x, y, radians)
        T.near(radians, -math.pi / 2, 0.001)
        return x, y - 3.75, 270
    end })
    car.fx, car.fy = 1, 0
    T.equal(run(Driving.take(CAR, DRIVER), 9), "parked")
    T.near(car.y, 15 - 3.75, 0.4)
end)

T.test("missing, wrong-side and sidewalk answers recover at the measured right road edge", function()
    for _, side in { false, -4, 6.5 } do
        world(6, { side = side or nil, ground = level, road = kerb, heading = level, middle = -2 })
        if not side then refuse["PATH::_GET_POSITION_BY_SIDE_OF_ROAD_USING_HEADING"] = true end
        local t = Driving.take(CAR, DRIVER)
        T.truthy(car.goal)
        T.near(car.goal.x, 3.3, 0.25)
        T.equal(run(t, 10), "parked")
        T.near(car.x, 3.3, 0.5)
        T.wait(0)
    end
end)

T.test("a curb answer at the pavement boundary leaves room for the whole car", function()
    world(6, { side = 4.5, road = kerb, ground = level })
    local t = Driving.take(CAR, DRIVER)
    T.truthy(car.goal.x <= 3.5)
    T.equal(run(t, 10), "parked")
    T.truthy(car.x > 2.8)
end)

T.test("a missing edge, a drop, a driveway and a wall are not substitute shoulders", function()
    for _, candidate in {
        { road = kerb },
        { road = function() return true end, ground = level },
        { road = kerb, ground = function(x) return if x >= 2.7 then 1 else 0 end },
        { road = function(x, y) return x < (if math.abs((y - 15) % 8 - 4) < 3 then 2 else 5) end, ground = level },
        { road = kerb, ground = level, wall = 3.8 },
    } do
        world(5, candidate)
        Driving.take(CAR, DRIVER)
        T.equal(count(GO), 0)
        T.wait(0)
    end
end)

T.test("a car already at the verified curb can continue straight and stop, never in the middle", function()
    world(4, { road = kerb, ground = level, heading = level, middle = -1 })
    car.x = 3.1
    T.equal(run(Driving.take(CAR, DRIVER), 12), "parked")
    T.near(car.x, 3.3, 0.4)
    world(5, { side = 1.7 })
    local t = Driving.take(CAR, DRIVER)
    car.x, car.y, car.v = 0.6, car.goal.y, 0
    T.equal(Driving.pull_over(t, 3), nil)
    T.equal(car.brake, false)
end)

T.test("traffic mode can change lanes and a wide crossing does not wait for the last few metres", function()
    world(9, { side = 9 })
    Driving.take(CAR, DRIVER)
    T.truthy(car.goal and car.goal.y - car.y >= 30)
    T.equal(bit32.band(car.flags, 0x100083), 0x100083)
    T.equal(bit32.band(car.flags, 0x80000), 0)
    T.truthy(car.radius <= 1.15 and car.straight >= 30)
end)

T.test("a pedestrian just outside the car or in the approach matters even when occupancy misses them", function()
    world(5, { side = 3 })
    people[T.handle(7)] = { 1.2, 22 }
    local t = Driving.take(CAR, DRIVER)
    T.equal(count(GO), 0)
    table.clear(people)
    T.equal(run(t, 1), nil)
    T.equal(count(GO), 1)
    people[T.handle(7)] = { car.goal.x, car.goal.y }
    T.equal(run(t, 0.5), nil)
    T.equal(count(WANDER), 2)
    table.clear(people)
    T.equal(run(t, 12), "parked")
end)

T.test("a pedestrian stepping behind the centre of the car prevents a final lock", function()
    world(5, { side = 3.5 })
    local t = Driving.take(CAR, DRIVER)
    car.x, car.y, car.v = car.goal.x, car.goal.y, 0
    people[T.handle(7)] = { car.x + 0.5, car.y - 2 }
    T.equal(Driving.pull_over(t, 0.5), nil)
    T.equal(car.brake, false)
    T.equal(count(WANDER), 1)
end)

T.test("a short stop checks actual rear corners while leaving room for following traffic", function()
    world(0, { side = 3.5 })
    local s = { x = 0, y = 18.5, z = 0, fx = 0, fy = 1, ahead = 3.5 }
    local fx, fy = 0.2, math.sqrt(0.96)
    -- A pedestrian 2.2 m behind and 1.35 m to the left of the turned car.
    people[T.handle(7)] = { -2.2 * fx - 1.35 * fy, 15 - 2.2 * fy + 1.35 * fx }
    T.equal(Roadside.recheck(CAR, 0, 15, 0, s, fx, fy, true), "traffic in path")
    table.clear(people)
    others[T.handle(8)] = { 0, 9 }
    T.equal(Roadside.recheck(CAR, 0, 15, 0, s, fx, fy, true), nil)
    table.clear(others)
    people[T.handle(7)] = { 0, 14 }
    s.y = 13 -- part of the intended bay is now behind the driver
    T.equal(Roadside.recheck(CAR, 0, 15, 0, s, 0, 1, false), "traffic in path")
end)

T.test("a new approach rechecks the free path without trying to see through its own bonnet", function()
    world(5, { side = 3.5, block = function(x, y) return (x - car.x)^2 + (y - car.y)^2 < 2.8^2 end })
    local t = Driving.take(CAR, DRIVER)
    T.equal(run(t, 10), "parked")
    T.equal(count(GO), 1)
end)

T.test("several moving obstructions do not spend the entire stop in a few seconds", function()
    world(5, { side = 3 })
    local t = Driving.take(CAR, DRIVER)
    for _ = 1, 4 do
        T.truthy(t.pull)
        street.block = function() return true end
        T.equal(Driving.pull_over(t, 0.5), nil)
        street.block = nil
        T.equal(Driving.pull_over(t, 0.6), nil)
        car.y += 3
        T.wait(0)
    end
    T.equal(run(t, 12), "parked")
end)

T.test("a driver coasting past a clear bay is braked there, read back and released cleanly", function()
    world(5, { side = 3.5 })
    local t = Driving.take(CAR, DRIVER)
    car.x, car.y, car.v = car.goal.x, car.goal.y, 2.2
    T.equal(Driving.pull_over(t, 0.4), nil)
    T.equal(count(HALT), 1)
    T.equal(car.brake, nil)
    T.equal(run(t, 6), "parked")
    Driving.release(t, true)
    T.equal(car.halt, nil)
    T.equal(car.brake, false)
end)

T.test("a missing speed reading can never turn a moving car into a parked one", function()
    world(5, { side = 3.5 })
    local t = Driving.take(CAR, DRIVER)
    car.x, car.y, car.v = car.goal.x, car.goal.y, 5
    refuse["ENTITY::GET_ENTITY_SPEED"] = true
    T.truthy(Driving.pull_over(t, 3) ~= "parked")
    T.truthy(not car.brake)
    T.equal(count(HALT), 0)
end)

T.test("a wide truck needs room for its mirrors and both ends of the body", function()
    world(5, { truck = true, side = 4.4, road = kerb, ground = level })
    local t = Driving.take(CAR, DRIVER)
    T.truthy(car.goal.x <= 3)
    T.equal(run(t, 10), "parked")
    world(5, { truck = true, side = 3.1, wall = 4.4 })
    Driving.take(CAR, DRIVER)
    T.equal(count(GO), 0)
    world(5, { truck = true, side = 3, block = function(x, y) return x > 2.9 and y > 34 and y < 36 end })
    Driving.take(CAR, DRIVER)
    T.truthy(car.goal.y > 39)
end)

T.test("high-speed traffic slows in its lane before a turn, with room for braking at the curb", function()
    world(30, { side = 4 })
    local t = Driving.take(CAR, DRIVER)
    T.equal(count(GO), 0); T.equal(count(WANDER), 1)
    T.equal(run(t, 12), "parked")
    T.equal(count(HALT), 0)
    world(15, { side = 4 })
    Driving.take(CAR, DRIVER)
    T.truthy(car.goal and car.goal.y - car.y >= 15 + 15^2 / 8)
    world(6, { side = 4 })
    t = Driving.take(CAR, DRIVER)
    car.v = 24
    T.equal(Driving.pull_over(t, 0.1), nil)
    T.equal(count(WANDER), 1); T.equal(count(HALT), 0)
end)

T.test("the driver keeps to traffic until speed telemetry returns", function()
    world(10, { side = 3.5 })
    refuse["ENTITY::GET_ENTITY_SPEED"] = true
    local t = Driving.take(CAR, DRIVER)
    T.equal(run(t, 2), nil)
    T.equal(count(GO), 0); T.equal(count(WANDER), 1)
    refuse["ENTITY::GET_ENTITY_SPEED"] = nil
    T.equal(run(t, 12), "parked")
    T.equal(count(GO), 1)
end)

T.test("an equal-speed car ten metres ahead opens a real gap before the pull-over", function()
    world(8, { side = 3.5, gradual = true })
    others[LEAD] = { 0, 25, v = 8 }
    local t = Driving.take(CAR, DRIVER)
    T.equal(run(t, 0.8), nil)
    T.equal(count(GO), 0); T.equal(count(CRUISE), 0)
    T.equal(run(t, 10), "parked")
    T.equal(#car.cruises, 1); T.equal(car.cruises[1], 5)
    T.truthy(car.gap * 3.5 / math.sqrt(3.5^2 + car.ahead^2) >= 2.25 and car.at_speed < 8)
    T.truthy(car.ahead >= car.at_speed + car.at_speed^2 / 8 - 0.005)
    T.equal(car.ordered, 8); T.equal(count(GO), 1); T.equal(count(HALT), 0)
    T.near(car.x, 3.5, 0.5)
end)

T.test("a pedestrian in the new gap vetoes the turn while normal cruise is restored", function()
    world(8, { side = 3.5 })
    others[LEAD] = { 0, 25, v = 8 }
    local t = Driving.take(CAR, DRIVER)
    T.equal(run(t, 1.3), nil)
    T.equal(car.cruises[1], 5)
    people[T.handle(7)] = { 1.2, car.y + 7 }
    street.held = true -- the traffic AI yields to the person
    T.equal(run(t, 4), nil)
    T.equal(#car.cruises, 2); T.equal(car.cruises[2], 8)
    T.equal(count(GO), 0); T.equal(count(HALT), 0); T.truthy(not car.brake)
    street.held = false
    table.clear(people)
    T.equal(run(t, 12), "parked")
end)

T.test("a stopped queue is not a moving leader and cannot be used as a shoulder", function()
    world(0, { side = 3.5, held = true })
    others[LEAD] = { 0, 25, v = 0 }
    local t = Driving.take(CAR, DRIVER)
    T.equal(run(t, 6), nil)
    T.equal(count(GO), 0); T.equal(count(CRUISE), 0); T.equal(count(HALT), 0)
    T.equal(car.y, 15); T.truthy(not car.brake)
    street.held, others[LEAD].v = false, 8
    T.equal(run(t, 12), "parked")
    T.equal(car.cruises[1], 5)
end)

T.test("ignored or refused cruise changes never count as an open gap", function()
    for _, mode in { "ignore", "refuse", "unknown" } do
        world(8, { side = 3.5, ignore = mode == "ignore" })
        others[LEAD] = { 0, 25, v = 8, unknown = mode == "unknown" }
        refuse[CRUISE] = mode == "refuse"
        local t = Driving.take(CAR, DRIVER)
        T.equal(run(t, 7), nil)
        T.equal(count(GO), 0); T.equal(count(HALT), 0); T.equal(car.top, 8)
        T.equal(count(CRUISE), if mode == "ignore" then 2 elseif mode == "refuse" then 1 else 0)
        table.clear(others)
        T.equal(run(t, 12), "parked")
        T.wait(0)
    end
end)

T.test("restoring cruise can fall back to traffic AI and releasing the stop clears the reduction", function()
    for _, cancel in { true, false } do
        world(8, { side = 3.5 })
        others[LEAD] = { 0, 25, v = 8 }
        local t = Driving.take(CAR, DRIVER)
        T.equal(run(t, 1.3), nil); T.equal(car.top, 5)
        if cancel then
            Driving.release(t, true)
            T.equal(car.top, 12)
        else
            street.held, refuse[CRUISE] = true, true
            others[LEAD].v = 0
            T.equal(run(t, 4), nil); T.equal(car.top, 8)
        end
        T.equal(count(WANDER), 2); T.equal(count(GO), 0); T.equal(count(HALT), 0)
        T.wait(0)
    end
end)

T.test("speed after a gap request must be read before selecting a braking distance", function()
    world(8, { side = 3.5 })
    others[LEAD] = { 0, 25, v = 8 }
    local t = Driving.take(CAR, DRIVER)
    T.equal(run(t, 1.3), nil); T.equal(car.cruises[1], 5)
    table.clear(others)
    refuse["ENTITY::GET_ENTITY_SPEED"] = true
    T.equal(Driving.pull_over(t, 0.6), nil); T.equal(count(GO), 0)
    refuse["ENTITY::GET_ENTITY_SPEED"] = nil
    car.v = 15
    T.equal(Driving.pull_over(t, 0.6), nil)
    T.equal(count(GO), 1); T.truthy(car.ahead >= 15 + 15^2 / 8)
end)

T.test("short lateral moves accept a real side marker and still need the actual move", function()
    for _, shift in { 0.8, 1.0, 1.2, 1.35 } do
        world(7, { side = shift, middle = -3, heading = level })
        local t = Driving.take(CAR, DRIVER)
        T.truthy(car.goal and car.goal.x > 0.7)
        T.equal(run(t, 10), "parked")
        T.near(car.x, shift, 0.2)
        T.wait(0)
    end
    world(6, { side = 0.9 })
    local t = Driving.take(CAR, DRIVER)
    car.goal.x = 0 -- missed the turn, still in the original lane
    run(t, 2.8)
    T.truthy(not car.brake and t.retries > 0)
    for _, shift in { -1, 0, 0.4 } do
        world(5, { side = shift })
        Driving.take(CAR, DRIVER)
        T.equal(count(GO), 0)
    end
end)

T.test("a marker at the kerb fits a sedan and a truck even when the longer edge scan has no ground read", function()
    for _, large in { false, true } do
        world(6, { side = 4.5, road = kerb, truck = large })
        local t = Driving.take(CAR, DRIVER)
        T.truthy(car.goal ~= nil)
        T.near(car.goal.x, if large then 3.0 else 3.4, 0.12)
        T.equal(run(t, 9), "parked")
        T.wait(0)
    end
end)

T.test("an eight metre opening is used at low speed, never by a car that ignored the slowdown", function()
    for _, ignored in { false, true } do
        world(8, { side = 2.8, ignore = ignored, block = function(_, y) return y > car.y + 11 end })
        local t = Driving.take(CAR, DRIVER)
        T.equal(run(t, 7), nil)
        T.equal(count(GO), 0)
        T.equal(run(t, 2.5), nil)
        if ignored then
            T.equal(count(GO), 0)
            T.equal(count(HALT), 0)
        else
            T.truthy(car.at_speed <= 4 and car.ahead <= 8.01 and car.ordered <= 4)
            T.equal(run(t, 10), "parked")
            T.near(car.x, 2.8, 0.4)
        end
        T.wait(0)
    end
end)

T.test("slowing to look for a short gap still allows a long approach across a wide road", function()
    world(6, {})
    local t = Driving.take(CAR, DRIVER)
    T.equal(run(t, 9), nil)
    T.truthy(t.slow and not car.goal)
    street.side = 11
    T.equal(run(t, 15), "parked")
    T.truthy(car.ahead >= 11 / 0.30 and car.ordered == 4)
    T.near(car.x, 11, 0.5)
end)

T.test("the final pass finds a ten metre opening missed by both earlier probe distances", function()
    world(4, { directed = function(x, y)
        return if math.abs(y - car.y - 10) < 0.1 then x + 2.5 else x - 3, y, 0
    end })
    local t = Driving.take(CAR, DRIVER)
    t.seek.rolls = 38
    T.equal(run(t, 1.9), nil)
    T.equal(count(GO), 0)
    T.equal(run(t, 8), "parked")
    T.truthy(t.final ~= nil and car.v == 0 and car.brake)
    T.near(car.ahead, 10, 0.01)
    T.near(car.x, 2.5, 0.35)
end)

-- A curb long enough to brake along but too short to issue a new diagonal.
local function short_verge()
    return { ground = level, heading = level, middle = -2, road = function(x) return x > -6 and x < 1.65 end,
        block = function(_, y) return y > car.y + 9 end }
end

T.test("after forty seconds without a bay a driver can brake safely along an existing verge", function()
    world(6, {})
    local t = Driving.take(CAR, DRIVER)
    T.equal(run(t, 40), nil)
    T.equal(count(HALT), 0)
    T.truthy(not car.brake and car.top == 4)
    street = short_verge()
    T.equal(run(t, 8), "parked")
    T.equal(count(HALT), 1)
    T.equal(count(GO), 0)
    T.truthy(car.brake and car.v == 0 and t.final ~= nil)
    Driving.release(t, true)
    T.truthy(not car.brake and not car.halt and car.engine and car.top == 12)
end)

T.test("a verified curb can be used as soon as the slowdown takes effect", function()
    world(6, short_verge())
    local t = Driving.take(CAR, DRIVER)
    local result, seconds = run(t, 15)
    T.equal(result, "parked")
    T.truthy(seconds >= 8 and seconds < 12 and t.final == nil)
    T.equal(count(HALT), 1)
    T.equal(count(GO), 0)
    T.equal(car.v, 0)
end)

T.test("curb braking tolerates self-occupancy but requires a clear read just beyond the bumper", function()
    for _, which in { "self", "blocked", "missing", "ped" } do
        world(4, short_verge())
        street.block = function(_, y)
            return math.abs(y - car.y) < 2.8 or (which == "blocked" and math.abs(y - car.y - 3.75) < 0.1)
        end
        if which == "missing" then refuse["MISC::IS_POSITION_OCCUPIED"] = true end
        if which == "ped" then people[T.handle(14)] = { 0, car.y - 1.2 } end
        local bay = Roadside.along_edge(CAR, 0, car.y, 0, 0, 1, 4)
        T.equal(bay ~= nil, which == "self", which)
    end
end)

T.test("the seventh rejected approach starts a last pass that can still park", function()
    world(4, { side = 3 })
    local t = Driving.take(CAR, DRIVER)
    for n = 1, 7 do
        T.truthy(t.pull)
        street.block = function() return true end
        T.equal(Driving.pull_over(t, 0.5), nil)
        T.equal(t.retries, n)
        street.block = nil
        if n < 7 then T.equal(Driving.pull_over(t, 0.6), nil) end
        T.wait(0)
    end
    T.truthy(t.final ~= nil and not car.brake)
    street = short_verge()
    T.equal(run(t, 6), "parked")
    T.equal(count(HALT), 1)
    T.truthy(car.brake and car.v == 0)
end)

T.test("no last-pass brake in a lane, at a signal, on blind ground or beside an obstacle", function()
    for _, hazard in { "lane", "wall", "red", "junction", "foot", "vehicle", "gap", "unknown", "speed", "refused" } do
        world(4, {})
        local t = Driving.take(CAR, DRIVER)
        t.seek.rolls, t.slow = 39.9, true
        street, car.top = short_verge(), 4
        if hazard == "lane" then street.road = function() return true end
        elseif hazard == "wall" then street.wall = 1
        elseif hazard == "red" then street.red = 15.5
        elseif hazard == "junction" then street.crossing = 26
        elseif hazard == "foot" then people[T.handle(13)] = { 0, 21 }
        elseif hazard == "vehicle" then others[LEAD] = { 0, 21 }
        elseif hazard == "gap" then street.ground = nil
        elseif hazard == "unknown" then refuse["PATH::GET_VEHICLE_NODE_PROPERTIES"] = true
        elseif hazard == "speed" then refuse["ENTITY::GET_ENTITY_SPEED"] = true
        else refuse[HALT] = true end
        T.equal(run(t, 0.7), nil)
        T.truthy(not car.brake and not car.halt, hazard)
        if hazard ~= "refused" then T.equal(count(HALT), 0, hazard) end
        T.wait(0)
    end
end)

T.test("an acknowledged brake without a measured stop never counts as parked", function()
    world(4, {})
    local t = Driving.take(CAR, DRIVER)
    street, t.seek.rolls, car.top = short_verge(), 39.9, 4
    T.equal(run(t, 0.2), nil)
    T.truthy(t.halted and car.halt)
    car.halt = nil -- the engine accepted the brake but let the car roll on
    T.equal(run(t, 2.2), nil)
    T.truthy(t.retries > 0 and car.v > 1 and not car.brake)
    Driving.release(t, true)
    T.truthy(car.top == 12 and not car.halt and car.engine)
end)

T.test("a new obstruction during a curb brake withdraws it and keeps the stop live", function()
    world(4, {})
    local t = Driving.take(CAR, DRIVER)
    street, t.seek.rolls, car.top = short_verge(), 39.9, 4
    T.equal(run(t, 0.5), nil)
    T.truthy(car.halt and not car.brake)
    people[T.handle(13)] = { 0, car.y + 1.5 }
    T.equal(run(t, 0.2), nil)
    T.truthy(not car.halt and not car.brake and t.seek)
    table.clear(people)
    street = { side = 3.5 }
    T.equal(run(t, 12), "parked")
    T.near(car.x, 3.5, 0.5)
end)

T.test("a rounded distance still fits but a marker several metres short needs another probe", function()
    world(8, { side = 3 })
    car.y = 19.8
    Driving.take(CAR, DRIVER)
    T.equal(count(GO), 1)
    T.near(car.goal.y - car.y, 16, 0.001)
    world(8, { directed = function(x, y) return x + 3, y - 3, 0 end })
    Driving.take(CAR, DRIVER)
    T.equal(count(GO), 1)
    T.near(car.goal.y - car.y, 21, 0.001)
end)
