--!strict
-- Geometry and actor tasks shared by a standoff and a moving vehicle.
local Native = require("lfr/world/native")
local State = require("lfr/core/state")
local Ground = require("lfr/calls/ground")
local Clips = require("lfr/world/clips")
local Walking = require("lfr/world/walking")
local Types = require("lfr/armed/types")

local Motion = {}
type Point = { x: number, y: number, z: number }

function Motion.point(h: string): Point?
    local x, y, z = Native.position(h)
    if x == nil or y == nil or z == nil or not (math.abs(x) + math.abs(y) + math.abs(z) < 1e6) then return nil end
    return { x = x, y = y, z = z }
end

function Motion.distance(p: string, q: string): number
    local a, b = Motion.point(p), Motion.point(q)
    if a == nil or b == nil then return 1e6 end
    return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2 + (a.z - b.z)^2)
end

function Motion.sees(ped: string, target: string): boolean
    local ok, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", ped, target, true, false)
    return ok and clear == true
end

local function in_line(a: Point, b: Point, h: string): boolean
    local w = Motion.point(h)
    if w == nil then return true end
    local dx, dy = b.x - a.x, b.y - a.y
    local t = ((w.x - a.x) * dx + (w.y - a.y) * dy) / math.max(0.001, dx^2 + dy^2)
    return t > 0 and t < 1.1 and (a.x + t * dx - w.x)^2 + (a.y + t * dy - w.y)^2 < 1.5^2
end

function Motion.down(h: string): boolean
    local ok, down = Native.call("PED::IS_PED_RAGDOLL", "h->b", h)
    return ok and down == true
end

function Motion.clear(ped: string, me: string, witness: string?): boolean
    local a, b = Motion.point(ped), Motion.point(me)
    if a == nil or b == nil or Motion.distance(ped, me) > 38 or not Motion.sees(ped, me)
        or not Motion.sees(me, ped) or Native.is_dead(me) or Motion.down(me) then return false end
    if witness ~= nil and in_line(a, b, witness) then return false end
    for _, officer in State.now.backup.officers do
        if Native.exists(officer) and in_line(a, b, officer) then return false end
    end
    return true
end

function Motion.face(ped: string, target: string): boolean
    local a, b = Motion.point(ped), Motion.point(target)
    if a == nil or b == nil then return false end
    Clips.face(ped, b.x - a.x, b.y - a.y)
    return true
end

function Motion.facing(ped: string, target: string): boolean
    local a, b = Motion.point(ped), Motion.point(target)
    local read, x, y = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", ped)
    if not read or type(x) ~= "number" or type(y) ~= "number" or a == nil or b == nil then return false end
    local dx, dy = b.x - a.x, b.y - a.y
    return dx * x + dy * y > 0.93 * math.sqrt(dx^2 + dy^2)
end

-- Move away under the actor's own power. A cover destination must actually
-- break line of sight. Refusal lets the case pick a different action.
function Motion.retreat(ped: string, from: string, cover: boolean): boolean
    local a, b = Motion.point(ped), Motion.point(from)
    if a == nil or b == nil then return false end
    local bearing = math.atan2(a.y - b.y, a.x - b.x)
    for _, turn in { 0, 0.36, -0.36, 0.85, -0.85, 1.25, -1.25 } do
        local x, y = a.x + math.cos(bearing + turn) * 4.8, a.y + math.sin(bearing + turn) * 4.8
        local z = Ground.at(x, y, a.z - 0.8)
        if z == nil or math.abs(z + 0.8 - a.z) > 1 or Ground.on_road(x, y, z) or Ground.indoors(x, y, z)
            or Ground.on_road((a.x + x) / 2, (a.y + y) / 2, z) or Ground.taken(x, y, z + 0.8, 0.85, ped) then continue end
        local ok, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD", "h,v3,b,b->b", ped, x, y, z + 0.8, true, false)
        if not ok or clear ~= true then continue end
        if cover then
            local read, visible = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD", "h,v3,b,b->b", from, x, y, z + 0.8, true, false)
            if not read or visible ~= false then continue end
        end
        if Walking.to(ped, x, y, z + 0.8, 2.4, 3.5) then return true end
    end
    return false
end

function Motion.stand(ped: string)
    Native.call("TASK::CLEAR_PED_TASKS", "h,b->", ped, true)
    Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, -1)
end

function Motion.shot(h: string): boolean
    local ok, shot = Native.call("PED::IS_PED_SHOOTING", "h->b", h)
    return ok and shot == true
end

function Motion.read(ped: string, me: string): Types.Reading
    return { exists = true, alive = not Native.is_dead(ped), down = Motion.down(ped),
        distance = Motion.distance(ped, me), sees_player = Motion.sees(ped, me), visible = Motion.sees(me, ped),
        in_car = Native.vehicle(ped) ~= nil, cuffed = false, shooting = Motion.shot(ped) }
end

function Motion.aimed_at(h: string): boolean
    local ok, aimed = Native.call("PLAYER::IS_PLAYER_FREE_AIMING_AT_ENTITY", "i32,h->b", 0, h)
    return ok and aimed == true
end

function Motion.player(me: string, ped: string, witness: string, speed: number, previous: boolean): Types.Player
    local armed, carrying = Native.call("WEAPON::IS_PED_ARMED", "h,i32->b", me, 6)
    local target = if Motion.aimed_at(ped) then "p1" elseif Motion.aimed_at(witness) then "p2" else nil
    local firing = Motion.shot(me)
    return { alive = not Native.is_dead(me), on_duty = State.now.duty.on, left = false,
        gun_drawn = armed and carrying == true, aiming_at = target, shooting = firing,
        cover = false, arrival_speed = speed, siren = State.now.lights.siren, down = Motion.down(me),
        shots = if firing and not previous then { target or "none" } else {} }
end

return Motion
