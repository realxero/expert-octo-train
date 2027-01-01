--!strict
-- The car of a service, with its crew: made out of your sight, driven to the scene, and away again.
--
--   making -> en_route -> stopping -> there -> boarding -> [departing with load] -> leaving -> gone
--
-- What the crew does while it is "there" is up to services/work. How it drives and how it is braked is as in backup/unit, after
-- Florinida FR by ItsMK1 (GPL-3.0). Nothing is deleted before your eyes: at the end the game takes it back in the traffic.
local Log = require("lfr/core/log")
local Types = require("lfr/core/types")
local Units = require("lfr/data/service_units")
local Maker = require("lfr/backup/maker")
local Roads = require("lfr/backup/roads")
local Probe = require("lfr/services/route_probe")
local Signal = require("lfr/backup/unit")
local Driving = require("lfr/stop/driving")
local Native = require("lfr/world/native")
local Towable = require("lfr/services/towable")

local Ride = {}

local CHECK_S = 0.25
local HURRY, CALM = 786468, 786603 -- driving styles: as backup/unit, and as the traffic
local SLOW_M, SLOW_MPS, STOP_RANGE_M = 45, 8, 3
local BRAKE_S, BRAKE_MIN_M, BRAKE_MAX_M = 1.0, 4, 20
local CLOSER_M, STUCK_S, MAX_TRIES = 2, 8, 3
local DETOUR_S = 10 -- allow a turn around the block before trying another approach
local WRONG_WAY_M = 24 -- so much further away than it was: it goes somewhere else
local WALK_M: { [string]: number } = { tow = 4, transport = 24, ems = 24, coroner = 24, fire = 32 }
local REORDER_S, ORDER_LIMIT = 0.8, 3
local STILL_MPS, HALT_MAX_S = 1, 12
local SAME_M = 25
local BOARD_AGAIN_S, BOARD_S, VERIFY_S = 4, 10, 1.5
local AWAY_M, AWAY_S = 70, 14
local DEPART_S, AGAIN_S, ORDERS = 8, 2.5, 3
local ROLL_MPS, CAR_M, LOAD_M = 0.5, 3, 2

type Pair = { x: number, y: number, cx: number, cy: number }
type Departure = { item: string, start: Pair, last: Pair, moving: number, orders: number, accepted: boolean }

export type Goal = { x: number, y: number, z: number, heading: number }
type Approach = { goal: Goal, left: number?, moving: number }
export type Ride = {
    service: string,
    spec: Units.Unit,
    aim: () -> Goal?, -- where it is to stop
    step: string,
    time: number,
    check: number,
    maker: Maker.Maker?,
    taken: Driving.Taken?,
    crew: { string },
    load: { string }, -- what it takes along: a car, a body, a patient
    models: { [string]: string }, -- claimed loads can outlive Work
    exits: { [string]: number },
    boarding: { [string]: boolean }, -- entry ordered, true after the one fallback
    pending: string?, -- a loaded ride must move before reporting a transfer
    departure: Departure?,
    missing: number,
    uncertain: number, -- time waiting for a readable vehicle or crew model
    subject: string?, -- the passenger or casualty, distinct from the assigned bay
    refused: number, retry_order: number,
    approach: Approach?, confirmed: boolean, -- first verified progress toward the ordered bay
    goal: Goal?,
    target: Goal?, -- the unadjusted curb, before separating vehicles
    bay_ok: ((Goal) -> boolean)?, -- special reach checks for a fire or a tow
    waiting: number, -- consecutive seconds without a usable bay
    slow: boolean,
    best: number,
    stuck: number,
    still: number, -- so long it does not move
    used: { { x: number, y: number } }, -- where it started before, and did not get on
    relocated: Roads.Spot?, -- read back on a later tick before changing the heading
    search: Roads.Search?, -- for a road closer to the scene
    search_from: number, -- distance when this search began, even after a wrong turn
    tries: number,
    task: number,
    from: { x: number, y: number },
}

