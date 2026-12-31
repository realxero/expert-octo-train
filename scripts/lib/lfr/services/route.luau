--!strict
-- Looks for a place for a roadblock or a tire strip on the road ahead of somebody who drives away from you. Going along the
-- game's road points on their side of the road, and that nothing is put on a bridge, below a deck or in a crossing, is after
-- Florinida FR by ItsMK1 (GPL-3.0). The numbers are ours, and a place is only taken when all of it was measured.
local Roads = require("lfr/backup/roads")
local Roadside = require("lfr/stop/roadside")
local Native = require("lfr/world/native")

local Route = {}

local STEP_M, MISS_M = 22, 12
local BEND, STRAIGHT = 0.55, 0.95 -- cosine between adjacent steps
local LANE_M, EDGE_M = 2.75, 0.15
Route.GAP_M = 3.2
local BACK_M = 8
local DROP_M, OVER_M = 4, 11

export type Block = { width: number, length: number }
export type Site = {
    x: number, y: number, z: number, -- road centre, on the ground
    fx: number, fy: number, width: number, lead: number,
    angle: number, across: number, -- angle and lateral offset of a blocking car
    back: number, -- zero for a single car, otherwise the second car's forward offset
    back_z: number,
}

local ground, normal = buffer.create(16), buffer.create(32)
local function below(x: number, y: number, z: number): number?
    buffer.fill(ground, 0, 0)
    local ok, there = Native.call("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, z, ground, normal)
    local h = buffer.readf32(ground, 0)
    return if ok and there == true and h == h then h else nil
end

-- Unknown ground or traffic is a reason to try another spot, never permission
-- to place equipment there. Ground.on_road and Ground.taken allow uncertainty.
local function pavement(x: number, y: number, z: number): boolean?
    local ok, road = Native.call("PATH::IS_POINT_ON_ROAD", "v3->b", x, y, z)
    return if ok and type(road) == "boolean" then road else nil
end

-- Refine the kerb to a quarter metre. Whole metre steps used to turn a
-- normal two-lane street into one lane by rounding down on both sides.
local function side(x: number, y: number, z: number, rx: number, ry: number): number?
    local last = 0
    for i = 1, 12 do
        local on = pavement(x + rx * i, y + ry * i, z)
        if on == nil then return nil end
        if not on then
            for _, step in { 0.5, 0.25 } do
                local d = last + step
                local inside = pavement(x + rx * d, y + ry * d, z)
                if inside == nil then return nil end
                if inside then last = d end
            end
            break
        end
        last = i
    end
    return last
end

local function level(x: number, y: number, z: number, rx: number, ry: number, half: number): string?
    local deck = below(x, y, z + OVER_M)
    if deck == nil or math.abs(deck - z) > 1.5 then return "overhead or unloaded" end
    for _, sign in { -1, 1 } do
        local d = math.max(11, half + 4) * sign
        local h = below(x + rx * d, y + ry * d, z + 3)
        -- Buildings can hide the distant probe. Require measured support
        -- outside the actual kerb on both sides, and never ignore a drop.
        if h == nil then
            d = (half + 2.5) * sign
            h = below(x + rx * d, y + ry * d, z + 3)
        end
        if h == nil or h < z - DROP_M then return "bridge or unsupported verge" end
        d = (half - EDGE_M) * sign
        local edge = below(x + rx * d, y + ry * d, z + 1.5)
        if edge == nil or math.abs(edge - z) > 0.65 then return "uneven road" end
    end
    return nil
end

-- Test the footprint and the open lane separately from the next car's
-- location. A strip and a single-car block never need eight extra metres.
local function clear(s: Site, me: string, along: number, z: number, length: number): boolean
    local n = math.ceil(s.width / 2.25)
    local stride = s.width / n
    local rows = math.max(1, math.ceil(length / 2))
    for row = 1, rows do
        local a = along + length * ((row - 0.5) / rows - 0.5)
        for i = 1, n do
            local across = (i - 0.5) * stride - s.width / 2
            local ok, taken = Native.call("MISC::IS_POSITION_OCCUPIED", "v3,f32,b,b,b,b,b,h,b->b",
                s.x + s.fx * a + s.fy * across, s.y + s.fy * a - s.fx * across, z + 0.8,
                1.55, false, true, true, false, false, me, false)
            if not ok or taken ~= false then return false end
        end
    end
    return true
end

-- The measured car, projected across the road at its actual angle. Keep
-- the largest useful angle that still leaves a full escape lane.
local function layout(s: Site, car: Block, me: string): string?
    local span = math.huge
    for _, angle in { 1, 0.75, 0.55, 0.36, 0.24, 0.13, 0.06, 0 } do
        span = car.width * math.cos(angle) + car.length * math.sin(angle)
        if span + EDGE_M + Route.GAP_M <= s.width then
            s.angle = angle
            break
        end
    end
    if span + EDGE_M + Route.GAP_M > s.width then return "no escape lane" end
    local length = car.width * math.sin(s.angle) + car.length * math.cos(s.angle)
    s.across = (s.width - span) / 2 - EDGE_M
    for _, a in { -length / 2, length / 2 } do
        local x, y = s.x + a * s.fx, s.y + a * s.fy
        if Roadside.crossing(x, y, s.z) then return "a crossing" end
        local h = below(x, y, s.z + 1.5)
        if h == nil or math.abs(h - s.z) > 0.5 then return "a slope" end
        for _, d in { -s.width / 2 + EDGE_M, s.width / 2 - EDGE_M } do
            if pavement(x + d * s.fy, y - d * s.fx, h) ~= true then return "road narrows" end
        end
    end
    if not clear(s, me, 0, s.z, length) then return "traffic" end
    if 2 * (span + EDGE_M) + Route.GAP_M > s.width then return nil end
    -- A wide boulevard may take a second car. When only the first position
    -- is clear use that car alone, preserving the measured lane.
    local bx, by = s.x + s.fx * BACK_M, s.y + s.fy * BACK_M
    local bz = below(bx, by, s.z + 1.5)
    if bz == nil or math.abs(bz - s.z) > 0.7 or Roadside.crossing(bx, by, bz) then return nil end
    if level(bx, by, bz, s.fy, -s.fx, s.width / 2) ~= nil then return nil end
    for _, a in { BACK_M - length / 2, BACK_M + length / 2 } do
        local x, y = s.x + a * s.fx, s.y + a * s.fy
        if Roadside.crossing(x, y, bz) then return nil end
        for _, d in { -s.width / 2 + EDGE_M, s.width / 2 - EDGE_M } do
            if pavement(x + d * s.fy, y - d * s.fx, bz) ~= true then return nil end
        end
    end
    if clear(s, me, BACK_M, bz, length) then s.back, s.back_z = BACK_M, bz end
    return nil
end

local function measure(x: number, y: number, z: number, fx: number, fy: number, lead: number,
    me: string, car: Block?): (Site?, string)
    local h = below(x, y, z + 1.5)
    if h == nil or math.abs(h - z) > 1.5 then return nil, "not loaded there" end
    if Roadside.crossing(x, y, h) then return nil, "a crossing" end
    if pavement(x, y, h) ~= true then return nil, "off pavement" end
    local rx, ry = fy, -fx
    local right, left = side(x, y, h, rx, ry), side(x, y, h, -rx, -ry)
    if right == nil or left == nil then return nil, "unknown width" end
    local width = right + left
    if width < 2 * LANE_M then return nil, "too narrow" end
    if width >= 24 then return nil, "no measured edges" end
    local mid = (right - left) / 2
    local mx, my = x + rx * mid, y + ry * mid
    local flat = below(mx, my, h + 1.5)
    if flat == nil or math.abs(flat - h) > 0.6 then return nil, "not level" end
    local bad = level(mx, my, flat, rx, ry, width / 2)
    if bad ~= nil then return nil, bad end
    local s: Site = { x = mx, y = my, z = flat, fx = fx, fy = fy, width = width, lead = lead,
        angle = 0, across = 0, back = 0, back_z = flat }
    if car ~= nil then
        bad = layout(s, car, me)
        if bad ~= nil then return nil, bad end
    elseif not clear(s, me, 0, flat, 0) then return nil, "traffic" end
    return s, ""
end

-- Follow the road, interpolating the last segment. Rounding every attempt
-- up to a whole road node skipped short stretches and reached unloaded ground.
function Route.ahead(x: number, y: number, z: number, fx: number, fy: number,
    far: number, me: string, car: Block?): (Site?, string)
    local f = math.sqrt(fx * fx + fy * fy)
    if f < 0.1 or f ~= f then return nil, "no direction" end
    fx, fy = fx / f, fy / f
    local start = Roads.closest(x, y, z)
    if start == nil or (start.x - x) ^ 2 + (start.y - y) ^ 2 > MISS_M ^ 2 or math.abs(start.z - z) > 3 then
        return nil, "not on a road"
    end
    local px, py, pz = start.x, start.y, start.z
    local lead = (px - x) * fx + (py - y) * fy
    for _ = 1, 15 do
        -- The final piece of street may be loaded while a full step past
        -- it is not. Query the requested point first. Step farther only
        -- when the nearest node snaps back onto the one just visited.
        local remaining = far - lead
        local probe = math.min(STEP_M, remaining)
        if remaining > STEP_M and remaining < STEP_M + 7 then probe = remaining / 2 end
        local n = Roads.closest(px + fx * probe, py + fy * probe, pz)
        if n ~= nil and probe < STEP_M and (n.x - px)^2 + (n.y - py)^2 < 7^2 then
            n = Roads.closest(px + fx * STEP_M, py + fy * STEP_M, pz)
        end
        if n == nil then return nil, "no road further on" end
        local dx, dy = n.x - px, n.y - py
        local d = math.sqrt(dx * dx + dy * dy)
        if d < 7 or d > STEP_M + MISS_M or math.abs(n.z - pz) > 5 then return nil, "the road is lost" end
        local dot = (dx * fx + dy * fy) / d
        if dot < BEND then return nil, "road turns away" end
        fx, fy = dx / d, dy / d
        if lead + d >= far then
            if dot < STRAIGHT then return nil, "a bend" end
            local t = (far - lead) / d
            local u, v = px + dx * t, py + dy * t
            local distance = math.min(far, math.sqrt((u - x)^2 + (v - y)^2))
            return measure(u, v, pz + (n.z - pz) * t, fx, fy, distance, me, car)
        end
        px, py, pz = n.x, n.y, n.z
        lead += d
    end
    return nil, "road too long"
end

function Route.lanes(s: Site): number
    return math.max(1, math.floor(s.width / LANE_M))
end

return Route
