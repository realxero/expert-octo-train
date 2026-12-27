--!strict
-- The radar of the patrol car: how fast the car in front of you and the one behind you drive, and what their street allows.
-- It runs by itself in a car whose lights are yours, on duty. In front it reads the car the stop key would take (the same
-- score as stop/target), behind you the same the other way round. It reaches as far as the game's list of cars, 45 m.
--
-- The limit is what the last sign you drove past says (world/signs), until you turn into another street. There the signs seen on
-- it before count. Until one was seen it is what signs mostly say where the game
-- has such a number for its traffic (Street.usual), and the HUD says EST.
-- Streets have short pieces without a name (log, 2026-12-27). There the street before goes on. So it does while you are out of
-- the car.
--
-- The game's traffic does not go by the signs: it does 28 to 38 mph, 41 at most, where they say 25 or 30, and up
-- to 61 where they say 55 (videos, 2026-12-25 and 26). So a car is speeding only when it is clearly faster than the sign and than
-- the traffic there (`line`). How much is over is counted
-- from the limit.
--
-- The HUD shows State.now.radar. For the traffic stop there is Radar.of(car): the worst reading of that car in the last two
-- minutes, so that somebody who raced past still counts as speeding once you have caught up with them.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Signs = require("lfr/world/signs")
local Street = require("lfr/world/street")
local Driving = require("lfr/stop/driving")
local Target = require("lfr/stop/target")

local Radar = { name = "radar", start = nil :: any, tick = nil :: any, stop = nil :: any }

local CHECK_S = 0.25
local OVER_MPH = 5 -- so much above the line is speeding. Below that it may as well be the rounding
local TRAFFIC_MPH = 40 -- what traffic does in town, also where the game's own number is 50
local HIGHWAY_MPH = 50 -- under a limit like this traffic does drive up to the game's number
local STILL_MS = 0.5
local LAST_M = 3000 -- so far the last sign counts
local SURE = 4 -- looks in a row that say the same street: on a crossing the name jumps
local SAME_WAY = 0.8 -- cosine: a car that drives along your street
local GAP_M = 300 -- so far a street goes on where the game has no name
local AWAY_M = 50 -- the car is somewhere else when you get in again
local HOLD_S = 3 -- the limit of your own street stays this long when the game has no answer, on a crossing for one
local KEEP_S = 120
local MAX_KEPT = 40
local LOG_S = 10

local now = State.now
local radar = now.radar
local wait = 0.0
local limit_at = -math.huge
local street: number?, heard: number?, times = nil, nil, 0
local passed: { mph: number, x: number, y: number, street: number? }? = nil -- the last sign you drove past
local at_x, at_y = 0.0, 0.0 -- where the car was at the last look
local named: { street: number, x: number, y: number, fast: boolean }? = nil -- the last street with a name
local logged_at, logged_limit = -math.huge, nil :: number?

type Kept = { reading: Types.RadarReading, model: string? }
local kept: { [string]: Kept } = {}

local function above(r: Types.RadarReading): number
    return r.mph - (r.line or math.huge) -- without a limit any reading with one is worse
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
    radar.on, radar.limit, radar.posted, radar.front, radar.rear = false, nil, false, nil, nil
    limit_at = -math.huge
end

local function lost()
    street, heard, times, named = nil, nil, 0, nil
end

local function within(x: number, y: number, px: number, py: number, m: number): boolean
    return (px - x) ^ 2 + (py - y) ^ 2 <= m * m
end

-- The street you are on, or the one before where there is no name. Not from a street onto a highway or back. nil: none.
local function road(x: number, y: number, game: number?): number?
    local fast = (game or 0) >= HIGHWAY_MPH
    if street ~= nil then
        named = { street = street, x = x, y = y, fast = fast }
        return street
    end
    local n = named
    return if n ~= nil and n.fast == fast and within(x, y, n.x, n.y, GAP_M) then n.street else nil
end

