--!strict
-- The arrest: the driver gets out, is cuffed, walks after you, rides in the back of your car and is booked at a station.
--
--   out -> stands -> cuffing -> follows <-> boards -> aboard -> booking
--
-- When they resist or run (stop/chase) it waits in the step "held", and goes on from `resume`.
-- The traffic stop (stop/stop) owns the one arrest there is and ends it; `release` gives everything back from any step.
-- How the prisoner walks and is seated, and the numbers for it, are from Leonida First Responder, after Leonida Dispatch by
-- Fritix. The game's own way into a car frees both hands for the door (seen in game, 2026-12-27). So you put them in yourself
-- (stop/car_door), or it opens by itself when you already sit at the wheel. Then they climb in with their arms held back, and are
-- put in the seat when that fails. Putting them there, and the names of the doors, are from Florinida FR by ItsMK1. What the game
-- does with each call is written to the log.
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local Places = require("lfr/duty/places")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")
local Driving = require("lfr/stop/driving")
local Prompt = require("lfr/stop/prompt")
local Cuffing = require("lfr/stop/cuffing")
local CarDoor = require("lfr/stop/car_door")
local Pickup = require("lfr/services/pickup")
local WalkIn = require("lfr/stop/walk_in")

local t = Text.t

local Custody = {}

local CHECK_S = 0.2
local WARP_OUT_S, STUCK_S = 8, 12 -- who does not get out is put out, and if that fails too there is no arrest
local CUFF_M, SEARCH_M, BOOK_M = 2, 3, 5
local STAND_S = 1.5 -- out of the car, but still busy with the door
local FOLLOW_S, FOLLOW_M, HURRY_M = 2.5, 2.5, 8
local BOARD_M, BOARD_S, SEATED_S = 30, 15, 2
local SEATS = { 1, 2, 0 } -- behind the driver's side first, next to you last
-- The numbers of the doors go down the left side and then down the right, seen in the game on 2026-12-27 for all but the last.
-- For each seat its door, the door's name in the car, and where it is when a car does not know the name: right and ahead.
local DOORS = {
    [0] = { id = 2, bone = "door_pside_f", right = 1.1, ahead = 0.8 },
    [1] = { id = 1, bone = "door_dside_r", right = -1.1, ahead = -0.8 },
    [2] = { id = 3, bone = "door_pside_r", right = 1.1, ahead = -0.8 },
}
local BESIDE_M, BEHIND_M = 0.8, 0.5 -- where they stand at the door: out from it, and back so that it can open
local AT_DOOR_M, OPEN_S = 1, 0.8
local PUT_M, WITH_M = 1.8, 5 -- how close you have to be to the door for PUT IN CAR, and the prisoner to you
local CLIMB_S = 6
local CLIMB_AGAIN_S, STARTED_M = 3, 1.5 -- who is still this far from the door by then did not take the order
local STILL_MPS = 1
local STATION_M = 40 -- as far as the prompt for the shift reaches
local BOOKING_S, STEP_OUT_S = 0.5, 1 -- how long they still stand there: on foot, and after getting out of your car
local PUT_OUT_S, BOOKING_MAX_S = 5, 7
local BACK_M = 40 -- somebody set free walks back to their car from this far

type Grip = { me: string?, model: string?, age: number, retry: number, walk: number, seen: boolean }

export type Custody = {
    taken: Driving.Taken,
    name: string,
    charges: { string }, -- offenses
    step: string,
    time: number, -- in this step
    check: number,
    warped: boolean,
    cuffed: boolean,
    task: number, -- until they are told to follow again
    car: string?, -- yours
    car_model: string?,
    grip: Grip,
    seat: number, -- the place in SEATS
    spot: CarDoor.Spot?, -- where they wait at the door, seen by the car
    open: number?, -- the door open for them
    opened: number?, -- when that was, in this step
    arms: boolean, -- held behind their back by a clip
    again: boolean, -- told to climb in for the second time
    climbs: number?, -- when they were told to get in, or out at the station
    put: number?, -- and when they were put in
    hand: CarDoor.CarDoor?, -- you are doing it, on foot
    used: string?, -- the last car you sat in at the wheel
    full: string?, -- the car they found no seat in
    transferred: boolean?, -- seated with the pickup crew, verified moving
    walks_in: boolean?, -- booked and on their way into the station: not ours any more, see stop/walk_in
    at_station: boolean,
    prompt: Prompt.Prompt,
    pair: Cuffing.Pair?, -- the animation of the cuffing
    search: ((retry: () -> ()) -> ())?, -- until they have been searched
    moment: ((string) -> ())?, -- told "step_out", "cuffing" and "transport" as they begin
}