local function prepare(service: string, spec: Units.Unit, aim: () -> Goal?, patrol: Types.Choice?): Ride
    local more = table.clone(spec.crew)
    local driver = table.remove(more, 1)
    local maker = Maker.new(patrol or { id = service, name = service, model = spec.model }, driver,
        { more = more, plain = if patrol ~= nil then nil else { preset = spec.preset, parts = spec.parts }, where = "road", scene = function(): { x: number, y: number, z: number }?
            local goal = aim()
            return if goal ~= nil then { x = goal.x, y = goal.y, z = goal.z } else nil
        end })
    return { service = service, spec = spec, aim = aim, step = "making", time = 0, check = 0, maker = maker, taken = nil, crew = {}, load = {},
        models = {}, exits = {}, boarding = {}, pending = nil, departure = nil, missing = 0, uncertain = 0, refused = 0, retry_order = 0,
        approach = nil, confirmed = false, goal = nil, waiting = 0, slow = false, best = math.huge, stuck = 0, still = 0, used = {}, relocated = nil,
        search = nil, search_from = 0, tries = 0, task = 0, from = { x = 0, y = 0 } }
end

function Ride.new(service: string, aim: () -> Goal?): Ride
    return prepare(service, Units[service], aim, nil)
end

-- Use the same patrol fitting, agency and officer pool as backup.
function Ride.patrol(choice: Types.Choice, crew: { string }, aim: () -> Goal?): Ride
    return prepare("transport", { model = choice.model, crew = crew, parts = {}, siren = false, mps = 16 }, aim, choice)
end

local function go(r: Ride, step: string)
    if r.taken ~= nil then
        if step == "gone" or step == "leaving" then
            Roads.release(r.taken.car)
        elseif step == "there" then
            Roads.parked(r.taken.car)
        end
    end
    Log.info(string.format("services: %s %s after %.0f s", r.service, step, r.time))
    r.approach = nil
    r.step, r.time, r.task, r.missing = step, 0, 0, 0
end

function Ride.car(r: Ride): string?
    return if r.taken ~= nil then r.taken.car elseif r.maker ~= nil then r.maker.car else nil
end

local function order(r: Ride, t: Driving.Taken, goal: Goal)
    Native.call("VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT", "h->", t.car)
    Driving.handbrake(t.car, false)
    Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", t.car, true, true, false)
    local ok = Native.call("TASK::TASK_VEHICLE_DRIVE_TO_COORD", "h,h,v3,f32,i32,u64,i32,f32,f32->", t.driver, t.car, goal.x, goal.y, goal.z,
        if r.slow then (if r.service == "tow" then 5.0 else SLOW_MPS) else r.spec.mps, 1, 0,
        if r.spec.siren then HURRY else CALM, if r.service == "tow" then 1.5 else STOP_RANGE_M, 0.0)
    r.refused = if ok then 0 else r.refused + 1
    r.retry_order = REORDER_S
    r.approach = if ok and not r.confirmed then { goal = goal, left = nil, moving = 0 } else nil
    if not ok then
        Log.info(string.format("services: %s approach order refused %d at %.1fs", r.service, r.refused, r.time))
    end
end

-- A missing read, a new bay or an out-of-sight move breaks continuity.
-- Keep the accepted order through short read gaps without issuing it again.
local function pause(r: Ride)
    local a = r.approach
    if a ~= nil then a.left, a.moving = nil, 0 end
end

local function halt(t: Driving.Taken, speed: number)
    Native.call("VEHICLE::BRING_VEHICLE_TO_HALT", "h,f32,i32,b,b->", t.car, math.clamp(speed * 1.2, 3, 20), 5, false, false)
end

-- Request a closer position only when nobody sees either end. The next tick checks the move.
local function bring_closer(r: Ride, t: Driving.Taken, me: string, s: Roads.Search): boolean
    local x, y, z = Native.position(t.car)
    if x == nil or y == nil or z == nil
        or Roads.visible({ x = x, y = y, z = z }) then
        return false
    end
    local current = math.sqrt((x - s.x) ^ 2 + (y - s.y) ^ 2)
    local wrong_level = math.abs(z - s.z) > 5
    local choices = Roads.recovery(s, me)
    for _, start in s.found do table.insert(choices, start) end
    for _, place in choices do
        local spot = place.spot
        local left = math.sqrt((spot.x - s.x) ^ 2 + (spot.y - s.y) ^ 2)
        if place.seen or (left >= current - CLOSER_M and not (wrong_level and left <= 115)) or math.abs(spot.z - s.z) > 5 then continue end
        local again = false
        for _, u in r.used do
            again = again or (spot.x - u.x) ^ 2 + (spot.y - u.y) ^ 2 < SAME_M ^ 2
        end
        if not again and Roads.hidden(spot, me) then
            table.insert(r.used, { x = spot.x, y = spot.y })
            Native.place(t.car, spot.x, spot.y, spot.z + 0.5)
            r.relocated = spot
            Log.info(string.format("services: %s requested move %.0fm to %.0fm after %.1fs", r.service, current, left, r.time))
            return true
        end
    end
    return false
