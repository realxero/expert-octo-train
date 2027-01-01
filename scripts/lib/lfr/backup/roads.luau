--!strict
-- Where a unit of the backup starts, and where it stops. Looking for a start on roads around you that you cannot see, with the
-- lane towards you before others, is after Florinida FR by ItsMK1 (GPL-3.0). The numbers are ours.
local Ground = require("lfr/calls/ground")
local Roadside = require("lfr/stop/roadside")
local Native = require("lfr/world/native")

local Roads = {}

export type Spot = { x: number, y: number, z: number, heading: number }
type Point = { x: number, y: number, z: number }
-- seen: you could see it come from nowhere there
export type Start = { spot: Spot, cost: number, seen: boolean, near: boolean?, traced: boolean? }
export type Search = {
    x: number, y: number, z: number, asked: number, found: { Start },
    goal: Point?, -- where the unit is wanted
    routed: boolean, freeway: boolean, traced: number, wide: boolean, none: number, off: number, unfit: number, -- the last three: why there is no start, for the log
}

local RINGS = { 90, 130, 170 }
local WAYS = 8
-- Where there are few roads, or they are higher or lower than you.
local WIDE_RINGS = { 80, 110, 150, 200, 250 }
local WIDE_PROBE_M, WIDE_LEVEL_M, WIDE_SLOPE = 120, 12, 0.2
local ASK_A_TICK = 4
local PROBE_M = 45 -- a road further than this from where it was looked for is another one's answer
local FROM_ME_M = 70 -- normal starts
local HIDDEN_M = 25 -- only a screened, streamed recovery on the same approach
local SAME_M = 5
local LEVEL_M, SLOPE = 4, 0.1
local CAR_M = 5
Roads.SEEN_COST = 400 -- more than any other cost: only when there is nothing out of sight
local WISH_M = 95
-- Back along the road that leads to the scene, so that the unit only has to drive on. Units that started on a road pointing
-- the right way still went onto the freeway and away from you (seen in game, 2026-12-31).
local TRACE_M, TRACE_MAX_M, TRACE_MIN_M, TRACE_MISS_M, TRACE_CLOSER_M = 25, 280, 80, 12, 11
local TRACE_LEVEL_M, BEND = 5, 0.5
local TRACE_COST, FAR_SEEN_M, FAR_SEEN_COST = -200, 170, 60
local FREEWAY = 0x40 -- the flag of a freeway in the GTA games before; VISE's notes on this one agree
local BEHIND_M = 9 -- from the middle of your car to the middle of theirs
local MY_CAR_M = 40 -- your patrol car counts as the scene this close to you
local LANE_M = 15
local SIDE_M = 15

local node, head = buffer.create(32), buffer.create(16)

-- The closest point of the road net. Its heading is the way the traffic goes, in radians.
function Roads.closest(x: number, y: number, z: number): Spot?
    for flags = 1, 0, -1 do
        buffer.fill(node, 0, 0)
        buffer.fill(head, 0, 0)
        local ok, found = Native.call("PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING", "v3,buf,buf,i32->b", x, y, z, node, head, flags)
        local h = buffer.readf32(head, 0)
        if ok and found == true and h == h then
            return { x = buffer.readf32(node, 0), y = buffer.readf32(node, 4), z = buffer.readf32(node, 8), heading = h }
        end
    end
    return nil
end

local density, flags = buffer.create(16), buffer.create(16)
local function road_kind(spot: Spot): boolean?
    buffer.fill(flags, 0, 0)
    local ok, found = Native.call("PATH::GET_VEHICLE_NODE_PROPERTIES", "v3,buf,buf->b", spot.x, spot.y, spot.z, density, flags)
    if not ok or found ~= true then return nil end
    return bit32.band(buffer.readu32(flags, 0), FREEWAY) ~= 0
end

local function freeway(spot: Spot): boolean
    return road_kind(spot) == true
end

local function level(s: Search, spot: Spot, far: number): boolean
    if s.routed then return math.abs(spot.z - s.z) <= 5 end
    return math.abs(spot.z - s.z) <= (if s.wide then WIDE_LEVEL_M + far * WIDE_SLOPE else LEVEL_M + far * SLOPE)
end

function Roads.visible(spot: { x: number, y: number, z: number }): boolean
    local ok, seen = Native.call("CAMERA::IS_SPHERE_VISIBLE", "v3,f32->b", spot.x, spot.y, spot.z + 1, CAR_M)
    return not ok or seen ~= false
