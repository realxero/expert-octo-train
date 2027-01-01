--!nonstrict
-- Real VISE test-profile resolver, simulated responses only.
local T = require("vise_test")
local Log = require("lfr/core/log")
local State = require("lfr/core/state")
local Settings = require("lfr/core/settings")
local Maker = require("lfr/backup/maker")
local Ride = require("lfr/services/ride")
local Probe = require("lfr/services/route_probe")
local Native = require("lfr/world/native")
local CREATE, DELETE = "PATH::_SIMULATED_ROUTE_CREATE", "PATH::_SIMULATED_ROUTE_DELETE"
local EXISTS, LOADED = "PATH::_SIMULATED_ROUTE_EXISTS", "PATH::SIMULATED_ROUTE_IS_LOADED"
local ETA = "PATH::SIMULATED_ROUTE_GET_ETA"
local CAR, DRIVER = T.handle(7), T.handle(8)
local MODEL = "0x00000000000000AF"
local supported, default = Probe.supported, Settings.get("route_probe")
local calls, lines = {}, {}
local ride, search, bay, x, identity, positions, id, alive, loaded, value, deleted
local function spot(delta, z)
    return { x = 12000 + delta, y = 15000, z = z or 10, heading = 0 }
end
local function fresh()
    T.wait(0)
    Probe.stop("reload")
    Probe.supported = supported
    State.now.duty.on, State.now.player.visible, State.now.stop.chase = true, true, nil
    Settings.set("route_probe", true)
    table.clear(calls)
    table.clear(lines)
    x, positions, identity, id, alive, loaded, value, deleted = 12000, 0, MODEL, 0, true, true, 138, true
    bay = spot(100)
    ride = { service = "ems", step = "en_route", tries = 0, goal = bay,
        taken = { car = CAR, car_model = MODEL, left = false } }
    search = { routed = true, found = {
        { spot = spot(45) }, -- already rejected at landing
        { spot = spot(-1), traced = true },
        { spot = spot(8) }, -- duplicate
        { spot = spot(40), seen = true },
        { spot = spot(50, 30) }, -- upper deck
        { spot = spot(-30) },
    } }
end

Log.info = function(line)
    if string.find(line, "services: route probe", 1, true) then table.insert(lines, line) end
end
Native.exists = function(car) T.equal(car, CAR); return true end
Native.model = function(car) T.equal(car, CAR); return identity end
Native.position = function(car)
    T.equal(car, CAR)
    positions += 1
    return x, 15000, 10
end
Native.call = function(name, signature, ...)
    table.insert(calls, { name, signature, ... })
    if name == CREATE then return true, id end
    if name == DELETE then return deleted end
    if name == EXISTS then return true, alive end
    if name == LOADED then return true, loaded end
    if name == ETA then return true, value end
    error("unexpected native " .. name)
end

local function sample(count)
    for i = 1, count or 1 do Probe.tick(0.25) end
end
local function begin()
    Probe.offer(ride, search, 2)
    sample()
