--!strict
-- Where a car that you pull over is to stand: at the side of its road as the game knows it, never in a crossing.
-- Before, it was always a point ahead and 4 m to the right of where the car pointed. At a light that is the middle of the
-- crossing, in a bend a hedge, and in a turn the sidewalk (videos of 2026-12-27).
--
-- That bit 0x80 of a road point means a crossing is from GTA V and fits what VISE read in the game's code, but it is not
-- confirmed in the game. So a car held at a red light only gets a place before the crossing when the game showed that crossing.
local Ground = require("lfr/calls/ground")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")

local Roadside = {}

export type Spot = {
    x: number, y: number, z: number,
    fx: number, fy: number, -- along the road there
    ahead: number,
}

-- For speed control only. A moving car still invalidates the entire path.
export type Lead = { car: string, x: number, y: number }
export type Sweep = "short" | "wide" | "between"

local STEP_M, LAST_M = 8, 55
local CLEAR_M = 8 -- so much further on there is no crossing either
local CROSSING = 0x80
local NODE_M, LEVEL_M, SLOPE = 20, 4, 0.1
local TURNING_M = 10 -- the road this close must run the way the car points, or it is turning
local SAME_WAY = 0.8 -- cosine
local SIDE_MAX_M, SIDE_ALONG_M = 13, 8 -- from the far left one of three lanes it is 11 m
local MIDDLE_M = 0.5 -- the side of the road is right of its middle, or it is the one of the oncoming traffic
local LANES_M, BESIDE_M = 9, 12 -- a road point this close tells where the road is: we stay right of its middle
type Size = { half: number, inset: number, wheel: number }
local STANDARD: Size = { half = 2.5, inset = 1.1, wheel = 0.85 }
local ANGLE = 0.30 -- about 17 degrees of lateral travel, before handing the route to traffic
local SHORT_M, SHORT_ANGLE = 8, 0.36 -- a short move at walking traffic speed, under 20 degrees

local out, head, flags = buffer.create(32), buffer.create(16), buffer.create(16)

local function junction(x: number, y: number, z: number): boolean?
    buffer.fill(head, 0, 0)
    buffer.fill(flags, 0, 0)
    local ok, found = Native.call("PATH::GET_VEHICLE_NODE_PROPERTIES", "v3,buf,buf->b", x, y, z, head, flags)
    return if ok and found == true then bit32.band(buffer.readu32(flags, 0), CROSSING) ~= 0 else nil
end

function Roadside.crossing(x: number, y: number, z: number): boolean
    return junction(x, y, z) == true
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
    if not ok or found ~= true or not (math.abs(h) <= math.pi + 0.001 and far <= NODE_M and math.abs(dz) <= LEVEL_M) then
        return nil, fx, fy
    end
    local rx, ry = -math.sin(h), math.cos(h)
    if rx * fx + ry * fy < 0 then
        rx, ry = -rx, -ry
    end
    return far, rx, ry
end

-- VISE 1.2.2, zones-pathfind-scripts-1.0.2.1.md. The directional query takes
-- radians but writes degrees. A refused query still leaves the older one.
local function hint(x: number, y: number, z: number, fx: number, fy: number, directed: boolean): (number?, number, number)
    buffer.fill(out, 0, 0)
    if directed then
        buffer.fill(head, 0, 0)
        local ok, found = Native.call("PATH::_GET_POSITION_BY_SIDE_OF_ROAD_USING_HEADING", "v3,f32,buf,buf->b",
            x, y, z, math.atan2(-fx, fy), out, head)
        if not ok or found ~= true then return nil, 0, 0 end
        local h = math.rad(buffer.readf32(head, 0))
        if not (-math.sin(h) * fx + math.cos(h) * fy >= 0.9) then return nil, 0, 0 end
    else
        local ok, found = Native.call("PATH::GET_POSITION_BY_SIDE_OF_ROAD", "v3,i32,buf->b", x, y, z, 0, out)
        if not ok or found ~= true then return nil, 0, 0 end
    end
    return buffer.readf32(out, 0), buffer.readf32(out, 4), buffer.readf32(out, 8)
