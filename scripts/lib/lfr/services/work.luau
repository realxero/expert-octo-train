--!strict
-- What the crews do once they stand at the scene.
--
-- The methods are after Florinida FR by ItsMK1 (GPL-3.0), where they were tried in the game: the winch and the place on the
-- flatbed, where medics treat and how somebody is revived, how firefighters put a fire out, how a body is carried and laid
-- into the van. The numbers that are not from there are ours.
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Driving = require("lfr/stop/driving")
local Ride = require("lfr/services/ride")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")

local Settings = require("lfr/core/settings")
local Motion = require("lfr/services/motion")
local Clips = require("lfr/world/clips")

local Work = { HURT = 0.75 } -- same threshold for dispatch and treatment readback

local WALK_AGAIN_S, WALK_MAX_S = 4, 45
local HOOK_S, WINCH_MPS, WINCH_MIN_S, WINCH_MAX_S = 5, 1.4, 2, 9
local DECK_S, DECK_GUESS_M, DECK_GAP_M = 3, 1.1, 0.03
local TREAT_S, CHECK_S, ROUNDS = 6, 4, 3
local EXAMINE_S = 7
local SPRAY_FAR_M, SPRAY_M, SPRAY_S, SPRAY_AGAIN_S, FIRE_LOOK_M = 14, 18, 8, 2, 28
local NOBODY = string.rep("\0", 16)
local WALK, RUN = 1.35, 2.0

type Point = { x: number, y: number, z: number }
export type Work = {
    motion: Motion.Group,
    ride: Ride.Ride,
    target: string?, -- a car or a person, nil: a fire at the spot
    model: string?,
    spot: Point,
    step: string,
    time: number,
    walk: number,
    walked: number,
    round: number,
    from: Point, -- on the winch, seen from the truck
    to: Point,
    yaw: number,
    turned: number, -- the way it points on the truck: 0 or half a turn
    long: number,
    deck: number?,
    controls: Point?,
}

local low, high = buffer.create(32), buffer.create(32)
local hit, hit_at, hit_normal, hit_entity = buffer.create(16), buffer.create(32), buffer.create(32), buffer.create(16)

function Work.new(ride: Ride.Ride, target: string?, spot: Point): Work
    local model = if target ~= nil then Native.model(target) else nil
    return { motion = {}, ride = ride, target = target, model = model, spot = spot, step = "out", time = 0, walk = 0, walked = 0, round = 0, from = spot, to = spot,
        yaw = 0, turned = 0, long = 0, deck = nil, controls = nil }
end

local function go(w: Work, step: string)
    Motion.stop(w.motion)
    Log.info(string.format("services: %s %s after %.0f s", w.ride.service, step, w.time))
    w.step, w.time, w.walk = step, 0, 0
end

local function size(model: string): (Point?, Point?)
    buffer.fill(low, 0, 0)
    buffer.fill(high, 0, 0)
    if not Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", model, low, high) then
        return nil, nil
    end
    local a = { x = buffer.readf32(low, 0), y = buffer.readf32(low, 4), z = buffer.readf32(low, 8) }
    local b = { x = buffer.readf32(high, 0), y = buffer.readf32(high, 4), z = buffer.readf32(high, 8) }
    if b.x - a.x > 0.3 and b.y - a.y > 0.5 and b.z - a.z > 0.3 and b.y - a.y < 30 then
        return a, b
    end
    return nil, nil
end
Work.size = size

local function between(a: string, p: Point): number
    local x, y, z = Native.position(a)
    return if x ~= nil and y ~= nil and z ~= nil then math.sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2 + (z - p.z) ^ 2) else math.huge
end

local function place_of(entity: string): Point?
    local x, y, z = Native.position(entity)
    return if x ~= nil and y ~= nil and z ~= nil then { x = x, y = y, z = z } else nil
end

-- Sends somebody of the crew there. True when they are close enough, or have tried for long and are not far.
local function walk_to(w: Work, ped: string, entity: string, stop_m: number, dt: number, mps: number): (boolean, boolean)
    local p = place_of(entity)
    if p == nil then
        return false, true
    end
    local far = between(ped, p)
    local tolerance = if stop_m < 1 and w.walked < 8 then 0.28 else 0.9
    if far <= stop_m + tolerance then
        return true, false
    end
    w.walked += dt
    if w.walked > WALK_MAX_S then
        return false, true
    end
    w.walk -= dt
    if w.walk <= 0 then
        w.walk = WALK_AGAIN_S
        Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", ped, entity, -1, stop_m, mps)
    end
    return false, false
end

