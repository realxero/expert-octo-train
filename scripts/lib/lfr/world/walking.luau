--!strict
-- VISE v0.9.0 and v0.9.10, docs/re-deep/ped-flags-anims-tasks-1.0.2.1.md section 5.3
-- and outfits-and-peds-tasks-1.0.2.1.md. The validator flags the by-value copy even for
-- the documented layout. A name match alone cannot establish compatibility on another build.
-- TASK_FOLLOW_TO_OFFSET_OF_ENTITY with a parked car moved nobody in the game on 2026-12-28.
local Native = require("lfr/world/native")
local Log = require("lfr/core/log")

local Walking = {}

local TASK, HASH = "TASK::TASK_GO_STRAIGHT_TO_COORD", "0xB0E190742894A84B"
local ANY_HEADING = 40000
local block = buffer.create(80)

-- Probe on demand. A missing or mismatched mapping must not trigger a guessed fallback.
function Walking.resolve(): string?
    return if vise.native.available() then vise.native.resolve(TASK) else nil
end

local function fits(n: number): boolean
    return type(n) == "number" and math.abs(n) <= 3.4028234663852886e38 -- largest finite f32
end

local function live(entity: string): boolean
    return vise.native.handle_valid(entity) and Native.exists(entity)
end

local function ready(ped: string, speed: number, seconds: number?): boolean
    if not fits(speed) or speed < 1 or speed > 3 then return false end
    if seconds ~= nil and (not fits(seconds) or seconds <= 0 or seconds * 1000 >= 2147483648) then return false end
    local ok, hash = pcall(Walking.resolve)
    if not ok or hash ~= HASH then
        Log.once("walking.profile", "walking: unavailable or unexpected task mapping for game 1.0.2.1, skipping walk")
        return false
    end
    return live(ped)
end

-- Eight bytes of the block, as the game wants them for a u64.
local function cell(i: number): string
    return string.format("0x%08X%08X", buffer.readu32(block, i * 8 + 4), buffer.readu32(block, i * 8))
end

-- The engine copies all ten cells. Keep the timeout in the high half of the speed cell.
-- A successful request still needs the caller's distance and timeout checks.
local function send(ped: string, x: number, y: number, z: number, speed: number, seconds: number?): boolean
    if not fits(x) or not fits(y) or not fits(z) then return false end
    buffer.fill(block, 0, 0)
    buffer.writef32(block, 0x00, x)
    buffer.writef32(block, 0x04, y)
    buffer.writef32(block, 0x08, z)
    buffer.writef32(block, 0x10, speed)
    buffer.writei32(block, 0x14, if seconds ~= nil then math.max(1, math.floor(seconds * 1000)) else -1)
    buffer.writef32(block, 0x20, ANY_HEADING)
    return (Native.call(TASK, "h,u64,u64,u64,u64,u64,u64,u64,u64,u64,u64->", ped,
        cell(0), cell(1), cell(2), cell(3), cell(4), cell(5), cell(6), cell(7), cell(8), cell(9)))
end

-- Speed 1 walks, 2 runs, 3 sprints. Nil seconds requests no timeout.
function Walking.to(ped: string, x: number, y: number, z: number, speed: number, seconds: number?): boolean
    return ready(ped, speed, seconds) and send(ped, x, y, z, speed, seconds)
end

-- A spot in metres right and ahead of a parked car, at the pedestrian's ground level.
function Walking.to_side(ped: string, car: string, right: number, ahead: number, speed: number, seconds: number?): boolean
    if not fits(right) or not fits(ahead) or not ready(ped, speed, seconds) or not live(car) then
        return false
    end
    local ok, x, y = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", car, right, ahead, 0)
    if not ok or type(x) ~= "number" or type(y) ~= "number" then return false end
    local _, _, z = Native.position(ped)
    return z ~= nil and send(ped, x, y, z, speed, seconds)
end

return Walking
