--!strict
-- Two responders move an existing casualty. The casualty keeps their physics
-- and tasks. Only the crew play the game's clips (see services/motion).
-- The mission claim and the final attachment follow the Florinida FR
-- (ItsMK1, GPL-3.0) service integration in services/work. Contact sampling
-- follows LFR's world/in_hand. All measurements are in metres.
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")
local Clips = require("lfr/world/clips")
local Driving = require("lfr/stop/driving")
local Motion = require("lfr/services/motion")
local Ride = require("lfr/services/ride")

local Carry = {}
type Point = { x: number, y: number, z: number }
type Door = { id: number, asked: boolean, retry: boolean }
type Team = {
    ride: Ride.Ride, motion: Motion.Group, people: { string }, models: { [string]: string },
    patient: string, van: string, ambulance: boolean, animate: boolean,
    step: string, time: number, gap: number, wait: number, last: string?, aligning: number?,
    base: Point, parked: Point, right: Point, rear: number, floor: number, route: { Point }, leg: number,
    stage: { Point }, aim: { Point }, doors: { Door }, opening: number?, walking: { [string]: number },
    parent: string?, offset: Point?, next_move: number, start: Point?, destination: Point?,
    claimed: boolean, supported: boolean, ready: number, handed: boolean, detached: boolean,
    best: number, bone: { [string]: number },
}
export type Transfer = Team
local EMPTY = string.rep("\0", 16)
local LEFT, RIGHT, HIP = vise.joaat("SKEL_L_Hand"), vise.joaat("SKEL_R_Hand"), vise.joaat("SKEL_Pelvis")
local WIDTH, BACK = 0.54, 0.56 -- each worker's distance from the centre and behind the load
local READ_S, CARRY_S = 1.25, 45
local STEPS: { [string]: number } = { pair = 24, lift = 7, carry = CARRY_S, load = 7, boarding = 3 }

local function point(x: number, y: number, z: number): Point
    return { x = x, y = y, z = z }
end

local function xyz(ok: boolean, x: any, y: any, z: any): Point?
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return nil end
    return point(x, y, z)
end

local function at(h: string): Point?
    return xyz(true, Native.position(h))
end