end

-- Never confuse a missing answer with the outside of a road.
local function pavement(x: number, y: number, z: number): boolean?
    local ok, on = Native.call("PATH::IS_POINT_ON_ROAD", "v3->b", x, y, z)
    return if ok and type(on) == "boolean" then on else nil
end

-- A box truck needs more room than a sedan. The same model dimensions
-- used by stop/acting give the distance from the origin to each side.
local low_box, high_box = buffer.create(32), buffer.create(32)
local function dimensions(car: string): Size
    local model = Native.model(car)
    if model == nil then return STANDARD end
    buffer.fill(low_box, 0, 0)
    buffer.fill(high_box, 0, 0)
    if not Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", model, low_box, high_box) then return STANDARD end
    local wide = math.max(-buffer.readf32(low_box, 0), buffer.readf32(high_box, 0))
    local half = math.max(-buffer.readf32(low_box, 4), buffer.readf32(high_box, 4))
    if not (wide > 0 and wide < 4 and half > 0 and half < 15) then return STANDARD end
    return { half = math.max(STANDARD.half, half), inset = math.max(STANDARD.inset, wide + 0.15),
        wheel = math.max(STANDARD.wheel, wide - 0.10) }
end

-- Sometimes the game offers only the opposite curb, puts the marker on the
-- sidewalk, or has no marker at all. Find a real road-to-verge transition
-- and move the car centre back in by half its width. A driveway, high curb,
-- divider or unloaded verge must not become a parking space.
local function edge(x: number, y: number, z: number, fx: number, fy: number, size: Size): (number?, number, number, string)
    local ground = Ground.at(x, y, z)
    if ground == nil then return nil, 0, 0, "ground unavailable" end
    local base: number = ground
    local function at(d: number, along: number): boolean?
        return pavement(x + fy * d + fx * along, y - fx * d + fy * along, base)
    end
    if at(0, 0) ~= true then return nil, 0, 0, "lane not on road" end
    local low, high = 0, 0
    for d = 2, 14, 2 do
        local on = at(d, 0)
        if on == nil then return nil, 0, 0, "edge unknown" end
        if not on then high = d; break end
        low = d
    end
    if high == 0 then return nil, 0, 0, "no road edge" end
    for _ = 1, 3 do
        local mid = (low + high) * 0.5
        local on = at(mid, 0)
        if on == nil then return nil, 0, 0, "edge unknown" end
        if on then low = mid else high = mid end
    end
    local shift = low - size.inset
    if shift < -0.25 or at(shift - 3, 0) ~= true or at(high + 1, 0) ~= false then
        return nil, 0, 0, "narrow or divided"
    end
    local sx, sy = x + fy * shift, y - fx * shift
    local sz = Ground.at(sx, sy, base)
    if sz == nil or math.abs(sz - base) > 0.25 + math.abs(shift) * 0.06 then
        return nil, 0, 0, "shoulder level"
    end
    for _, along in { -size.half, size.half } do
        if at(shift + size.wheel, along) ~= true or at(high + 0.75, along) ~= false then
            return nil, 0, 0, "uneven road edge"
        end
    end
    return sx, sy, sz, ""
end

-- The occupancy native may miss a person or include the driver when the car
-- is already in the bay. Check known traffic separately, including anyone
-- who has just walked into the approach. Leave the next lane available.
type Object = { x: number, y: number, z: number, width: number, length: number, car: string? }
local function traffic(car: string, size: Size): { Object }
    local list: { Object } = {}
    local driver = Native.driver(car)
    if driver == nil then return list end
    local function add(entity: string, width: number, length: number, vehicle: boolean)
        local x, y, z = Native.position(entity)
        if x ~= nil and y ~= nil and z ~= nil then
            table.insert(list, { x = x, y = y, z = z, width = width, length = length, car = if vehicle then entity else nil })
        end
    end
    for _, other in Nearby.vehicles(driver) do
        if other ~= car then add(other, size.inset + 1.15, size.half + 2.4, true) end
    end
    for _, person in Nearby.people(driver) do
        if person ~= driver and Native.vehicle(person) == nil then add(person, size.inset + 0.5, size.half + 0.7, false) end
    end
    return list
