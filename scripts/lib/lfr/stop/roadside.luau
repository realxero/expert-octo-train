--!strict
-- Where a car that you pull over is to stand: at the side of its road as the game knows it, never in a crossing.
-- Before, it was always a point ahead and 4 m to the right of where the car pointed. At a light that is the middle of the
-- crossing, in a bend a hedge, and in a turn the sidewalk (videos of 2026-12-27).
--
-- That bit 0x80 of a road point means a crossing is from GTA V and fits what VISE read in the game's code, but it is not
-- confirmed in the game. So a car held at a red light only gets a place before the crossing when the game showed that crossing.
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")

local Roadside = {}

export type Spot = {
    x: number, y: number, z: number,
    fx: number, fy: number, -- along the road there
    ahead: number,
}

local STEP_M, STEPS = 8, 6
local CLEAR_M = 8 -- so much further on there is no crossing either
local CROSSING = 0x80
local NODE_M, LEVEL_M, SLOPE = 20, 4, 0.1
local TURNING_M = 10 -- the road this close must run the way the car points, or it is turning
local SAME_WAY = 0.8 -- cosine
local SIDE_MIN_M, SIDE_MAX_M, SIDE_ALONG_M = 1.6, 13, 8 -- from the far left one of three lanes it is 11 m
local MIDDLE_M = 0.5 -- the side of the road is right of its middle, or it is the one of the oncoming traffic
local LANES_M, BESIDE_M = 9, 12 -- a road point this close tells where the road is: we stay right of its middle
local FREE_M = 4.5 -- no other car this close to the place
local ANGLE = 0.30 -- about 17 degrees of lateral travel, before handing the route to traffic

local out, head, flags = buffer.create(32), buffer.create(16), buffer.create(16)

function Roadside.crossing(x: number, y: number, z: number): boolean
    buffer.fill(head, 0, 0)
    buffer.fill(flags, 0, 0)
    local ok, found = Native.call("PATH::GET_VEHICLE_NODE_PROPERTIES", "v3,buf,buf->b", x, y, z, head, flags)
    return ok and found == true and bit32.band(buffer.readu32(flags, 0), CROSSING) ~= 0
end

function Roadside.at_red(car: string): boolean
    local ok, red = Native.call("VEHICLE::IS_VEHICLE_STOPPED_AT_TRAFFIC_LIGHTS", "h->b", car)
    return ok and red == true
end

-- The way the closest road runs, turned to (fx, fy) as well as it can be, and how far away it is. Its middle stays in `out`.
local function road(x: number, y: number, z: number, fx: number, fy: number): (number?, number, number)
    buffer.fill(out, 0, 0)
    buffer.fill(head, 0, 0)
    local ok, found = Native.call("PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING", "v3,buf,buf,i32->b", x, y, z, out, head, 1)
    local h = buffer.readf32(head, 0) -- radians
    local dx, dy, dz = buffer.readf32(out, 0) - x, buffer.readf32(out, 4) - y, buffer.readf32(out, 8) - z
    local far = math.sqrt(dx * dx + dy * dy)
    if not ok or found ~= true or h ~= h or far > NODE_M or math.abs(dz) > LEVEL_M then
        return nil, fx, fy
    end
    local rx, ry = -math.sin(h), math.cos(h)
    if rx * fx + ry * fy < 0 then
        rx, ry = -rx, -ry
    end
    return far, rx, ry
end

-- mx, my: the middle of the road, where it is known.
local function side(x: number, y: number, z: number, fx: number, fy: number, ahead: number, mx: number?, my: number?): (number?, number, number)
    buffer.fill(out, 0, 0)
    local ok, found = Native.call("PATH::GET_POSITION_BY_SIDE_OF_ROAD", "v3,i32,buf->b", x, y, z, 0, out)
    if not ok or found ~= true then
        return nil, 0, 0
    end
    local sx, sy, sz = buffer.readf32(out, 0), buffer.readf32(out, 4), buffer.readf32(out, 8)
    local dx, dy = sx - x, sy - y
    local right, along = dx * fy - dy * fx, dx * fx + dy * fy
    if mx ~= nil and my ~= nil and (sx - mx) * fy - (sy - my) * fx < MIDDLE_M then
        return nil, 0, 0
    end
    if right >= SIDE_MIN_M and right <= SIDE_MAX_M and math.abs(along) <= SIDE_ALONG_M and ahead + along >= STEP_M
        and math.abs(sz - z) <= LEVEL_M + ahead * SLOPE then
        return sx, sy, sz
    end
    return nil, 0, 0
end

local function cars_around(me: string): { { number } }
    local list: { { number } } = {}
    local driver = Native.driver(me)
    if driver == nil then return list end
    for _, car in Nearby.vehicles(driver) do
        local x, y, z = Native.position(car)
        if car ~= me and x ~= nil and y ~= nil and z ~= nil then
            table.insert(list, { x, y, z })
        end
    end
    return list