end

-- A vacant bay can be too far from the actual person. Check before
-- reserving it, and again from wherever the vehicle stops.
local function suitable(r: Ride, bay: Goal): boolean
    local check = r.bay_ok
    if check ~= nil then return check(bay) end
    local subject = r.subject
    if subject == nil then return true end
    if not Native.exists(subject) then return false end
    local px, py, pz = Native.position(subject)
    local radius = if r.service == "transport" then 36 else 34
    return px ~= nil and py ~= nil and pz ~= nil and math.abs(bay.z - pz) <= 4 and (bay.x - px)^2 + (bay.y - py)^2 <= radius^2
end

local function reachable(r: Ride, goal: Goal, x: number, y: number, z: number, stopped: string?): boolean
    if math.abs(z - goal.z) > 5 or (x - goal.x)^2 + (y - goal.y)^2 > (WALK_M[r.service] or 24)^2 then return false end
    local heading = goal.heading
    if r.service == "tow" then
        if stopped == nil then return true end -- brake first, then verify actual alignment
        local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", stopped)
        if not ok or type(fx) ~= "number" or type(fy) ~= "number" or fx^2 + fy^2 < 0.5 then return false end
        heading = math.atan2(-fx, fy)
    end
    return suitable(r, { x = x, y = y, z = z, heading = heading })
end

