--!strict
-- The radar of the patrol car: how fast the car in front of you and the one behind you drive, and what their street allows.
-- It runs by itself in a car whose lights are yours, on duty. In front it reads the car the stop key would take (the same
-- score as stop/target), behind you the same the other way round. It reaches as far as the game's list of cars, 45 m.
--
-- The HUD shows State.now.radar. For the traffic stop there is Radar.of(car): the worst reading of that car in the last two
-- minutes, so that somebody who raced past still counts as speeding once you have caught up with them.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Street = require("lfr/world/street")
local Driving = require("lfr/stop/driving")
local Target = require("lfr/stop/target")

local Radar = { name = "radar", start = nil :: any, tick = nil :: any, stop = nil :: any }

local CHECK_S = 0.25
local OVER_MPH = 5 -- so much above the limit is speeding. Below that it may as well be the rounding
local HOLD_S = 3 -- the limit of your own street stays this long when the game has no answer, on a crossing for one
local KEEP_S = 120
local MAX_KEPT = 40
local LOG_S = 10

local now = State.now
local radar = now.radar
local wait = 0.0
local limit_at = -math.huge
local logged_at, logged_limit = -math.huge, nil :: number?

type Kept = { reading: Types.RadarReading, model: string? }
local kept: { [string]: Kept } = {}

local function above(r: Types.RadarReading): number
    return r.mph - (r.limit or math.huge) -- without a limit any reading with one is worse
end

local function keep(r: Types.RadarReading)
    local old = kept[r.car]
    if old ~= nil and now.clock - old.reading.at <= KEEP_S and above(old.reading) > above(r) then
        return
    end
    if r.over and (old == nil or not old.reading.over) then
        Log.info(string.format("radar: %s, %d mph where %d are allowed", r.side, r.mph, r.limit or 0))
    end
    kept[r.car] = { reading = r, model = Native.model(r.car) }
end

local function clean()
    local count, oldest, at = 0, nil :: string?, math.huge
    for car, k in kept do
        if now.clock - k.reading.at > KEEP_S then
            kept[car] = nil
        else
            count += 1
            if k.reading.at < at then
                oldest, at = car, k.reading.at
            end
        end
    end
    if count > MAX_KEPT and oldest ~= nil then
        kept[oldest] = nil
    end
end

-- The worst reading of that car in the last two minutes. nil: the radar did not have it. `over` is true when it was speeding.
-- Ask only about a car that still exists.
function Radar.of(car: string): Types.RadarReading?
    local k = kept[car]
    if k == nil or now.clock - k.reading.at > KEEP_S or k.model ~= Native.model(car) then
        return nil
    end
    return k.reading
end

local function off()
    radar.on, radar.limit, radar.front, radar.rear = false, nil, nil, nil
    limit_at = -math.huge
end

type Hit = { car: string, x: number, y: number, z: number, fx: number, fy: number, score: number }

local function read(hit: Hit?, side: string): Types.RadarReading?
    if hit == nil then
        return nil
    end
    local mph = math.floor(Driving.speed(hit.car) * Street.MPH + 0.5)
    local limit = Street.limit(hit.x, hit.y, hit.z, hit.fx, hit.fy)
    local r: Types.RadarReading = { car = hit.car, side = side, mph = mph, limit = limit,
        over = limit ~= nil and mph >= limit + OVER_MPH, at = now.clock }
    keep(r)
    return r
end

local function look(me: string, mine: string)
    local x, y, z = Native.position(mine)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", mine)
    if x == nil or y == nil or z == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number" then
        off()
        return
    end
    local front: Hit?, rear: Hit? = nil, nil
    for _, listed in Nearby.vehicles(me) do
        local driver = if listed ~= mine then Native.driver(listed) else nil
        if driver == nil or driver == me then
            continue
        end
        local car = Native.vehicle(driver) or listed -- the list may hold handles that do not last
        local cx, cy, cz = Native.position(car)
        local ok_f, gx, gy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", car)
        if cx == nil or cy == nil or cz == nil or not ok_f or type(gx) ~= "number" or type(gy) ~= "number" then
            continue
        end
        local dx, dy, dz, along = cx - x, cy - y, cz - z, fx * gx + fy * gy
        local ahead, behind = Target.score(dx, dy, dz, fx, fy, along), Target.score(dx, dy, dz, -fx, -fy, along)
        if ahead ~= nil and (front == nil or ahead < front.score) then
            front = { car = car, x = cx, y = cy, z = cz, fx = gx, fy = gy, score = ahead }
        elseif behind ~= nil and (rear == nil or behind < rear.score) then
            rear = { car = car, x = cx, y = cy, z = cz, fx = gx, fy = gy, score = behind }
        end
    end
    local limit = Street.limit(x, y, z, fx, fy)
    if limit ~= nil then
        radar.limit, limit_at = limit, now.clock
    elseif now.clock - limit_at > HOLD_S then
        radar.limit = nil
    end
    radar.on, radar.front, radar.rear = true, read(front, "front"), read(rear, "rear")
    if radar.limit ~= logged_limit and now.clock - logged_at > LOG_S then
        logged_at, logged_limit = now.clock, radar.limit
        Log.info(string.format("radar: the limit here is %s, at %.0f, %.0f", if radar.limit ~= nil then radar.limit .. " mph" else "unknown", x, y))
    end
end

function Radar.tick(dt: number)
    wait -= dt
    if wait > 0 then
        return
    end
    wait = CHECK_S
    clean()
    local me = now.player.ped
    local mine = if me ~= nil and now.duty.on and now.player.visible then Native.vehicle(me) else nil
    if me == nil or mine == nil or mine ~= now.lights.car or Native.is_dead(me) then
        off()
        return
    end
    look(me, mine)
end

function Radar.stop()
    off()
    table.clear(kept)
end

return Radar :: typeof(Radar) & Types.Module