local function face(ped: string, entity: string)
    Native.call("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", ped, entity, -1, 0, 0, 0)
end

local function attach(thing: string, to: string, at: Point, yaw: number, solid: boolean): boolean
    Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", thing, to, -1, at.x, at.y, at.z, 0, 0, yaw,
        false, false, false, solid, 2)
    local ok, on = Native.call("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", thing, to)
    return ok and on == true
end

local function heading(entity: string): number?
    local ok, x, y = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", entity)
    return if ok and type(x) == "number" and type(y) == "number" then math.atan2(-x, y) else nil
end

local function empty(car: string): boolean
    for seat = -1, 3 do
        if Native.in_seat(car, seat) ~= nil then
            return false
        end
    end
    return true
end

-- How high the flatbed is, seen from the truck: the game is asked what is below a point over it.
local function deck(truck: string, y: number, top: number): number?
    local ok, ax, ay, az = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", truck, 0.5, y, top + 0.5)
    local ok_b, bx, by, bz = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", truck, 0.5, y, -1)
    if not ok or not ok_b or type(ax) ~= "number" or type(bx) ~= "number" then
        return nil
    end
    local ok_r, ray = Native.call("SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32", ax, ay, az, bx, by, bz,
        2, NOBODY, 7) -- 2: vehicles
    if not ok_r or type(ray) ~= "number" or ray == 0 then
        return nil
    end
    for _, b in { hit, hit_at, hit_normal, hit_entity } do
        buffer.fill(b, 0, 0)
    end
    local ok_s, state = Native.call("SHAPETEST::GET_SHAPE_TEST_RESULT", "i32,buf,buf,buf,buf,b->i32", ray, hit, hit_at, hit_normal, hit_entity, false)
    if not ok_s or state ~= 2 or buffer.readu8(hit, 0) == 0 or buffer.readstring(hit_entity, 0, 16) ~= truck then
        return nil
    end
    for _, stride in { 4, 8 } do -- packed, or each number in a cell of its own
        local ok_l, lx, ly, lz = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", truck,
            buffer.readf32(hit_at, 0), buffer.readf32(hit_at, stride), buffer.readf32(hit_at, stride * 2))
        if ok_l and type(lx) == "number" and type(ly) == "number" and type(lz) == "number"
            and math.abs(lx - 0.5) < 0.25 and math.abs(ly - y) < 0.35 and lz < top then
            return lz
        end
    end
    return nil
end

-- Work from the right side of the bed, clear of the winch path. A
-- failed walk must never move the operator by force or delay the tow.
local function controls(w: Work, worker: string, truck: string, right: number, ahead: number)
    if not Settings.get("service_animation") then return end
    local ok, x, y = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", truck, right, ahead, 0)
    local _, _, z = Native.position(worker)
    if ok and type(x) == "number" and type(y) == "number" and z ~= nil and Walking.to(worker, x, y, z, WALK, 8) then
        w.controls = { x = x, y = y, z = z }
        go(w, "controls")
    end
end

