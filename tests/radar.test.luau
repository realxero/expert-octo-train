--!nonstrict
-- The radar, with a stand-in for the game: cars, and points of a road net that have a heading and a speed limit.
local T = require("vise_test")
local State = require("lfr/core/state")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Street = require("lfr/world/street")
local Radar = require("lfr/stop/radar")

local ME, MINE, A, B, DA, DB = T.handle(1), T.handle(2), T.handle(3), T.handle(4), T.handle(5), T.handle(6)
local now = State.now
local things, nodes, refuse, asked = {}, {}, {}, 0

Native.exists = function(h) return things[h] ~= nil end
Native.is_dead = function() return false end
Native.model = function(h) return things[h] and things[h].model end
Native.driver = function(h) return things[h] and things[h].driver end
Native.vehicle = function(h) return things[h] and things[h].seat end
Native.position = function(h) local o = things[h] return o.x, o.y, o.z or 0 end
Nearby.vehicles = function() local out = {} for h, o in things do if o.fx then table.insert(out, h) end end return out end
Native.call = function(name, _, ...)
    local a = { ... }
    if refuse[name] then return false end
    if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, things[a[1]].fx, things[a[1]].fy, 0
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, things[a[1]].mph / Street.MPH
    elseif name == "PATH::GET_NTH_CLOSEST_VEHICLE_NODE_ID_WITH_HEADING" then
        asked += 1
        local order = {}
        for id, n in nodes do table.insert(order, { id = id, d = (n.x - a[1]) ^ 2 + (n.y - a[2]) ^ 2 + ((n.z or 0) - a[3]) ^ 2 }) end
        table.sort(order, function(p, q) return p.d < q.d end)
        local n = order[a[4]]
        if n == nil then return true, -1 end
        buffer.writef32(a[5], 0, nodes[n.id].h)
        return true, n.id
    elseif name == "PATH::GET_VEHICLE_NODE_POSITION" then
        local n = nodes[a[1]]
        buffer.writef32(a[2], 0, n.x) buffer.writef32(a[2], 4, n.y) buffer.writef32(a[2], 8, n.z or 0)
    elseif name == "PATH::_GET_ROAD_NODE_SPEED_LIMIT" then
        T.equal(a[2], false)
        return true, nodes[a[1]].ms
    end
    return true, nil
end

local function run(s)
    for _ = 1, math.ceil(s / 0.25) do now.clock += 0.25 Radar.tick(0.25) end
end
local function world() -- you drive north at 40 mph where 40 are allowed, one car in front and one behind
    Radar.stop()
    table.clear(things) table.clear(nodes) table.clear(refuse)
    now.duty.on, now.player.ped, now.player.visible, now.lights.car = true, ME, true, MINE
    things[ME] = { seat = MINE }
    things[MINE] = { x = 0, y = 0, fx = 0, fy = 1, mph = 40, driver = ME, model = "0xC" }
    things[A] = { x = 0, y = 20, fx = 0, fy = 1, mph = 63, driver = DA, model = "0xA" }
    things[B] = { x = 0, y = -20, fx = 0, fy = 1, mph = 38, driver = DB, model = "0xB" }
    things[DA], things[DB] = { seat = A }, { seat = B }
    nodes[1] = { x = 3, y = 5, h = 0, ms = 18 }
end

T.test("radar: the limit, the car in front and the car behind", function()
    world()
    run(0.25)
    local r = now.radar
    T.equal({ r.on, r.limit }, { true, 40 })
    T.equal({ r.front.car, r.front.side, r.front.mph, r.front.limit, r.front.over }, { A, "front", 63, 40, true })
    T.equal({ r.rear.car, r.rear.side, r.rear.mph, r.rear.over }, { B, "rear", 38, false })
end)

T.test("radar: speeding starts 5 mph above the limit", function()
    world()
    things[A].mph, things[B].mph = 44, 45
    run(0.25)
    T.equal({ now.radar.front.over, now.radar.rear.over }, { false, true })
end)