end

-- A map query can land on the deck overhead or on a parallel ramp. Probe either side
-- for an access road on the incident's level. Keep a freeway scene on its own road.
function Roads.access(x: number, y: number, z: number): Spot?
    local first = Roads.closest(x, y, z)
    local good = first ~= nil and math.abs(first.z - z) <= LEVEL_M
    if first ~= nil and good and (not freeway(first) or (x - first.x)^2 + (y - first.y)^2 <= 4^2) then
        return first
    end
    local best: Spot? = nil
    local score = math.huge
    for i = 0, WAYS - 1 do
        local angle = i * 2 * math.pi / WAYS
        local lane = Roads.closest(x + 18 * math.cos(angle), y + 18 * math.sin(angle), z)
        if lane == nil or math.abs(lane.z - z) > LEVEL_M then continue end
        local d = (x - lane.x)^2 + (y - lane.y)^2
        if d <= 25^2 and d < score and not freeway(lane) then
            best, score = lane, d
        end
    end
    return best or (if good then first else nil)
end

-- How well a unit can start there, lower is better. nil = not there.
local function cost(s: Search, spot: Spot, me: string, seen: boolean): number?
    local dx, dy = s.x - spot.x, s.y - spot.y
    local far = math.sqrt(dx * dx + dy * dy)
    if far < FROM_ME_M or not level(s, spot, far) or (s.routed and (s.freeway ~= freeway(spot) or Roadside.crossing(spot.x, spot.y, spot.z)))
        or Ground.taken(spot.x, spot.y, spot.z + 1, CAR_M, me) then
        return nil
    end
    local towards = (-math.sin(spot.heading) * dx + math.cos(spot.heading) * dy) / far -- 1: straight at you
    return (1 - towards) * 60 + math.abs(far - WISH_M) * 0.4 + (if seen then Roads.SEEN_COST else 0)
        + (if s.routed then math.abs(spot.z - s.z) * 12 else 0)
end

function Roads.hidden(spot: Spot, me: string): boolean
    local mx, my = Native.position(me)
    return mx ~= nil and my ~= nil and (mx - spot.x)^2 + (my - spot.y)^2 >= HIDDEN_M^2
        and not Roads.visible(spot) and not Roadside.crossing(spot.x, spot.y, spot.z)
        and Ground.vacant(spot.x, spot.y, spot.z + 1, CAR_M, me)
        and Ground.at(spot.x, spot.y, spot.z) ~= nil
end

local function trace(s: Search, goal: Point, me: string, near: boolean?)
    local first = Roads.access(goal.x, goal.y, goal.z)
    if first == nil then
        return
    end
    local kind = road_kind(first)
    if near and kind == nil then return end
    s.freeway = kind == true
    local fx, fy = -math.sin(first.heading), math.cos(first.heading)
    local px, py, pz, lead = first.x, first.y, first.z, 0
    while lead < (if near then 65 else TRACE_MAX_M) do
        local n = Roads.closest(px - fx * TRACE_M, py - fy * TRACE_M, pz)
        if n == nil or (if near then road_kind(n) ~= s.freeway else freeway(n) ~= s.freeway) or math.abs(n.z - first.z) > TRACE_LEVEL_M then
            return
        end
        local dx, dy = px - n.x, py - n.y
        local d = math.sqrt(dx * dx + dy * dy)
        if d < TRACE_CLOSER_M or d > TRACE_M + TRACE_MISS_M or math.abs(n.z - pz) > TRACE_LEVEL_M or (dx * fx + dy * fy) / d < BEND then
            return -- it ends, or this is another road
        end
        fx, fy = dx / d, dy / d
        px, py, pz = n.x, n.y, n.z
        lead += d
        if near then
            if lead >= 22 and lead <= 65 and -math.sin(n.heading) * fx + math.cos(n.heading) * fy >= BEND
                and Roads.hidden(n, me) then
                table.insert(s.found, { spot = n, seen = false, near = true, traced = true, cost = math.abs(lead - 44) })
            end
            continue
        end
        local mx, my = Native.position(me)
        local mine = if mx ~= nil and my ~= nil then math.sqrt((mx - n.x) ^ 2 + (my - n.y) ^ 2) else 0
        -- only where the traffic goes that way too, and not in the middle of a crossing
        if lead >= TRACE_MIN_M and mine >= FROM_ME_M and -math.sin(n.heading) * fx + math.cos(n.heading) * fy >= BEND
            and not Roadside.crossing(n.x, n.y, n.z) and not Ground.taken(n.x, n.y, n.z + 1, CAR_M, me) then
            local seen = Roads.visible(n)
            s.traced += 1
            table.insert(s.found, { spot = n, seen = seen, traced = true, cost = TRACE_COST + math.abs(lead - WISH_M) * 0.8
                + (if not seen then 0 elseif mine >= FAR_SEEN_M then FAR_SEEN_COST else Roads.SEEN_COST) })
        end
    end
