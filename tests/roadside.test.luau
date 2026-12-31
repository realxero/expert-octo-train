--!nonstrict
-- Where a car that is pulled over goes to stand, with a stand-in for the road: along y, with one crossing and one light.
local T = require("vise_test")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Driving = require("lfr/stop/driving")
local Roadside = require("lfr/stop/roadside")

local CAR, DRIVER = T.handle(3), T.handle(4)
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
local others = {}
Nearby.vehicles = function() local l = { CAR } for h in others do table.insert(l, h) end return l end
Native.position = function(h)
    if others[h] then return others[h][1], others[h][2], 0 end
    return car.x, car.y, 0
end
Native.let_go = function() end
Native.call = function(name, _, ...)
    local a = { ... }
    table.insert(calls, name)
    if refuse[name] then return false end
    if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, car.fx, car.fy, 0
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, car.v
    elseif name == "VEHICLE::IS_VEHICLE_STOPPED_AT_TRAFFIC_LIGHTS" then
        return true, street.red ~= nil and car.y <= street.red and car.y >= street.red - 3
    elseif name == "PATH::GET_VEHICLE_NODE_PROPERTIES" then
        buffer.writeu32(a[5], 0, if street.everywhere or street.crossing and math.abs(a[2] - street.crossing) < 10 then 0x82 else 0x02)
        return true, true
    elseif name == "PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING" then
        if street.heading == nil then return true, false end
        buffer.writef32(a[4], 0, street.middle or a[1]); buffer.writef32(a[4], 4, a[2]); buffer.writef32(a[5], 0, street.heading(a[1], a[2]))
        return true, true
    elseif name == "PATH::GET_POSITION_BY_SIDE_OF_ROAD" then
        if street.side == nil then return true, false end
        buffer.writef32(a[5], 0, street.side); buffer.writef32(a[5], 4, a[2])
        return true, true
    elseif name == "MISC::IS_POSITION_OCCUPIED" then return true, street.block and street.block(a[1], a[2]) or false
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD" then return true, street.wall == nil or a[2] < street.wall
    elseif name == "PATH::IS_POINT_ON_ROAD" then return true, not street.sidewalk
    elseif name == GO then car.goal, car.halt = { x = a[3], y = a[4] }, nil
    elseif name == WANDER then car.goal, car.top = nil, a[3]
    elseif name == HALT then car.halt = true
    elseif name == "VEHICLE::SET_VEHICLE_HANDBRAKE" then car.brake = a[2]
    elseif name == "VEHICLE::SET_VEHICLE_ENGINE_ON" then car.engine = a[2] end
    return true, nil
end

local function world(v, s)
    table.clear(calls); table.clear(refuse); table.clear(others)
    street = s
    car = { x = 0, y = 15, fx = 0, fy = 1, v = v, top = v, engine = true }
end
local function drive(dt)
    if car.brake or car.halt or not car.engine then
        car.v = math.max(0, car.v - 8 * dt)
        car.y += car.v * dt
    elseif street.red and car.y <= street.red and car.y >= street.red - 1 then
        car.v = 0
    elseif car.goal then
        local dx, dy = car.goal.x - car.x, car.goal.y - car.y
        local d = math.sqrt(dx * dx + dy * dy)
        car.v = if d < 1 then 0 else math.min(8, d * 2)
        if car.stuck then car.v = 0 end
        if d > 0.01 then car.x += dx / d * car.v * dt; car.y += dy / d * car.v * dt end
    else
        car.v = car.top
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
    T.equal(r, "failed"); T.truthy(s >= 30 and s < 50); T.equal(count(HALT), 0)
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