end

local function overlaps(c: Object, x: number, y: number, z: number, fx: number, fy: number): boolean
    local dx, dy = c.x - x, c.y - y
    return math.abs(c.z - z) < LEVEL_M and math.abs(dx * fx + dy * fy) < c.length
        and math.abs(dx * fy - dy * fx) < c.width
end

local function blocked(list: { Object }, x: number, y: number, z: number, s: Spot, length: number): Object?
    for _, c in list do
        -- A car can already be part of the way through its bay. Check the
        -- entire bay before ignoring traffic behind it on the approach.
        if overlaps(c, s.x, s.y, s.z, s.fx, s.fy) then return c end
        if length < 1 or (c.x - x) * s.fx + (c.y - y) * s.fy < 0 then continue end
        local t = ((c.x - x) * (s.x - x) + (c.y - y) * (s.y - y)) / (length * length)
        if t > 0 and t < 1 and math.abs(c.z - z - t * (s.z - z)) < LEVEL_M
            and (c.x - x - t * (s.x - x))^2 + (c.y - y - t * (s.y - y))^2 < c.width^2 then return c end
    end
    return nil
end

-- Park parallel to the road. A lateral correction needs a long approach,
-- even for a car already stopped in a queue.
function Roadside.shallow(x: number, y: number, fx: number, fy: number, sx: number, sy: number): boolean
    local along = (sx - x) * fx + (sy - y) * fy
    local right = (sx - x) * fy - (sy - y) * fx
    return along >= 12 and along <= LAST_M and right >= 1.4 and right <= along * ANGLE
end

local function occupied(car: string, x: number, y: number, z: number, size: Size): string?
    local ok, busy = Native.call("MISC::IS_POSITION_OCCUPIED", "v3,f32,b,b,b,b,b,h,b->b",
        x, y, z, size.inset + 0.45, false, true, true, false, false, car, false)
    if not ok or type(busy) ~= "boolean" then return "occupancy unknown" end
    return if busy then "occupied" else nil
end

-- Every point is tested before issuing the task. On approach do not cast back
-- through the car at pavement it already occupies. Keep checking the remaining
-- path and all nearby people and cars, even as the driver comes to rest.
local function obstacle(car: string, x: number, y: number, z: number, s: Spot, size: Size, moving: boolean, list: { Object }?, inline: boolean?): (string?, Object?)
    local length = math.sqrt((s.x - x)^2 + (s.y - y)^2)
    local hit = if list ~= nil then blocked(list, x, y, z, s, length) else nil
    if hit ~= nil then return "traffic in path", hit end
    local intervals = math.ceil(size.half / 2.5)
    for i = -intervals, intervals do
        local offset = i * size.half / intervals
        local ax, ay = s.x + offset * s.fx, s.y + offset * s.fy
        if not moving then
            if pavement(ax - s.fy * size.wheel, ay + s.fx * size.wheel, s.z) ~= true
                or (list ~= nil and pavement(ax + s.fy * size.wheel, ay - s.fx * size.wheel, s.z) ~= true) then
                return "off pavement", nil
            end
        elseif (ax - x) * s.fx + (ay - y) * s.fy < size.half + 1 then
            continue
        end
        -- The query may include the driver even while ignoring the car.
        -- For a straight brake, the current footprint is checked against
        -- known traffic directly. The unoccupied road ahead is still probed.
        if not inline or (ax - x) * s.fx + (ay - y) * s.fy > size.half + 0.5 then
            local why = occupied(car, ax, ay, s.z, size)
            if why ~= nil then return "bay " .. why, nil end
        end
        local ok, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD", "h,v3,b,b->b",
            car, ax + s.fy * size.inset, ay - s.fx * size.inset, s.z + 0.8, true, false)
        if not ok or type(clear) ~= "boolean" then return "sight unknown", nil end
        if not clear then return "outer edge hidden", nil end
    end
    for d = size.half + 1.25, math.min(length - 2, LAST_M), 2.5 do
        local f = d / length
        local why = occupied(car, x + f * (s.x - x), y + f * (s.y - y), z + f * (s.z - z), size)
        if why ~= nil then return "approach " .. why, nil end
    end
    return nil, nil
