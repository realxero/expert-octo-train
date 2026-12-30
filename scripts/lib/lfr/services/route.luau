--!strict
-- Looks for a place for a roadblock or a tire strip on the road ahead of somebody who drives away from you. Going along the
-- game's road points on their side of the road, and that nothing is put on a bridge, below a deck or in a crossing, is after
-- Florinida FR by ItsMK1 (GPL-3.0). The numbers are ours, and a place is only taken when all of it was measured.
local Ground = require("lfr/calls/ground")
local Roads = require("lfr/backup/roads")
local Roadside = require("lfr/stop/roadside")
local Native = require("lfr/world/native")

local Route = {}

local STEP_M, MISS_M, CLOSER_M = 25, 12, 11
local LEVEL_M = 5
local BEND = 0.5 -- cosine, from one step to the next
local STRAIGHT = 0.97 -- where it is put
local WIDE_M, PROBE_M = 11, 1
local LANE_M = 3.4
local BESIDE_M, DROP_M = 16, 4
local OVER_M, CLEAR_M = 11, 1.5
local FREE_M = 3

export type Site = {
    x: number, y: number, z: number, -- the middle of the road there, on the ground
    fx: number, fy: number, -- the way they come through
    width: number,
    lead: number, -- along the road, when it was measured
}

-- What is under a point from up to `up` metres higher. nil: nothing known there.
local ground, normal = buffer.create(16), buffer.create(32)
local function below(x: number, y: number, z: number): number?
    buffer.fill(ground, 0, 0)
    local ok, there = Native.call("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, z, ground, normal)
    local h = buffer.readf32(ground, 0)
    return if ok and there == true and h == h then h else nil
end

-- So far to one side the road goes.
local function side(x: number, y: number, z: number, rx: number, ry: number): number
    local last = 0
    for i = 1, WIDE_M do
        if not Ground.on_road(x + rx * i * PROBE_M, y + ry * i * PROBE_M, z) then
            break
        end
        last = i * PROBE_M
    end
    return last
end

-- The place `far` metres down the road, or nil and why there is none.
function Route.ahead(x: number, y: number, z: number, fx: number, fy: number, far: number, me: string): (Site?, string)
    local f = math.sqrt(fx * fx + fy * fy)
    if f < 0.1 then
        return nil, "no direction"
    end
    fx, fy = fx / f, fy / f
    local start = Roads.closest(x, y, z)
    if start == nil or (start.x - x) ^ 2 + (start.y - y) ^ 2 > MISS_M ^ 2 then
        return nil, "not on a road"
    end
    local px, py, pz = start.x, start.y, start.z
    local lead, before = 0.0, 1.0
    while lead < far do
        local n = Roads.closest(px + fx * STEP_M, py + fy * STEP_M, pz)
        if n == nil then
            return nil, "no road further on"
        end
        local dx, dy = n.x - px, n.y - py
        local d = math.sqrt(dx * dx + dy * dy)
        if d < CLOSER_M or d > STEP_M + MISS_M or math.abs(n.z - pz) > LEVEL_M or (dx * fx + dy * fy) / d < BEND then
            return nil, "the road is lost"
        end
        before = (dx * fx + dy * fy) / d
        fx, fy = dx / d, dy / d
        px, py, pz = n.x, n.y, n.z
        lead += d
    end
    local road = below(px, py, pz + 1.5)
    if road == nil or math.abs(road - pz) > 1.5 then
        return nil, "not loaded there"
    elseif before < STRAIGHT then
        return nil, "a bend"
    elseif Roadside.crossing(px, py, pz) then
        return nil, "a crossing"
    end
    local deck = below(px, py, road + OVER_M)
    if deck == nil or deck > road + CLEAR_M then
        return nil, "something over it"
    end
    local rx, ry = fy, -fx
    for _, s in { BESIDE_M, -BESIDE_M } do
        local h = below(px + rx * s, py + ry * s, road + 3)
        if h == nil or h < road - DROP_M then
            return nil, "a bridge"
        end
    end
    local right, left = side(px, py, road, rx, ry), side(px, py, road, -rx, -ry)
    local mid = (right - left) / 2
    local mx, my = px + rx * mid, py + ry * mid
    local width = right + left
    local flat = below(mx, my, road + 1.5)
    if flat == nil or math.abs(flat - road) > 0.6 then
        return nil, "not level"
    end
    for _, along in { 0, 8 } do
        for _, across in { -width / 4, width / 4 } do
            if Ground.taken(mx + fx * along + rx * across, my + fy * along + ry * across, road + 1, FREE_M, me) then
                return nil, "somebody is there"
            end
        end
    end
    return { x = mx, y = my, z = flat, fx = fx, fy = fy, width = width, lead = lead }, ""
end

function Route.lanes(s: Site): number
    return math.max(1, math.floor(s.width / LANE_M))
end

return Route
