--!strict
-- Finds a place for the patrol car. The game only knows the roads around the point it is asked about, and at some
-- stations it answers "none" although a street is in sight. So it is asked again from points farther and farther out,
-- a few each tick. Where the next road is a long way off, open ground close to the player is better.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")

local Parking = {}

export type Spot = { x: number, y: number, z: number, heading: number }
export type Search = {
    ped: string,
    x: number,
    y: number,
    z: number,
    ring: number,
    way: number, -- which of the 8 directions comes next
    best: Spot?,
    best_m: number,
    asked: number,
    answered: number,
}

local RINGS = { 0, 40, 80, 140, 220, 320 }
local WAYS = 8
local ASK_A_TICK = 8
local ROAD_M = 400
local ROAD_HEIGHT_M = 60
local CLOSE_M = 130 -- a road this close is taken before any open ground
local FREE_M = 5 -- to the next car
local STEP_M = 7 -- how far to move back when the place is taken

-- Open ground: flat, as high as the player's feet, and with nothing above it.
local GROUND_RINGS = { 7, 11, 16, 22, 30 }
local GROUND_WAYS = 12
local ABOVE_M = 45
local FLAT_M = 0.45
local STAIRS_M = 2.5
local HALF_LONG, HALF_WIDE = 3.2, 1.6

local node, head = buffer.create(32), buffer.create(16)
local ground, normal = buffer.create(16), buffer.create(32)

local function flat(x: number, y: number, ox: number, oy: number): number
    return math.sqrt((x - ox) ^ 2 + (y - oy) ^ 2)
end

local function read_point(): (number, number, number)
    return buffer.readf32(node, 0), buffer.readf32(node, 4), buffer.readf32(node, 8)
end

function Parking.search(ped: string): Search?
    local x, y, z = Native.position(ped)
    if x == nil or y == nil or z == nil then
        return nil
    end
    return { ped = ped, x = x, y = y, z = z, ring = 1, way = 0, best = nil, best_m = ROAD_M, asked = 0, answered = 0 }
end

local function ask(s: Search, x: number, y: number)
    for flags = 1, 0, -1 do
        buffer.fill(node, 0, 0)
        buffer.fill(head, 0, 0)
        s.asked += 1
        local ok, found = Native.call("PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING", "v3,buf,buf,i32->b", x, y, s.z, node,
            head, flags)
        if ok and found == true then
            s.answered += 1
            local rx, ry, rz = read_point()
            local h = buffer.readf32(head, 0) -- radians
            local m = flat(rx, ry, s.x, s.y)
            if h == h and m < s.best_m and math.abs(rz - s.z) <= ROAD_HEIGHT_M then
                s.best, s.best_m = { x = rx, y = ry, z = rz, heading = h }, m
            end
            return
        end
    end
end

local function cars_around(ped: string): { { number } }
    local list: { { number } } = {}
    for _, car in Nearby.vehicles(ped) do
        local cx, cy = Native.position(car)
        if cx ~= nil and cy ~= nil then
            table.insert(list, { cx, cy })
        end
    end
    return list
end

local function is_free(cars: { { number } }, x: number, y: number, m: number): boolean
    for _, c in cars do
        if flat(c[1], c[2], x, y) <= m then
            return false
        end
    end
    return true
end

-- The side of that road, in the direction of the traffic and with room for a car.
local function beside(s: Search, road: Spot): Spot
    local x, y, z, h = road.x, road.y, road.z, road.heading
    buffer.fill(node, 0, 0)
    local ok, side = Native.call("PATH::GET_POSITION_BY_SIDE_OF_ROAD", "v3,i32,buf->b", x, y, z, 0, node)
    local sx, sy, sz = read_point()
    if ok and side == true and flat(sx, sy, x, y) <= 15 and math.abs(sz - z) <= ROAD_HEIGHT_M then
        x, y, z = sx, sy, sz
    else
        x, y = x + math.cos(h) * 3, y + math.sin(h) * 3 -- to the right of the lane
    end
    local cars = cars_around(s.ped)
    for _ = 1, 5 do
        if is_free(cars, x, y, FREE_M) then
            break
        end
        x, y = x + math.sin(h) * STEP_M, y - math.cos(h) * STEP_M
    end
    return { x = x, y = y, z = z + 0.5, heading = h }
end

-- The ground there, seen from high above: a roof or a tree in between counts as the ground, and so does not fit.
local function ground_at(x: number, y: number, z: number): number?
    buffer.fill(ground, 0, 0)
    local ok, hit = Native.call("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, z + ABOVE_M, ground, normal)
    local g = buffer.readf32(ground, 0)
    return if ok and hit == true and g == g then g else nil
end

local function open_ground(s: Search): Spot?
    local cars = cars_around(s.ped)
    for _, r in GROUND_RINGS do
        for i = 0, GROUND_WAYS - 1 do
            local a = i / GROUND_WAYS * 2 * math.pi
            local x, y = s.x + math.cos(a) * r, s.y + math.sin(a) * r
            local g = if is_free(cars, x, y, FREE_M + 1) then ground_at(x, y, s.z) else nil
            if g ~= nil and math.abs(g - (s.z - 1)) <= STAIRS_M then
                local fits = true
                -- the car stands across the line to the player, so its corners are easy to say
                for _, c in { { HALF_LONG, HALF_WIDE }, { HALF_LONG, -HALF_WIDE }, { -HALF_LONG, HALF_WIDE }, { -HALF_LONG, -HALF_WIDE } } do
                    local cx = x - math.sin(a) * c[1] + math.cos(a) * c[2]
                    local cy = y + math.cos(a) * c[1] + math.sin(a) * c[2]
                    local cg = ground_at(cx, cy, s.z)
                    fits = fits and cg ~= nil and math.abs(cg - g) <= FLAT_M
                end
                if fits then
                    return { x = x, y = y, z = g + 0.7, heading = a }
                end
            end
        end
    end
    return nil
end

-- One tick of searching. done = true: this is the answer, nil when there is no place at all.
function Parking.step(s: Search): (boolean, Spot?)
    for _ = 1, ASK_A_TICK do
        local r = RINGS[s.ring]
        if r == nil then
            break
        end
        local a = s.way / WAYS * 2 * math.pi
        ask(s, s.x + math.cos(a) * r, s.y + math.sin(a) * r)
        s.way += 1
        if s.way >= WAYS or r == 0 then
            s.ring, s.way = s.ring + 1, 0
            if s.best ~= nil and s.best_m <= CLOSE_M then
                break
            end
        end
    end
    local road = s.best
    -- a ring is finished before its answer counts: another point of it may know a closer road
    if road ~= nil and s.best_m <= CLOSE_M and s.way == 0 then
        Log.info(string.format("parking: road %.0f m away, asked %d times, %d answers", s.best_m, s.asked, s.answered))
        return true, beside(s, road)
    elseif RINGS[s.ring] ~= nil then
        return false, nil
    end
    local open = open_ground(s)
    Log.info(string.format("parking: at %.0f, %.0f: road %s, asked %d times, %d answers, open ground %s", s.x, s.y,
        if road ~= nil then string.format("%.0f m away", s.best_m) else "none", s.asked, s.answered,
        if open ~= nil then "yes" else "no"))
    if open ~= nil then
        return true, open
    end
    return true, if road ~= nil then beside(s, road) else nil
end

return Parking
