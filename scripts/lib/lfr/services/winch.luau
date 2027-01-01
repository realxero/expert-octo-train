--!strict
-- Flatbed contact geometry. Truck-local +Y points toward the cab. Wheels
-- reach a short inclined section in sequence, with level surfaces either side.
-- Bed position and the attachment convention follow services/work and
-- Florinida FR by ItsMK1 (GPL-3.0). The axle path and projection are original.
local Native = require("lfr/world/native")
local Ground = require("lfr/calls/ground")
local State = require("lfr/core/state")

local Winch = {}
type Point = { x: number, y: number, z: number }
export type Pose = { x: number, y: number, z: number, pitch: number, yaw: number }
export type Path = {
    start: Point, finish: Point, reverse: boolean, turn: number,
    foot: number, lip: number, lead: number, trail: number, low: number,
    bumper: number, track: number, seconds: number,
    elapsed: number, wait: number, inspect: number, blocked: number,
    complete: boolean, last: Pose?,
}

function Winch.deck_y(rear: number): number
    return rear * 0.45
end

-- Dispatch knows the road and model dimensions, but cannot measure the
-- deck height until the truck arrives. Use the same horizontal limits twice.
function Winch.horizontal(start: Point, finish_y: number, rear: number, low: Point, high: Point,
    turn: number, reverse: boolean, bike: boolean): (string?, number, number, number)
    local distance = finish_y - start.y
    local length = high.y - low.y
    local bumper = if reverse then -low.y else high.y
    local tail = length - bumper
    local inset = if bike then 0.14 else 0.19
    local lead, trail = math.max(0.15, bumper - length * inset), math.max(0.15, tail - length * inset)
    local space = rear - start.y - lead
    local why = if not (distance > 1 and distance <= 18 and start.y + bumper <= rear + 0.1) then "range"
        elseif not (math.abs(turn) <= math.rad(58) and math.abs(start.x) <= math.min(3.8, space * 0.53)) then "angle" else nil
    return why, bumper, lead, trail
end

function Winch.plan(start: Point, finish: Point, rear: number, low: Point, high: Point,
    turn: number, reverse: boolean, bike: boolean): (Path?, string?)
    local rise, distance = finish.z - start.z, finish.y - start.y
    local why, bumper, lead, trail = Winch.horizontal(start, finish.y, rear, low, high, turn, reverse, bike)
    if why ~= nil then return nil, why end
    if not (rise > 0.12 and rise <= 2.3 and finish.y - trail >= rear) then return nil, "height" end
    -- The foot cannot run under the first axle at the instant the line goes taut.
    local span = math.min(math.clamp(3.6 * rise, 3.4, 5.5), rear - (start.y + lead) - 0.08)
    if span < rise * 1.8 then return nil, "ramp" end
    return {
        start = start, finish = finish, reverse = reverse, turn = turn,
        foot = rear - span, lip = rear, lead = lead, trail = trail, low = low.z,
        track = if bike then 0 else math.clamp((high.x - low.x) * 0.37, 0.48, 1.04),
        bumper = bumper, seconds = math.max(3.0, math.sqrt(distance^2 + start.x^2 + rise^2) / 1.24 + 0.85),
        elapsed = 0, wait = 0, inspect = 0, blocked = 0, complete = false,
    }, nil
end

local function height(path: Path, y: number): number
    local u = math.clamp((y - path.foot) / (path.lip - path.foot), 0, 1)
    return path.start.z + (path.finish.z - path.start.z) * u
end

-- Short acceleration, constant line speed and a gentle stop. Solve the
-- slope between the two contact patches, accounting for the rotated pivot.
function Winch.pose(path: Path, fraction: number): Pose
    local t, edge = math.clamp(fraction, 0, 1), 0.14
    local f = if t < edge then t*t / (2*edge*(1-edge))
        elseif t > 1-edge then 1 - (1-t)^2 / (2*edge*(1-edge)) else (t-edge*0.5) / (1-edge)
    local y = path.start.y + (path.finish.y - path.start.y) * f
    local aligned = math.clamp((y - path.start.y) / (path.lip - path.lead - path.start.y), 0, 1)
    local side = 1 - aligned*aligned*(3 - 2*aligned)
    local pitch, lift = 0, path.start.z
    for _ = 1, 4 do
        local c = math.cos(pitch)
        local pivot = y - path.low * math.sin(pitch)
        local h1, h2 = height(path, pivot + path.lead*c), height(path, pivot - path.trail*c)
        local base = path.lead + path.trail
        pitch = math.asin(math.clamp((h1 - h2) / base, -0.65, 0.65))
        lift = (h1 * path.trail + h2 * path.lead) / base + path.low * (1 - math.cos(pitch))
    end
    return { x = path.start.x * side, y = y, z = lift,
        yaw = (if path.reverse then math.pi else 0) + path.turn * side,
        pitch = if path.reverse then -pitch else pitch }
end

local function world(truck: string, x: number, y: number, z: number): Point?
    local ok, u, v, w = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", truck, x, y, z)
    if not ok or type(u) ~= "number" or type(v) ~= "number" or type(w) ~= "number" then return nil end
    return { x = u, y = v, z = w }
end

-- The probes stop short of the truck itself and ignore the load. Recheck
-- while pulling so a person crossing between the bumpers can interrupt it.
function Winch.clear(path: Path, truck: string, car: string, pose: Pose): boolean
    local y = pose.y + path.bumper
    local remaining = path.lip - y
    if remaining <= 0.85 then return true end
    local radius = math.min(1.05, remaining * 0.4)
    local steps = math.max(1, math.ceil(remaining / (radius * 1.6)))
    for i = 1, steps do
        local f = (i - 0.5) / steps
        local p = world(truck, pose.x * (1-f), y + f * remaining, path.start.z + path.low + 0.85)
        if p == nil or not Ground.vacant(p.x, p.y, p.z, math.min(radius, (1-f)*remaining*0.88), car) then
            return false
        end
    end
    return true
