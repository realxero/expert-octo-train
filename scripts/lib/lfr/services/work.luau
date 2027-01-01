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
local Towable = require("lfr/services/towable")
local Winch = require("lfr/services/winch")
local Walking = require("lfr/world/walking")

local Settings = require("lfr/core/settings")
local Motion = require("lfr/services/motion")
local Carry = require("lfr/services/carry")
local Clips = require("lfr/world/clips")

local Work = { HURT = 0.75 } -- same threshold for dispatch and treatment readback

local WALK_AGAIN_S, WALK_MAX_S = 4, 45
local TOW_REACH_M, PANEL_TRY_S, PANEL_MAX_S = 1.35, 8, 16
local PANEL_STALL_S, CORNER_M = 1.8, 0.35
local HOOK_S = 5
local DECK_S, DECK_GUESS_M, DECK_GAP_M = 3, 1.1, 0.03
local TREAT_S, CHECK_S, ROUNDS = 6, 4, 3
local EXAMINE_S, READ_S, EXIT_S = 7, 1.6, 3
local SPRAY_FAR_M, SPRAY_M, SPRAY_S, SPRAY_AGAIN_S, FIRE_LOOK_M = 14, 18, 8, 2, 28
local NOBODY = string.rep("\0", 16)
local WALK, RUN = 1.35, 2.0

type Point = { x: number, y: number, z: number }
type Body = { mid: Point, c: number, s: number, width: number, length: number }
type Panel = { route: { Point }, leg: number, best: number, stuck: number, attempts: number }
type Seat = {
    car: string, model: string, index: number, parked: Point,
    door: Point?, route: { Point }, leg: number,
}
export type Work = {
    motion: Motion.Group,
    crew_models: { [string]: string },
    ride: Ride.Ride,
    target: string?, -- a car or a person, nil: a fire at the spot
    transfer: Carry.Transfer?,
    telemetry: number,
    seat: Seat?, -- original passenger seat until an exit is confirmed
    unread: number,
    model: string?,
    attached_to: string?, -- last parent we asked for, never inferred from the work phase
    spot: Point,
    step: string,
    time: number,
    walk: number,
    walked: number,
    round: number,
    winch: Winch.Path?,
    deck: number?,
    controls: Point?,
    panel: Panel?,
    goal: Point?, -- bumper, corner, parked truck or van doors
    focus: Point?,
    places: { [string]: Point }, -- individual positions for partners
    posted: { [string]: boolean },
    again: number, -- separate from the lead responder's walk timer
    lead: number, -- winch lever engages before the vehicle moves
}

local low, high = buffer.create(32), buffer.create(32)
local hit, hit_at, hit_normal, hit_entity = buffer.create(16), buffer.create(32), buffer.create(32), buffer.create(16)

function Work.new(ride: Ride.Ride, target: string?, spot: Point): Work
    local model = if target ~= nil and Native.exists(target) then Native.model(target) else nil
    local crew_models: { [string]: string } = {}
    for i, ped in ride.crew do
        local id = if Native.exists(ped) then Native.model(ped) else nil
        -- Arrival can start work during Ride's short identity-read grace.
        -- Keep its original claim. Never learn a replacement on recovery.
        if ride.spec ~= nil and (ride.service == "ems" or ride.service == "coroner") then
            id = ride.spec.crew[i]
        end
        if id ~= nil then crew_models[ped] = id end
    end
    return { motion = {}, crew_models = crew_models, ride = ride, target = target, model = model, attached_to = nil, spot = spot,
        step = "out", time = 0, walk = 0, walked = 0, round = 0, unread = 0, telemetry = 0,
        winch = nil, deck = nil, controls = nil, places = {}, posted = {}, again = 0, lead = 0 }
end

local function go(w: Work, step: string)
    if w.step == "winch" and step ~= "winch" then Winch.hide() end
    Motion.stop(w.motion)
    Log.info(string.format("services: %s %s after %.0f s", w.ride.service, step, w.time))
    w.step, w.time, w.walk = step, 0, 0
    if step == "walk" then
        local seat = w.seat
        if seat ~= nil then
            table.clear(seat.route)
            seat.leg, seat.door = 1, nil
        end
        table.clear(w.places)
        table.clear(w.posted)
        w.again = 0
    end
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

local function nearby(ped: string, target: Point, distance: number): boolean
    local x, y, z = Native.position(ped)
    return x ~= nil and y ~= nil and z ~= nil and math.abs(z - target.z) <= 1.6
        and (x - target.x) ^ 2 + (y - target.y) ^ 2 <= distance ^ 2
end

-- Sends somebody of the crew there. True when they are close enough, or have tried for long and are not far.
local function walk_to(w: Work, ped: string, entity: string, stop_m: number, dt: number, mps: number): (boolean, boolean)
    local p = place_of(entity)
    if p == nil then
        return false, true
    end
    -- A person on the ground and a standing worker have roots at
    -- different heights. Measure reach in the horizontal plane.
    if stop_m < 1 then
        if nearby(ped, p, stop_m + (if w.walked < 9 then 0.22 else 0.55)) then return true, false end
    elseif between(ped, p) <= stop_m + 0.9 then
        return true, false
    end
    w.walked += dt
    if w.walked > WALK_MAX_S then
        return false, true
    end
    w.walk -= dt
    if w.walk <= 0 then
        w.walk = WALK_AGAIN_S
        if stop_m < 1 and nearby(ped, p, 2.2) then
            local x, y, z = Native.position(ped)
            if x ~= nil and y ~= nil and z ~= nil then
                local dx, dy = x - p.x, y - p.y
                local d = math.sqrt(dx * dx + dy * dy)
                if d > stop_m and Walking.to(ped, p.x + dx / d * stop_m, p.y + dy / d * stop_m, z, WALK, 3) then
                    return false, false
                end
            end
        end
        Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", ped, entity, -1, stop_m, mps)
    end
    return false, false