local function drive(r: Ride, t: Driving.Taken, me: string, dt: number, v: number): string?
    local x, y, z = Native.position(t.car)
    if x == nil or y == nil or z == nil then
        pause(r)
        return nil
    end
    local moved = r.relocated
    if moved ~= nil then
        r.relocated = nil
        local miss = math.sqrt((x - moved.x) ^ 2 + (y - moved.y) ^ 2 + (z - moved.z) ^ 2)
        if miss <= 8 then
            Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", t.car, moved.heading)
        end
        Log.info(string.format("services: %s move readback %.1fm off at %.1fs", r.service, miss, r.time))
    end
    local known = r.goal
    r.task -= dt
    if known ~= nil and r.task <= 0 then
        r.task = 3
        local latest = r.aim()
        local base = r.target or known
        if latest == nil then
            pause(r)
        elseif (latest.x - base.x)^2 + (latest.y - base.y)^2 > 14^2 then
            Roads.release(t.car)
            known, r.goal, r.search, r.slow = nil, nil, nil, false
            Log.info("services: " .. r.service .. " retargeting a moving scene")
        end
    end
    local goal = known
    local reason = "no road or target"
    if goal == nil then
        local target = r.aim()
        if target ~= nil then
            r.target = target
            reason = "busy or vacancy unconfirmed"
            goal = Roads.reserve(t.car, target, r.service == "tow", function(bay: Goal): boolean
                reason = "out of reach or target unreadable"
                return suitable(r, bay)
            end)
        end
    end
    if goal == nil then
        r.approach = nil
        r.waiting += dt
        if r.waiting >= STUCK_S then
            Log.info(string.format("services: %s no usable bay for %.1fs after %.1fs en route: %s", r.service, r.waiting, r.time, reason))
            return "blocked"
        end
        return nil
    elseif known == nil then
        if r.waiting > 0 then
            Log.info(string.format("services: %s found a bay after %.1fs waiting", r.service, r.waiting))
            r.waiting = 0
        end
        r.goal, r.best, r.stuck, r.still = goal, math.huge, 0, 0
        order(r, t, goal)
        Log.info(string.format("services: %s drives to %.0f, %.0f, %.0f m", r.service, goal.x, goal.y, math.sqrt((x - goal.x) ^ 2 + (y - goal.y) ^ 2)))
    end
    if r.refused > 0 then
        r.retry_order -= dt
        if r.refused >= ORDER_LIMIT then return "blocked" end
        if r.retry_order <= 0 then order(r, t, goal) end
        return nil
    end
    local left = math.sqrt((x - goal.x) ^ 2 + (y - goal.y) ^ 2)
    local level = math.abs(z - goal.z) <= 5
    local close = reachable(r, goal, x, y, z, nil)
    local s = r.search
    if s ~= nil then
        if close or (level and left < r.search_from - CLOSER_M) then
            -- The original task kept running while the road was being checked.
            -- Compare with the start of the search, not a pre-detour best.
            r.search, r.best, r.stuck, r.still = nil, left, 0, 0
            Log.info(string.format("services: %s resumed its approach at %.0fm", r.service, left))
        else
            if Roads.step(s, me) then
                if not bring_closer(r, t, me, s) then
                    Log.info(string.format("services: %s cannot be put closer: %s", r.service, Roads.why(s)))
                end
                r.search, r.goal, r.slow = nil, nil, false
            end
            return nil
        end
    end
    if left < r.best - CLOSER_M then
        r.best, r.stuck = left, 0
    else
        r.stuck += dt
    end
    r.still = if v < STILL_MPS then r.still + dt else 0
    local radius = WALK_M[r.service] or 24
    local passed = r.best <= radius and left > r.best + 6
    local wrong = left > r.best + WRONG_WAY_M or (not level and left <= SLOW_M and r.stuck >= 3)
    local stalled = r.still >= STUCK_S or r.stuck >= DETOUR_S
    local braking = math.clamp(v * BRAKE_S, BRAKE_MIN_M, BRAKE_MAX_M)
    if level and ((close and (passed or stalled or left <= braking)) or (r.service == "tow" and left <= braking and v >= 2)) then
        halt(t, v)
        go(r, "stopping")
    elseif stalled or wrong or (passed and not close) then
        pause(r)
        r.tries += 1
        Log.info(string.format("services: %s comes no closer than %.0f m, now %.0f m at %.1f m/s, try %d", r.service, r.best, left, v, r.tries))
        if r.tries > MAX_TRIES then
            Log.info(string.format("services: %s gets no closer than %.0f m", r.service, r.best))
            return "blocked"
        end
        -- Try the short, screened trace before spending ticks on the wide grid.
        local search = Roads.search(goal.x, goal.y, goal.z, true, goal)
        if bring_closer(r, t, me, search) then
            r.goal, r.slow = nil, false
        else
            r.search, r.search_from = search, left
        end
        return nil
    elseif not r.slow and left <= SLOW_M then
        r.slow = true
        order(r, t, goal)
    end
    -- Require two consecutive advances, with the crew seated and the car
    -- rolling. Skip the update when braking is less than a second away.
    local a = r.approach
    if a ~= nil and a.goal == goal then
        local last = a.left
        local gaining = last ~= nil and last - left >= ROLL_MPS * CHECK_S
        a.moving = if level and v >= ROLL_MPS and gaining then a.moving + 1 else 0
        a.left = left
        if a.moving >= 2 and left > braking + v then
            r.approach, r.confirmed = nil, true
            Log.info(string.format("services: %s approaching at %.1fm/s, %.1fm left after %.1fs", r.service, v, left, r.time))
            return "moving"
        end
    end
    return nil
end

-- The creator has already identified the crew by model. Never operate on
-- a new occupant of a recycled handle. Retry a missing model once.
local function same(h: string, expected: string?): boolean
    if expected == nil or not Native.exists(h) then return false end
    local model = Native.model(h)
    if model == nil and Native.exists(h) then model = Native.model(h) end
    return model ~= nil and (model == expected or string.upper(model) == string.upper(expected))
end

-- A refused read is different from a confirmed replacement. While uncertain
-- no work, boarding, steering, speech or load handoff may advance.
local function identity(h: string, expected: string?): string?
    if expected == nil then return "missing claim" end
    local model = if Native.exists(h) then Native.model(h) else nil
    if model == nil then return "unreadable" end
    if model ~= expected and string.upper(model) ~= string.upper(expected) then return "replaced" end
    return nil
end