local function relative(h: string, p: Point): Point?
    return xyz(Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", h, p.x, p.y, p.z))
end

local function world(h: string, p: Point): Point?
    return xyz(Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", h, p.x, p.y, p.z))
end

local function dist(a: Point, b: Point): number
    return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2)
end

local function near(a: Point, b: Point, metres: number): boolean
    return math.abs(a.z - b.z) <= 1.25 and (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 <= metres ^ 2
end

local function blend(a: Point, b: Point, f: number): Point
    return point(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, a.z + (b.z - a.z) * f)
end

local function side(p: Point, right: Point, amount: number, back: number): Point
    return point(p.x + right.x * amount + right.y * back, p.y + right.y * amount - right.x * back, p.z)
end

local function fail(c: Team, why: string): string
    local a, b = at(c.people[1]), at(c.people[2])
    local gap = if a and b then dist(a, b) else -1
    Log.info(string.format("services: %s transfer %s failed after %.1fs: %s, spacing %.2fm, best reach %.2fm",
        c.ride.service, c.step, c.time, why, gap, if c.best == math.huge then -1 else c.best))
    return if c.ambulance then "treatment_failed" else "crew_lost"
end

local function pause(c: Team, why: string, dt: number): string?
    c.last = why
    c.gap += dt
    if c.gap >= READ_S then return fail(c, why) end
    return nil
end

local function original(c: Team, h: string): boolean
    return Native.exists(h) and Native.model(h) == c.models[h]
end

local function joint(c: Team, ped: string, name: number): Point?
    local index = c.bone[ped] -- one support point per person
    if index == nil then
        local ok, id = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", ped, name)
        if not ok or type(id) ~= "number" or id <= 0 then return nil end
        c.bone[ped], index = id, id
    end
    return xyz(Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", ped, index))
end

local function direction(origin: Point, other: Point): Point?
    local x, y = other.x - origin.x, other.y - origin.y
    local d = math.sqrt(x * x + y * y)
    return if d > 0.05 then point(x / d, y / d, 0) else nil
end

-- Keep two walking tracks clear of the van. A vehicle centre or a point
-- beside a front door is never a substitute for reaching the rear.
local function route(c: Team, low: Point, high: Point): boolean
    local p = relative(c.van, c.base)
    if p == nil then return false end
    local function via(x: number, y: number): boolean
        local pos = world(c.van, point(x, y, 0))
        if pos == nil then return false end
        table.insert(c.route, pos)
        return true
    end
    if p.y > low.y - 0.4 then
        local x = if p.x < 0 then low.x - 1.35 else high.x + 1.35
        if p.y > high.y and math.abs(p.x) < math.abs(x) and not via(x, high.y + 1.25) then return false end
        if not via(x, low.y - 1.45) then return false end
    end
    return via(0, low.y - 0.64)
end

function Carry.begin(ride: Ride.Ride, group: Motion.Group, lead: string, patient: string, model: string?,
    low: Point, high: Point, parked: Point?): Team?
    local t, p = ride.taken, at(patient)
    local helper = if lead == ride.crew[1] then ride.crew[2] else ride.crew[1]
    if t == nil or p == nil or helper == nil or helper == lead or model == nil then return nil end
    local car = t.car
    local origin, edge = at(car), world(car, point(1, 0, 0))
    if origin == nil or edge == nil then return nil end
    local right = direction(origin, edge)
    if right == nil then return nil end
    local models: { [string]: string } = { [patient] = model }
    for _, h in { car, lead, helper } do
        if not Native.exists(h) then return nil end
        local id = Native.model(h)
        if id == nil then return nil end
        models[h] = id
    end
    if t.car_model ~= nil and models[car] ~= t.car_model then return nil end
    local c: Team = {
        ride = ride, motion = group, people = { lead, helper }, models = models,
        patient = patient, van = car, ambulance = ride.service == "ems", animate = Settings.get("service_animation") == true,
        step = "pair", time = 0, gap = 0, wait = 0, base = p, parked = origin, right = right,
        rear = low.y, floor = low.z, route = {}, leg = 1, stage = {}, aim = {}, doors = {}, walking = {},
        next_move = 0, claimed = false, supported = false, ready = 0, handed = false, detached = false,
        best = math.huge, bone = {},
    }
    if not route(c, low, high) then return nil end
    local grip = joint(c, patient, HIP) or p
    local across = right
    if parked ~= nil then
        -- Outside a passenger door, work from the pavement side.
        local toward = direction(p, parked)
        if toward ~= nil then across = point(toward.y, -toward.x, 0) end
    end
    for i, sign in { -1, 1 } do
        c.stage[i] = side(grip, across, sign * WIDTH, BACK)
        c.aim[i] = side(grip, across, sign * 0.36, 0)
    end
    Log.info(string.format("services: %s transfer pair, %.1fm to rear, %d legs, animation %s",
        ride.service, dist(p, c.route[#c.route]), #c.route, tostring(c.animate)))
    return c
end

local function door(id: number): Door
    return { id = id, asked = false, retry = false }
end

local function has(van: string, id: number): boolean
    local ok, yes = Native.call("VEHICLE::_DOES_VEHICLE_HAVE_DOOR", "h,i32->b", van, id)
    return ok and yes == true
end

-- Prefer a single rear hatch. For split doors reject side doors whose
-- hinges are well forward of the rear. Never take over a door already open.
local function identify(c: Team): boolean
    if #c.doors > 0 then return true end
    if has(c.van, 5) then
        c.doors = { door(5) }
        return true
    end
    for _, id in { 1, 3 } do
        if not has(c.van, id) then return false end
        local bone = vise.joaat(if id == 1 then "door_dside_r" else "door_pside_r")
        local ok, index = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", c.van, bone)
        if not ok or type(index) ~= "number" or index <= 0 then return false end
        local hinge = xyz(Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", c.van, index))
        local pos = if hinge then relative(c.van, hinge) else nil
        if pos == nil or pos.y > c.rear + 1 then return false end
    end
    c.doors = { door(1), door(3) }
    return true
end

local function open(c: Team): boolean
    local opened = true
    local began = c.opening or c.time
    c.opening = began
    for _, d in c.doors do
        local ok, ratio = Native.call("VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO", "h,i32->f32", c.van, d.id)
        if not ok or type(ratio) ~= "number" then
            opened = false
        elseif ratio < 0.38 then
            opened = false
            if not d.asked and ratio < 0.05 then
                d.asked = Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", c.van, d.id, false, false)
            elseif d.asked and not d.retry and c.time - began > 1 then
                d.retry = true
                Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", c.van, d.id, false, true)
            end
        end
    end
    return opened
end

local function attached(c: Team, parent: string): boolean
    local ok, yes = Native.call("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", c.patient, parent)
    return ok and yes == true
end

-- Distinguish a positive reading on a new owner from an unreadable frame.
local function foreign(c: Team): boolean
    local ok, h = Native.call("ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", c.patient)
    return ok and type(h) == "string" and #h == 16 and h ~= EMPTY and h ~= c.parent
end

-- The first relative transform is the person's current location, including
-- on handoff. Thereafter move by bounded increments. Never reset coordinates,
-- resurrect a body, play a clip on a casualty or force an unattached load.
local function bind(c: Team, parent: string, p: Point, yaw: number): boolean
    if not Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->",
        c.patient, parent, -1, p.x, p.y, p.z, 0, 0, yaw, false, false, false, true, 2) then return false end
    c.parent, c.offset, c.next_move = parent, p, c.time + 0.06
    return true
end

local function aligned(c: Team, body: Point): boolean
    local parent, offset = c.parent, c.offset
    if parent == nil or offset == nil or not attached(c, parent) then return false end
    local expected = world(parent, offset)
    return expected ~= nil and dist(expected, body) <= 0.31
end

local function walk(c: Team, first: Point, second: Point, dt: number, carry: boolean): boolean
    local a, b = at(c.people[1]), at(c.people[2])
    if a == nil or b == nil then return false end
    local radius = if carry then 0.35 else 0.27
    local left, right = near(a, first, radius), near(b, second, radius)
    if left and right and dist(a, b) >= 0.65 and dist(a, b) <= 1.48 then return true end
    c.wait -= dt
    if c.wait <= 0 then
        c.wait = if carry then 2.6 else 1.8
        for i, target in { first, second } do
            -- A new walk can displace the arm overlay. Only retry the
            -- missing worker, unless both arrived with unsafe spacing.
            if left ~= right and (if i == 1 then left else right) then continue end
            local p = if i == 1 then a else b
            local z = if math.abs(p.z - target.z) < 1.4 then p.z else target.z
            local ped = c.people[i]
            if Walking.to(ped, target.x, target.y, z, if carry then 1 else 1.55, 4) then
                c.walking[ped] = c.time + 4
            else
                c.last = "walk refused"
            end
        end
    end
    return false
end

local function play(c: Team, phase: string, role: string): boolean
    Motion.stop(c.motion)
    table.clear(c.walking)
    Log.info(string.format("services: %s transfer %s after %.1fs, best reach %.2fm",
        c.ride.service, phase, c.time, if c.best == math.huge then -1 else c.best))
    c.step, c.time, c.wait, c.gap, c.ready, c.next_move, c.last = phase, 0, 0, 0, 0, 0, nil
    for i, h in c.people do
        local target: Point? = nil
        if phase ~= "carry" then
            target = c.aim[i]
            if not c.animate then
                local p = at(h)
                if p ~= nil and target ~= nil then Clips.face(h, target.x - p.x, target.y - p.y) end
                Native.call("TASK::TASK_STAND_STILL", "h,i32->", h, 500)
            end
        end
        if c.animate and not Motion.start(c.motion, h, role, 0.12, target) then return false end
    end
    return true
end

local function elapsed(c: Team, name: string): number?
    if not c.animate then return c.time end
    local a = Motion.elapsed(c.motion, c.people[1], name)
    local b = Motion.elapsed(c.motion, c.people[2], name)
    if a == nil or b == nil then return nil end
    return math.min(a, b)
end

-- One inside hand from each responder supports the person. The centre of
-- those two hands and the pelvis are measured on the same frame. A missing
-- bone is not contact. Manual mode still requires both workers in position.
local function support(c: Team, left: Point, right: Point, body: Point): (Point?, number)
    if not c.animate then
        local p = blend(left, right, 0.5)
        p.z += 0.04
        return p, 0
    end
    local a = joint(c, c.people[1], RIGHT)
    local b = joint(c, c.people[2], LEFT)
    local hip = joint(c, c.patient, HIP)
    if a == nil or b == nil or hip == nil or dist(a, left) > 1.45 or dist(b, right) > 1.45 or dist(hip, body) > 1.2 then
        return nil, math.huge
    end
    local p = blend(a, b, 0.5)
    p.z += 0.08
    local gap = math.max(dist(p, hip), dist(a, hip) - 0.46, dist(b, hip) - 0.46)
    c.best = math.min(c.best, gap)
    return point(body.x + p.x - hip.x, body.y + p.y - hip.y, body.z + p.z - hip.z), gap
end

-- Correct the hand-to-pelvis error gradually. Recheck both attachment and
-- position before each later movement. The overlay never replaces walking.
local function follow(c: Team, body: Point, aim: Point): boolean
    if c.time < c.next_move then return true end
    local d = dist(aim, body)
    if d < 0.035 then return true end
    local local_aim = relative(c.people[1], blend(body, aim, math.min(1, 0.115 / d)))
    return local_aim ~= nil and bind(c, c.people[1], local_aim, 0)
end

local function lift(c: Team, dt: number, left: Point, right: Point, body: Point): string?
    local age = elapsed(c, "pickup_ped1")
    if age == nil then
        if c.claimed or c.time > 2 then return pause(c, "pickup playback absent", dt) end
        return nil
    end
    local aim, gap = support(c, left, right, body)
    if aim == nil then return pause(c, "unreadable pickup contact", dt) end
    if not c.claimed then
        if not near(body, c.base, 0.75) or not near(left, c.stage[1], 0.8) or not near(right, c.stage[2], 0.8) then
            return fail(c, "casualty or crew moved before contact")
        end
        if age < 0.42 or gap > 0.38 then
            if age >= 3.5 then return fail(c, "hands missed casualty") end
            return nil
        end
        local here = relative(c.people[1], body)
        local known, taken = Native.call("ENTITY::IS_ENTITY_ATTACHED", "h->b", c.patient)
        if here == nil or not known or taken ~= false then return pause(c, "casualty attachment unknown or busy", dt) end
        if not Ride.take(c.ride, c.patient, c.models[c.patient]) then return fail(c, "claim refused") end
        c.claimed = true
        if not bind(c, c.people[1], here, 0) then return fail(c, "initial attachment refused") end
        Log.info(string.format("services: %s contact %.2fm after %.2fs", c.ride.service, gap, age))
        c.gap = 0
        return nil
    end
    if gap > 0.64 then return pause(c, "lost support during pickup", dt) end
    if not follow(c, body, aim) then return fail(c, "lift adjustment refused") end
    c.gap = 0
    if age >= (if c.animate then 3.55 else 1.8) and gap <= 0.34 then
        if not play(c, "carry", "carry") then return fail(c, "carry unavailable") end
    end
    return nil
end

-- A side-door pickup can leave the pair looking across the rear. A
-- single heading snap swings the supported person away from both hands.
-- Turn under the existing arm pose, checking the wrists on every step.
local function face_rear(c: Team, ped: string, dt: number): boolean
    return Motion.turn(ped, -c.right.y, c.right.x, dt, true)
end

local function move(c: Team, dt: number, left: Point, right: Point, body: Point): string?
    if elapsed(c, "move") == nil then
        if c.supported or c.time > 1.9 then return pause(c, "carry playback absent", dt) end
        return nil
    end
    local aim, gap = support(c, left, right, body)
    if aim == nil or gap > 0.68 then return pause(c, "hands lost during carry", dt) end
    if not follow(c, body, aim) then return fail(c, "carry adjustment refused") end
    c.gap, c.supported = 0, true
    local target = c.route[c.leg]
    local a, b = side(target, c.right, -WIDTH, 0), side(target, c.right, WIDTH, 0)
    if not walk(c, a, b, dt, true) then return nil end
    if c.leg < #c.route then
        c.leg += 1
        c.wait = 0
        return nil
    end
    if not open(c) then
        c.last = "rear stayed closed"
        if c.time - (c.opening or c.time) > 3.2 then return fail(c, "rear stayed closed") end
        return nil
    end
    if c.animate then
        local first, second = face_rear(c, c.people[1], dt), face_rear(c, c.people[2], dt)
        if not first or not second or gap > 0.34 then
            if c.time - (c.opening or c.time) > 6 then return fail(c, "not aligned at rear") end
            return nil
        end
    end
    c.opening = nil
    c.stage[1], c.stage[2] = a, b
    c.aim[1], c.aim[2] = side(left, c.right, 0, -0.7), side(right, c.right, 0, -0.7)
    if not play(c, "load", "unload") then return fail(c, "rear placement unavailable") end
    return nil
end

local function release(c: Team): boolean
    local p = c.parent
    if p == nil then return true end
    if not original(c, p) or not attached(c, p) or foreign(c) then return false end
    return (Native.call("ENTITY::DETACH_ENTITY", "h,b,b->", c.patient, true, true))
end

local function inside(c: Team): Point
    -- Use the actual ambulance seat where its bone is reported inside
    -- the rear compartment. Otherwise align just inside the opening.
    if c.ambulance then
        local ok, index = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", c.van, vise.joaat("seat_dside_r"))
        if ok and type(index) == "number" and index > 0 then
            local seat = xyz(Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", c.van, index))
            local p = if seat then relative(c.van, seat) else nil
            if p ~= nil and math.abs(p.x) < 0.95 and p.y > c.rear + 0.35 and p.y < 0 and p.z > c.floor then return p end
        end
    end
    return point(0, c.rear + 1.12, c.floor + 0.96)
end

local function load(c: Team, dt: number, left: Point, right: Point, body: Point): string?
    if not near(left, c.stage[1], 0.7) or not near(right, c.stage[2], 0.7) then
        return fail(c, "crew away from rear")
    end
    if not open(c) then return pause(c, "rear not open", dt) end
    if not c.handed then
        local age = elapsed(c, "putdown_ped1")
        if age == nil then
            if c.time > 1.9 then return pause(c, "putdown playback absent", dt) end
            return nil
        end
        local aim, gap = support(c, left, right, body)
        if aim == nil or gap > 0.65 then return pause(c, "hands lost at rear", dt) end
        if age < 0.92 or gap > 0.35 then
            if not follow(c, body, aim) then return fail(c, "placement refused") end
            return nil
        end
        local here = relative(c.van, body)
        if here == nil or math.abs(here.x) > 0.95 or math.abs(here.y - c.rear) > 1.03 or math.abs(here.z) > 1.4 then
            return pause(c, "casualty short of sill", dt)
        end
        if not release(c) then return fail(c, "crew release refused") end
        c.handed = true
        c.gap = 0
        return nil
    end
    if c.start == nil then
        local ok, held = Native.call("ENTITY::IS_ENTITY_ATTACHED", "h->b", c.patient)
        if not ok or held ~= false then return pause(c, "crew release unconfirmed", dt) end
        c.parent = nil
        local here = relative(c.van, body)
        if here == nil or math.abs(here.x) > 0.95 or math.abs(here.y - c.rear) > 1.03 then
            return fail(c, "missed rear handoff")
        end
        if not bind(c, c.van, here, 0) then return fail(c, "rear attachment refused") end
        c.start, c.destination, c.gap = here, inside(c), 0
        return nil
    end
    local start, destination = c.start, c.destination
    if start == nil or destination == nil then return fail(c, "missing rear alignment") end
    if c.ready < 1 then
        if c.time < c.next_move then return nil end
        -- Advance only from the last confirmed position. A large frame
        -- cannot jump to the seat, even during a long read interruption.
        local f = math.min(1, c.ready + math.min(0.085, 0.105 / math.max(0.1, dist(start, destination))))
        local pose = blend(start, destination, f)
        pose.z += 0.065 * math.sin(math.pi * f)
        if not bind(c, c.van, pose, math.pi * 0.5 * f) then return fail(c, "slide refused") end
        c.ready, c.gap = f, 0
        return nil
    end
    if not c.ambulance then
        Log.info(string.format("services: coroner at rear, van attachment and position confirmed %.1fs", c.time))
        return "work_finished"
    end
    if not c.detached then
        if not release(c) then return fail(c, "patient release refused") end
        c.detached = true
        return nil
    end
    local ok, held = Native.call("ENTITY::IS_ENTITY_ATTACHED", "h->b", c.patient)
    if not ok or held ~= false then return pause(c, "patient release unconfirmed", dt) end
    local seat = world(c.van, destination)
    if seat == nil or dist(body, seat) > 0.45 then return fail(c, "patient off seat") end
    c.parent = nil
    if Native.seat_state(c.van, c.patient, 1) ~= "outside" then return fail(c, "seat changed") end
    if not Native.call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", c.patient, c.van, 1) then
        return fail(c, "seat task refused")
    end
    c.step, c.time, c.gap = "boarding", 0, 0
    return nil
end

function Carry.tick(c: Team, dt: number): string?
    c.time += dt
    if c.time >= STEPS[c.step] then return fail(c, c.last or "timed out") end
    if c.animate ~= (Settings.get("service_animation") == true) then return fail(c, "animation switched") end
    if not original(c, c.van) then return pause(c, "vehicle unavailable", dt) end
    for _, h in c.people do
        if Native.is_dead(h) then return fail(c, "worker down") end
        local ok, seated = Native.call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", h, false)
        if not ok or seated ~= EMPTY then return pause(c, "worker not confirmed outside", dt) end
        local read, fallen = Native.call("PED::IS_PED_RAGDOLL", "h->b", h)
        if read and fallen == true then return fail(c, "worker fell") end
    end
    local left, right = at(c.people[1]), at(c.people[2])
    local body, van = at(c.patient), at(c.van)
    local speed = Driving.measured(c.van)
    if body == nil or van == nil or left == nil or right == nil or speed == nil then
        return pause(c, "missing position or speed", dt)
    end
    if speed >= 1 or dist(van, c.parked) > 0.72 then return fail(c, "vehicle moved") end
    if c.ambulance then
        local seat = Native.seat_state(c.van, c.patient, 1)
        if c.step == "boarding" then
            if seat == "seated" then return "hospital" end
            if seat == "changed" then return fail(c, "another occupant") end
            c.last = "seat " .. seat
            return nil
        end
        if seat == "changed" then return fail(c, "seat occupied") end
        if seat ~= "outside" then return pause(c, "seat " .. seat, dt) end
    else
        local read, car = Native.call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", c.patient, false)
        if not read or car ~= EMPTY then return pause(c, "body not confirmed outside", dt) end
    end
    if c.step == "pair" then
        if not near(body, c.base, 0.75) then return fail(c, "casualty moved") end
        if not identify(c) then return pause(c, "no confirmed rear doors", dt) end
        c.gap = 0
        if walk(c, c.stage[1], c.stage[2], dt, false) then
            -- Keep the start paired even when one needs a longer turn.
            if c.animate then
                local a, b = c.aim[1], c.aim[2]
                local first = Motion.turn(c.people[1], a.x - left.x, a.y - left.y, dt, false)
                local second = Motion.turn(c.people[2], b.x - right.x, b.y - right.y, dt, false)
                if not first or not second then
                    local since = c.aligning or c.time
                    c.aligning = since
                    if c.time - since > 2.8 then return fail(c, "pickup alignment not confirmed") end
                    return nil
                end
            end
            if not play(c, "lift", "lift") then return fail(c, "pickup unavailable") end
        else
            c.aligning = nil
        end
        return nil
    end
    if dist(left, right) > 1.82 then return fail(c, "workers separated") end
    if c.claimed and foreign(c) then return fail(c, "casualty has another owner") end
    if c.claimed and not c.detached and not (c.handed and c.start == nil) and not aligned(c, body) then
        return pause(c, "attachment or position not confirmed", dt)
    end
    if c.step == "lift" then return lift(c, dt, left, right, body) end
    if c.step == "carry" then return move(c, dt, left, right, body) end
    return load(c, dt, left, right, body)
end

-- Work removes the claim from the ride. Only release our own contact.
-- An accepted attachment can be visible to the owner query a frame before
-- the pair query. Never detach something a different responder now owns.
function Carry.stop(c: Team, complete: boolean): boolean
    if original(c, c.van) then
        for _, d in c.doors do
            if d.asked then Native.call("VEHICLE::SET_VEHICLE_DOOR_SHUT", "h,i32,b->", c.van, d.id, false) end
        end
    end
    if complete then return false end
    -- The walking task runs independently of the arm animation. Interrupt
    -- only our unexpired order, never a fallen, seated or replaced worker.
    for ped, expires in c.walking do
        if c.time >= expires or not original(c, ped) or Native.is_dead(ped) then continue end
        local read, vehicle = Native.call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
        local known, fallen = Native.call("PED::IS_PED_RAGDOLL", "h->b", ped)
        if read and vehicle == EMPTY and known and fallen == false then
            Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, 300)
        end
    end
    table.clear(c.walking)
    if not original(c, c.patient) or foreign(c) then return false end
    local vehicle = Native.vehicle(c.patient)
    if vehicle ~= nil and vehicle ~= c.van then return false end
    local parent = c.parent
    if parent ~= nil and original(c, parent) then
        local ok, owner = Native.call("ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", c.patient)
        if (ok and owner == parent) or attached(c, parent) then
            Native.call("ENTITY::DETACH_ENTITY", "h,b,b->", c.patient, true, true)
        end
    end
    return true
end

return Carry