local function tow(w: Work, dt: number): string?
    local r = w.ride
    local t = r.taken :: Driving.Taken
    local car, worker = w.target, r.crew[1]
    if car == nil or not Native.exists(car) or not empty(car) or car == State.now.call.vehicle
        or car == State.now.kit.car or car == State.now.custody.car then
        return "target_gone"
    end
    if not Native.exists(worker) or Native.is_dead(worker) then return "crew_lost" end
    if w.step == "out" then
        if Ride.get_out(r, worker, dt) then
            go(w, "walk")
        end
    elseif w.step == "walk" then
        local there, never = walk_to(w, worker, car, 3, dt, WALK)
        if there or never then -- the winch reaches further than they walk
            face(worker, car)
            go(w, "hook")
            if there then Motion.start(w.motion, worker, "connect", 0.55) end
        end
    elseif w.step == "hook" or w.step == "controls" then
        local model, truck_model = Native.model(car), Native.model(t.car)
        local a, b = nil :: Point?, nil :: Point?
        local ta, tb = nil :: Point?, nil :: Point?
        if model ~= nil and truck_model ~= nil then
            a, b = size(model)
            ta, tb = size(truck_model)
        end
        if a == nil or b == nil or ta == nil or tb == nil or b.y - a.y > 6.8 or b.x - a.x > 3.2 then
            Log.info("services: tow: too big for the truck, or the game does not say how big it is")
            return "target_gone"
        end
        local y = ta.y * 0.45
        w.deck = w.deck or deck(t.car, y, tb.z)
        if w.step == "hook" and (w.time < HOOK_S or (w.deck == nil and w.time < HOOK_S + DECK_S)) then
            return nil
        end
        if w.step == "hook" then
            controls(w, worker, t.car, tb.x + 0.55, y)
            if w.controls ~= nil then return nil end
        end
        local panel = w.controls
        if panel ~= nil and between(worker, panel) > 0.8 and w.time < 8 then return nil end
        if w.deck == nil then
            Log.info("services: tow: the flatbed's height was not found, guessing it")
        end
        local x, cy, z = Native.position(car)
        local mine, theirs = heading(t.car), heading(car)
        local ok, ox, oy, oz = false, nil :: any, nil :: any, nil :: any
        if x ~= nil and cy ~= nil and z ~= nil then
            ok, ox, oy, oz = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", t.car, x, cy, z)
        end
        if not ok or type(ox) ~= "number" or mine == nil or theirs == nil or not empty(car) then
            return "target_gone"
        end
        w.from = { x = ox, y = oy, z = oz }
        w.to = { x = 0, y = y, z = (w.deck or (ta.z + DECK_GUESS_M)) - a.z + DECK_GAP_M }
        -- whichever end is closer to the truck goes first
        local turn = (theirs - mine + math.pi) % (2 * math.pi) - math.pi
        w.turned = if math.abs(turn) <= math.pi / 2 then 0 else math.pi
        w.yaw = (turn - w.turned + math.pi) % (2 * math.pi) - math.pi
        w.long = math.clamp(math.sqrt((w.to.x - ox) ^ 2 + (w.to.y - oy) ^ 2) / WINCH_MPS, WINCH_MIN_S, WINCH_MAX_S)
        Ride.take(r, car)
        Native.call("VEHICLE::BRING_VEHICLE_TO_HALT", "h,f32,i32,b,b->", t.car, 1.0, 5, false, false)
        go(w, "winch")
        if panel ~= nil and between(worker, panel) <= 0.8 then
            local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", t.car)
            if ok and type(fx) == "number" and type(fy) == "number" then Clips.face(worker, -fy, fx) end
            Motion.start(w.motion, worker, "hook", 0.2)
        end
    elseif w.step == "winch" then
        local s = math.min(1, w.time / w.long)
        -- first behind the truck, and only then up
        local up = math.max(0, (s - 0.5) * 2)
        local at = { x = w.from.x * (1 - math.min(1, s * 2)), y = w.from.y + (w.to.y - w.from.y) * s, z = w.from.z + (w.to.z - w.from.z) * up }
        if not attach(car, t.car, at, w.turned + w.yaw * (1 - s), true) then
            Log.info("services: tow: the car does not stay on the winch")
            return "crew_lost"
        elseif s >= 1 then
            return "work_finished"
        end
    end
    return nil
end

function Work.down(ped: string): boolean
    if Native.is_dead(ped) then
        return true
    end
    for _, name in { "PED::IS_PED_FATALLY_INJURED", "PED::IS_PED_RAGDOLL" } do
        local ok, yes = Native.call(name, "h->b", ped)
        if ok and yes == true then
            return true
        end
    end
    return false
end

-- The game itself says so: nobody who only lies there.
function Work.dead(ped: string): boolean
    local ok, dead = Native.call("ENTITY::IS_ENTITY_DEAD", "h->b", ped)
    return ok and dead == true
end

function Work.health(ped: string): (number?, number?)
    local ok, now = Native.call("ENTITY::GET_ENTITY_HEALTH", "h->i32", ped)
    local ok_m, most = Native.call("ENTITY::GET_ENTITY_MAX_HEALTH", "h,b->i32", ped, false)
    if ok and ok_m and type(now) == "number" and type(most) == "number" and most > 0 then
        return now, most
    end
    return nil, nil
end

-- The one you stopped or arrested stays with you, whatever happens to them.
local function yours(ped: string): boolean
    return ped == State.now.stop.driver
end

local function treat(ped: string)
    if Work.down(ped) then
        Native.call("PED::REVIVE_INJURED_PED", "h->", ped)
    end
    local now, most = Work.health(ped)
    if now ~= nil and most ~= nil and now < most then
        Native.call("ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->", ped, most, NOBODY, false, false)
    end
end

local function attend(w: Work, medic: string, patient: string)
    face(medic, patient)
    go(w, "treat")
    local down = Native.vehicle(patient) == nil and Work.down(patient)
    Motion.start(w.motion, medic, if down then "revive" else "check", 0.5)
end