local shared = State.now.custody

local function stationary(car: string): boolean
    local speed = Driving.measured(car)
    return speed ~= nil and speed < STILL_MPS
end

local function same_car(c: Custody, car: string): boolean
    return Native.exists(car) and c.car_model ~= nil and Native.model(car) == c.car_model
end

local function release_grip(c: Custody)
    local grip = c.grip
    local me = grip.me
    if me ~= nil and Native.exists(me) and not Native.is_dead(me) and Native.model(me) == grip.model then
        Cuffing.let_go(me)
    end
    grip.me, grip.model, grip.age = nil, nil, 0
end

local function tell(c: Custody, id: string)
    Events.emit("notice", { topic = "stop", id = id, values = { name = c.name }, slow = true })
end

-- From any step, and more than once: no door of yours stays open.
local function shut_door(c: Custody)
    local car, door = c.car, c.open
    c.open = nil
    if car ~= nil and door ~= nil and same_car(c, car) then
        Native.call("VEHICLE::SET_VEHICLE_DOOR_SHUT", "h,i32,b->", car, door, false)
    end
end

-- And nobody stays in the middle of getting in.
local function end_boarding(c: Custody)
    shut_door(c)
    local hand = c.hand
    c.hand, c.climbs = nil, nil
    if hand ~= nil then
        CarDoor.stop(hand)
    end
end

-- The cuffed pose of the game gets lost: they held their arms in front after a search and while they waited at the car.
local function hold_arms(c: Custody)
    local ped = c.taken.driver
    if not Cuffing.arms_kept(ped) then
        c.arms = Cuffing.keep_arms(ped) or c.arms
    end
end

-- For a search: they stop where they are. In the game on 2026-12-31 a prisoner still walked after you when it began.
function Custody.wait(c: Custody)
    release_grip(c)
    Native.call("TASK::TASK_STAND_STILL", "h,i32->", c.taken.driver, -1)
    c.task = 0
    if c.cuffed then
        hold_arms(c)
    end
end

local function free_arms(c: Custody)
    local ped = c.taken.driver
    if c.arms and Driving.driver_here(c.taken) and not Native.is_dead(ped) then
        Cuffing.free_arms(ped)
    end
    c.arms = false
end

local function go(c: Custody, step: string)
    release_grip(c)
    Pickup.bind(if step == "follows" and c.cuffed then c.taken else nil)
    end_boarding(c)
    if step == "aboard" then
        free_arms(c)
    end
    c.step, c.time, c.warped, c.task = step, 0, false, 0
    c.again = false
    c.spot, c.opened, c.put = nil, nil, nil
    Prompt.drop(c.prompt)
    shared.car = if step == "boards" or step == "aboard" then c.car else nil
end

local function put_out(ped: string)
    Native.call("PED::_WARP_PED_OUT_OF_VEHICLE", "h->", ped)
end

function Custody.begin(taken: Driving.Taken, name: string, charges: { string }, search: ((retry: () -> ()) -> ())?,
    moment: ((string) -> ())?): Custody
    local c: Custody = { taken = taken, name = name, charges = charges, step = "out", time = 0, check = 0, warped = false,
        grip = { me = nil, model = nil, age = 0, retry = 0, walk = 0, seen = false },
        cuffed = false, arms = false, again = false, task = 0, car = nil, car_model = nil, seat = 1, spot = nil, open = nil, opened = nil, climbs = nil, put = nil,
        hand = nil, used = nil, full = nil, at_station = false, prompt = Prompt.new(), pair = nil, search = search, moment = moment }
    shared.on = true
    if Native.vehicle(taken.driver) ~= nil then
        local ok = Native.call("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", taken.driver, 0, 0)
        Log.info("arrest: told to get out: " .. tostring(ok))
    end
    if moment ~= nil then
        moment("step_out")
    end
    return c
end

-- They resist or run: nothing goes on until `resume`.
function Custody.hold(c: Custody)
    go(c, "held")
    if c.pair ~= nil then
        Cuffing.stop(c.pair)
        c.pair = nil
    end
