--!nonstrict
-- The radar, with a stand-in for the game: cars, and points of a road net that have a heading and a speed limit.
local T = require("vise_test")
local State = require("lfr/core/state")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Street = require("lfr/world/street")
local Signs = require("lfr/world/signs")
local Radar = require("lfr/stop/radar")

local set = {}
local ME, MINE, A, B, DA, DB = T.handle(1), T.handle(2), T.handle(3), T.handle(4), T.handle(5), T.handle(6)
local now = State.now
local things, nodes, refuse, asked = {}, {}, {}, 0
local listed, sets, calls = true, 0, 0 -- how the game lets its objects be found
local signs, street_of, segment = {}, nil, nil -- signs[handle] = { x, y, z, fx, fy, model }

Native.exists = function(h) return things[h] ~= nil or signs[h] ~= nil end
Native.is_dead = function() return false end
Native.model = function(h) local o = things[h] or signs[h] return o and o.model end
Native.driver = function(h) return things[h] and things[h].driver end
Native.vehicle = function(h) return things[h] and things[h].seat end
Native.position = function(h) local o = things[h] or signs[h] return o.x, o.y, o.z or 0 end
Nearby.vehicles = function() local out = {} for h, o in things do if o.fx then table.insert(out, h) end end return out end
Native.call = function(name, _, ...)
    local a = { ... }
    if refuse[name] then return false end
    if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then local o = things[a[1]] or signs[a[1]] return true, o.fx, o.fy, 0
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
    elseif name == "VEHICLE::_GET_SEGMENT_SPEED_LIMIT_FOR_VEHICLE" then return true, segment
    elseif name == "PATH::GET_STREET_NAME_AT_COORD" then buffer.writeu32(a[4], 0, if street_of then street_of(a[1], a[2]) else 0)
    elseif name == "ITEMSETS::CREATE_ITEMSET" then sets += 1 return true, 7
    elseif name == "ITEMSETS::DESTROY_ITEMSET" then sets -= 1
    elseif name == "ITEMSETS::IS_ITEMSET_VALID" then return true, true
    elseif name == "ENTITY::_GET_ENTITIES_NEAR_POINT" then
        set = {}
        T.equal({ a[5], a[6] }, { 7, 3 })
        for h, s in signs do
            if listed and (s.x - a[1]) ^ 2 + (s.y - a[2]) ^ 2 <= a[4] ^ 2 then table.insert(set, h) end
        end
    elseif name == "ITEMSETS::GET_ITEMSET_SIZE" then return true, #set
    elseif name == "ITEMSETS::GET_INDEXED_ITEM_IN_ITEMSET" then calls += 1 return true, 1000 + a[1]
    elseif name == "MISC::_GET_ENTITY_FROM_ITEM" then return true, set[a[1] - 999]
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
    for i = 1, math.ceil(s / 0.25) do
        now.clock += 0.25
        Radar.tick(0.25)
        if i % 8 == 0 then vise.wait(0) end -- a test has no more steps in one tick than a mod
    end
end
local function world() -- you drive north at 40 mph where 40 are allowed, one car in front and one behind
    Radar.stop()
    table.clear(things) table.clear(nodes) table.clear(refuse) table.clear(signs)
    Signs.forget()
    street_of, segment, listed = nil, nil, true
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
    T.equal({ r.on, r.limit }, { true, 30 }) -- the signs say 30 where the game says 40
    T.equal({ r.front.car, r.front.side, r.front.mph, r.front.limit, r.front.over }, { A, "front", 63, 30, true })
    T.equal({ r.rear.car, r.rear.side, r.rear.mph, r.rear.over }, { B, "rear", 38, false })
end)