local function original(r: Ride, t: Driving.Taken): (string?, number)
    if t.left or t.driver ~= r.crew[1] or #r.crew ~= #r.spec.crew then return "claim changed", 0 end
    local issue = identity(t.car, t.car_model)
    if issue ~= nil then return issue, 0 end
    for i, ped in r.crew do
        local why = identity(ped, r.spec.crew[i])
        if why ~= nil then return why, i end
        if Native.is_dead(ped) then return "dead", i end
    end
    return nil, 0
end

local function seated(r: Ride, t: Driving.Taken): boolean
    for i, ped in r.crew do
        if Native.seat_state(t.car, ped, i - 2) ~= "seated" then return false end
    end
    return true
end

-- Keep the identity checked by Work, even after its animations end.
function Ride.take(r: Ride, entity: string, model: string?): boolean
    if model == nil or not same(entity, model) then return false end
    if table.find(r.load, entity) == nil then
        if not Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", entity, true, true) then return false end
        r.models[entity] = model
        table.insert(r.load, entity)
    end
    return r.models[entity] == model
end

-- A missed vehicle query is not an exit. Each partner gets their own
-- cadence. The work or transport step sets the deadline for getting out.
function Ride.get_out(r: Ride, ped: string, dt: number): boolean
    local t, index = r.taken, table.find(r.crew, ped)
    if t == nil or index == nil then return false end
    local at = Native.seat_state(t.car, ped, index - 2)
    if at == "outside" then
        r.exits[ped] = nil
        return true
    end
    local again = (r.exits[ped] or 0) - dt
    if at == "seated" and again <= 0 and (Driving.measured(t.car) or math.huge) < STILL_MPS then
        again = 3
        Native.call("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", ped, 0, 0)
    end
    r.exits[ped] = again
    return false
end

local function attached(thing: string, car: string): boolean
    local ok, on = Native.call("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", thing, car)
    return ok and on == true
end

local function cargo(r: Ride, t: Driving.Taken): boolean
    for _, thing in r.load do
        if not same(thing, r.models[thing]) then return false end
        if r.service == "ems" then
            if Native.seat_state(t.car, thing, 1) ~= "seated" then return false end
        else
            if not attached(thing, t.car) then return false end
            if r.service == "tow" and Towable.occupants(thing) ~= 0 then return false end
        end
    end
    return true
end

-- A load can still have its old model while someone else has attached
-- it or put the patient in another ambulance. Do not release their claim.
local function transferred(r: Ride, t: Driving.Taken, thing: string): boolean
    local owner = nil :: string?
    if r.service == "ems" then
        owner = Native.vehicle(thing)
    else
        local ok, h = Native.call("ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", thing)
        if ok and type(h) == "string" and vise.native.handle_valid(h) then owner = h end
    end
    return owner ~= nil and (owner ~= t.car or not same(t.car, t.car_model))
end

local function let_all_go(r: Ride, t: Driving.Taken, interrupted: boolean)
    for i, ped in r.crew do
        if not same(ped, r.spec.crew[i]) then continue end
        if interrupted and (r.boarding[ped] ~= nil or r.exits[ped] ~= nil) and not Native.is_dead(ped) then
            local vehicle = Native.vehicle(ped)
            if vehicle == nil or vehicle == t.car then
                Native.call("PED::SET_PED_KEEP_TASK", "h,b->", ped, false)
                Native.call("TASK::CLEAR_PED_TASKS", "h,b->", ped, true)
            end
        end
        if i > 1 then Native.let_go(ped) end
    end
    for _, thing in r.load do
        if not same(thing, r.models[thing]) or transferred(r, t, thing) then continue end
        -- Only detach our own unfinished transfer. Never pull an object
        -- back off a new owner or eject an ambulance passenger.
        if interrupted and r.service ~= "ems" and same(t.car, t.car_model) and attached(thing, t.car) then
            if r.departure == nil or (Driving.measured(t.car) or math.huge) < STILL_MPS then
                Native.call("ENTITY::DETACH_ENTITY", "h,b,b->", thing, true, true)
            else
                Log.info("services: " .. r.service .. " interrupted without a confirmed stop, keeping the load attached")
            end
        end
        Native.let_go(thing)
    end
    table.clear(r.load)
    table.clear(r.models)
    r.pending, r.departure = nil, nil
end

