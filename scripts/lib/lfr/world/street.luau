--!strict
-- The speed limit of the street somebody is on. The game keeps one for every point of its road net (in m/s); duty/parking
-- has asked for it since 0.2 and got 18 m/s, 40 mph, on a street in Vice City (seen in Nate's log, 2026-12-25).
--
-- The closest point can belong to a side street or to a bridge overhead. So a few are asked, and the first one counts whose
-- road runs the way the car faces and passes under it. Off the road, or without an answer, there is no limit: never a guess.
local Native = require("lfr/world/native")

local Street = {}

Street.MPH = 2.23694

local ASK = 6 -- points, the closest first
local ALONG_M, ASIDE_M = 120, 16 -- on a long straight the points are far apart
local CLOSE_M = 25 -- a road that runs another way counts only this close
local HEIGHT_M, SLOPE = 5, 0.08
local SAME_WAY = 0.8 -- cosine
local MIN_MS, MAX_MS = 2, 60 -- anything else is no speed limit
local STEP_MPH = 5

local node, head, lanes = buffer.create(16), buffer.create(16), buffer.create(16)

local function limit_of(id: number): number?
    local ok, ms = Native.call("PATH::_GET_ROAD_NODE_SPEED_LIMIT", "i32,b->f32", id, false)
    if not ok or type(ms) ~= "number" or not (ms >= MIN_MS and ms <= MAX_MS) then
        return nil
    end
    return math.floor(ms * Street.MPH / STEP_MPH + 0.5) * STEP_MPH -- as the signs have it
end

-- In mph. fx, fy: where the car faces.
function Street.limit(x: number, y: number, z: number, fx: number, fy: number): number?
    local other: number? = nil
    for n = 1, ASK do
        buffer.fill(head, 0, 0)
        local ok, id = Native.call("PATH::GET_NTH_CLOSEST_VEHICLE_NODE_ID_WITH_HEADING", "v3,i32,buf,buf,i32->i32", x, y, z, n,
            head, lanes, 1)
        if not ok or type(id) ~= "number" or id == 0 or bit32.band(id, 0xFFFF) == 0xFFFF then
            break
        end
        buffer.fill(node, 0, 0)
        if not Native.call("PATH::GET_VEHICLE_NODE_POSITION", "i32,buf->", id, node) then
            break
        end
        local h = buffer.readf32(head, 0) -- radians
        local dx, dy, dz = buffer.readf32(node, 0) - x, buffer.readf32(node, 4) - y, buffer.readf32(node, 8) - z
        local rx, ry = -math.sin(h), math.cos(h) -- along the road
        local along, aside = math.abs(dx * rx + dy * ry), math.abs(dx * ry - dy * rx)
        if math.abs(dz) <= HEIGHT_M + along * SLOPE then
            if along <= ALONG_M and aside <= ASIDE_M and math.abs(rx * fx + ry * fy) >= SAME_WAY then
                return limit_of(id)
            elseif other == nil and dx * dx + dy * dy <= CLOSE_M * CLOSE_M then
                other = id
            end
        end
    end
    return if other ~= nil then limit_of(other) else nil
end

return Street