end

-- Shared by cars yielding to the siren. The more extensive search and
-- traffic list are reserved for a single driver being pulled over.
function Roadside.clear(car: string, x: number, y: number, z: number, s: Spot): boolean
    return obstacle(car, x, y, z, s, STANDARD, false, nil) == nil
end

-- Check the actual tyre positions before accepting a stop, including one
-- inherited from traffic giving way. Use street height, not the car roof.
function Roadside.supported(car: string, x: number, y: number, z: number, fx: number, fy: number): boolean
    local size = dimensions(car)
    for _, along in { -size.half, size.half } do
        local ax, ay = x + fx * along, y + fy * along
        if pavement(ax - fy * size.wheel, ay + fx * size.wheel, z) ~= true
            or pavement(ax + fy * size.wheel, ay - fx * size.wheel, z) ~= true then
            return false
        end
    end
    return true
end

function Roadside.recheck(car: string, x: number, y: number, z: number, s: Spot,
    fx: number, fy: number, near: boolean): string?
    if Roadside.crossing(s.x, s.y, s.z) then return "crossing ahead" end
    local size = dimensions(car)
    local list = traffic(car, size)
    -- A car may stop a few metres short or slightly turned. The occupancy
    -- probe skips its own body, so check the actual rear corners here too.
    if near then
        for _, c in list do
            if overlaps(c, x, y, z, fx, fy) then return "traffic in path" end
        end
    end
    return (obstacle(car, x, y, z, s, size, true, list))
end

-- A straight stop is possible even without a side marker. Require a
-- continuous right edge under the actual car and its full braking path.
-- A lane with more road to the right, a divider, a queue or missing
-- telemetry is never treated as a curb just because the search ran out.
function Roadside.along_edge(car: string, x: number, y: number, z: number, fx: number, fy: number, distance: number): Spot?
    local ok, red = Native.call("VEHICLE::IS_VEHICLE_STOPPED_AT_TRAFFIC_LIGHTS", "h->b", car)
    if not ok or red ~= false or not (distance >= 0 and distance <= 6) then return nil end
    local far, rx, ry = road(x, y, z, fx, fy)
    if far ~= nil then
        local mx, my = buffer.readf32(out, 0), buffer.readf32(out, 4)
        if rx * fx + ry * fy < 0.985 or (x - mx) * ry - (y - my) * rx < MIDDLE_M then return nil end
    end
    local size = dimensions(car)
    local base = Ground.at(x, y, z)
    if base == nil then return nil end
    local count = math.ceil((distance + size.half * 2) / 2)
    for i = 0, count do
        local d = (distance + size.half * 2) * i / count - size.half
        local ax, ay = x + fx * d, y + fy * d
        local height = Ground.at(ax, ay, base)
        if height == nil or math.abs(height - base) > 0.22 + math.abs(d) * SLOPE
            or junction(ax, ay, height) ~= false then return nil end
        -- All wheels on the surface, space at left and a genuine verge at right.
        local function on(right: number): boolean?
            return pavement(ax + fy * right, ay - fx * right, height)
        end
        if on(-size.inset - 2) ~= true or on(-size.wheel) ~= true or on(size.wheel) ~= true
            or on(size.inset + 0.8) ~= false or on(size.inset + 1.8) ~= false then return nil end
    end
    local sx, sy = x + fx * distance, y + fy * distance
    local sz = Ground.at(sx, sy, base)
    if sz == nil or junction(sx + fx * CLEAR_M, sy + fy * CLEAR_M, sz) ~= false then return nil end
    local spot = { x = sx, y = sy, z = sz, fx = fx, fy = fy, ahead = distance }
    local list = traffic(car, size)
    for _, c in list do
        if overlaps(c, x, y, z, fx, fy) then return nil end
    end
    local ahead = size.half + 1.25
    if occupied(car, x + fx * ahead, y + fy * ahead, base, size) ~= nil then return nil end
    if obstacle(car, x, y, z, spot, size, false, list, true) ~= nil then return nil end
    return spot