-- Everything goes back to the game at once: no more ticks will come.
function Ride.drop(r: Ride)
    local t = r.taken
    if r.step == "gone" then return end
    if t == nil then
        if r.maker ~= nil then Maker.cancel(r.maker) end
    else
        local interrupted = r.step ~= "leaving"
        if interrupted and same(t.car, t.car_model) then
            local ok, driver = Native.call("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", t.car, -1)
            if ok and (driver == t.driver or driver == string.rep("\0", 16)) then
                if r.spec.siren then Signal.signal(t.car, false, false) end
                Native.call("VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT", "h->", t.car)
                Native.call("VEHICLE::SET_VEHICLE_KEEP_ENGINE_ON_WHEN_ABANDONED", "h,b->", t.car, false)
            else
                -- Relinquish the original vehicle without changing the new driver's controls.
                Native.let_go(t.car)
                t.left = true
            end
        end
        let_all_go(r, t, interrupted)
        if interrupted then Driving.give_back(t) end
    end
    go(r, "gone")
end

-- A task alone, wheel speed against a wall and the player walking away
-- all used to count as a completed transfer. Measure both original entities.
local function positions(t: Driving.Taken, item: string): Pair?
    local x, y, z = Native.position(t.car)
    local cx, cy, cz = Native.position(item)
    if x == nil or y == nil or z == nil or cx == nil or cy == nil or cz == nil
        or not ((x - cx)^2 + (y - cy)^2 + (z - cz)^2 <= 10^2) then return nil end
    return { x = x, y = y, cx = cx, cy = cy }
end

local function send(r: Ride, t: Driving.Taken, d: Departure, p: Pair)
    Driving.handbrake(t.car, false)
    Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", t.car, true, true, false)
    local ok = Native.call("TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", t.driver, t.car, 12, CALM, false)
    d.orders += 1
    d.accepted = d.accepted or ok
    d.start, d.last, d.moving = p, p, 0
    r.task = r.time + AGAIN_S
    Log.info(string.format("services: %s departure order %d accepted %s after %.1fs", r.service, d.orders, tostring(ok), r.time))
end

-- Do not use Driving.release here. Its general traffic watcher can hand
-- the vehicle back while this service still owes a result for its load.
local function depart(r: Ride, t: Driving.Taken, dt: number): string?
    local d = r.departure
    if d == nil or r.pending == nil or #r.load ~= 1 or r.load[1] ~= d.item then return "crew_lost" end
    local speed = Driving.measured(t.car)
    local crew, load = seated(r, t), cargo(r, t)
    local p = if crew and load then positions(t, d.item) else nil
    if p == nil or speed == nil then
        d.moving = 0
        r.missing += dt
        if r.missing < VERIFY_S and r.time < DEPART_S then return nil end
        Log.info(string.format("services: %s departure lost after %.1fs, crew %s, load %s, positions %s, speed %s",
            r.service, r.time, tostring(crew), tostring(load), tostring(p ~= nil), tostring(speed)))
        return "crew_lost"
    end
    r.missing = 0
    local dx, dy = p.x - d.last.x, p.y - d.last.y
    local lx, ly = p.cx - d.last.cx, p.cy - d.last.cy
    -- Require two readings a quarter-second apart. Neither a single jump
    -- nor a car sliding past an object at its original position can pass.
    local rolling = d.accepted and speed >= ROLL_MPS and dx * lx + dy * ly > 0.05^2
    d.moving = if rolling then d.moving + 1 else 0
    d.last = p
    local vehicle = math.sqrt((p.x - d.start.x)^2 + (p.y - d.start.y)^2)
    local item = math.sqrt((p.cx - d.start.cx)^2 + (p.cy - d.start.cy)^2)
    if d.moving >= 2 and vehicle >= CAR_M and item >= LOAD_M then
        Log.info(string.format("services: %s departing %.1fm, load %.1fm at %.1fm/s after %.1fs", r.service, vehicle, item, speed, r.time))
        local result = r.pending
        r.pending, r.departure = nil, nil
        go(r, "leaving")
        -- The original driver is already driving. Keep that task instead
        -- of replacing it with another route or starting a second watcher.
        Native.call("PED::SET_PED_KEEP_TASK", "h,b->", t.driver, true)
        Driving.give_back(t)
        return result
    elseif r.time >= DEPART_S then
        Log.info(string.format("services: %s departure stalled %.1fm, load %.1fm at %.1fm/s after %.1fs", r.service, vehicle, item, speed, r.time))
        return "crew_lost"
    elseif speed < ROLL_MPS and r.time >= r.task and d.orders < ORDERS then
        send(r, t, d, p)
    end
    return nil
