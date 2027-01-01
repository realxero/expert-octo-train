--!strict
-- What is around you, as services/scene wants it: cars that could be towed, people who are hurt or dead, fires, and the one who
-- drives away from you. Handles stay here, services/services only gets names for them.
local State = require("lfr/core/state")
local Text = require("lfr/core/text")
local Agencies = require("lfr/data/agencies")
local Assignment = require("lfr/duty/assignment")
local Roads = require("lfr/backup/roads")
local Target = require("lfr/stop/target")
local Ground = require("lfr/calls/ground")
local Roadwork = require("lfr/services/roadwork")
local Route = require("lfr/services/route")
local Lying = require("lfr/services/lying")
local Scene = require("lfr/services/scene")
local Work = require("lfr/services/work")
local Native = require("lfr/world/native")
local Towable = require("lfr/services/towable")
local Nearby = require("lfr/world/nearby")

local t = Text.t

local Scan = {}

local CAR_M, PEOPLE_M, FIRE_M = 25, 40, 30
local LONG_M, WIDE_M, HIGH_M = 6.5, 3.0, 3.2 -- fits on the truck, from Florinida FR (GPL-3.0)
local MAX_LISTED = 20 -- of each
local FIRE_HOLD_S = 4 -- a fire that flickers is still one fire
local IN_WAY_LOOKS = 3 -- somebody who only crosses the road does not end it
local ROAD_M = 60
local NEAR_RUNNER_M, IN_FRONT_M, IN_WAY_M = 30, 15, 12

-- What a crew works on stays on the list as it was, until the crew says it is done.
Scan.held = {} :: { [string]: string } -- handle -> service
-- What somebody was asked for stays on the list as it is now, however far you walk from it.
Scan.called = {} :: { [string]: string }

export type Point = { x: number, y: number, z: number }

local names: { [string]: string } = {} -- handle -> id
local handles: { [string]: string } = {}
local models: { [string]: string } = {} -- scene ID -> model when assigned
local emergency: { [string]: boolean } = {}
local fits: { [string]: boolean } = {} -- by model
local count = 0
local in_way = 0
local stop_car: string? = nil
local fire: { id: string, at: Point, car: string?, seen: number }? = nil
local chase: { id: string, since: number, car: string, driver: string }? = nil

-- The stop can be cleared as soon as its driver dies. Retain only the
-- most recent driver for a short time, never in storage or across shifts.
local recent: string? = nil
local recent_model: string? = nil
local last_seen = 0
function Scan.remember(driver: string?)
    if driver ~= nil then
        if driver ~= recent and Native.exists(driver) then
            recent, recent_model = driver, Native.model(driver)
        end
        last_seen = State.now.clock
    elseif State.now.clock - last_seen > 45 then
        recent, recent_model = nil, nil
    end
end

function Scan.reset_driver()
    recent, recent_model = nil, nil
end

local function name(handle: string): string
    local prior = names[handle]
    local model = Native.model(handle)
    if prior ~= nil then
        if model == nil or models[prior] == nil or models[prior] == model then
            if model ~= nil then models[prior] = model end
            return prior
        end
        -- The game reused this handle. Retire the old target before assigning a new ID.
        handles[prior], models[prior], emergency[handle] = nil, nil, nil
    end
    count += 1
    local id = "thing-" .. count
    names[handle], handles[id] = id, handle
    if model ~= nil then models[id] = model end
    return id
end

function Scan.handle(id: string?): string?
    if id == nil then return nil end
    local h = handles[id]
    if h == nil or not Native.exists(h) then return nil end
    return if models[id] == nil or Native.model(h) == models[id] then h else nil
end

-- Where the fire of that name is, and the car that burns.
function Scan.fire(id: string?): (Point?, string?)
    local f = fire
    if f ~= nil and f.id == id then
        return f.at, f.car
    end
    return nil, nil
end

function Scan.forget()
    table.clear(names)
    table.clear(handles)
    table.clear(models)
    table.clear(emergency)
    table.clear(Scan.held)
    table.clear(Scan.called)
    fire, chase, in_way = nil, nil, 0
end

local function far_from(me: Point, entity: string): number
    local x, y, z = Native.position(entity)
    return if x ~= nil and y ~= nil and z ~= nil then math.sqrt((x - me.x) ^ 2 + (y - me.y) ^ 2 + (z - me.z) ^ 2) else math.huge
end