end

-- From next to you, or from their own car, and with the cuffs on if they were.
function Custody.resume(c: Custody)
    if c.cuffed then
        go(c, "follows")
        return
    end
    go(c, "out")
    if Native.vehicle(c.taken.driver) ~= nil then
        Native.call("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", c.taken.driver, 0, 0)
    end
end

-- Every tick, before anything else asks about the prisoner.
function Custody.lost(c: Custody): boolean
    return not Driving.driver_here(c.taken) or Native.is_dead(c.taken.driver)
end

-- The first call lets the game cuff them, the second does it, with its pose. Both in this order are from Florinida FR.
local function put_cuffs(c: Custody)
    local ped = c.taken.driver
    Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, -1) -- the animation took the place of that order
    local held = Native.call("PED::SET_ENABLE_HANDCUFFS", "h,b,b->", ped, true, false)
    local posed = Native.call("TASK::_CUFF_PED", "h->", ped)
    Log.info(string.format("arrest: cuffs on: %s, pose: %s", tostring(held), tostring(posed)))
    c.cuffed = true
    Cuffing.load_arms()
    go(c, "follows")
    tell(c, "arrest.cuffed")
    if c.moment ~= nil then
        c.moment("transport")
    end
end

local function cuff(c: Custody, me: string)
    local pair = c.pair
    if c.step ~= "stands" or Custody.lost(c) or (State.now.player.ped ~= nil and me ~= State.now.player.ped)
        or Native.vehicle(me) ~= nil or Native.vehicle(c.taken.driver) ~= nil then
        return
    end
    -- The prompt is refreshed five times a second. Recheck at the press.
    local x, y = Native.position(me)
    local u, v = Native.position(c.taken.driver)
    if x == nil or y == nil or u == nil or v == nil or (x - u)^2 + (y - v)^2 > CUFF_M^2 then return end
    if c.moment ~= nil then
        c.moment("cuffing")
    end
    if pair ~= nil and Cuffing.start(pair, me) then
        go(c, "cuffing")
    else
        put_cuffs(c)
    end
end

local function search(c: Custody)
    local look = c.search
    if c.step ~= "follows" or look == nil or Custody.lost(c) then
        return
    end
    c.search = nil
    Prompt.drop(c.prompt)
    look(function()
        if c.step == "follows" and c.search == nil then c.search = look end
    end)
end

local function open_door(c: Custody, car: string)
    local door = DOORS[SEATS[c.seat]].id
    if CarDoor.open(car, door) then
        c.open = door
    end
end

local function book(c: Custody)
    if (c.step ~= "aboard" and c.step ~= "follows") or Custody.lost(c) then
        return
    end
    go(c, "booking")
    local car = c.car
    if car ~= nil and Native.vehicle(c.taken.driver) == car then
        open_door(c, car)
    end
end

-- Out through the door, with their arms held back, and into the station. True when that is done.
local function booked(c: Custody): boolean
    local ped, car = c.taken.driver, c.car
    if Native.vehicle(ped) ~= nil then
        if c.climbs == nil and c.time >= OPEN_S then
            c.climbs = c.time
            if car ~= nil and c.open ~= nil then
                CarDoor.ensure(car, c.open)
            end
            Native.call("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", ped, 0, 0)
            hold_arms(c)
            Log.info("arrest: told to get out at the station, arms held back: " .. tostring(c.arms))
        elseif c.time >= PUT_OUT_S and not c.warped then
            c.warped = true
            Log.info("arrest: did not get out at the station, putting them out")
            put_out(ped)
        end
        if c.time < BOOKING_MAX_S then
            return false
        end
        end_boarding(c)
        return true -- the game takes them back, see release
    end
    c.put = c.put or c.time
    if c.time < (c.put :: number) + (if c.climbs ~= nil then STEP_OUT_S else BOOKING_S) then
        return false
    end
    end_boarding(c)
    if WalkIn.begin(ped, c.taken.driver_model) then
        c.walks_in = true
    else
        Native.delete(ped) -- ours since the stop began
    end
    return true
end

-- The car you sit in at the wheel, if a prisoner may ride in it.
local function my_car(c: Custody, me: string): string?
    local car = Native.vehicle(me)
    return if car ~= nil and car ~= c.taken.car and Native.driver(car) == me then car else nil
end