end

-- A side marker can describe the curb itself. Move the centre only far
-- enough inwards to put the outside tyres on asphalt. Never use an unknown
-- road result as the edge, or nudge around an obstruction.
local function inset_marker(sx: number, sy: number, sz: number, fx: number, fy: number, size: Size): (number, number)
    local function on(shift: number): boolean?
        return pavement(sx + fy * shift, sy - fx * shift, sz)
    end
    if on(size.wheel) ~= false or on(-size.inset) ~= true then return sx, sy end
    local inner, outer = -size.inset, size.wheel
    for _ = 1, 5 do
        local d = (inner + outer) * 0.5
        local present = on(d)
        if present == nil then return sx, sy end
        if present then inner = d else outer = d end
    end
    local correction = size.inset - inner
    if correction > size.inset + 0.35 then return sx, sy end
    return sx - fy * correction, sy + fx * correction
end

-- The second return names the source of a good bay, or says what failed.
-- Close markers are useful for a driver already near the curb. Preserve
-- the broad lane-change approach and the stricter shared siren rule.
-- The optional third result identifies the car blocking the approach directly ahead.
function Roadside.look(car: string, x: number, y: number, z: number, fx: number, fy: number, nearest: number, straight: boolean?, sweep: Sweep?): (Spot?, string, Lead?)
    if Roadside.crossing(x, y, z) then return nil, "in a crossing", nil end
    local start_fx, start_fy = fx, fy
    local far, rx, ry = road(x, y, z, fx, fy)
    if far ~= nil and rx * fx + ry * fy >= SAME_WAY then
        fx, fy = rx, ry
    elseif far ~= nil and far <= TURNING_M and not straight then
        return nil, "in a turn", nil
    end
    local red = Roadside.at_red(car)
    local best: Spot? = nil
    local lead: Lead? = nil
    local px, py, pz = x, y, z
    local crossing, source = false, ""
    local reason, fallback = "no side marker", ""
    local size = dimensions(car)
    local list = traffic(car, size)
    -- Limit each scan to seven road probes, including the junction check
    -- beyond the last bay. Alternate near gaps with the full lane change.
    local slow = sweep ~= nil
    local step = if not slow or sweep == "wide" then STEP_M else 4
    local first = if sweep == "between" then 6 else step
    local last = if step == STEP_M then LAST_M else first + step * 6
    for ahead = first, last + 1, step do
        local stride = if ahead == first then first else step
        px, py = px + fx * stride, py + fy * stride
        far, rx, ry = road(px, py, pz, fx, fy)
        local mx: number?, my: number? = nil, nil
        if far ~= nil and rx * fx + ry * fy >= SAME_WAY then
            fx, fy = rx, ry
            if far <= BESIDE_M then
                local ox, oy, oz = buffer.readf32(out, 0), buffer.readf32(out, 4), buffer.readf32(out, 8)
                mx, my = ox, oy
                local right = (px - ox) * fy - (py - oy) * fx
                local move = math.clamp(right, 0, LANES_M) - right
                px, py = px + fy * move, py - fx * move
                if math.abs(oz - pz) <= 1.6 then pz = oz end
            end
        end
        if Roadside.crossing(px, py, pz) or Roadside.crossing(px + fx * CLEAR_M, py + fy * CLEAR_M, pz) then
            crossing = true
            break
        end
        if best ~= nil or ahead < nearest or ahead > last then continue end
        if start_fx * fx + start_fy * fy < 0.90 then
            reason = "in a bend"
            break
        end
        local function consider(sx: number, sy: number, sz: number, measured: boolean): (Spot?, string)
            local dx, dy = sx - px, sy - py
            local right, offset = dx * fy - dy * fx, dx * fx + dy * fy
            local along = (sx - x) * start_fx + (sy - y) * start_fy
            local across = (sx - x) * start_fy - (sy - y) * start_fx
            if not (right >= -0.25 and right <= SIDE_MAX_M and math.abs(offset) <= SIDE_ALONG_M
                and math.abs(sz - z) <= LEVEL_M + ahead * SLOPE and math.abs(sz - pz) <= LEVEL_M) then
                return nil, "other side or level"
            end
            if mx ~= nil and my ~= nil and (sx - mx) * fy - (sy - my) * fx < MIDDLE_M then
                return nil, "oncoming side"
            end
            -- Check the returned place, not just the probe. A side marker
            -- can be several metres back. Keep looking for a farther one.
            -- A f32 coordinate at 19.8 + 16 may read 15.999999 m ahead.
            if along + 0.005 < nearest then return nil, "bay too close for speed" end
            local minimum = if slow then SHORT_M else 12
            local angle = if slow and across <= 4.5 then SHORT_ANGLE else ANGLE
            local min_right = if measured then -0.25 else 0.75
            if not (along + 0.005 >= minimum and along <= LAST_M and right >= min_right
                and across >= min_right and across <= along * angle + 0.005) then
                return nil, if measured then "edge too steep" else "angle or side"
            end
            if Roadside.crossing(sx, sy, sz) or Roadside.crossing(sx + fx * CLEAR_M, sy + fy * CLEAR_M, sz) then
                return nil, "crossing near bay"
            end
            local bay = { x = sx, y = sy, z = sz, fx = fx, fy = fy, ahead = along }
            local why, hit = obstacle(car, x, y, z, bay, size, false, list)
            if hit ~= nil and hit.car ~= nil and lead == nil then
                local u, v = hit.x - x, hit.y - y
                local gap = u * start_fx + v * start_fy
                if gap >= 5 and gap <= 18 and math.abs(u * start_fy - v * start_fx) <= 1.25 and math.abs(hit.z - z) < 2 then
                    lead = { car = hit.car, x = hit.x, y = hit.y }
                end
            end
            if why ~= nil then return nil, why end
            return bay, ""
        end

        local first_x: number?, first_y: number? = nil, nil
        for _, directed in { true, false } do
            local sx, sy, sz = hint(px, py, pz, fx, fy, directed)
            if sx == nil or (sx == first_x and sy == first_y) then continue end
            first_x, first_y = sx, sy
            local bx, by = inset_marker(sx, sy, sz, fx, fy, size)
            best, reason = consider(bx, by, sz, false)
            if best ~= nil then
                source = if directed then "heading" else "side"
                break
            end
        end
        if best == nil then
            local sx, sy, sz, why = edge(px, py, pz, fx, fy, size)
            fallback = why
            if sx ~= nil then
                best, fallback = consider(sx, sy, sz, true)
                if best ~= nil then source = "measured edge" end
            end
        end
        if best ~= nil and not red then break end
    end
    if red and not crossing then return nil, "at a red light", nil end
    if best ~= nil then return best, source, nil end
    if crossing then return nil, "before a crossing", lead end
    return nil, reason .. (if fallback ~= "" then " / " .. fallback else ""), lead
end

return Roadside