end

local function free(cars: { { number } }, x: number, y: number, z: number): boolean
    for _, c in cars do
        if (c[1] - x) ^ 2 + (c[2] - y) ^ 2 < FREE_M ^ 2 and math.abs(c[3] - z) < LEVEL_M then
            return false
        end
    end
    return true
end

-- Park parallel to the road. A lateral correction needs a long approach, even for a car
-- already stopped in a queue. Never let the driving task aim across the bonnet.
function Roadside.shallow(x: number, y: number, fx: number, fy: number, sx: number, sy: number): boolean
    local along = (sx - x) * fx + (sy - y) * fy
    local right = (sx - x) * fy - (sy - y) * fx
    return along >= 12 and along <= 55 and right >= 1.4 and right <= along * ANGLE
end

-- The same occupancy and visibility questions used for callout placement in calls/ground.
-- Check the full bay and the diagonal approach, including somebody who just walked out.
-- An unanswered probe is a reason to keep going. A line of sight is not a collision sweep.
function Roadside.clear(car: string, x: number, y: number, z: number, s: Spot): boolean
    local function empty(px: number, py: number, pz: number): boolean
        local ok, busy = Native.call("MISC::IS_POSITION_OCCUPIED", "v3,f32,b,b,b,b,b,h,b->b",
            px, py, pz, 1.65, false, true, true, false, false, car, false)
        return ok and busy == false
    end
    for _, offset in { 0, 2.6, -2.6 } do
        local ax, ay = s.x + offset * s.fx, s.y + offset * s.fy
        if not empty(ax, ay, s.z) then return false end
        -- Check the inside wheels for road and the outer edge for a wall or fence.
        local road, on = Native.call("PATH::IS_POINT_ON_ROAD", "v3->b", ax - s.fy, ay + s.fx, s.z)
        if not road or on ~= true then return false end
        local sight, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD", "h,v3,b,b->b",
            car, ax + s.fy, ay - s.fx, s.z + 0.7, true, false)
        if not sight or clear ~= true then return false end
    end
    local length = math.sqrt((s.x - x)^2 + (s.y - y)^2)
    for d = 4, math.min(length - 2, 55), 3 do
        local f = d / length
        if not empty(x + f * (s.x - x), y + f * (s.y - y), z + f * (s.z - z)) then return false end
    end
    return true
end

-- The first good place for that car, which points along (fx, fy), at least `nearest` metres ahead. Without one it has to drive
-- on, and the second value says why. straight: it surely does not turn, whatever way the closest road runs.
function Roadside.look(car: string, x: number, y: number, z: number, fx: number, fy: number, nearest: number, straight: boolean?): (Spot?, string)
    if Roadside.crossing(x, y, z) then
        return nil, "in a crossing"
    end
    local start_fx, start_fy = fx, fy
    local far, rx, ry = road(x, y, z, fx, fy)
    if far ~= nil and rx * fx + ry * fy >= SAME_WAY then
        fx, fy = rx, ry
    elseif far ~= nil and far <= TURNING_M and not straight then
        return nil, "in a turn"
    end
    local red = Roadside.at_red(car)
    local best: Spot? = nil
    local px, py, ahead = x, y, 0
    local crossing = false
    local cars = cars_around(car)
    while ahead < nearest + STEP_M * (STEPS - 1) do
        ahead += STEP_M
        px, py = px + fx * STEP_M, py + fy * STEP_M
        far, rx, ry = road(px, py, z, fx, fy)
        local mx: number?, my: number? = nil, nil
        if far ~= nil and rx * fx + ry * fy >= SAME_WAY then
            fx, fy = rx, ry
            local ox, oy = buffer.readf32(out, 0), buffer.readf32(out, 4)
            if far <= BESIDE_M then
                mx, my = ox, oy
                local right = (px - ox) * fy - (py - oy) * fx
                local move = math.clamp(right, 0, LANES_M) - right
                px, py = px + fy * move, py - fx * move
            end
        end
        if Roadside.crossing(px, py, z) or Roadside.crossing(px + fx * CLEAR_M, py + fy * CLEAR_M, z) then
            crossing = true
            break
        end
        if best == nil and ahead >= nearest then
            local sx, sy, sz = side(px, py, z, fx, fy, ahead, mx, my)
            if sx ~= nil and free(cars, sx, sy, sz) and start_fx * fx + start_fy * fy >= 0.90
                and Roadside.shallow(x, y, start_fx, start_fy, sx, sy) and not Roadside.crossing(sx, sy, sz) then
                local bay = { x = sx, y = sy, z = sz, fx = fx, fy = fy, ahead = ahead }
                if Roadside.clear(car, x, y, z, bay) then best = bay end
            end
        end
        if best ~= nil and not red then
            break
        end
    end
    if red and not crossing then
        return nil, "at a red light"
    end
    return best, if crossing then "before a crossing" else "no clear shoulder"
end

return Roadside