-- The next free seat from c.seat on. False when there is none.
local function find_seat(c: Custody, car: string): boolean
    while SEATS[c.seat] ~= nil do
        local ok, free = Native.call("VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", car, SEATS[c.seat])
        if ok and free == true then
            return true
        end
        c.seat += 1
    end
    c.full, c.car = car, nil
    tell(c, "arrest.no_seat")
    return false
end

-- Where to stand for the door of this seat, seen by the car: right and ahead.
local function beside(car: string, seat: number): CarDoor.Spot
    local door = DOORS[seat]
    local right, ahead = door.right, door.ahead
    local ok, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", car, vise.joaat(door.bone))
    if ok and type(bone) == "number" and bone > 0 then
        local at, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", car, bone)
        if at and type(x) == "number" then
            local seen, u, v = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", car, x, y, z)
            if seen and type(u) == "number" and type(v) == "number" and u * right > 0 then -- on the side it should be
                right, ahead = u, v
            end
        end
    end
    return { x = if right < 0 then right - BESIDE_M else right + BESIDE_M, y = ahead - BEHIND_M }
end

local function board(c: Custody, car: string)
    end_boarding(c) -- at the seat that did not work
    if not find_seat(c, car) then
        go(c, "follows")
        return
    end
    c.car, c.car_model = car, Native.model(car)
    go(c, "boards")
    local spot = beside(car, SEATS[c.seat])
    c.spot = spot
    Walking.to_side(c.taken.driver, car, spot.x, spot.y, 1.5)
    hold_arms(c)
end

-- How far somebody is from a place at the car.
local function off_spot(ped: string, car: string, spot: CarDoor.Spot): number
    local x, y, z = Native.position(ped)
    if x == nil then
        return math.huge
    end
    local ok, u, v = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", car, x, y, z)
    if not ok or type(u) ~= "number" or type(v) ~= "number" then
        return math.huge
    end
    return math.sqrt((u - spot.x) ^ 2 + (v - spot.y) ^ 2)
end

local function climb(c: Custody, car: string)
    c.climbs = c.time
    if c.open ~= nil then
        CarDoor.ensure(car, c.open)
    end
    Native.call("TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", c.taken.driver, car, CLIMB_S * 1000, SEATS[c.seat], 1.0, 1)
    hold_arms(c)
    Log.info("arrest: told to climb in, arms held back: " .. tostring(c.arms))
end

-- On foot next to a door of your patrol car, or of the car you drove last: the car, the place in SEATS and where that door is.
local function door_here(c: Custody, me: string): (string?, number, CarDoor.Spot?)
    local seen: { [string]: boolean } = { [c.taken.car] = true }
    for _, car in { State.now.kit.car or "", State.now.lights.car or "", c.used or "" } do
        if car == "" or seen[car] then
            continue
        end
        seen[car] = true
        if Native.exists(car) and stationary(car) then
            for i, seat in SEATS do
                local spot = beside(car, seat)
                if off_spot(me, car, spot) <= PUT_M then
                    local ok, free = Native.call("VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", car, seat)
                    if ok and free == true then
                        return car, i, spot
                    end
                end
            end
        end
    end
    return nil, 1, nil
end

local function put_in(c: Custody, me: string, car: string, place: number, spot: CarDoor.Spot)
    if c.step ~= "follows" or Custody.lost(c) or not Native.exists(car) or Native.vehicle(me) ~= nil then
        return
    end
    local seat = SEATS[place]
    local ok, free = Native.call("VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", car, seat)
    if not ok or free ~= true or not stationary(car) or off_spot(me, car, spot) > PUT_M then return end
    c.car, c.car_model, c.seat = car, Native.model(car), place
    go(c, "boards")
    c.spot = spot
    c.open = DOORS[seat].id -- shut again however this ends
    c.hand = CarDoor.begin(me, c.taken.driver, car, seat, DOORS[seat].id, spot)
    hold_arms(c)
end

local function station_here(c: Custody): boolean
    local x, y = Native.position(c.taken.driver)
    if x == nil or y == nil then
        return false
    end
    local _, far = Places.nearest(x, y)
    return far <= STATION_M
end