-- Only the current scan may nominate a vehicle for another read.
-- No handle, plate or position goes into the refusal summary.
local problem, nearest = "none_nearby", math.huge
local missing_seats: { [string]: boolean } = {}
local retry_car: string? = nil
local function rejected(why: string, metres: number, car: string?)
    if metres < nearest then
        problem, nearest, retry_car = why, metres, car
    end
end

function Scan.tow_reason(why: string?, vehicles: { Scene.Vehicle }): (string, number, string?)
    if why == "occupied_vehicle" then
        for _, v in vehicles do
            if not v.player and not v.police and not v.evidence then
                if missing_seats[v.id] then return "seats_unreadable", -1, Scan.handle(v.id) end
                return "occupied_vehicle", -1, nil
            end
        end
    end
    if why ~= "no_eligible_target" then return why or "unknown", -1, nil end
    return problem, if nearest < math.huge then math.floor(nearest + 0.5) else -1, retry_car
end

local function size_problem(car: string): string?
    local model = Native.model(car)
    if model == nil then return "model_unreadable" end
    if fits[model] == nil then
        if Towable.kind(model) == nil then return "unsupported_model" end
        local a, b = Work.size(model)
        if a == nil or b == nil then return "dimensions_unreadable" end
        fits[model] = b.y - a.y <= LONG_M and b.x - a.x <= WIDE_M and b.z - a.z <= HIGH_M
    end
    return if fits[model] then nil else "too_large"
end

local function speed(entity: string): number
    local ok, v = Native.call("ENTITY::GET_ENTITY_SPEED", "h->f32", entity)
    return if ok and type(v) == "number" and v >= 0 and v < math.huge then v else math.huge
end

local function tow_problem(car: string): string?
    local v = speed(car)
    return if v == math.huge then "speed_unreadable" elseif v >= 1 then "moving" else size_problem(car)
end

-- Cheap retry between snapshots. The ordinary request must still confirm
-- the exact vehicle in a fresh scene before a crew can be assigned.
function Scan.tow_check(car: string): string?
    local why = tow_problem(car)
    if why ~= nil then return why end
    local n = Towable.occupants(car)
    return if n == nil then "seats_unreadable" elseif n > 0 then "occupied_vehicle" else nil
end

local function is_emergency(car: string): boolean
    if emergency[car] == nil then
        emergency[car] = Target.emergency(car)
    end
    return emergency[car]
end

