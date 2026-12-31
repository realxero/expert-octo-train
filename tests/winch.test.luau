--!nonstrict
-- Loading geometry at different bed heights, forward and rear first.
local T = require("vise_test")
local Winch = require("lfr/services/winch")
local Native = require("lfr/world/native")
local State = require("lfr/core/state")
local car, truck, me = T.handle(1), T.handle(2), T.handle(3)

local function plan(reverse, bike, x, y, rise, turn)
    local h = if bike then 1.15 else 2.35
    return Winch.plan({x = x or 0.4, y = y or -13, z = -0.2},
        {x = 0, y = -2.25, z = (rise or 1.45) - 0.2}, -5,
        {x = -1, y = -h, z = -0.62}, {x = 1, y = h, z = 1}, turn or 0.13, reverse, bike)
end

T.test("winch: roll on the ground first, then incline and settle onto the deck either way", function()
    for _, reverse in {false, true} do
        for _, bike in {false, true} do
            for _, rise in {0.8, 1.6, 2.1} do
                T.wait(0)
                local p = assert(plan(reverse, bike, nil, nil, rise))
                T.equal(p.track == 0, bike)
                local first, last = Winch.pose(p, 0), Winch.pose(p, 1)
                T.truthy(math.abs(first.z + 0.2) < 0.001 and math.abs(first.pitch) < 0.001)
                T.truthy(math.abs(last.z - (rise - 0.2)) < 0.001 and math.abs(last.pitch) < 0.001)
                T.truthy(math.abs(last.x) < 0.001 and math.abs(last.y + 2.25) < 0.001)
                T.truthy(math.abs(last.yaw - (if reverse then math.pi else 0)) < 0.001)
                local prior, tilt, level = first, false, false
                for i = 1, 120 do
                    local next_p = Winch.pose(p, i / 120)
                    local speed = (next_p.y - prior.y) * 120 / p.seconds
                    T.truthy(speed >= 0 and speed < 1.65)
                    T.truthy(math.abs(next_p.z - prior.z) < 0.16 and math.abs(next_p.x - prior.x) < 0.06)
                    if next_p.y + p.lead < p.foot and next_p.y > first.y + 0.1 then
                        T.truthy(math.abs(next_p.z - first.z) < 0.001)
                        level = true
                    end
                    if math.abs(next_p.pitch) > 0.05 then
                        tilt = true
                        T.equal(next_p.pitch < 0, reverse)
                    end
                    prior = next_p
                end
                T.truthy(level and tilt)
            end
        end
    end
end)

T.test("winch: refuse a cross-street drag, excessive tilt or a vehicle under the bed", function()
    T.equal(plan(false, false, 9), nil)
    T.equal(plan(false, false, 0, -30), nil)
    T.equal(plan(false, false, 0, -6), nil)
    T.equal(plan(false, false, 0, -12, 6), nil)
    T.equal(plan(false, false, 0, -12, 1.2, 1.4), nil)
end)

T.test("winch: project the line and rails only from a visible scene and drop them after a missed frame", function()
    local original = Native.call
    local player, now = State.now.player.ped, State.now.clock
    State.now.player.ped, State.now.clock = me, 20
    local seen, drawn = true, 0
    local ui = { viewport_size = function() return 1600, 900 end, draw_line = function() drawn += 1 end }
    Native.call = function(name, sig, ...)
        local a = {...}
        if name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return true, seen end
        if name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then
            return true, a[2], a[3] - (if a[1] == car then 13 else 0), a[4]
        end
        if name == "GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD" then
            buffer.writef32(a[4], 0, 0.5 + a[1]*0.02)
            buffer.writef32(a[5], 0, 0.2 - a[2]*0.024)
            return true, true
        end
        return false
    end
    local path = assert(plan(false, false))
    Winch.show(path, truck, car, Winch.pose(path, 0))
    Winch.draw(ui)
    T.truthy(drawn >= 8)
    State.now.clock += 0.2
    drawn = 0
    Winch.draw(ui)
    T.equal(drawn, 0)
    seen = false
    Winch.show(path, truck, car, Winch.pose(path, 0))
    Winch.draw(ui)
    T.equal(drawn, 0)
    Winch.hide()
    Native.call = original
    State.now.player.ped, State.now.clock = player, now
end)