-- True while the prompt is there.
local function offer_door(c: Custody, me: string, far: number, dt: number): boolean
    if far > WITH_M or Native.vehicle(me) ~= nil or station_here(c) then
        return false -- at a station it is BOOK
    end
    local car, place, spot = door_here(c, me)
    if car == nil or spot == nil then
        return false
    end
    Prompt.offer(c.prompt, c.taken.driver, t("arrest.put_in"), dt, function() put_in(c, me, car, place, spot) end, function()
        local ok, x, y, z = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", car, spot.x, spot.y, 0.3)
        if ok and type(x) == "number" then
            return x, y, z
        end
        return nil, nil, nil
    end)
    return true
end

-- The officer's right-arm pose is the one used at the door. It only
-- belongs on screen once the prisoner is actually walking alongside.
-- Steer the prisoner with short ordinary steps. Never attach or translate
-- either actor. A blocked step leaves the usual follow task available.
local function guide(c: Custody, me: string, far: number, dt: number)
    local g, ped = c.grip, c.taken.driver
    g.walk, g.retry = g.walk - dt, g.retry - dt
    if not c.cuffed or far > FOLLOW_M or not Settings.get("arrest_animation")
        or Native.vehicle(me) ~= nil or Native.vehicle(ped) ~= nil then
        release_grip(c)
        return
    end
    local speed = Driving.measured(me)
    if speed == nil or speed < 0.35 or speed > 2.25 then release_grip(c); return end
    local ok, armed = Native.call("WEAPON::IS_PED_ARMED", "h,i32->b", me, 4)
    if not ok or armed ~= false then release_grip(c); return end
    local x, y, z = Native.position(me)
    local u, v, w = Native.position(ped)
    local seen, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", me)
    if x == nil or y == nil or z == nil or u == nil or v == nil or w == nil or math.abs(z - w) > 0.35
        or not seen or type(fx) ~= "number" or type(fy) ~= "number" then
        release_grip(c)
        return
    end
    local right = Driving.right_of(u, v, x, y, fx, fy)
    local ahead = (u - x) * fx + (v - y) * fy
    local known, px, py = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", ped)
    local parallel = known and type(px) == "number" and type(py) == "number" and px * fx + py * fy > 0.75
    local contact = parallel and right >= 0.42 and right <= 0.92 and math.abs(ahead) <= 0.45
    if contact then
        local sight, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", me, ped, true, false)
        contact = sight and clear == true
    end
    if not contact or (g.me ~= nil and g.me ~= me) then
        release_grip(c)
    elseif g.me == nil and g.retry <= 0 then
        g.retry = 1.2
        local model = Native.model(me)
        if model ~= nil and Cuffing.hold(me) then
            g.me, g.model, g.age = me, model, 0
        end
    elseif g.me ~= nil then
        g.age += dt
        if g.age >= 0.35 then
            if not Cuffing.holding(me) then
                release_grip(c)
            elseif not g.seen then
                g.seen = true
                Log.info(string.format("arrest: escort hand playing, %.2f m right, %.2f m ahead", right, ahead))
            end
        end
    end
    if g.walk > 0 or (right < 0 and ahead > -0.5) then return end
    g.walk = 0.4
    local lead = if right < 0.1 then -0.65 else math.min(0.85, speed * 0.5)
    local tx, ty = Driving.spot(x, y, fx, fy, lead, 0.68)
    if (tx - u)^2 + (ty - v)^2 < 0.35^2 then return end
    local ray, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD", "h,v3,b,b->b", ped, tx, ty, z + 0.65, true, false)
    if not ray or clear ~= true then return end
    local probe, occupied = Native.call("MISC::IS_POSITION_OCCUPIED", "v3,f32,b,b,b,b,b,h,b->b",
        tx, ty, z, 0.4, false, true, true, false, false, ped, false)
    if probe and occupied == false and Walking.to(ped, tx, ty, w, math.clamp(speed + 0.25, 1, 1.8), 0.95) then
        c.task = 0
        hold_arms(c)
    end
end

local function follow(c: Custody, me: string, far: number, dt: number)
    guide(c, me, far, dt)
    local mine = my_car(c, me)
    c.used = mine or c.used
    if mine == nil then
        c.full = nil
        c.task -= dt
        if c.task <= 0 and Native.vehicle(me) == nil and far > FOLLOW_M then
            c.task = FOLLOW_S
            local gap = if Settings.get("arrest_animation") then 1.1 else 2.0
            Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", c.taken.driver, me, -1, gap, if far > HURRY_M then 2.0 else 1.0)
            hold_arms(c)
        end
    elseif mine ~= c.full and far <= BOARD_M and stationary(mine) then
        c.seat = 1
        board(c, mine)
    end