end

-- Wait for the right seats, not just the right vehicle. Unknown reads
-- neither authorize a task nor spend a fallback. An accepted native can
-- still do nothing, so every task is checked again on a later snapshot.
local function board(r: Ride, t: Driving.Taken, dt: number): string?
    local ready, ordered = true, false
    local speed = Driving.measured(t.car)
    local late = r.time >= BOARD_S
    r.task -= dt
    local loaded = cargo(r, t)
    if loaded then
        for i, ped in r.crew do
            local seat = i - 2
            local at = Native.seat_state(t.car, ped, seat)
            if at == "seated" then continue end
            if at == "changed" then
                Log.info(string.format("services: %s seat %d or crew vehicle changed", r.service, seat))
                return "crew_lost"
            end
            ready = false
            if at ~= "outside" or speed == nil or speed >= STILL_MPS or r.boarding[ped] == true
                or r.time >= BOARD_S + VERIFY_S then continue end
            if late then
                r.boarding[ped] = true
                Log.info(string.format("services: %s trying empty seat %d once at %.1fs", r.service, seat, r.time))
                Native.call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, t.car, seat)
            elseif r.task <= 0 then
                ordered, r.boarding[ped] = true, false
                Native.call("TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", ped, t.car, BOARD_S * 1000, seat, 2.0, 1)
            end
        end
    end
    if ordered then r.task = BOARD_AGAIN_S end
    if ready and loaded and speed ~= nil then
        local item = r.load[1]
        local p = if r.pending ~= nil and #r.load == 1 and speed < STILL_MPS then positions(t, item) else nil
        if r.pending == nil or p ~= nil then
            if r.spec.siren then Signal.signal(t.car, false, false) end
            Native.call("VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT", "h->", t.car)
            Native.call("VEHICLE::SET_VEHICLE_KEEP_ENGINE_ON_WHEN_ABANDONED", "h,b->", t.car, false)
            if p ~= nil then
                local d: Departure = { item = item, start = p, last = p, orders = 0, accepted = false, moving = 0 }
                r.departure, r.from = d, { x = p.x, y = p.y }
                go(r, "departing")
                send(r, t, d, p)
            else
                local x, y = Native.position(t.car)
                r.from = { x = x or 0, y = y or 0 }
                go(r, "leaving")
                Driving.release(t)
            end
            return nil
        end
    end
    if r.time >= BOARD_S + VERIFY_S then
        Log.info(string.format("services: %s boarding not confirmed after %.1fs, load %s, speed %s",
            r.service, r.time, tostring(loaded), tostring(speed)))
        return "crew_lost"
    end
    return nil
end

-- A completed winch, transfer or lift still needs the crew aboard.
function Ride.loaded(r: Ride, result: string)
    r.pending = result
    go(r, "boarding")
end

-- Sends it away. More than once is no harm.
function Ride.leave(r: Ride)
    if r.step == "gone" or r.step == "leaving" or r.step == "securing" then return end
    local t = r.taken
    if r.departure ~= nil and t ~= nil and same(t.car, t.car_model) and same(t.driver, t.driver_model)
        and Native.seat_state(t.car, t.driver, -1) == "seated" then
        local speed = Driving.measured(t.car)
        if speed == nil or speed >= STILL_MPS then
            Native.call("VEHICLE::BRING_VEHICLE_TO_HALT", "h,f32,i32,b,b->", t.car, 3.0, 3, false, false)
            go(r, "securing")
            return
        end
    end
    if t == nil or r.pending ~= nil then
        Ride.drop(r)
    elseif r.step ~= "boarding" then
        go(r, "boarding")
    end
end