-- The limit by the signs for the street you are on. game: its number there.
local function by_signs(x: number, y: number, z: number, fx: number, fy: number, game: number?): number?
    local on = road(x, y, game)
    local beside = Signs.beside(x, y, z, fx, fy, street)
    if beside ~= nil then
        passed = { mph = beside, x = x, y = y, street = on }
    end
    local last = passed
    if last ~= nil and last.street == on and within(x, y, last.x, last.y, LAST_M) then
        return last.mph
    end
    if on ~= nil then
        passed = nil
    end
    return Signs.limit(x, y, fx, fy, on)
end

type Hit = { car: string, x: number, y: number, z: number, fx: number, fy: number, score: number }

-- The street you are on, once the game has said the same one a few times.
local function hear(x: number, y: number, z: number)
    local name = Signs.street(x, y, z)
    times = if name == heard then times + 1 else 1
    heard = name
    if times >= SURE then
        street = name
    end
end

local function game_says(car: string, x: number, y: number, z: number, fx: number, fy: number): number?
    return Street.of_car(car) or Street.limit(x, y, z, fx, fy)
end

-- fx, fy: where you look. Whoever drives along your street has your limit.
local function limit_for(hit: Hit, game: number?, fx: number, fy: number): (number?, boolean)
    if math.abs(fx * hit.fx + fy * hit.fy) >= SAME_WAY then
        return radar.limit, radar.posted
    end
    local posted = Signs.limit(hit.x, hit.y, hit.fx, hit.fy, Signs.street(hit.x, hit.y, hit.z))
    if posted ~= nil then
        return posted, true
    end
    return Street.usual(game), false
end

-- The limit or the traffic, whichever is faster. game: its number for that car.
local function line_for(limit: number?, game: number?): number?
    if limit == nil then
        return nil
    elseif limit >= HIGHWAY_MPH then
        return math.max(limit, game or limit)
    end
    return math.max(limit, math.min(game or TRAFFIC_MPH, TRAFFIC_MPH))
end

local function read(hit: Hit?, side: string, fx: number, fy: number): Types.RadarReading?
    if hit == nil then
        return nil
    end
    local mph = math.floor(Driving.speed(hit.car) * Street.MPH + 0.5)
    local game = game_says(hit.car, hit.x, hit.y, hit.z, hit.fx, hit.fy)
    local limit, posted = limit_for(hit, game, fx, fy)
    local line = line_for(limit, game)
    local r: Types.RadarReading = { car = hit.car, side = side, mph = mph, limit = limit, posted = posted,
        line = line, over = line ~= nil and mph >= line + OVER_MPH, at = now.clock }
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
    if not within(x, y, at_x, at_y, AWAY_M) then
        lost()
    end
    at_x, at_y = x, y
    hear(x, y, z)
    Signs.look(x, y, z, fx, fy, if street == heard then street else nil, Driving.speed(mine) < STILL_MS)
    local game = game_says(mine, x, y, z, fx, fy)
    local posted = by_signs(x, y, z, fx, fy, game)
    local limit = posted or Street.usual(game)
    if limit ~= nil then
        radar.limit, radar.posted, limit_at = limit, posted ~= nil, now.clock
    elseif now.clock - limit_at > HOLD_S then
        radar.limit, radar.posted = nil, false
    end
    radar.on, radar.front, radar.rear = true, read(front, "front", fx, fy), read(rear, "rear", fx, fy)
    if radar.limit ~= logged_limit and now.clock - logged_at > LOG_S then
        logged_at, logged_limit = now.clock, radar.limit
        Log.info(string.format("radar: the limit here is %s, by %s; the game says %s for the car and %s for the road, at %.0f, %.0f, street %08X",
            tostring(radar.limit), if radar.posted then "a sign" else "the game", tostring(Street.of_car(mine)),
            tostring(Street.limit(x, y, z, fx, fy)), x, y, street or 0))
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
    lost()
    passed = nil
    table.clear(kept)
end

return Radar :: typeof(Radar) & Types.Module