end

-- True once they sit in your car.
local function boards(c: Custody, me: string): boolean
    local car, ped = c.car, c.taken.driver
    local hand = c.hand
    if car == nil or not same_car(c, car) or (hand == nil and my_car(c, me) ~= car) then
        go(c, "follows") -- you got out again, or somebody drives it away
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, -1) -- not on to the door
        return false
    end
    if hand ~= nil and CarDoor.busy(hand) then
        return false
    end
    local occupant = Native.in_seat(car, SEATS[c.seat])
    if occupant == ped then
        Log.info(string.format("arrest: in seat %d after %.0f s", SEATS[c.seat], c.time))
        go(c, "aboard")
        return true
    end
    if not stationary(car) or occupant ~= nil then
        Log.info("arrest: seat occupied or car no longer stationary")
        go(c, "follows")
        Custody.wait(c)
        return false
    end
    local opened, climbs, put, spot = c.opened, c.climbs, c.put, c.spot
    if climbs == nil then
        if hand ~= nil then
            return false -- you are at the door, see by_hand
        elseif opened == nil then
            local there = spot ~= nil and off_spot(ped, car, spot) <= AT_DOOR_M
            if there or c.time >= BOARD_S then
                c.opened = c.time
                open_door(c, car)
                Log.info(string.format("arrest: %s, door %s", if there then "at the car" else "did not get to the car",
                    if c.open ~= nil then "opened" else "not opened"))
            end
        elseif c.time >= opened + OPEN_S then
            climb(c, car)
        end
    elseif put == nil and not c.again and c.time >= climbs + CLIMB_AGAIN_S and spot ~= nil and off_spot(ped, car, spot) > STARTED_M then
        c.again = true
        climb(c, car)
        c.climbs = climbs -- the time runs on
    elseif put == nil and c.time >= climbs + CLIMB_S then
        local ok, free = Native.call("VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", car, SEATS[c.seat])
        c.put = c.time
        if ok and free == true and Native.vehicle(ped) == nil then
            local asked = Native.call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, car, SEATS[c.seat])
            Log.info("arrest: did not climb in, seat request " .. tostring(asked))
        else
            Log.info("arrest: did not climb in, no confirmed free seat")
        end
    elseif put ~= nil and c.time >= put + SEATED_S then
        Log.info(string.format("arrest: seat %d did not work", SEATS[c.seat]))
        if hand ~= nil then
            go(c, "follows") -- another door may do
        else
            c.seat += 1
            board(c, car)
        end
    end
    return false
end

-- Every tick while you put them in the car yourself.
local function by_hand(c: Custody, hand: CarDoor.CarDoor, me: string, dt: number)
    local result = CarDoor.tick(hand, me, dt)
    if result == "off" or not same_car(c, hand.car) then
        go(c, "follows")
        if Native.vehicle(c.taken.driver) == nil then Custody.wait(c) end
    elseif result == "plays" then
        free_arms(c) -- the clips have them behind their back
    elseif result == "ready" then
        climb(c, hand.car)
    end
end

-- With cuffs on, at a station: BOOK, once your car stands.
local function offer_booking(c: Custody, me: string, far: number, dt: number)
    local here = station_here(c)
    if here and not c.at_station then
        tell(c, "arrest.at_station")
    end
    c.at_station = here
    local car = if c.step == "aboard" then c.car else nil
    if here and far <= BOOK_M and Native.vehicle(me) == nil and (car == nil or stationary(car)) then
        Prompt.offer(c.prompt, c.taken.driver, t("arrest.book"), dt, function() book(c) end)
    else
        Prompt.drop(c.prompt)
    end
end

