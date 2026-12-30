--!strict
-- Where a unit of the backup starts, and where it stops. Looking for a start on roads around you that you cannot see, with the
-- lane towards you before others, is after Florinida FR by ItsMK1 (GPL-3.0). The numbers are ours.
local Ground = require("lfr/calls/ground")
local Native = require("lfr/world/native")

local Roads = {}

export type Spot = { x: number, y: number, z: number, heading: number }
export type Search = {
    x: number, y: number, z: number, asked: number, found: { { spot: Spot, cost: number } },
    wide: boolean, none: number, off: number, unfit: number, -- the last three: why there is no start, for the log
}

local RINGS = { 90, 130, 170 }
local WAYS = 8
-- Where there are few roads, or they are higher or lower than you.
local WIDE_RINGS = { 80, 110, 150, 200, 250 }
local WIDE_PROBE_M, WIDE_LEVEL_M, WIDE_SLOPE = 120, 12, 0.2
local ASK_A_TICK = 4
local PROBE_M = 45 -- a road further than this from where it was looked for is another one's answer
local FROM_ME_M = 70 -- never closer, or it would come out of nowhere
local SAME_M = 5
local LEVEL_M, SLOPE = 4, 0.1
local CAR_M = 5
Roads.SEEN_COST = 400 -- more than any other cost: only when there is nothing out of sight
local WISH_M = 130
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

local function level(s: Search, spot: Spot, far: number): boolean
    return math.abs(spot.z - s.z) <= (if s.wide then WIDE_LEVEL_M + far * WIDE_SLOPE else LEVEL_M + far * SLOPE)
end

function Roads.visible(spot: { x: number, y: number, z: number }): boolean
    local ok, seen = Native.call("CAMERA::IS_SPHERE_VISIBLE", "v3,f32->b", spot.x, spot.y, spot.z + 1, CAR_M)
    return not ok or seen ~= false
end

-- How well a unit can start there, lower is better. nil = not there.
local function cost(s: Search, spot: Spot, me: string): number?
    local dx, dy = s.x - spot.x, s.y - spot.y
    local far = math.sqrt(dx * dx + dy * dy)
    if far < FROM_ME_M or not level(s, spot, far) or Ground.taken(spot.x, spot.y, spot.z + 1, CAR_M, me) then
        return nil
    end
    local towards = (-math.sin(spot.heading) * dx + math.cos(spot.heading) * dy) / far -- 1: straight at you
    return (1 - towards) * 60 + math.abs(far - WISH_M) * 0.4 + (if Roads.visible(spot) then Roads.SEEN_COST else 0)
end

function Roads.search(x: number, y: number, z: number, wide: boolean?): Search
    return { x = x, y = y, z = z, asked = 0, found = {}, wide = wide == true, none = 0, off = 0, unfit = 0 }
end

function Roads.why(s: Search): string
    return string.format("asked %d at %.0f, %.0f, %d without a road, %d too far off, %d too close, not level or taken, %d good",
        s.asked, s.x, s.y, s.none, s.off, s.unfit, #s.found)
end

-- One tick of searching. True when it is done: s.found has the best start first, and is empty when there is none.
function Roads.step(s: Search, me: string): boolean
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
        local c = if known then nil else cost(s, spot, me)
        if c ~= nil then
            table.insert(s.found, { spot = spot, cost = c })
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
    local road = Roads.closest(x, y, z)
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

return Roads
