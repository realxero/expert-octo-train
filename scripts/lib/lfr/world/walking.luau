--!strict
-- Walks somebody straight to a place on the ground.
--
-- TASK_FOLLOW_TO_OFFSET_OF_ENTITY with a parked car did this before: nobody moved in the game on 2026-12-28, neither you nor a
-- prisoner. TASK_GO_STRAIGHT_TO_COORD takes one block of 80 bytes behind the ped, laid out as VISE's docs/re-deep/
-- outfits-and-peds-tasks has it from calls in the game: +0x00 the place, +0x10 the speed, +0x14 the time in ms (-1: no end;
-- 0 is refused), +0x20 the heading, 40000 for any. The way is a straight line: nothing in between is walked around.
local Native = require("lfr/world/native")

local Walking = {}

local ANY_HEADING = 40000
local block = buffer.create(80)

-- Eight bytes of the block, as the game wants them for a u64.
local function cell(i: number): string
    return string.format("0x%08X%08X", buffer.readu32(block, i * 8 + 4), buffer.readu32(block, i * 8))
end

-- speed: 1 walks, 2 runs. seconds: gives up after this long, nil for never.
function Walking.to(ped: string, x: number, y: number, z: number, speed: number, seconds: number?): boolean
    buffer.fill(block, 0, 0)
    buffer.writef32(block, 0x00, x)
    buffer.writef32(block, 0x04, y)
    buffer.writef32(block, 0x08, z)
    buffer.writef32(block, 0x10, speed)
    buffer.writei32(block, 0x14, if seconds ~= nil then math.max(1, math.floor(seconds * 1000)) else -1)
    buffer.writef32(block, 0x20, ANY_HEADING)
    return (Native.call("TASK::TASK_GO_STRAIGHT_TO_COORD", "h,u64,u64,u64,u64,u64,u64,u64,u64,u64,u64->", ped,
        cell(0), cell(1), cell(2), cell(3), cell(4), cell(5), cell(6), cell(7), cell(8), cell(9)))
end

-- To a place seen by a car: right and ahead of its middle, metres. The car has to stand.
function Walking.to_side(ped: string, car: string, right: number, ahead: number, speed: number, seconds: number?): boolean
    local ok, x, y = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", car, right, ahead, 0)
    local _, _, z = Native.position(ped)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or z == nil then
        return false
    end
    return Walking.to(ped, x, y, z, speed, seconds)
end

return Walking