-- Every tick, while the prisoner is not lost. far: from you to them. The answer: "aboard" once they sit in your car,
-- "booked" at the end, "stuck" when they cannot be got out of their own.
function Custody.tick(c: Custody, me: string, far: number, dt: number): string?
    c.time += dt
    if c.step == "cuffing" then
        local pair = c.pair
        if pair == nil or Cuffing.tick(pair, me, dt) then
            if pair ~= nil and pair.cancelled then
                c.pair = nil
                Custody.resume(c)
            else
                put_cuffs(c)
            end
        end
        return nil
    end
    if c.step == "boards" and c.hand ~= nil then
        by_hand(c, c.hand, me, dt)
    end
    c.check += dt
    if c.check < CHECK_S then
        return nil
    end
    dt, c.check = c.check, 0
    local ped = c.taken.driver
    if c.step == "out" then
        if Native.vehicle(ped) == nil then
            go(c, "stands")
            Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, -1)
            c.pair = Cuffing.new(ped)
            tell(c, "arrest.out")
        elseif c.time >= STUCK_S then
            return "stuck"
        elseif c.time >= WARP_OUT_S and not c.warped then
            c.warped = true
            Log.info("arrest: did not get out, putting them out")
            put_out(ped)
        end
    elseif c.step == "stands" then
        if c.time >= STAND_S and far <= CUFF_M and Native.vehicle(me) == nil then
            Prompt.offer(c.prompt, ped, t("arrest.cuff"), dt, function() cuff(c, me) end)
        else
            Prompt.drop(c.prompt)
        end
    elseif c.step == "follows" then
        local handoff = Pickup.advance(c.taken, me, dt)
        if handoff ~= nil then
            release_grip(c)
            Prompt.drop(c.prompt)
            if handoff == "transferred" then
                c.transferred = true
                free_arms(c)
                Pickup.bind(nil)
                return "booked"
            elseif handoff == "resume" then
                Custody.wait(c)
            end
            return nil
        end
        follow(c, me, far, dt)
        -- the door comes first: they follow you there, so SEARCH would always be in the way
        if c.step ~= "follows" or offer_door(c, me, far, dt) then
            return nil
        elseif c.search ~= nil and far <= SEARCH_M and Native.vehicle(me) == nil then
            Prompt.offer(c.prompt, ped, t("arrest.search"), dt, function() search(c) end)
        else
            offer_booking(c, me, far, dt)
        end
    elseif c.step == "boards" then
        if boards(c, me) then
            tell(c, "arrest.aboard")
            return "aboard"
        end
    elseif c.step == "aboard" then
        local car = c.car
        if car == nil or not same_car(c, car) or Native.in_seat(car, SEATS[c.seat]) ~= ped then
            Log.info("arrest: no longer in the car")
            go(c, "follows")
        else
            offer_booking(c, me, far, dt)
        end
    elseif c.step == "booking" and booked(c) then
        return "booked"
    end
    return nil
end

-- Do they ride in a car that moves? Then this is no moment to let them go.
function Custody.moving(c: Custody): boolean
    local car = c.car
    return Pickup.moving(c.taken) or (c.step == "aboard" and car ~= nil and same_car(c, car) and not stationary(car))
end

-- Still in their own car: the stop can go on as if nothing had been said.
function Custody.cancel(c: Custody)
    release_grip(c)
    Pickup.bind(nil)
    shared.on, shared.car = false, nil
    Prompt.drop(c.prompt)
    end_boarding(c)
    free_arms(c)
    Cuffing.drop_arms()
    if c.pair ~= nil then
        Cuffing.stop(c.pair)
    end
end

-- Free again, from whatever step it was. at_once: no more ticks will come.
function Custody.release(c: Custody, at_once: boolean?)
    local taken, moving = c.taken, Custody.moving(c)
    Custody.cancel(c)
    if c.walks_in or c.transferred then
        if not taken.left then
            Driving.leave_car(taken) -- booked without a ride: their car is still ours
        end
        return
    end
    if Custody.lost(c) then
        Driving.give_back(taken) -- what is still there
        return
    end
    local ped = taken.driver
    if c.cuffed then
        c.cuffed = false
        Native.call("PED::SET_ENABLE_HANDCUFFS", "h,b,b->", ped, false, false)
        Native.call("TASK::UNCUFF_PED", "h->", ped)
    end
    local inside = Native.vehicle(ped)
    if inside == taken.car then
        Driving.release(taken, at_once)
        return
    elseif inside ~= nil then
        if at_once or moving then
            put_out(ped)
        else
            Native.call("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", ped, 0, 0)
        end
    elseif not at_once and Driving.near_car(taken, BACK_M) then
        Driving.walk_back(taken)
        return
    else
        Native.call("TASK::CLEAR_PED_TASKS", "h,b->", ped, true) -- or they go on following you
    end
    Native.call("PED::SET_PED_KEEP_TASK", "h,b->", ped, false)
    Driving.give_back(taken)
end

return Custody