T.test("radar: only on duty and in the car whose lights are yours", function()
    for _, why in { function() now.duty.on = false end, function() things[ME].seat = nil end, function() now.lights.car = A end,
        function() now.player.ped = nil end, function() now.player.visible = false end } do
        world()
        run(0.25)
        T.truthy(now.radar.on and now.radar.front)
        why()
        run(0.25)
        T.equal({ now.radar.on, now.radar.front == nil, now.radar.rear == nil, now.radar.limit == nil }, { false, true, true, true })
    end
end)

T.test("radar: empty cars and cars out of reach are not read, the closer one is", function()
    world()
    things[A].driver = nil
    things[B].y = -60
    run(0.25)
    T.truthy(now.radar.front == nil and now.radar.rear == nil)
    world()
    things[B].y = 10
    run(0.25)
    T.equal({ now.radar.front.car, now.radar.rear == nil }, { B, true })
end)

T.test("radar: without a limit nobody is speeding", function()
    for _, broken in { function() table.clear(nodes) end, function() nodes[1].ms = -1 end, function() nodes[1].ms = 0 / 0 end,
        function() refuse["PATH::_GET_ROAD_NODE_SPEED_LIMIT"] = true end, function() refuse["PATH::GET_VEHICLE_NODE_POSITION"] = true end,
        function() refuse["PATH::GET_NTH_CLOSEST_VEHICLE_NODE_ID_WITH_HEADING"] = true end } do
        world()
        things[A].mph = 140
        broken()
        run(0.25)
        T.equal({ now.radar.on, now.radar.limit == nil, now.radar.front.mph, now.radar.front.over }, { true, true, 140, false })
    end
end)

T.test("radar: your street's limit stays a moment when the game has none", function()
    world()
    run(0.25)
    table.clear(nodes)
    run(2)
    T.equal(now.radar.limit, 40)
    run(2)
    T.equal(now.radar.limit, nil)
end)

T.test("street: a side street or a bridge that is closer does not count", function()
    world()
    nodes = { [1] = { x = 1, y = 1, h = math.pi / 2, ms = 11 }, [2] = { x = 0, y = 3, z = 12, h = 0, ms = 31 }, [3] = { x = 4, y = 70, h = math.pi, ms = 20.1 } }
    T.equal(Street.limit(0, 0, 0, 0, 1), 45)
    nodes[3] = nil
    T.equal(Street.limit(0, 0, 0, 0, 1), 25) -- the only one left here, across
    nodes[1].x = 40
    T.equal(Street.limit(0, 0, 0, 0, 1), nil)
    nodes = { [0xFFFF] = { x = 0, y = 0, h = 0, ms = 20 } } -- how the game says "none"
    T.equal(Street.limit(0, 0, 0, 0, 1), nil)
end)

T.test("radar: remembers the worst reading of a car for two minutes", function()
    world()
    run(0.25)
    things[A].mph = 30
    run(5)
    T.equal(now.radar.front.mph, 30)
    local r = Radar.of(A)
    T.equal({ r.mph, r.limit, r.over }, { 63, 40, true })
    T.equal(Radar.of(B).over, false)
    things[A].y = 500
    run(100)
    T.equal(Radar.of(A).mph, 63)
    things[A].model = "0xZ" -- the handle went to another car
    T.equal(Radar.of(A), nil)
    things[A].model = "0xA"
    run(30)
    T.equal(Radar.of(A), nil)
    T.equal(Radar.of(MINE), nil)
end)

T.test("radar: asks the game a bounded number of times", function()
    world()
    for i = 2, 30 do nodes[i] = { x = i, y = 0, h = math.pi / 2, ms = 18 } end
    nodes[1] = nil
    asked = 0
    run(1)
    T.truthy(asked <= 4 * 3 * 6, tostring(asked))
end)