-- "spawned", "arrived", "blocked", "crew_lost" and "gone", once each.
function Ride.tick(r: Ride, me: string, dt: number): string?
    r.time += dt
    local m, t = r.maker, r.taken
    if r.step == "gone" then
        return nil
    elseif t == nil then
        if m == nil then
            return nil
        end
        local taken = Maker.tick(m, me, dt)
        if taken ~= nil then
            r.taken, r.crew, r.maker = taken, m.crew, nil
            local sx, sy = Native.position(taken.car)
            r.used = { { x = sx or 0, y = sy or 0 } }
            go(r, "en_route")
            Probe.offer(r, m.search, m.landing)
            if r.spec.siren then
                Signal.signal(taken.car, true, true)
            end
            return "spawned"
        elseif m.step == "failed" then
            go(r, "gone")
            return "blocked"
        end
        return nil
    end
    if r.step == "securing" then
        if r.time >= 2.5 or not same(t.car, t.car_model) or (Driving.measured(t.car) or math.huge) < STILL_MPS then
            Ride.drop(r)
            return "gone"
        end
        return nil
    end
    if r.step == "leaving" then
        local x, y = nil :: number?, nil :: number?
        if same(t.car, t.car_model) then x, y = Native.position(t.car) end
        if r.time >= AWAY_S or x == nil or y == nil or (x - r.from.x) ^ 2 + (y - r.from.y) ^ 2 >= AWAY_M ^ 2 then
            let_all_go(r, t, false)
            go(r, "gone")
            return "gone"
        end
        return nil
    end
    local issue, member = original(r, t)
    if issue ~= nil then
        pause(r)
        if issue == "unreadable" then
            r.uncertain += dt
            if r.uncertain < VERIFY_S then return nil end
        end
        Log.info(string.format("services: %s crew lost: %s member %d during %s after %.2fs", r.service, issue, member, r.step, r.time))
        -- While at work the host first stops the animation and detaches any
        -- unfinished load. Never release the same passenger or load twice.
        if r.step ~= "there" and r.pending == nil then Ride.drop(r) end
        return "crew_lost"
    end
    r.uncertain = 0
    r.check += dt
    if r.check < CHECK_S then
        return nil
    end
    dt, r.check = r.check, 0
    if r.step == "departing" then
        -- Keep the claim until the coordinator has accepted failure or
        -- cancellation. Ride.leave then unwinds this exact load.
        return depart(r, t, dt)
    end
    if r.step == "boarding" then
        local result = board(r, t, dt)
        if result == "crew_lost" and r.pending == nil then Ride.drop(r) end
        return result
    end
    if r.step ~= "en_route" and r.step ~= "stopping" then return nil end
    -- Losing a single read is common. Pause orders and give it time to
    -- recover. Unknown speed must never count as a stopped vehicle.
    local v = Driving.measured(t.car)
    local aboard = seated(r, t)
    if v == nil or not aboard then
        pause(r)
        r.missing += dt
        if r.missing < VERIFY_S then return nil end
        Log.info(string.format("services: %s %s unconfirmed for %.1fs, seated %s, speed %s",
            r.service, r.step, r.missing, tostring(aboard), tostring(v)))
        return if aboard then "blocked" else "crew_lost"
    end
    r.missing = 0
    if r.step == "en_route" then
        return drive(r, t, me, dt, v)
    elseif r.step == "stopping" then
        if v < STILL_MPS then
            local x, y, z = Native.position(t.car)
            local goal = r.goal
            if x == nil or y == nil or z == nil or goal == nil then
                return if r.time >= HALT_MAX_S then "blocked" else nil
            end
            if not reachable(r, goal, x, y, z, t.car) then
                Log.info(string.format("services: %s stopped outside working reach, %.1fm from bay", r.service, math.sqrt((x-goal.x)^2 + (y-goal.y)^2)))
                r.tries += 1
                if r.tries > MAX_TRIES then return "blocked" end
                r.goal, r.slow = nil, true
                go(r, "en_route")
                return nil
            end
            Driving.handbrake(t.car, true)
            Native.call("VEHICLE::SET_VEHICLE_KEEP_ENGINE_ON_WHEN_ABANDONED", "h,b->", t.car, true)
            if r.spec.siren then
                Signal.signal(t.car, true, false)
            end
            go(r, "there")
            return "arrived"
        elseif r.time >= HALT_MAX_S then
            Log.info("services: " .. r.service .. " could not stop safely")
            return "blocked"
        end
        r.task += dt
        if r.task >= 2.5 then
            r.task = 0
            halt(t, v)
        end
    end
    return nil
end

-- At the side of the road next to a point, a car's length short of it.
function Ride.beside(x: number, y: number, z: number): Goal?
    return Roads.scene(x, y, z, nil, 1)
end

return Ride
