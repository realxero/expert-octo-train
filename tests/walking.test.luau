--!nonstrict
-- Use the test host's profile resolver and real packing code. No calls into the game.
local T = require("vise_test")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")
local PED, CAR = T.handle(1), T.handle(2)
local TASK = "TASK::TASK_GO_STRAIGHT_TO_COORD"
local ZERO = "0x0000000000000000"
local resolve = Walking.resolve
local calls, alive = {}, {}
local offset, height, accepted

Native.exists = function(h) return alive[h] == true end
Native.position = function(h)
    T.equal(h, PED)
    return 1, 2, height
end
Native.call = function(name, signature, ...)
    table.insert(calls, { name, signature, ... })
    if name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then
        return offset, 1, -2, 100
    end
    return accepted
end

local function fresh()
    T.wait(0)
    table.clear(calls)
    alive[PED], alive[CAR] = true, true
    offset, height, accepted = true, 3, true
    Walking.resolve = resolve
end

T.test("walking: the mapped task takes exactly ten cells with speed and timeout together", function()
    fresh()
    T.truthy(Walking.to(PED, 1, -2, 3, 1.5, 4))
    T.equal(calls, {
        { TASK, "h,u64,u64,u64,u64,u64,u64,u64,u64,u64,u64->", PED,
            "0xC00000003F800000", "0x0000000040400000", "0x00000FA03FC00000", ZERO, "0x00000000471C4000",
            ZERO, ZERO, ZERO, ZERO, ZERO },
    })
    T.truthy(Walking.to(PED, 0, 0, 0, 2))
    T.equal(calls[2][4], ZERO)
    T.equal(calls[2][5], ZERO)
    T.equal(calls[2][6], "0xFFFFFFFF40000000")
    T.truthy(Walking.to(PED, 0, 0, 0, 1, 0.0001))
    T.equal(calls[3][6], "0x000000013F800000")
end)

T.test("walking: refuse absent, changed and throwing resolvers before any movement or offset query", function()
    fresh()
    for _, probe in { function() return nil end, function() return "wrong" end, function() error("no map") end } do
        Walking.resolve = probe
        T.equal(Walking.to(PED, 1, 2, 3, 1), false)
        T.equal(Walking.to_side(PED, CAR, 0, 1, 1), false)
    end
    T.equal(#calls, 0)
    Walking.resolve = resolve
    T.truthy(Walking.to(PED, 1, 2, 3, 1))
    T.equal(#calls, 1)
end)

T.test("walking: bad handles, non-finite fields and overflowing timeouts never reach the task", function()
    fresh()
    for _, n in { 0/0, math.huge, -math.huge, 1e40 } do
        T.equal(Walking.to(PED, n, 0, 0, 1), false)
        T.equal(Walking.to(PED, 0, n, 0, 1), false)
        T.equal(Walking.to(PED, 0, 0, n, 1), false)
        T.equal(Walking.to(PED, 0, 0, 0, n), false)
        T.equal(Walking.to(PED, 0, 0, 0, 1, n), false)
        T.equal(Walking.to_side(PED, CAR, n, 0, 1), false)
    end
    for _, n in { -1, 0, 2147483.648 } do
        T.equal(Walking.to(PED, 0, 0, 0, 1, n), false)
    end
    T.equal(Walking.to(PED, 1, 2, 3, 0), false)
    alive[""], alive[string.rep("\0", 16)] = true, true
    T.equal(Walking.to("", 1, 2, 3, 1), false)
    T.equal(Walking.to(string.rep("\0", 16), 1, 2, 3, 1), false)
    alive[CAR] = false
    T.equal(Walking.to_side(PED, CAR, 1, 2, 1), false)
    alive[PED], alive[CAR] = false, true
    T.equal(Walking.to_side(PED, CAR, 1, 2, 1), false)
    T.equal(Walking.to(PED, 1, 2, 3, 1), false)
    T.equal(#calls, 0)
end)

T.test("walking: car offsets use the pedestrian height, and refused tasks or missing positions return false", function()
    fresh()
    T.truthy(Walking.to_side(PED, CAR, -1, 4, 1))
    T.equal(calls[1], { "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", CAR, -1, 4, 0 })
    T.equal(calls[2][4], "0xC00000003F800000")
    T.equal(calls[2][5], "0x0000000040400000")
    accepted = false
    T.equal(Walking.to(PED, 1, 2, 3, 1), false)
    T.equal(#calls, 3)
    offset = false
    T.equal(Walking.to_side(PED, CAR, 1, 2, 1), false)
    offset, height = true, nil
    T.equal(Walking.to_side(PED, CAR, 1, 2, 1), false)
    T.equal(#calls, 5)
end)