end

-- The work timer is independent of cosmetic streaming. Keep the old
-- minimum when clips fail, and bound the extra time for a full sequence.
local function busy(w: Work, ped: string, minimum: number, limit: number): boolean
    return w.time < minimum or (w.time < limit and Motion.active(w.motion, ped))
end

local function offset(entity: string, x: number, y: number, z: number): Point?
    local ok, wx, wy = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", entity, x, y, 0)
    if not ok or type(wx) ~= "number" or type(wy) ~= "number" then return nil end
    return { x = wx, y = wy, z = z }
end

local function face(ped: string, aim: Point?)
    if aim == nil then return end
    local x, y = Native.position(ped)
    if x ~= nil and y ~= nil then Clips.face(ped, aim.x - x, aim.y - y) end
end

local function attached(thing: string, parent: string): boolean
    local ok, on = Native.call("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", thing, parent)
    return ok and on == true
end


local function heading(entity: string): number?
    local ok, x, y = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", entity)
    return if ok and type(x) == "number" and type(y) == "number" then math.atan2(-x, y) else nil
end

local function empty(car: string): boolean
    return Towable.occupants(car) == 0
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

-- Work at the closest edge of the actual model. A radius around its
-- centre leaves the operator several metres from a compact car.
local function bumper(w: Work, worker: string, car: string): boolean
    if not Settings.get("service_animation") or w.model == nil then return false end
    local a, b = size(w.model)
    local p = place_of(worker)
    if p == nil or a == nil or b == nil then return false end
    local ok, x, y = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", car, p.x, p.y, p.z)
    if not ok or type(x) ~= "number" or type(y) ~= "number" then return false end
    local bx = math.clamp(x, a.x, b.x)
    local by = math.clamp(y, a.y, b.y)
    local dx, dy = x - bx, y - by
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 0.1 then return false end
    local target = offset(car, bx + dx / d * 0.68, by + dy / d * 0.68, p.z)
    local edge = offset(car, bx, by, p.z)
    if target == nil or edge == nil then return false end
    w.focus = edge
    if nearby(worker, target, 0.25) or not Walking.to(worker, target.x, target.y, target.z, WALK, 5) then return false end
    w.goal = target
    go(w, "align")
    return true
end

-- A completed task is not proof of arrival. Check the measured edge even
-- after a blocked alignment. With clips off, keep the original short walk.
local function in_reach(w: Work, worker: string): boolean
    local edge = w.focus
    if edge ~= nil then return nearby(worker, edge, TOW_REACH_M) end
    return nearby(worker, w.spot, if Settings.get("service_animation") then 2.4 else 3.9)
end

local function missed(w: Work, worker: string): string
    Log.info(string.format("services: tow: operator out of reach during %s after %.1fs, %.1fm away",
        w.step, w.time, between(worker, w.focus or w.spot)))
    return "crew_lost"
end

local function connect(w: Work, worker: string): string?
    if not in_reach(w, worker) then return missed(w, worker) end
    local point = w.focus or w.spot
    go(w, "hook")
    if not Motion.start(w.motion, worker, "connect", 0.35, point) then face(worker, point) end
    return nil
end

local function distance(a: Point, b: Point): number
    return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2)
end

local function body(entity: string, a: Point, b: Point, z: number): Body?
    local mid = offset(entity, (a.x + b.x) / 2, (a.y + b.y) / 2, z)
    local h = heading(entity)
    if mid == nil or h == nil then return nil end
    return { mid = mid, c = math.cos(h), s = math.sin(h), width = (b.x - a.x) / 2, length = (b.y - a.y) / 2 }
end

-- A straight walk must miss each model, allowing room for a person.
-- Separate on the vehicle's two axes and the normal to the walk.
local function crosses(car: Body, a: Point, b: Point): boolean
    local x, y = (a.x+b.x)/2 - car.mid.x, (a.y+b.y)/2 - car.mid.y
    local dx, dy = (a.x-b.x)/2, (a.y-b.y)/2
    local u, v = x*car.c + y*car.s, y*car.c - x*car.s
    local du, dv = dx*car.c + dy*car.s, dy*car.c - dx*car.s
    local w, l = car.width + 0.38, car.length + 0.38
    return math.abs(u) < w + math.abs(du) and math.abs(v) < l + math.abs(dv)
        and math.abs(u*dv - v*du) < w*math.abs(dv) + l*math.abs(du)
end

-- The nearest bumper can be on the far side of the load. Find the shortest
-- clear route through the eight outside corners. Never cut a corner on time.
local function around(from: Point, to: Point, load: Body, bed: Body, gap: number): { Point }?
    if not crosses(load, from, to) and not crosses(bed, from, to) then return { to } end
    local points = { from, to }
    for _, b in { load, bed } do
        for _, x in { -b.width-gap, b.width+gap } do
            for _, y in { -b.length-gap, b.length+gap } do
                table.insert(points, { x = b.mid.x + x*b.c - y*b.s, y = b.mid.y + x*b.s + y*b.c, z = from.z })
            end
        end
    end
    local costs: { number } = { 0 }
    local prev: { number } = {}
    local done: { boolean } = {}
    for _ = 1, #points do
        local i, best = 0, math.huge
        for j, cost in costs do
            if not done[j] and cost < best then i, best = j, cost end
        end
        if i == 0 then return nil end
        if i == 2 then
            local route: { Point } = {}
            while i ~= 1 do
                table.insert(route, 1, points[i])
                i = prev[i]
            end
            return route
        end
        done[i] = true
        local start = points[i]
        for j, p in points do
            if done[j] then continue end
            local cost = best + distance(start, p)
            if cost < (costs[j] or math.huge) and not crosses(load, start, p) and not crosses(bed, start, p) then
                costs[j], prev[j] = cost, i
            end
        end
    end
    return nil
