--!nonstrict
-- Geometry in road coordinates. The game may return a node off the centre
-- line, a snapped longitudinal position, no ground or a refusal.
local T = require("vise_test")
local Native = require("lfr/world/native")
local Route = require("lfr/services/route")
local ME = T.handle(1)
local car = { width = 2, length = 4.6 }
local road, fx, fy

local function reset(half, bearing)
    road = { half = half or 7, bias = 0, boundary = 1000, probes = 0 }
    fx, fy = math.sin(bearing or 0), math.cos(bearing or 0)
end

Native.call = function(name, _, ...)
    local a = { ... }
    local along, across = a[1] * fx + a[2] * fy, a[1] * fy - a[2] * fx
    if road.refuse == name then return false end
    if name == "PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING" then
        road.probes += 1
        local node = math.floor(along / 10 + 0.5) * 10
        buffer.writef32(a[4], 0, node * fx + road.bias * fy)
        buffer.writef32(a[4], 4, node * fy - road.bias * fx)
        buffer.writef32(a[4], 8, if road.other_deck then 14 else 4)
        return true, true
    elseif name == "PATH::GET_VEHICLE_NODE_PROPERTIES" then
        local cross = road.crossing and math.abs(along - road.crossing) <= 1
        buffer.writeu32(a[5], 0, if cross then 0x80 else 0x02)
        return true, true
    elseif name == "PATH::IS_POINT_ON_ROAD" then
        return true, math.abs(across) <= road.half + 0.0001
    elseif name == "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD" then
        if along > road.boundary or road.unloaded_verge and math.abs(across) > road.half + 1 then return true, false end
        local z = if road.bridge and math.abs(across) > road.half + 1 then -6
            elseif road.tunnel and a[3] > 12 then 10 else 4
        buffer.writef32(a[4], 0, z)
        return true, true
    elseif name == "MISC::IS_POSITION_OCCUPIED" then
        return true, road.taken ~= nil and math.abs(along - road.taken) < 2
    end
    return false
end

local function ahead(block)
    return Route.ahead(0, 0, 4, fx, fy, 57, ME, block)
end

T.test("road sites interpolate between nodes, recover a lane offset and fit the measured car at every bearing", function()
    for _, bearing in { 0, 0.73, math.pi / 2, 2.21, math.pi, 5.4 } do
        for _, half in { 2.75, 3, 3.5, 4.5, 7 } do
            T.wait(0)
            reset(half, bearing)
            road.bias, road.boundary = 1.25, 59.9 -- the next road node at 60 m has no ground
            local s = assert(ahead(car))
            T.near(s.x * fx + s.y * fy, 57, 0.01)
            T.near(s.x * fy - s.y * fx, 0, 0.01)
            T.near(s.width, 2 * half, 0.01)
            T.truthy(Route.lanes(s) >= 2)
            local span = car.width * math.cos(s.angle) + car.length * math.sin(s.angle)
            local gap = if s.back > 0 then 2 * s.across - span else half + s.across - span / 2
            T.truthy(s.across + span / 2 <= half - 0.149)
            T.truthy(gap >= 3.199)
            T.truthy(road.probes <= 16)
        end
    end
end)

T.test("missing support, ambiguous traffic, crossings and occupied lanes never get certified", function()
    for _, block in { false, true } do
        local gear = if block then car else nil
        for key, value in { half = 2.5, crossing = 57, taken = 57, other_deck = true, bridge = true,
            tunnel = true, unloaded_verge = true, boundary = 56 } do
            T.wait(0)
            reset()
            road[key] = value
            T.equal(ahead(gear), nil)
        end
        for _, query in { "MISC::IS_POSITION_OCCUPIED", "PATH::IS_POINT_ON_ROAD", "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD",
            "PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING" } do
            T.wait(0)
            reset()
            road.refuse = query
            T.equal(ahead(gear), nil)
        end
    end
end)

T.test("the second offset is optional, and no car can squeeze out the escape lane", function()
    reset()
    local s = assert(ahead(car))
    T.truthy(s.back > 0)
    road.taken = 65
    T.equal(assert(ahead(car)).back, 0)
    T.truthy(ahead(nil) ~= nil)
    reset(3)
    T.equal(ahead({ width = 2.9, length = 5 }), nil)
    T.truthy(ahead(nil) ~= nil)
end)