local function ems(w: Work, dt: number): string?
    local r = w.ride
    local patient, medic = w.target, r.crew[2] or r.crew[1]
    if patient == nil or not Native.exists(patient) or Work.dead(patient) then
        return "target_gone"
    end
    if not Native.exists(medic) or Native.is_dead(medic) then return "crew_lost" end
    if w.step == "out" then
        local out = true
        for _, ped in r.crew do
            out = Ride.get_out(r, ped, dt) and out
            if Native.vehicle(ped) ~= nil then
                r.task = 0 -- the other one gets the order as well
            end
        end
        if out or (Native.vehicle(medic) == nil and w.time > 6) then
            go(w, "walk")
        elseif w.time > 15 then
            return "crew_lost"
        end
    elseif w.step == "walk" then
        local there, never = walk_to(w, medic, patient, if Native.vehicle(patient) == nil then 0.78 else 1.7, dt, RUN)
        if there then
            attend(w, medic, patient)
        elseif never then
            Log.info("services: ems: no way to the patient")
            return "crew_lost"
        end
    elseif (w.step == "treat" and w.time >= TREAT_S) or (w.step == "look" and w.time >= CHECK_S) then
        -- Recheck after the animation. A moving driver can be on another
        -- street by now. Never heal them or move them into a seat remotely.
        local spot = place_of(patient)
        if spot == nil then return "target_gone" end
        if between(medic, spot) > 3 or Native.vehicle(medic) ~= nil then
            w.walk = 0
            go(w, "walk")
            return nil
        end
        if w.step == "treat" then
            w.round += 1
            treat(patient)
            go(w, "look")
            return nil
        end
        local health, maximum = Work.health(patient)
        local down = Work.down(patient)
        Log.info(string.format("services: ems check %d health %s/%s down %s after %.1fs",
            w.round, tostring(health), tostring(maximum), tostring(down), w.time))
        if not down and health ~= nil and maximum ~= nil and health >= Work.HURT * maximum then
            return "treated"
        elseif w.round < ROUNDS then
            attend(w, medic, patient)
        elseif yours(patient) or not down or Native.vehicle(patient) ~= nil then
            return "treatment_failed"
        else
            Ride.take(r, patient)
            Native.call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", patient, (r.taken :: Driving.Taken).car, 1)
            go(w, "boarding")
        end
    elseif w.step == "boarding" then
        local car = (r.taken :: Driving.Taken).car
        if Native.vehicle(patient) == car and Native.in_seat(car, 1) == patient then
            return "hospital"
        elseif w.time >= 3 then
            Log.info("services: ems: patient did not board after 3s")
            return "crew_lost"
        end
    end
    return nil
end

local function coroner(w: Work, dt: number): string?
    local r = w.ride
    local t = r.taken :: Driving.Taken
    local body, worker = w.target, r.crew[1]
    if body == nil or not Native.exists(body) or not Work.dead(body) then
        return "target_gone"
    end
    if not Native.exists(worker) or Native.is_dead(worker) then return "crew_lost" end
    if w.step == "out" then
        if Ride.get_out(r, worker, dt) then
            go(w, "walk")
        end
    elseif w.step == "walk" then
        local there, never = walk_to(w, worker, body, if Native.vehicle(body) ~= nil then 1.8 else 0.8, dt, WALK)
        if there then
            face(worker, body)
            go(w, "examine")
            Motion.start(w.motion, worker, if Native.vehicle(body) == nil then "examine" else "check", 0.45)
        elseif never then
            Log.info("services: coroner: no way to the body")
            return "crew_lost"
        end
    elseif w.step == "examine" and w.time >= EXAMINE_S then
        local car = Native.vehicle(body)
        local spot = place_of(body)
        if spot == nil or between(worker, spot) > 3 then return "target_gone" end
        if car ~= nil and (not Native.exists(car) or (Driving.measured(car) or math.huge) >= 1) then
            Log.info("services: coroner: vehicle moved during examination")
            return "target_gone"
        end
        Ride.take(r, body)
        if not attach(body, worker, { x = 0, y = 0.45, z = 0.32 }, 0, true) then
            Log.info("services: coroner: cannot carry the body")
            return "crew_lost"
        end
        w.walked = 0
        go(w, "carry")
    elseif w.step == "carry" then
        local there, never = walk_to(w, worker, t.car, 3, dt, 1)
        if there or never then
            Native.call("ENTITY::DETACH_ENTITY", "h,b,b->", body, true, true)
            if not attach(body, t.car, { x = -0.38, y = -1.4, z = 0.35 }, 0, true) then
                return "crew_lost"
            end
            return "work_finished"
        end
    end
    return nil
end

function Work.fires(p: Point, m: number): number?
    local ok, n = Native.call("FIRE::GET_NUMBER_OF_FIRES_IN_RANGE", "v3,f32->i32", p.x, p.y, p.z, m)
    return if ok and type(n) == "number" and n >= 0 then n else nil