end

local function controls(w: Work, worker: string, car: string, truck: string, a: Point, b: Point,
    ta: Point, tb: Point, ahead: number, dt: number): (boolean, boolean)
    local p, at = place_of(truck), place_of(worker)
    if p == nil or at == nil then return false, true end
    local target = offset(truck, tb.x + 0.55, ahead, at.z)
    local edge = offset(truck, tb.x, ahead, p.z)
    if target == nil or edge == nil then return false, true end
    if w.step == "hook" then
        go(w, "controls")
        w.goal = nil
        w.panel = { route = {}, leg = 1, best = math.huge, stuck = 0, attempts = 0 }
    end
    w.controls, w.focus = target, edge
    local panel = w.panel
    if panel == nil then return false, true end
    -- Don't interrupt a good walk at arm's length. Accept a slightly
    -- imperfect stance only when the operator cannot close the last gap.
    local settled = w.time >= PANEL_TRY_S and (w.goal == nil or panel.stuck >= 0.6)
    if nearby(worker, edge, TOW_REACH_M) and (distance(at, target) <= 0.28 or settled) then
        return true, false
    end
    if w.time >= PANEL_MAX_S then return false, true end
    w.walk -= dt
    local goal = w.goal
    if goal ~= nil then
        local left = distance(at, goal)
        -- An actor can be within waypoint tolerance but not far enough
        -- around the corner. Check the next leg from the actual position.
        local turn = false
        if left <= CORNER_M and panel.leg < #panel.route then
            local next_at = panel.route[panel.leg + 1]
            local load, bed = body(car, a, b, at.z), body(truck, ta, tb, at.z)
            turn = load ~= nil and bed ~= nil and not crosses(load, at, next_at) and not crosses(bed, at, next_at)
        end
        if turn then
            panel.leg += 1
            panel.best, panel.stuck, w.walk = math.huge, 0, 0
            goal = panel.route[panel.leg]
        elseif left < panel.best - 0.15 then
            panel.best, panel.stuck = left, 0
        else
            panel.stuck += dt
            if panel.stuck >= PANEL_STALL_S then
                Log.info(string.format("services: tow controls walk stalled, leg %d/%d %.1fm left after %.1fs",
                    panel.leg, #panel.route, left, w.time))
                goal, w.walk = nil, 0
            end
        end
    end
    if w.walk > 0 then return false, false end
    if goal == nil then
        local load, bed = body(car, a, b, at.z), body(truck, ta, tb, at.z)
        panel.attempts += 1
        local wide = panel.attempts % 2 == 0
        local via = if wide then offset(truck, tb.x + 1.35, ahead - 0.7, at.z) else target
        local route = if load ~= nil and bed ~= nil and via ~= nil then around(at, via, load, bed, if wide then 1.5 else 0.95) else nil
        if route == nil then
            w.goal, w.walk = nil, 1.5
            Log.info(string.format("services: tow controls no clear walk, try %d at %.1fs", panel.attempts, w.time))
            return false, false
        end
        if wide then table.insert(route, target) end
        panel.route, panel.leg, panel.best, panel.stuck = route, 1, math.huge, 0
        goal = route[1]
    end
    if goal == nil then return false, true end -- no safe leg to walk
    -- The flatbed's origin can be well above the walking surface. Use the
    -- worker's measured height for every leg, including a renewed order.
    local sent = Walking.to(worker, goal.x, goal.y, at.z, WALK, 5)
    Log.info(string.format("services: tow controls walk %s, try %d leg %d/%d %.1fm at %.1fs",
        if sent then "ordered" else "refused", panel.attempts, panel.leg, #panel.route, distance(at, goal), w.time))
    w.goal, w.walk = if sent then goal else nil, if sent then WALK_AGAIN_S else 1
    return false, false
end

local function pull(w: Work, path: Winch.Path, truck: string, car: string, dt: number): string?
    local status = Winch.read(path, truck, car)
    if status ~= "free" and status ~= "held" then
        path.wait += dt
        Winch.hide()
        if status ~= "foreign" and path.wait <= 0.65 then return nil end
        Log.info(string.format("services: tow winch failed: %s after %.2fs", status, path.elapsed))
        return "crew_lost"
    end
    path.wait = 0
    if path.complete then
        Log.info(string.format("services: tow deck confirmed after %.2fs", path.elapsed))
        return "work_finished"
    end
    local pose = path.last or Winch.pose(path, 0)
    if Settings.get("service_animation") then Winch.show(path, truck, car, pose) else Winch.hide() end
    path.inspect -= dt
    if path.inspect <= 0 then
        if not Winch.clear(path, truck, car, pose) then
            path.blocked += dt
            if path.blocked <= 3 then return nil end
            Log.info("services: tow winch failed: path blocked")
            return "crew_lost"
        end
        path.blocked, path.inspect = 0, 0.16
    end
    if status == "held" then path.elapsed = math.min(path.seconds, path.elapsed + math.min(dt, 0.18)) end
    local next_pose = Winch.pose(path, path.elapsed / path.seconds)
    if not Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->",
        car, truck, -1, next_pose.x, next_pose.y, next_pose.z, next_pose.pitch, 0, next_pose.yaw,
        false, false, false, true, 2) then
        Log.info("services: tow winch failed: attachment refused")
        return "crew_lost"
    end
    path.last, path.complete, w.attached_to = next_pose, path.elapsed >= path.seconds, truck
    return nil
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
    if w.step ~= "out" and Native.vehicle(worker) ~= nil then return "crew_lost" end
    local approach = w.step == "out" or w.step == "walk"
    if w.attached_to == nil and ((Driving.measured(car) or math.huge) >= 1
        or not nearby(car, w.spot, if approach then 2.5 else 0.6)) then
        Log.info("services: tow target moved before connection")
        return "target_gone"
    end
    if w.step == "out" then
        if Ride.get_out(r, worker, dt) then
            go(w, "walk")
        elseif w.time > 15 then
            return "crew_lost"
        end
    elseif w.step == "walk" then
        local there, never = walk_to(w, worker, car, 3, dt, WALK)
        if never then return missed(w, worker) end
        if there then
            local at = place_of(car)
            if at == nil then return "target_gone" end
            w.spot = at
            if not bumper(w, worker, car) then return connect(w, worker) end
        end
    elseif w.step == "align" then
        if w.goal ~= nil and not nearby(worker, w.goal, 0.28) and w.time < 5 then return nil end
        return connect(w, worker)
    elseif w.step == "hook" or w.step == "controls" then
        if w.step == "hook" and not in_reach(w, worker) then return missed(w, worker) end
        local model, truck_model = Native.model(car), Native.model(t.car)
        if model == nil or truck_model == nil then
            Log.info("services: tow model unavailable before loading")
            return "target_gone"
        end
        local a, b = size(model)
        local ta, tb = size(truck_model)
        if a == nil or b == nil or ta == nil or tb == nil or b.y - a.y > 6.8 or b.x - a.x > 3.2 then
            Log.info("services: tow: too big for the truck, or the game does not say how big it is")
            return "target_gone"
        end
        local y = Winch.deck_y(ta.y)
        w.again -= dt
        if w.deck == nil and w.again <= 0 then
            w.deck, w.again = deck(t.car, y, tb.z), 0.35
        end
        if w.step == "hook" and (busy(w, worker, HOOK_S, 16) or (w.deck == nil and w.time < HOOK_S + DECK_S)) then
            return nil
        end
        if w.step == "controls" or Settings.get("service_animation") then
            local there, never = controls(w, worker, car, t.car, a, b, ta, tb, y, dt)
            if never then return missed(w, worker) end
            if not there then return nil end
        end
        if w.deck == nil then
            Log.info("services: tow: the flatbed's height was not found, guessing it")
        end
        local x, cy, z = Native.position(car)
        local mine, theirs = heading(t.car), heading(car)
        local ok, ox, oy, oz = false, nil :: any, nil :: any, nil :: any
        if x ~= nil and cy ~= nil and z ~= nil then
            ok, ox, oy, oz = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", t.car, x, cy, z)
        end
        if not ok or type(ox) ~= "number" or type(oy) ~= "number" or type(oz) ~= "number" or mine == nil or theirs == nil or not empty(car) then
            return "target_gone"
        end
        local start = { x = ox, y = oy, z = oz }
        local finish = { x = 0, y = y, z = (w.deck or (ta.z + DECK_GUESS_M)) - a.z + DECK_GAP_M }
        local turn = (theirs - mine + math.pi) % (2 * math.pi) - math.pi
        local reverse = math.abs(turn) > math.pi / 2
        local yaw = (turn - (if reverse then math.pi else 0) + math.pi) % (2 * math.pi) - math.pi
        local path, why = Winch.plan(start, finish, ta.y, a, b, yaw, reverse, Towable.kind(model) == "motorcycle")
        if path == nil then
            Log.info(string.format("services: tow alignment failed: %s, %.1fm across %.1fm behind", why or "unknown", ox, -oy))
            return "crew_lost"
        end
        if Winch.read(path, t.car, car) ~= "free" then return "target_gone" end
        w.winch = path
        w.goal = place_of(t.car)
        if w.goal == nil then return "crew_lost" end
        if not Ride.take(r, car, w.model) then return "target_gone" end
        Native.call("VEHICLE::BRING_VEHICLE_TO_HALT", "h,f32,i32,b,b->", t.car, 1.0, 5, false, false)
        go(w, "winch")
        if w.controls ~= nil and Motion.start(w.motion, worker, "hook", 0.18, w.focus) then
            w.lead = -1
        end
    elseif w.step == "winch" then
        local parked = w.goal
        if parked == nil or not nearby(t.car, parked, 0.65) or (Driving.measured(t.car) or math.huge) >= 0.7 or not in_reach(w, worker) then
            Log.info("services: tow: truck or operator moved during winching")
            return "crew_lost"
        end
        if w.lead < 0 then
            -- A request for the lever does not mean the hand reached it.
            if w.time < 2.8 and Motion.active(w.motion, worker) and not Motion.active(w.motion, worker, "rf_base") then
                return nil
            end
            w.lead = w.time
        end
        local path = w.winch
        if path == nil then return "crew_lost" end
        return pull(w, path, t.car, car, dt)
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
    local ok_m, most = Native.call("ENTITY::GET_ENTITY_MAX_HEALTH", "h->i32", ped)
    if ok and ok_m and type(now) == "number" and type(most) == "number" and most > 0 then
        return now, most
    end
    return nil, nil
end

-- VISE 1.2.2 natives-verified-1.0.2.1 (MIT). The convenience vehicle
-- query also returns nil on a refused read. That cannot prove an exit.
local function seat_read(w: Work, ped: string): string
    if w.seat == nil then
        local read, car = Native.call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
        if not read or type(car) ~= "string" or #car ~= 16 then return "unknown" end
        if car == NOBODY then return "outside" end
        if (w.step ~= "out" and w.step ~= "walk") or not Native.exists(car) then return "changed" end
        local id, p = Native.model(car), place_of(car)
        if id == nil or p == nil then return "changed" end
        w.seat = { car = car, model = id, index = -2, parked = p, route = {}, leg = 1 }
    end
    local s = w.seat
    if s == nil then return "unknown" end
    if not Native.exists(s.car) or Native.model(s.car) ~= s.model or not nearby(s.car, s.parked, 0.65) then
        return "changed"
    end
    local speed = Driving.measured(s.car)
    if speed == nil then return "unknown" end
    if speed >= 1 then return "changed" end
    if s.index == -2 then
        local ok, index = Native.call("PED::GET_SEAT_PED_IS_USING", "h->i32", ped)
        if not ok or type(index) ~= "number" or index < -1 or index % 1 ~= 0 then return "unknown" end
        s.index = index
    end
    return Native.seat_state(s.car, ped, s.index)
end

-- Keep the original seat pinned across a delayed or one-sided exit.
-- Nobody may act on a newly occupied seat or an unconfirmed vacancy.
local function observe(w: Work, ped: string, dt: number): string
    local state = seat_read(w, ped)
    if state == "unknown" then
        w.unread += dt
        if w.unread < READ_S then return state end
    else
        w.unread = 0
        if state == "seated" then
            if w.step ~= "lift" and w.step ~= "pair" then return state end
        elseif state == "outside" then
            if w.seat == nil or w.step == "exit" or w.step == "pair" or w.step == "lift" then return state end
        end
    end
    Log.info(string.format("services: %s seat %s during %s at %.1fs", w.ride.service, state, w.step, w.time))
    return "changed"
end

-- Aim just outside the actual door hinge. On cars without the bone, use
-- the model edge. Cross around an end of the car when on the wrong side.
local function door_route(s: Seat, worker: string)
    local p, a, b = place_of(worker), size(s.model)
    if p == nil or a == nil or b == nil or s.index > 2 then return end
    local side = if s.index == -1 or s.index == 1 then -1 else 1
    local rear = s.index > 0
    local x, y = if side < 0 then a.x else b.x, if rear then -0.7 else 0.35
    local name = (if side < 0 then "door_dside_" else "door_pside_") .. (if rear then "r" else "f")
    local read, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", s.car, vise.joaat(name))
    if read and type(bone) == "number" and bone > 0 then
        local ok, u, v, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", s.car, bone)
        if ok and type(u) == "number" and type(v) == "number" and type(z) == "number" then
            local got, right, ahead = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", s.car, u, v, z)
            if got and type(right) == "number" and type(ahead) == "number" and right * side >= 0.4
                and right * side <= 1.7 and math.abs(ahead) < 2.5 then
                x, y = right, ahead - 0.5
            end
        end
    end
    local door = offset(s.car, x + side * 0.75, y, p.z)
    if door == nil then return end
    s.door = door
    local ok, right, ahead = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", s.car, p.x, p.y, p.z)
    if ok and type(right) == "number" and type(ahead) == "number" and right * side < -0.2 then
        local around = if ahead < 0 then a.y - 0.85 else b.y + 0.85
        for _, sign in { -side, side } do
            local corner = offset(s.car, if sign < 0 then a.x - 0.8 else b.x + 0.8, around, p.z)
            if corner ~= nil then table.insert(s.route, corner) end
        end
    end
    table.insert(s.route, door)
end

local function reach_person(w: Work, worker: string, ped: string, dt: number, speed: number): (boolean, boolean)
    local s = w.seat
    if s == nil then return walk_to(w, worker, ped, 0.78, dt, speed) end
    if #s.route == 0 then
        local there, never = walk_to(w, worker, ped, 1.75, dt, speed)
        if not there or not Settings.get("service_animation") then return there, never end
        door_route(s, worker)
        w.walk = 0
    end
    local door = s.door
    if door == nil or nearby(worker, door, 0.55) then return true, false end
    w.walked += dt
    if w.walked >= WALK_MAX_S then
        local close = nearby(worker, door, 0.95)
        return close, not close
    end
    if s.leg < #s.route and nearby(worker, s.route[s.leg], 0.6) then
        s.leg, w.walk = s.leg + 1, 0
    end
    w.walk -= dt
    if w.walk <= 0 then
        local next_at = s.route[s.leg]
        w.walk = 3
        if not Walking.to(worker, next_at.x, next_at.y, next_at.z, speed, 4) then
            local close = nearby(worker, door, 0.95)
            return close, not close
        end
    end
    return false, false
end

local function by_door(w: Work, worker: string): boolean
    local s = w.seat
    if s == nil then return true end
    local goal = s.door
    return goal == nil or nearby(worker, goal, 1.05)
end

-- The one you stopped or arrested stays with you, whatever happens to them.
local function yours(ped: string): boolean
    return ped == State.now.stop.driver
end

local function treat(w: Work, ped: string)
    if Work.down(ped) then
        Native.call("PED::REVIVE_INJURED_PED", "h->", ped)
        if w.seat ~= nil and seat_read(w, ped) ~= "seated" then return end
    end
    local now, most = Work.health(ped)
    if now ~= nil and most ~= nil and now < most then
        Native.call("ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->", ped, most, NOBODY, false, false)
    end
end

-- The second medic approaches a separate point on the patient's flank.
-- The lead never waits for the partner, and neither actor is moved by force.
local function assist(w: Work, lead: string, patient: string, dt: number)
    local helper = if lead == w.ride.crew[1] then w.ride.crew[2] else w.ride.crew[1]
    if helper == nil or helper == lead or not Settings.get("service_animation") or w.posted[helper]
        or not Native.exists(helper) or Native.is_dead(helper) or Native.vehicle(helper) ~= nil then return end
    local at = place_of(patient)
    local h = place_of(helper)
    local l = place_of(lead)
    if at == nil or h == nil or l == nil then return end
    local goal = w.places[helper]
    if goal == nil then
        local dx, dy = l.x - at.x, l.y - at.y
        local d = math.sqrt(dx * dx + dy * dy)
        if d < 0.3 then return end
        local side = if (h.x - at.x) * dy - (h.y - at.y) * dx < 0 then -1.45 else 1.45
        local back = if w.seat ~= nil then 1.85 else 0.4
        goal = { x = at.x + (side * dy + back * dx) / d, y = at.y + (back * dy - side * dx) / d, z = at.z }
        w.places[helper] = goal
    end
    if nearby(helper, goal, 0.65) and nearby(helper, at, 3) and not nearby(helper, l, 0.92) then
        if w.step == "treat" then
            w.posted[helper] = true
            Motion.start(w.motion, helper, "assist", 0.3, at)
        end
        return
    end
    w.again -= dt
    if w.again <= 0 then
        w.again = 3
        Walking.to(helper, goal.x, goal.y, goal.z, RUN, 4)
    end
end

local function attend(w: Work, medic: string, patient: string)
    local aim = place_of(patient)
    if aim == nil then return end
    w.spot = aim
    go(w, "treat")
    table.clear(w.posted)
    local down = w.seat == nil and Work.down(patient)
    if not Motion.start(w.motion, medic, if down then "stabilize" else "dress", 0.35, aim) then face(medic, aim) end
end

-- Neither service may move someone directly from the treatment spot
-- to a vehicle. Keep the passenger seat pinned until the lift finishes.
local function begin_transfer(w: Work, lead: string, patient: string): string?
    local t = w.ride.taken
    local id = if t ~= nil and Native.exists(t.car) then Native.model(t.car) else nil
    if id == nil then return "crew_lost" end
    local low_edge, high_edge = size(id)
    if low_edge == nil or high_edge == nil then
        Log.info("services: " .. w.ride.service .. " transfer: vehicle bounds unavailable")
        return "crew_lost"
    end
    local seat = w.seat
    local team = Carry.begin(w.ride, w.motion, lead, patient, w.model, low_edge, high_edge, if seat then seat.parked else nil)
    if team == nil then
        Log.info("services: " .. w.ride.service .. " transfer: missing partner, vehicle or position")
        return "crew_lost"
    end
    w.transfer = team
    go(w, "pair")
    return nil
end

local function transport(w: Work, team: Carry.Transfer, dt: number): string?
    local status = Carry.tick(team, dt)
    if team.step ~= w.step then
        w.step, w.time = team.step, 0
        if team.step == "carry" then w.seat = nil end
    end
    if status == "work_finished" or status == "hospital" then
        Carry.stop(team, true)
        w.transfer = nil
    end
    return status
end

local function ems(w: Work, dt: number): string?
    local r = w.ride
    local patient, medic = w.target, r.crew[2] or r.crew[1]
    if patient == nil or not Native.exists(patient) then return "target_gone" end
    if not Native.exists(medic) or Native.is_dead(medic) then return "crew_lost" end
    local team = w.transfer
    if team ~= nil then
        if yours(patient) or (w.step ~= "boarding" and not Work.down(patient)) then
            Log.info("services: ems transfer: protected or no longer down")
            return "treatment_failed"
        end
        return transport(w, team, dt)
    end
    local state = observe(w, patient, dt)
    if state == "unknown" then return nil end
    if state == "changed" then return "target_gone" end
    if w.step == "walk" or w.step == "treat" then assist(w, medic, patient, dt) end
    if w.step == "out" then
        local out, lead = true, false
        for _, ped in r.crew do
            local outside = Ride.get_out(r, ped, dt)
            if ped == medic then lead = outside end
            out = outside and out
        end
        if out or (lead and w.time > 6) then
            go(w, "walk")
        elseif w.time > 15 then
            return "crew_lost"
        end
    elseif w.step == "walk" then
        local there, never = reach_person(w, medic, patient, dt, RUN)
        if there then
            attend(w, medic, patient)
        elseif never then
            Log.info("services: ems: no way to the patient")
            return "crew_lost"
        end
    elseif w.step == "treat" or w.step == "look" then
        -- Recheck after the animation. A moving driver can be on another
        -- street by now. Never heal them or move them into a seat remotely.
        local spot = place_of(patient)
        if spot == nil then return "target_gone" end
        if not nearby(medic, spot, if w.seat == nil then 1.75 else 3) or Native.vehicle(medic) ~= nil
            or not nearby(patient, w.spot, 1.25) or not by_door(w, medic) then
            go(w, "walk")
            return nil
        end
        if w.step == "treat" then
            if busy(w, medic, TREAT_S, 20) then return nil end
            w.round += 1
            treat(w, patient)
            go(w, "look")
            Motion.start(w.motion, medic, "reassess", 0.2, spot)
            return nil
        end
        if w.time < CHECK_S then return nil end
        local health, maximum = Work.health(patient)
        local down = Work.down(patient)
        Log.info(string.format("services: ems check %d health %s/%s down %s after %.1fs",
            w.round, tostring(health), tostring(maximum), tostring(down), w.time))
        if not down and health ~= nil and maximum ~= nil and health >= Work.HURT * maximum then
            return "treated"
        elseif w.round < ROUNDS then
            attend(w, medic, patient)
        elseif yours(patient) or not down or w.seat ~= nil then
            return "treatment_failed"
        else
            return begin_transfer(w, medic, patient)
        end
    end
    return nil
end

local function coroner(w: Work, dt: number): string?
    local r = w.ride
    local body, worker = w.target, r.crew[1]
    if body == nil or not Native.exists(body) then return "target_gone" end
    if not Native.exists(worker) or Native.is_dead(worker) then return "crew_lost" end
    local team = w.transfer
    if team ~= nil and w.seat == nil then return transport(w, team, dt) end
    local state = observe(w, body, dt)
    if state == "changed" then return "target_gone" end
    local seated, outside = state == "seated", state == "outside"
    if w.step == "exit" and not outside and w.time >= EXIT_S then
        Log.info(string.format("services: coroner: exit still %s after %.1fs", state, w.time))
        return "crew_lost"
    end
    if state == "unknown" then return nil end
    if team ~= nil then return transport(w, team, dt) end
    if w.step == "walk" or w.step == "examine" then assist(w, worker, body, dt) end
    if w.step == "out" then
        local out = true
        for _, ped in r.crew do
            if not Ride.get_out(r, ped, dt) then out = false end
        end
        if out then
            go(w, "walk")
        elseif w.time > 15 then
            Log.info("services: coroner: crew did not clear van in 15s")
            return "crew_lost"
        end
    elseif w.step == "walk" then
        local there, never = reach_person(w, worker, body, dt, WALK)
        if there then
            local point = place_of(body)
            if point == nil then return "target_gone" end
            w.spot = point
            go(w, "examine")
            if not Motion.start(w.motion, worker, if w.seat == nil then "examine" else "passenger", 0.35, point) then
                face(worker, point)
            end
        elseif never then
            Log.info("services: coroner: no way to the body")
            return "crew_lost"
        end
    elseif w.step == "examine" or w.step == "exit" then
        if Native.vehicle(worker) ~= nil or not by_door(w, worker) then return "crew_lost" end
        if w.step == "exit" and not outside then return nil end
        local spot = place_of(body)
        if spot == nil or not nearby(worker, spot, if seated then 3 else 1.9) then return "target_gone" end
        if w.step ~= "exit" and not nearby(body, w.spot, 1.25) then return "target_gone" end
        if w.step == "examine" and busy(w, worker, EXAMINE_S, 21) then return nil end
        if w.step == "examine" and seated then
            -- Only this confirmed dead occupant, once. Even an accepted
            -- warp needs a later empty seat and an independent exit read.
            if not Native.call("PED::_WARP_PED_OUT_OF_VEHICLE", "h->", body) then
                Log.info("services: coroner: passenger exit refused")
                return "crew_lost"
            end
            go(w, "exit")
            return nil
        end
        if not outside then return "target_gone" end
        if w.step == "exit" then
            Log.info(string.format("services: coroner: passenger and seat clear after %.1fs", w.time))
        end
        w.spot = spot
        return begin_transfer(w, worker, body)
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

-- Stand apart, several metres back from the fire. Never order a
-- firefighter to walk into the flames. A late partner can still join.
local function fire_line(w: Work, dt: number): boolean
    local r = w.ride
    local a = w.spot
    local truck = (r.taken :: Driving.Taken).car
    local origin = place_of(truck)
    local dx, dy = 0, 1
    if origin ~= nil then
        local x, y = origin.x - a.x, origin.y - a.y
        local d = math.sqrt(x * x + y * y)
        if d > 0.1 then dx, dy = x / d, y / d end
    end
    local ready = false
    local elapsed = w.walked + (if w.step == "spray" then w.time else 0)
    w.again -= dt
    for i, ped in r.crew do
        if not Native.exists(ped) or Native.is_dead(ped) or Native.vehicle(ped) ~= nil then
            w.posted[ped] = nil
            continue
        end
        local goal = w.places[ped]
        if goal == nil then
            local here = place_of(ped)
            if here == nil then continue end
            -- Take the nearer flank unless the first crew member has it.
            local side = if (here.x - a.x) * dy - (here.y - a.y) * dx < 0 then -1.65 else 1.65
            for _, other in w.places do
                side = if (other.x - a.x) * dy - (other.y - a.y) * dx < 0 then 1.65 else -1.65
                break
            end
            goal = { x = a.x + 7 * dx + side * dy, y = a.y + 7 * dy - side * dx, z = a.z }
            w.places[ped] = goal
        end
        local distance = between(ped, a)
        local in_range = distance >= 3.5 and distance <= SPRAY_FAR_M
        if not in_range and w.posted[ped] then
            Motion.cancel(w.motion, ped)
            w.posted[ped] = nil
        end
        local set = in_range and (w.posted[ped] == true or nearby(ped, goal, 0.75)
            or elapsed > 6 or not Settings.get("service_animation"))
        if not set and w.again <= 0 then
            local sent = Walking.to(ped, goal.x, goal.y, goal.z, RUN, 5)
            set = in_range and not sent
        end
        if not set then continue end
        ready = true
        if w.step == "spray" and not w.posted[ped] then
            w.posted[ped] = true
            if not Motion.start(w.motion, ped, if i == 1 then "spray" else "cover", if i == 1 then 0.15 else 0.45, a) then
                Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, 9000)
                face(ped, a)
            end
        end
    end
    if w.again <= 0 then w.again = WALK_AGAIN_S end
    return ready
end

local function fire(w: Work, dt: number): string?
    local r = w.ride
    local car = w.target
    if w.step == "out" then
        local out = 0
        for _, ped in r.crew do
            if Ride.get_out(r, ped, dt) then out += 1 end
        end
        if out == #r.crew or (out > 0 and w.time > 6) then
            go(w, "walk")
        elseif w.time > 15 then
            return "crew_lost"
        end
    elseif w.step == "walk" or w.step == "spray" then
        if car ~= nil and Native.exists(car) and Work.burns(car) and not nearby(car, w.spot, 2.5) then
            local latest = place_of(car)
            if latest == nil then return "target_gone" end
            w.spot = latest
            go(w, "walk")
        end
        if w.step == "walk" then w.walked += dt end
        local close = fire_line(w, dt)
        if w.step == "walk" then
            if close then
                go(w, "spray")
            elseif w.walked > WALK_MAX_S then
                Log.info("services: fire: no way to it")
                return "crew_lost"
            end
            return nil
        end
        if not close then
            go(w, "walk")
            return nil
        end
        if w.time < SPRAY_S then return nil end
        w.walk -= dt
        if w.walk > 0 then
            return nil
        end
        w.walk = SPRAY_AGAIN_S
        Native.call("FIRE::STOP_FIRE_IN_RANGE", "v3,f32->", w.spot.x, w.spot.y, w.spot.z, SPRAY_M)
        if car ~= nil and Native.exists(car) and Work.burns(car) then
            -- VISE 1.2.2 ped-camera-world and sandbox_toys.cpp (MIT).
            Native.call("FIRE::STOP_ENTITY_FIRE", "h,b,b->", car, true, true)
        end
        if Work.fires(w.spot, FIRE_LOOK_M) == 0 and (car == nil or not Native.exists(car) or not Work.burns(car)) then
            return "work_finished"
        end
    end
    return nil
end

local DO: { [string]: (Work, number) -> string? } = { tow = tow, ems = ems, coroner = coroner, fire = fire }

-- On cancellation release only our pending load. A completed load travels
-- with the ride. Remove a vanished handle before the game can reuse it.
function Work.stop(w: Work)
    if w.winch ~= nil then Winch.hide() end
    Motion.stop(w.motion)
    if w.step == "over" then return end
    local thing, parent, team = w.target, w.attached_to, w.transfer
    local release = team == nil or Carry.stop(team, false)
    w.step, w.attached_to, w.transfer = "over", nil, nil
    if thing == nil then return end
    local i = table.find(w.ride.load, thing)
    if i == nil then return end
    table.remove(w.ride.load, i)
    w.ride.models[thing] = nil
    if not release or w.model == nil or not Native.exists(thing) or Native.model(thing) ~= w.model then return end
    -- During the lever animation the car is claimed but not yet attached.
    -- A body that came loose may now be attached to something else.
    if parent ~= nil and Native.exists(parent) and attached(thing, parent) then
        Native.call("ENTITY::DETACH_ENTITY", "h,b,b->", thing, true, true)
    end
    Native.let_go(thing)
end

-- Reports confirmed work or a specific failure once, then waits for release.
function Work.tick(w: Work, dt: number): string?
    local t = w.ride.taken
    if w.step == "over" then return nil end
    if t == nil then
        Work.stop(w)
        return "crew_lost"
    end
    local entity = w.target
    local human = w.ride.service == "coroner" or w.ride.service == "ems"
    if human then
        if entity == nil or not Native.exists(entity) then
            Work.stop(w)
            return "target_gone"
        end
        local known, dead = Native.call("ENTITY::IS_ENTITY_DEAD", "h->b", entity)
        local id = Native.model(entity)
        local ready = known and type(dead) == "boolean" and id ~= nil
        if (id ~= nil and id ~= w.model) or (known and type(dead) == "boolean" and dead ~= (w.ride.service == "coroner")) then
            Log.info("services: " .. w.ride.service .. " casualty or condition changed during " .. w.step)
            Work.stop(w)
            return "target_gone"
        end
        for _, ped in w.ride.crew do
            local actual = if Native.exists(ped) then Native.model(ped) else nil
            if actual == nil then
                ready = false
            elseif actual ~= w.crew_models[ped] or Native.is_dead(ped) then
                Log.info("services: " .. w.ride.service .. " crew changed or down during " .. w.step)
                Work.stop(w)
                return "crew_lost"
            end
        end
        if not ready then
            w.telemetry += dt
            if w.telemetry < READ_S then return nil end
            Log.info("services: " .. w.ride.service .. " identity or death unreadable during " .. w.step)
            Work.stop(w)
            return "crew_lost"
        end
        w.telemetry = 0
    elseif entity ~= nil and Native.exists(entity) and (w.model == nil or Native.model(entity) ~= w.model) then
        Work.stop(w)
        return "target_gone"
    end
    for ped, model in w.crew_models do
        if not human and Native.exists(ped) and Native.model(ped) ~= model then
            Log.info("services: " .. w.ride.service .. " crew identity lost")
            Work.stop(w)
            return "crew_lost"
        end
    end
    w.time += dt
    Motion.tick(w.motion, dt)
    local what = DO[w.ride.service](w, dt)
    if what == "target_gone" or what == "crew_lost" or what == "treatment_failed" then
        if human then
            Log.info(string.format("services: %s work %s during %s after %.1fs", w.ride.service, what, w.step, w.time))
        end
        Work.stop(w)
    elseif what ~= nil then
        go(w, "over")
    end
    return what
end

return Work