T.test("radar: speeding starts 5 mph above the traffic", function()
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
    T.equal(now.radar.limit, 30)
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
    T.equal({ r.mph, r.limit, r.over }, { 63, 30, true })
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

local SIGN, OTHER = T.handle(20), T.handle(21)
local S25, S30, S55 = "0x7ED1182BF834E011", "0x9DBF2D817311CEC5", "0xECA3DE7234280686"
local function sign(h, model, x, y, fx, fy, z) signs[h] = { model = model, x = x, y = y, z = z or 0, fx = fx or 0, fy = fy or 1 } end -- facing the way of those it is for

T.test("signs: a sign beats what the game says, for you and for the cars on your street", function()
    world()
    street_of = function() return 7 end
    sign(SIGN, S25, 6, 25)
    things[B].mph = 28
    run(0.25)
    T.equal({ now.radar.limit, now.radar.posted }, { 30, false }) -- not yet sure of the street
    run(2)
    T.equal({ now.radar.limit, now.radar.posted }, { 25, true })
    T.equal({ now.radar.front.limit, now.radar.front.posted, now.radar.front.over }, { 25, true, true })
    T.equal(now.radar.rear.over, false)
    things[MINE].y, things[A].y = 400, 420 -- far down the same street
    table.clear(signs)
    run(1)
    T.equal(now.radar.limit, 25)
    street_of = function() return 8 end -- another street
    things[MINE].y, things[A].y = 0, 20
    run(2)
    T.equal({ now.radar.limit, now.radar.posted }, { 30, false })
end)

T.test("signs: the last one you drove past counts, not one further on or one for the other direction", function()
    world()
    street_of = function() return 7 end
    local function at(y) things[MINE].y, things[A].y = y, y + 20 run(1.25) end
    sign(SIGN, S25, 6, 25)
    at(0) at(25)
    sign(OTHER, S30, 6, 230)
    sign(T.handle(22), S55, -9, 150, 0, -1)
    at(150)
    T.equal(now.radar.limit, 25)
    at(210) -- seen, not reached
    T.equal(now.radar.limit, 25)
    at(228)
    T.equal(now.radar.limit, 30)
    at(1500)
    T.equal(now.radar.limit, 30)
end)

T.test("signs: a highway without a name has signs too, until you leave it", function()
    world()
    segment = 29
    sign(SIGN, S55, 8, 5)
    run(0.5)
    T.equal({ now.radar.limit, now.radar.posted }, { 55, true })
    segment = 18
    things[MINE].y, things[A].y = 900, 920
    run(1)
    T.equal({ now.radar.limit, now.radar.posted }, { 55, true })
    street_of = function() return 7 end
    run(2)
    T.equal({ now.radar.limit, now.radar.posted }, { 30, false })
end)

T.test("signs: one right at your road is yours, whatever street the game names there", function()
    world()
    street_of = function(x) return if x > 4 then 8 else 7 end
    run(1)
    sign(SIGN, S25, 6, 5) -- it comes while the car stands there: the same place is only gone through again after a while
    run(6)
    T.equal(now.radar.limit, 25)
    things[MINE].y, things[A].y = 600, 620
    run(1)
    T.equal(now.radar.limit, 25)
end)

T.test("signs: the game may know more of them than the list, like 45", function()
    world()
    street_of = function() return 7 end
    sign(SIGN, "0x" .. string.upper(string.sub(vise.mm3_64("prop_am_sign_reg_speed_45_01a"), 3)), 6, 5)
    run(2)
    T.equal(now.radar.limit, 45)
end)

T.test("signs: without the game's list there is the estimate", function()
    world()
    street_of = function() return 7 end
    listed = false
    sign(SIGN, S25, 3, 2)
    run(3)
    T.equal({ now.radar.limit, now.radar.posted, sets }, { 30, false, 0 })
end)

T.test("signs: on another street or on another level they do not count", function()
    for _, put in { function() sign(SIGN, S25, 18, 5) street_of = function(x) return if x > 15 then 8 else 7 end end,
        function() sign(SIGN, S25, 6, 15, 0, 1, 15) end } do
        world()
        street_of = function() return 7 end
        put()
        run(3)
        T.equal({ now.radar.limit, now.radar.posted }, { 30, false })
    end
end)

T.test("signs: among very many objects one is found, a bounded number at a time", function()
    world()
    street_of = function() return 7 end
    sign(SIGN, S25, 6, 15)
    for i = 1, 150 do sign(T.handle(100 + i), "0x1", i % 10, i % 12) end
    calls = 0
    run(0.25)
    T.equal({ calls, sets }, { 120, 0 })
    run(0.75)
    T.equal(Signs.limit(0, 0, 0, 1, 7), 25)
end)

T.test("signs: the same place is gone through once, then again after a while", function()
    world()
    street_of = function() return 7 end
    for i = 1, 150 do sign(T.handle(100 + i), "0x1", i % 10, i % 12) end
    calls = 0
    run(4)
    T.equal(calls, 150) -- before 2026-12-29: 16 looks with up to 120 each
    run(2)
    T.equal(calls, 300)
    things[MINE].y, things[A].y = 16, 36 -- on to the next circle
    run(0.5)
    T.truthy(calls > 300)
end)

T.test("signs: driving past at any speed, each sign at your road is found", function()
    for _, mph in { 15, 30, 45, 70 } do
        for from = 0, 14, 7 do
            world()
            street_of = function() return 7 end
            things[A].y, things[B].y = 5000, 5000
            sign(SIGN, S25, 10, 100)
            sign(OTHER, S30, -10, 300)
            for i = 1, 250 do sign(T.handle(100 + i), "0x1", i % 10 - 5, i * 2) end
            things[MINE].y = from
            while things[MINE].y < 420 do
                things[MINE].y += mph / Street.MPH * 0.25
                run(0.25)
                vise.wait(0)
            end
            T.equal({ Signs.beside(0, 100, 0, 0, 1, 7), Signs.beside(0, 300, 0, 0, 1, 7) }, { 25, 30 }, `{mph} mph from {from} m`)
        end
    end
end)

T.test("signs: the street's name jumping on a crossing changes nothing", function()
    world()
    street_of = function() return 7 end
    sign(SIGN, S25, 6, 25)
    run(2)
    table.clear(signs)
    sign(OTHER, S55, 6, 25)
    signs[OTHER].x = 8
    street_of = function() return 8 end
    run(0.5)
    T.equal(now.radar.limit, 25)
    street_of = function() return 7 end
    table.clear(signs)
    run(1)
    T.equal(now.radar.limit, 25)
end)

T.test("signs: getting out and in again changes nothing, unless the car is somewhere else", function()
    world()
    street_of = function() return 7 end
    sign(SIGN, S25, 6, 5)
    run(2)
    things[ME].seat = nil
    run(20)
    T.equal(now.radar.on, false)
    things[ME].seat = MINE
    run(0.25)
    T.equal({ now.radar.limit, now.radar.posted }, { 25, true })
    things[ME].seat = nil
    run(1)
    things[ME].seat, things[MINE].y, things[A].y, nodes[1].y = MINE, 900, 920, 905
    street_of = function() return 8 end
    run(0.25)
    T.equal({ now.radar.limit, now.radar.posted }, { 30, false })
end)

T.test("signs: where the street has no name for a bit it goes on, but not onto a highway", function()
    world()
    local function at(y) for _ = 1, 40 do
        local d = math.clamp(y - things[MINE].y, -10, 10)
        things[MINE].y += d things[A].y += d nodes[1].y += d
        run(0.25)
    end run(1) end
    street_of = function(_, y) return if y > 100 and y < 700 then 0 else 7 end
    sign(SIGN, S25, 6, 5)
    run(2)
    at(250)
    T.equal({ now.radar.limit, now.radar.posted }, { 25, true })
    segment = 29
    run(1)
    T.equal({ now.radar.limit, now.radar.posted }, { 55, false })
    segment = nil
    at(500)
    T.equal({ now.radar.limit, now.radar.posted }, { 30, false }) -- too long without a name
    at(750)
    T.equal({ now.radar.limit, now.radar.posted }, { 25, true })
end)

T.test("radar: a car on a street across has the limit of that street", function()
    world()
    street_of = function(_, y) return if y > 10 then 8 else 7 end
    things[A].fx, things[A].fy = 1, 0
    things[MINE].y, things[MINE].fx, things[MINE].fy = 30, 1, 0
    sign(SIGN, S25, 5, 36, 1, 0)
    run(2) -- the sign of street 8 is seen
    things[MINE].y, things[MINE].fx, things[MINE].fy = 0, 0, 1
    run(2)
    T.equal({ now.radar.limit, now.radar.front.limit, now.radar.front.posted }, { 30, 25, true })
end)

T.test("radar: without signs the car's own answer comes first, then the road's, as signs mostly have it", function()
    world()
    for _, c in { { 13.4, 30 }, { 15.6, 35 }, { 18, 30 }, { 22.4, 50 }, { 29, 55 }, { -1, 30 }, { 4.5, 30 } } do -- 10 mph is no answer
        segment = c[1]
        run(0.25)
        T.equal({ now.radar.limit, now.radar.posted }, { c[2], false })
    end
end)

T.test("radar: traffic on a highway drives up to the game's number", function()
    world()
    segment = 29 -- 65 mph
    things[A].mph, things[B].mph = 61, 70
    run(0.25)
    T.equal({ now.radar.front.limit, now.radar.front.line, now.radar.front.over, now.radar.rear.over }, { 55, 65, false, true })
end)

T.test("radar: normal traffic above a low sign is not speeding, a car faster than the traffic is", function()
    for _, c in { { S25, 18, 38, 40, false }, { S25, 18, 44, 40, false }, { S25, 18, 45, 40, true }, { S30, 22.4, 54, 40, true },
        { S25, 13.4, 35, 30, true }, { S25, 9, 30, 25, true }, { S55, 18, 59, 55, false }, { S55, 27, 64, 60, false }, { S55, 27, 65, 60, true } } do
        world()
        street_of = function() return 7 end
        sign(SIGN, c[1], 6, 25)
        nodes[1].ms, things[A].mph = c[2], c[3]
        run(2)
        local r = now.radar.front
        T.equal({ r.posted, r.line, r.over }, { true, c[4], c[5] }, `{c[3]} mph`)
    end
    world()
    street_of = function() return 7 end
    sign(SIGN, S25, 6, 25)
    table.clear(nodes) -- the game has no number: as in town
    things[A].mph = 38
    run(2)
    T.equal({ now.radar.front.line, now.radar.front.over }, { 40, false })
end)

T.test("radar: speeding is remembered over traffic that is further above a low sign", function()
    world()
    street_of = function(_, y) return if y < 100 then 7 else 8 end
    nodes[1].ms = 13.4 -- 30 mph
    things[A].mph = 36
    run(2)
    T.equal(Radar.of(A).over, true)
    things[MINE].y, things[A].y = 200, 220
    nodes[1].y, nodes[1].ms = 205, 18
    sign(SIGN, S25, 6, 225)
    run(3)
    T.equal({ now.radar.front.limit, now.radar.front.over }, { 25, false })
    T.equal({ Radar.of(A).limit, Radar.of(A).over }, { 30, true })
end)