end
local function reported(text)
    T.truthy(string.find(lines[#lines] or "", text, 1, true))
end

T.test("probe: off by default and no calls outside a stationary ground response on duty", function()
    fresh()
    T.equal(default, false)
    T.truthy(Probe.supported())
    Settings.set("route_probe", false)
    begin()
    Settings.set("route_probe", true)
    ride.service = "air"
    begin()
    ride.service, State.now.duty.on = "tow", false
    begin()
    State.now.duty.on, State.now.player.visible = true, false
    begin()
    State.now.player.visible, State.now.stop.chase = true, {}
    begin()
    State.now.stop.chase, search.routed = nil, false
    begin()
    T.equal({ #calls, #lines, positions }, { 0, 0, 0 })
end)

T.test("probe: real ride handoff, a delayed bay, two verified mappings, no second driver or route ownership", function()
    fresh()
    local new = Maker.new
    Maker.new = function() return { crew = { DRIVER }, search = search, landing = 2 } end
    local unit = Ride.new("tow", function() error("observer requested a bay") end)
    Maker.new = new
    unit.spec = table.clone(unit.spec)
    unit.spec.siren = false
    local make = Maker.tick
    Maker.tick = function() return ride.taken end
    T.equal(Ride.tick(unit, DRIVER, 0.02), "spawned")
    Maker.tick = make
    sample()
    T.equal(#calls, 0)
    T.equal(unit.goal, nil)
    unit.goal = bay
    Probe.offer(ride, search, 2) -- must not take over a comparison
    search.found[6].spot.x = 0 -- comparison points are snapshots
    x = 12010
    sample(2)
    id, value, x = 9, 161, 12020
    sample(2)
    for i = 3, 10 do x = 12000 + 10 * i; sample() end
    unit.step = "there"
    sample(3)
    T.equal(calls, {
        { CREATE, "v3,v3->i32", 12000, 15000, 10, 12100, 15000, 10 },
        { EXISTS, "i32->b", 0 }, { LOADED, "i32->b", 0 }, { ETA, "i32->f32", 0 }, { DELETE, "i32->", 0 },
        { CREATE, "v3,v3->i32", 11970, 15000, 10, 12100, 15000, 10 },
        { EXISTS, "i32->b", 9 }, { LOADED, "i32->b", 9 }, { ETA, "i32->f32", 9 }, { DELETE, "i32->", 9 },
    })
    T.equal(lines, {
        "services: route probe tow arrived t=3.50s sampled=100.0m gap=0.0m chosen=street direct=100.0m raw=138.00 other=ring direct=130.0m raw=161.00",
    })
    T.equal(unit.goal, spot(100))
    T.equal(unit.taken.left, false)
end)

T.test("probe: resolver failure or no suitable alternative leaves only passive observations", function()
    for _, map in { function() return false end, function() error("missing profile") end } do
        fresh()
        Probe.supported = map
        begin()
        x = 12009
        sample()
        ride.step = "there"
        sample()
        T.equal(#calls, 0)
        reported("sampled=9.0m gap=91.0m")
        reported("raw=profile")
    end
    fresh()
    search.found[6] = nil
    begin()
    ride.step = "there"
    sample()
    T.equal(#calls, 0)
    reported("raw=no_pair other=none")
end)

T.test("probe: no pool pressure after a refusal and no action on malformed handles", function()
    for _, bad in { -1, -5, 3.3, 0/0, math.huge, 2147483648, "wrong" } do
        fresh()
        id = bad
        begin()
        sample(5)
        ride.step = "there"
        sample()
        T.equal(#calls, 1)
        reported(if bad == -1 then "raw=refused" else "raw=invalid")
        reported("raw=skipped")
    end
end)

T.test("probe: loaded can be late or empty, timeouts release before another candidate", function()
    fresh()
    loaded = false
    begin()
    sample(7)
    T.equal(calls[#calls][1], LOADED)
    sample()
    T.equal(calls[#calls], { DELETE, "i32->", 0 })
    id, loaded, value = 12, true, 0
    sample(3)
    T.equal(calls[#calls][1], ETA)
    value = 121
    sample()
    ride.step = "there"
    sample()
    T.equal(calls[#calls], { DELETE, "i32->", 12 })
    reported("raw=timeout")
    reported("raw=121.00")
end)

T.test("probe: stale handles are never read or deleted and a failed release stops allocations", function()
    for _, lost in { true, false } do
        fresh()
        alive, deleted = not lost, lost
        begin()
        sample(3)
        ride.step = "there"
        sample()
        ride.step = "en_route"
        begin()
        sample(2)
        T.equal(#calls, if lost then 2 else 5)
        T.equal(calls[#calls][1], if lost then EXISTS else DELETE)
        reported("raw=disabled")
    end
end)

T.test("probe: setting, pursuit, ownership, movement and recovery cancel before more reads", function()
    for _, change in {
        function() Settings.set("route_probe", false) end,
        function() State.now.stop.chase = {} end,
        function() ride.taken.left = true end,
        function() ride.taken = table.clone(ride.taken) end,
        function() ride.step = "gone" end,
        function() ride.tries += 1 end,
        function() ride.search = {} end,
        function() ride.relocated = spot(50) end,
        function() ride.goal.x += 6 end,
        function() identity = "0x0000000000000000" end,
    } do
        fresh()
        begin()
        change()
        sample(4)
        T.equal(positions, 1)
        T.equal(#calls, 2)
        T.equal(calls[2], { DELETE, "i32->", 0 })
        T.equal(#lines, 1)
    end
end)

T.test("probe: unreadable, moved or absent starts and unconfirmed destinations do not allocate", function()
    for _, change in {
        function() x = nil end,
        function() x = 12020 end,
        function() x = 0/0 end,
        function() ride.goal.x = math.huge end,
        function() ride.goal = nil end,
    } do
        fresh()
        change()
        begin()
        sample(16)
        T.equal(#calls, 0)
        T.equal(#lines, 1)
    end
end)

T.test("probe: reload releases one handle, shutdown makes no native calls", function()
    for _, reason in { "reload", "shutdown" } do
        fresh()
        begin()
        Probe.stop(reason)
        Probe.stop(reason)
        sample(3)
        T.equal(#calls, if reason == "shutdown" then 1 else 2)
        if reason == "reload" then T.equal(calls[2], { DELETE, "i32->", 0 }) end
    end
end)