end

-- HUD callbacks cannot query the world. Project a short-lived view here on
-- the game tick. Never draw guides over a hidden truck or through a wall.
type Pixel = { x: number, y: number }
type Stroke = { a: Pixel, b: Pixel, rail: boolean }
local strokes: { Stroke } = {}
local until_time = -1
local sx, sy = buffer.create(16), buffer.create(16)
local function project(p: Point?): Pixel?
    if p == nil then return nil end
    buffer.fill(sx, 0, 0)
    buffer.fill(sy, 0, 0)
    local ok, visible = Native.call("GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "v3,buf,buf->b", p.x, p.y, p.z, sx, sy)
    if not ok or visible ~= true then return nil end
    local x, y = buffer.readf32(sx, 0), buffer.readf32(sy, 0)
    if not (x >= 0 and x <= 1 and y >= 0 and y <= 1) then return nil end
    return { x = x, y = y }
end

local function line(a: Pixel?, b: Pixel?, rail: boolean)
    if a ~= nil and b ~= nil then table.insert(strokes, { a = a, b = b, rail = rail }) end
end

function Winch.hide()
    table.clear(strokes)
    until_time = -1
end

function Winch.show(path: Path, truck: string, car: string, pose: Pose)
    Winch.hide()
    local me = State.now.player.ped
    if me == nil then return end
    for _, target in { truck, car } do
        local ok, visible = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", me, target, true, false)
        if not ok or visible ~= true then return end
    end
    local base, top = path.start.z + path.low + 0.035, path.finish.z + path.low
    -- The ramp projects from the rear lip toward the first patch of road.
    -- Show only the uncovered length. A bike uses one centre track.
    local function section(a: number, b: number)
        if a >= b then return end
        local from, to = math.max(path.foot, a), math.min(path.lip, b)
        if from >= to then return end
        local first = if from == path.foot then base else height(path, from) + path.low
        local last = height(path, to) + path.low
        local tracks: { number } = if path.track > 0 then { -path.track, path.track } else { 0 }
        for _, x in tracks do
            line(project(world(truck, x, from, first)), project(world(truck, x, to, last)), true)
        end
    end
    section(path.foot, pose.y - path.trail - 0.65)
    section(pose.y + path.bumper, path.lip)
    -- The cable runs from the actual bumper through the fairlead and to the
    -- drum. Shorten the exposed segment as the nose crosses the bed.
    local bumper = project(world(car, 0, if path.reverse then -path.bumper else path.bumper, path.low * 0.28))
    local nose = pose.y + path.bumper * math.cos(pose.pitch) * math.abs(math.cos(pose.yaw))
    local drum = project(world(truck, 0, path.finish.y + path.bumper + 0.12, top + 0.4))
    if nose < path.lip then
        local guide = project(world(truck, 0, path.lip, top + 0.12))
        line(bumper, guide, false)
        line(guide, drum, false)
    else
        line(bumper, drum, false)
    end
    until_time = State.now.clock + 0.15
end

function Winch.draw(ui: any)
    if #strokes == 0 or State.now.clock > until_time then return end
    local width, height_px = ui.viewport_size()
    if type(width) ~= "number" or type(height_px) ~= "number" or width <= 0 or height_px <= 0 then return end
    for _, stroke in strokes do
        local x1, y1 = stroke.a.x * width, stroke.a.y * height_px
        local x2, y2 = stroke.b.x * width, stroke.b.y * height_px
        local length = math.sqrt((x2-x1)^2 + (y2-y1)^2)
        if length < 2 or length > width * 0.85 then continue end
        local gauge = if stroke.rail then math.clamp(length * 0.075, 2, 19) else math.clamp(height_px / 900, 0.9, 2.4)
        ui.draw_line(x1, y1, x2, y2, 24, 28, 30, 212, gauge + 1.6)
        ui.draw_line(x1, y1, x2, y2, 152, 159, 159, 225, gauge)
        if stroke.rail and gauge > 4 then ui.draw_line(x1, y1, x2, y2, 72, 78, 80, 215, gauge * 0.68) end
    end
end

-- One request per tick. Verify both the parent and the measured local
-- position before the next increment, including the final position.
function Winch.read(path: Path, truck: string, car: string): string
    local last = path.last
    if last == nil then
        local ok, busy = Native.call("ENTITY::IS_ENTITY_ATTACHED", "h->b", car)
        return if ok and busy == false then "free" elseif ok and busy == true then "foreign" else "unknown"
    end
    local ok, held = Native.call("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", car, truck)
    if not ok or held ~= true then
        local read, owner = Native.call("ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", car)
        if read and type(owner) == "string" and owner ~= string.rep("\0", 16) and owner ~= truck then return "foreign" end
        return "unknown"
    end
    local x, y, z = Native.position(car)
    if x == nil or y == nil or z == nil then return "unknown" end
    local seen, ox, oy, oz = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", truck, x, y, z)
    if not seen or type(ox) ~= "number" or type(oy) ~= "number" or type(oz) ~= "number" then return "unknown" end
    local reach = if path.complete then 0.23 else 0.55
    return if (ox-last.x)^2 + (oy-last.y)^2 + (oz-last.z)^2 <= reach^2 then "held" else "offset"
end

return Winch