end

function Work.burns(entity: string): boolean
    local ok, yes = Native.call("FIRE::IS_ENTITY_ON_FIRE", "h->b", entity)
    return ok and yes == true
end

local function fire(w: Work, dt: number): string?
    local r = w.ride
    local car = w.target
    if w.step == "out" then
        local out = 0
        for _, ped in r.crew do
            if Ride.get_out(r, ped, dt) then
                out += 1
            else
                r.task = 0
            end
        end
        if out == #r.crew or (out > 0 and w.time > 6) then
            go(w, "walk")
        elseif w.time > 15 then
            return "crew_lost"
        end
    elseif w.step == "walk" then
        local close = false
        w.walk -= dt
        w.walked += dt
        for _, ped in r.crew do
            if not Native.exists(ped) or Native.is_dead(ped) or Native.vehicle(ped) ~= nil then continue end
            local x, y = Native.position(ped)
            if between(ped, w.spot) <= SPRAY_FAR_M then
                close = true
            elseif w.walk <= 0 and x ~= nil and y ~= nil then
                -- A late firefighter must not keep running into the fire after
                -- their partner has stopped to spray.
                local dx, dy = x - w.spot.x, y - w.spot.y
                local distance = math.max(1, math.sqrt(dx ^ 2 + dy ^ 2))
                Walking.to(ped, w.spot.x + 9 * dx / distance, w.spot.y + 9 * dy / distance, w.spot.z, RUN)
            end
        end
        if w.walk <= 0 then
            w.walk = WALK_AGAIN_S
        end
        if close then
            go(w, "spray")
            for i, ped in r.crew do
                if Native.exists(ped) and not Native.is_dead(ped) and Native.vehicle(ped) == nil then
                    Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, -1)
                    if between(ped, w.spot) > SPRAY_FAR_M then continue end
                    local x, y = Native.position(ped)
                    if x ~= nil and y ~= nil then Clips.face(ped, w.spot.x - x, w.spot.y - y) end
                    Motion.start(w.motion, ped, if i == 1 then "spray" else "cover", if i == 1 then 0.15 else 0.55)
                end
            end
        elseif w.walked > WALK_MAX_S then
            Log.info("services: fire: no way to it")
            return "crew_lost"
        end
    elseif w.step == "spray" and w.time >= SPRAY_S then
        w.walk -= dt
        if w.walk > 0 then
            return nil
        end
        w.walk = SPRAY_AGAIN_S
        Native.call("FIRE::STOP_FIRE_IN_RANGE", "v3,f32->", w.spot.x, w.spot.y, w.spot.z, SPRAY_M)
        if car ~= nil and Native.exists(car) and Work.burns(car) then
            Native.call("FIRE::STOP_ENTITY_FIRE", "h->", car)
        end
        if Work.fires(w.spot, FIRE_LOOK_M) == 0 and (car == nil or not Native.exists(car) or not Work.burns(car)) then
            return "work_finished"
        end
    end
    return nil
end

local DO: { [string]: (Work, number) -> string? } = { tow = tow, ems = ems, coroner = coroner, fire = fire }

-- Broken off: nothing stays hanging on somebody or half on the truck.
function Work.stop(w: Work)
    Motion.stop(w.motion)
    local thing = w.target
    if (w.step == "winch" or w.step == "carry") and thing ~= nil and Native.exists(thing)
        and (w.model == nil or Native.model(thing) == w.model) then
        Native.call("ENTITY::DETACH_ENTITY", "h,b,b->", thing, true, true)
        local i = table.find(w.ride.load, thing)
        if i ~= nil then
            table.remove(w.ride.load, i)
        end
        Native.let_go(thing)
    end
    w.step = "over"
end

-- Reports confirmed work or a specific failure once, then waits for release.
function Work.tick(w: Work, dt: number): string?
    local t = w.ride.taken
    if w.step == "over" or t == nil then
        return nil
    end
    local entity = w.target
    if entity ~= nil and w.model ~= nil and Native.exists(entity) and Native.model(entity) ~= w.model then
        local i = table.find(w.ride.load, entity)
        if i ~= nil then table.remove(w.ride.load, i) end
        go(w, "over")
        return "target_gone"
    end
    w.time += dt
    Motion.tick(w.motion, dt)
    local what = DO[w.ride.service](w, dt)
    if what == "target_gone" or what == "crew_lost" or what == "treatment_failed" then
        Work.stop(w)
    elseif what ~= nil then
        go(w, "over")
    end
    return what
end

return Work