end

function Roads.search(x: number, y: number, z: number, wide: boolean?, goal: Point?): Search
    return { x = x, y = y, z = z, asked = 0, found = {}, goal = goal, routed = goal ~= nil, freeway = false, traced = 0, wide = wide == true, none = 0, off = 0, unfit = 0 }
end

-- After a failed landing or a stalled approach, trace the final street again.
-- No grid search here. A parallel ramp at the right distance is still the wrong road.
function Roads.recovery(goal: Point, me: string): { Start }
    local s = Roads.search(goal.x, goal.y, goal.z, false, goal)
    trace(s, goal, me, true)
    table.sort(s.found, function(a, b) return a.cost < b.cost end)
    return s.found
end

function Roads.why(s: Search): string
    return string.format("asked %d at %.0f, %.0f, %d without a road, %d too far off, %d too close, not level or taken, %d good, %d of them on the way there",
        s.asked, s.x, s.y, s.none, s.off, s.unfit, #s.found, s.traced)
end

-- One tick of searching. True when it is done: s.found has the best start first, and is empty when there is none.
function Roads.step(s: Search, me: string): boolean
    local goal = s.goal
    if goal ~= nil then
        s.goal = nil
        trace(s, goal, me)
        return false
    end
    for _ = 1, ASK_A_TICK do
        local r = (if s.wide then WIDE_RINGS else RINGS)[s.asked // WAYS + 1]
        if r == nil then
            table.sort(s.found, function(a, b) return a.cost < b.cost end)
            return true
        end
        local a = (s.asked % WAYS) / WAYS * 2 * math.pi
        s.asked += 1
        local x, y = s.x + math.cos(a) * r, s.y + math.sin(a) * r
        local spot = Roads.closest(x, y, s.z)
        if spot == nil then
            s.none += 1
            continue
        elseif (spot.x - x) ^ 2 + (spot.y - y) ^ 2 > (if s.wide then WIDE_PROBE_M else PROBE_M) ^ 2 then
            s.off += 1
            continue
        end
        local known = false
        for _, f in s.found do
            known = known or (f.spot.x - spot.x) ^ 2 + (f.spot.y - spot.y) ^ 2 < SAME_M ^ 2
        end
        local seen = not known and Roads.visible(spot)
        local c = if known then nil else cost(s, spot, me, seen)
        if c ~= nil then
            table.insert(s.found, { spot = spot, cost = c, seen = seen })
        elseif not known then
            s.unfit += 1
        end
    end
    return false
end

-- Where to stop for you: behind your patrol car when it stands at the road close to you, else at the side of the closest
-- road. n: how many others stop there already.
function Roads.scene(x: number, y: number, z: number, car: string?, n: number): Spot?
    if car ~= nil and Native.exists(car) then
        local cx, cy, cz = Native.position(car)
        local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", car)
        if cx ~= nil and cy ~= nil and cz ~= nil and ok and type(fx) == "number" and type(fy) == "number"
            and (cx - x) ^ 2 + (cy - y) ^ 2 <= MY_CAR_M ^ 2 then
            local back = BEHIND_M * (n + 1)
            local bx, by = cx - fx * back, cy - fy * back
            local lane = Roads.closest(bx, by, cz)
            if lane ~= nil and (lane.x - bx) ^ 2 + (lane.y - by) ^ 2 <= LANE_M ^ 2 and math.abs(lane.z - cz) <= LEVEL_M then
                return { x = bx, y = by, z = cz, heading = lane.heading }
            end
        end
    end
    local road = Roads.access(x, y, z)
    if road == nil then
        return nil
    end
    local back = BEHIND_M * n
    local rx, ry = road.x + math.sin(road.heading) * back, road.y - math.cos(road.heading) * back
    buffer.fill(node, 0, 0)
    local ok, side = Native.call("PATH::GET_POSITION_BY_SIDE_OF_ROAD", "v3,i32,buf->b", rx, ry, road.z, 0, node)
    local sx, sy, sz = buffer.readf32(node, 0), buffer.readf32(node, 4), buffer.readf32(node, 8)
    if ok and side == true and (sx - rx) ^ 2 + (sy - ry) ^ 2 <= SIDE_M ^ 2 and math.abs(sz - road.z) <= LEVEL_M then
        return { x = sx, y = sy, z = sz, heading = road.heading }
    end
    return { x = rx, y = ry, z = road.z, heading = road.heading }
end

-- Vehicles can be ordered on different ticks, long before either is
-- physically at the curb. Keep their planned stops apart as well as the
-- cars already parked there. No reservations for a moving pursuit.
type Bay = { goal: Spot, stopped: Spot? }
local bays: { [string]: Bay } = {}
local GAP_M = 8
local function overlaps(at: Spot?, p: Spot): boolean
    return at ~= nil and math.abs(at.z - p.z) < LEVEL_M and (at.x - p.x)^2 + (at.y - p.y)^2 < GAP_M^2
end

local function clear(car: string, p: Spot, confirm: boolean): boolean
    for owner, bay in bays do
        if owner ~= car and (overlaps(bay.goal, p) or overlaps(bay.stopped, p)) then
            return false
        end
    end
    -- Service crews have to get out and work here. Retry unreadable
    -- occupancy on their next tick. Keep the patrol driving policy unchanged.
    if confirm then return Ground.vacant(p.x, p.y, p.z + 1, 3.5, car) end
    return not Ground.taken(p.x, p.y, p.z + 1, 3.5, car)
end

function Roads.release(car: string)
    bays[car] = nil
end

function Roads.parked(car: string)
    local planned = bays[car]
    if planned == nil then return end
    local x, y, z = Native.position(car)
    if x ~= nil and y ~= nil and z ~= nil then
        -- If this car braked short, the next one may brake just as short.
        -- Keep the original aim point as well as the occupied position.
        planned.stopped = { x = x, y = y, z = z, heading = planned.goal.heading }
    end
end

-- An alternative must still be on the same street, facing the same
-- direction and next to a measured curb. Do not move a tow behind its load.
local function adjacent(p: Spot, distance: number, highway: boolean): Spot?
    local x, y = p.x - math.sin(p.heading) * distance, p.y + math.cos(p.heading) * distance
    local lane = Roads.closest(x, y, p.z)
    if lane == nil or math.abs(lane.z - p.z) > 2.5 or math.cos(lane.heading - p.heading) < 0.92
        or (lane.x - x)^2 + (lane.y - y)^2 > 9^2 or freeway(lane) ~= highway
        or Roadside.crossing(lane.x, lane.y, lane.z) then return nil end
    buffer.fill(node, 0, 0)
    local ok, side = Native.call("PATH::GET_POSITION_BY_SIDE_OF_ROAD", "v3,i32,buf->b", lane.x, lane.y, lane.z, 0, node)
    if not ok or side ~= true then return nil end
    local sx, sy, sz = buffer.readf32(node, 0), buffer.readf32(node, 4), buffer.readf32(node, 8)
    if not (math.abs(sz - p.z) < 2.5 and (sx - x)^2 + (sy - y)^2 <= 5^2) then return nil end
    return { x = sx, y = sy, z = sz, heading = lane.heading }
end

function Roads.reserve(car: string, preferred: Spot, ahead: boolean, suitable: ((Spot) -> boolean)?): Spot?
    bays[car] = nil
    if clear(car, preferred, suitable ~= nil) and (suitable == nil or suitable(preferred)) then
        bays[car] = { goal = preferred }
        return preferred
    end
    local highway = freeway(preferred)
    for _, n in { -1, 1, -2, 2, -3, 3 } do
        if ahead and (n < 0 or n > 2) then continue end
        local bay = adjacent(preferred, n * BEHIND_M, highway)
        if bay ~= nil and clear(car, bay, suitable ~= nil) and (suitable == nil or suitable(bay)) then
            bays[car] = { goal = bay }
            return bay
        end
    end
    return nil
end

return Roads