local function cars(me: string, at: Point, ours: { [string]: boolean }): { Scene.Vehicle }
    local shared = State.now
    local mine = Native.vehicle(me)
    local driver = shared.stop.driver
    if driver ~= nil and Native.exists(driver) then
        stop_car = Native.vehicle(driver) or stop_car
    else
        stop_car = nil
    end
    problem, nearest, retry_car = "none_nearby", math.huge, nil
    table.clear(missing_seats)
    local rows: { { row: Scene.Vehicle, cost: number } } = {}
    local listed: { [string]: boolean } = {}
    local function add(car: string, far: number, held: boolean)
        if listed[car] then
            return
        end
        listed[car] = true
        local count_seated = if held then 0 else Towable.occupants(car)
        local id = name(car)
        if count_seated == nil then missing_seats[id] = true end
        local n = count_seated or 1 -- never substitute an empty car for a missed seat
        local evidence = not held and ((car == stop_car and not shared.custody.on) or car == shared.call.vehicle)
        local player = car == mine or car == shared.kit.car or car == shared.custody.car
        local police = not held and is_emergency(car)
        if evidence then rejected("evidence_not_released", far)
        elseif police and not player then rejected("protected_vehicle", far) end
        table.insert(rows, { cost = far + (if n > 0 or evidence or police or player then 1000 else 0), row = {
            id = id, player = player, police = police,
            occupants = n, evidence = evidence, released = false, unsafe = Work.burns(car),
        } })
    end
    for car, service in Scan.held do
        if service == "tow" and Native.exists(car) then
            add(car, 0, true)
        end
    end
    for car, service in Scan.called do
        if service == "tow" and Native.exists(car) then
            add(car, 0, false)
        end
    end
    for _, car in Nearby.vehicles(me) do
        local far = far_from(at, car)
        if ours[car] or listed[car] then continue end
        if far <= FIRE_M and Work.burns(car) then
            add(car, far, false)
        else
            local protected = car == mine or car == shared.kit.car or car == shared.custody.car
            if far > CAR_M then
                if not protected and far <= 45 then rejected("out_of_range", far) end
                continue
            end
            local why = tow_problem(car)
            if why == nil then add(car, far, false) elseif not protected then rejected(why, far, car) end
        end
    end
    table.sort(rows, function(a, b) return a.cost < b.cost end)
    local list: { Scene.Vehicle } = {}
    for i = 1, math.min(#rows, MAX_LISTED) do
        table.insert(list, rows[i].row)
    end
    return list
end

local function people(me: string, at: Point, ours: { [string]: boolean }, vehicles: { Scene.Vehicle }): { Scene.Person }
    local rows: { { row: Scene.Person, far: number } } = {}
    local listed: { [string]: boolean } = {}
    local function add(ped: string, far: number, held: string?)
        if listed[ped] then
            return
        end
        listed[ped] = true
        local dead = Work.dead(ped)
        local symptom = State.now.stop.patient == ped and State.now.stop.driver == ped
        local hurt = not dead and (held == "ems" or symptom or Native.is_dead(ped))
        if not dead and not hurt then
            local ok, down = Native.call("PED::IS_PED_FATALLY_INJURED", "h->b", ped)
            local now, most = Work.health(ped)
            hurt = (ok and down == true) or (now ~= nil and most ~= nil and now < most * Work.HURT)
        end
        if not dead and not hurt then
            return
        end
        local car = Native.vehicle(ped)
        if held == nil and car ~= nil and (not Native.exists(car) or speed(car) >= 1) then return end
        local id: string? = nil
        for _, v in vehicles do
            if car ~= nil and v.id == names[car] then
                id = v.id
            end
        end
        table.insert(rows, { far = far, row = { id = name(ped), hurt = hurt, dead = dead, death_confirmed = dead, trapped = false, missing = false,
            vehicle_id = id } })
    end
    for ped, service in Scan.held do
        if (service == "ems" or service == "coroner") and Native.exists(ped) then
            add(ped, 0, service)
        end
    end
    for ped, service in Scan.called do
        if (service == "ems" or service == "coroner") and Native.exists(ped) then
            add(ped, 0, nil)
        end
    end
    local around = Nearby.people(me)
    local known = Lying.known()
    table.move(known, 1, #known, #around + 1, around)
    local patient = State.now.stop.patient
    if patient ~= nil and patient == State.now.stop.driver and Native.exists(patient) then table.insert(around, patient) end
    local driver = recent
    if driver ~= nil and recent_model ~= nil and Native.exists(driver) and Native.model(driver) == recent_model then
        table.insert(around, driver)
    end
    for _, ped in around do
        local far = far_from(at, ped)
        if far <= PEOPLE_M and ped ~= me and not ours[ped] then
            add(ped, far, nil)
        end
    end
    table.sort(rows, function(a, b) return a.far < b.far end)
    local list: { Scene.Person } = {}
    for i = 1, math.min(#rows, MAX_LISTED) do
        table.insert(list, rows[i].row)
    end
    return list
end

local spot = buffer.create(32)

local function burning(me: string, at: Point, vehicles: { Scene.Vehicle }, held: boolean): { Scene.Fire }
    local clock = State.now.clock
    local car: string? = nil
    for _, v in vehicles do
        if v.unsafe then
            car = handles[v.id]
            break
        end
    end
    local f = fire
    local n = Work.fires(if f ~= nil then f.at else at, FIRE_M)
    if car ~= nil or (n ~= nil and n > 0) then
        if f == nil then
            count += 1
            local where = at
            buffer.fill(spot, 0, 0)
            local ok, there = Native.call("FIRE::GET_CLOSEST_FIRE_POS", "buf,v3->b", spot, at.x, at.y, at.z)
            local x, y, z = buffer.readf32(spot, 0), buffer.readf32(spot, 4), buffer.readf32(spot, 8)
            if ok and there == true and (x - at.x) ^ 2 + (y - at.y) ^ 2 + (z - at.z) ^ 2 <= FIRE_M ^ 2 then
                where = { x = x, y = y, z = z }
            elseif car ~= nil then
                local cx, cy, cz = Native.position(car)
                if cx ~= nil and cy ~= nil and cz ~= nil then
                    where = { x = cx, y = cy, z = cz }
                end
            end
            f = { id = "fire-" .. count, at = where, car = car, seen = clock }
            fire = f
        end
        if f ~= nil then
            f.seen, f.car = clock, f.car or car
        end
    elseif f ~= nil and clock - f.seen > FIRE_HOLD_S and not held then
        fire, f = nil, nil
    end
    if f == nil then
        return {}
    end
    local id: string? = nil
    for _, v in vehicles do
        if f.car ~= nil and v.id == names[f.car] then
            id = v.id
        end
    end
    return { { id = f.id, vehicle_id = id } }
end

local function flight(me: string): Scene.Chase?
    local stop = State.now.stop
    local who = stop.driver
    if stop.chase == nil or who == nil or not Native.exists(who) then
        chase, in_way = nil, 0
        return nil
    end
    local car = Native.vehicle(who)
    local c = chase
    if c == nil or c.driver ~= who then
        count += 1
        c = { id = "chase-" .. count, since = State.now.clock, car = car or who, driver = who }
        chase, in_way = c, 0
    end
    assert(c ~= nil)
    local driving = stop.chase == "vehicle" and car ~= nil and Native.exists(car) and Native.driver(car) == who
    if driving and car ~= nil then c.car = car end
    local body = car or who
    local x, y, z = Native.position(body)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", body)
    if x == nil or y == nil or z == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number" then
        return nil
    end
    local traffic, walkers = 0, false
    for _, other in Nearby.vehicles(me) do
        if other ~= body and far_from({ x = x, y = y, z = z }, other) <= NEAR_RUNNER_M
            and not Roadwork.is_blocker(other) then
            traffic += 1
        end
    end
    local front = { x = x + fx * IN_FRONT_M, y = y + fy * IN_FRONT_M, z = z }
    for _, ped in Nearby.people(me) do
        if ped ~= who and Native.vehicle(ped) == nil and far_from(front, ped) <= IN_WAY_M then
            local px, py, pz = Native.position(ped)
            walkers = walkers or (px ~= nil and py ~= nil and pz ~= nil and Ground.on_road(px, py, pz))
        end
    end
    in_way = if walkers then in_way + 1 else 0
    local model = Native.model(body)
    local ok_c, is_car = Native.call("VEHICLE::IS_THIS_MODEL_A_CAR", "u64->b", model)
    local places: { Scene.Place } = {}
    local pace = if driving then speed(body) else 0
    local rolling = driving and pace < math.huge
    local site = if rolling then Roadwork.place(me, body, pace, x, y, z, fx, fy) else nil
    if site ~= nil then
        -- A candidate lasts one decision tick. After placement the same
        -- crossing stays locked and its distance is recalculated each scan.
        local distance = math.sqrt((site.x - x)^2 + (site.y - y)^2)
        places = { { id = "ahead", distance = math.min(site.lead, distance), travel_time = 0, width = site.width, lanes = Route.lanes(site), bridge = false,
            tunnel = false, junction = false, curve = false, near_people = false, gap = true, crew_clear = true, police_eta = 600 } }
    end
    return {
        id = c.id, vehicle_id = name(c.car), vehicle_type = if ok_c and is_car == true then "car" else "other",
        rolling = rolling, speed = if rolling then math.clamp(pace, 0.1, 150) else 0, heading = math.atan2(-fx, fy), time = State.now.clock - c.since,
        danger = 1, traffic = if traffic >= 12 then 3 elseif traffic >= 6 then 2 elseif traffic >= 2 then 1 else 0, people_nearby = in_way >= IN_WAY_LOOKS,
        hostage = false, child = false, police_near = false, places = places,
    }
end

-- scene: the name of what goes on, the same for as long as somebody is on the way for it. ours: cars and people of the crews.
function Scan.look(me: string, scene: string, far: boolean, ours: { [string]: boolean }): Scene.Input?
    local x, y, z = Native.position(me)
    if x == nil or y == nil or z == nil then
        return nil
    end
    local at = { x = x, y = y, z = z }
    local shared = State.now
    local vehicles = cars(me, at, ours)
    local fire_held = false
    for _, service in Scan.held do
        fire_held = fire_held or service == "fire"
    end
    local running = flight(me)
    local road = Roads.closest(x, y, z)
    local ok, wet = Native.call("ENTITY::IS_ENTITY_IN_WATER", "h->b", me)
    local agency = Agencies.get(shared.duty.agency)
    local units = math.clamp(shared.backup.units, 0, Scene.MAX_PATROL)
    return {
        id = scene, target_id = nil, search_id = if running == nil then "around" else nil,
        unit = Assignment.unit(agency), area = nil, plate = nil,
        on_duty = shared.duty.on, alive = not Native.is_dead(me), far = far, on_foot = Native.vehicle(me) == nil,
        road = road ~= nil and (road.x - x) ^ 2 + (road.y - y) ^ 2 <= ROAD_M ^ 2, water = ok and wet == true, serious = running ~= nil,
        backup_units = units, backup_stage = if units > 0 then shared.backup.stage or "requested" else nil,
        vehicles = vehicles, people = people(me, at, ours, vehicles), fires = burning(me, at, vehicles, fire_held), chase = running,
    }
end

return Scan
