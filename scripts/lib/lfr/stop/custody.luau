--!strict
-- The arrest: the driver gets out, is cuffed, walks after you, rides in the back of your car and is booked at a station.
--
--   out -> stands -> cuffing -> follows <-> boards -> aboard -> booking
--
-- The traffic stop (stop/stop) owns the one arrest there is and ends it; `release` gives everything back from any step.
-- How the prisoner walks and is seated, and the numbers for it, are from Leonida First Responder, after Leonida Dispatch by
-- Fritix. The game's own way into a car frees both hands for the door (seen in game, 2026-12-27). So the prisoner only walks
-- to the door, it opens for them, and they are put in the seat. Putting them there, and the names of the doors, are from
-- Florinida FR by ItsMK1. What the game does with each call is written to the log.
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Places = require("lfr/duty/places")
local Native = require("lfr/world/native")
local Driving = require("lfr/stop/driving")
local Prompt = require("lfr/stop/prompt")
local Cuffing = require("lfr/stop/cuffing")

local t = Text.t

local Custody = {}

local CHECK_S = 0.2
local WARP_OUT_S, STUCK_S = 8, 12 -- who does not get out is put out, and if that fails too there is no arrest
local CUFF_M, SEARCH_M, BOOK_M = 2, 3, 5
local STAND_S = 1.5 -- out of the car, but still busy with the door
local FOLLOW_S, FOLLOW_M, HURRY_M = 2.5, 2.5, 8
local BOARD_M, BOARD_S, SEATED_S = 30, 15, 2
local SEATS = { 1, 2, 0 } -- behind the driver's side first, next to you last
-- For each seat its door, the door's name in the car, and where it is when a car does not know the name: right and ahead.
local DOORS = {
    [0] = { id = 1, bone = "door_pside_f", right = 1.1, ahead = 0.8 },
    [1] = { id = 2, bone = "door_dside_r", right = -1.1, ahead = -0.8 },
    [2] = { id = 3, bone = "door_pside_r", right = 1.1, ahead = -0.8 },
}
local BESIDE_M, BEHIND_M = 0.8, 0.5 -- where they stand at the door: out from it, and back so that it can open
local AT_DOOR_M, OPEN_S = 1, 0.8
local STILL_MPS = 1
local STATION_M = 40 -- as far as the prompt for the shift reaches
local BOOKING_S, BOOKING_MAX_S = 0.5, 3
local BACK_M = 40 -- somebody set free walks back to their car from this far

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
    seat: number, -- the place in SEATS
    spot: { x: number, y: number }?, -- where they wait at the door, seen by the car
    open: number?, -- the door open for them
    opened: number?, -- when that was, in this step
    put: number?, -- and when they were put in
    full: string?, -- the car they found no seat in
    at_station: boolean,
    prompt: Prompt.Prompt,
    pair: Cuffing.Pair?, -- the animation of the cuffing
    search: (() -> ())?, -- until they have been searched
}

local shared = State.now.custody

local function tell(c: Custody, id: string)
    Events.emit("notice", { topic = "stop", id = id, values = { name = c.name }, slow = true })
end

-- From any step, and more than once: no door of yours stays open.
local function shut_door(c: Custody)
    local car, door = c.car, c.open
    c.open = nil
    if car ~= nil and door ~= nil and Native.exists(car) then
        Native.call("VEHICLE::SET_VEHICLE_DOOR_SHUT", "h,i32,b->", car, door, false)
    end
end

local function go(c: Custody, step: string)
    shut_door(c)
    c.step, c.time, c.warped, c.task = step, 0, false, 0
    c.spot, c.opened, c.put = nil, nil, nil
    Prompt.drop(c.prompt)
    shared.car = if step == "boards" or step == "aboard" then c.car else nil
end

local function put_out(ped: string)
    Native.call("PED::_WARP_PED_OUT_OF_VEHICLE", "h->", ped)
end

function Custody.begin(taken: Driving.Taken, name: string, charges: { string }, search: (() -> ())?): Custody
    local c: Custody = { taken = taken, name = name, charges = charges, step = "out", time = 0, check = 0, warped = false,
        cuffed = false, task = 0, car = nil, seat = 1, spot = nil, open = nil, opened = nil, put = nil, full = nil, at_station = false,
        prompt = Prompt.new(), pair = nil, search = search }
    shared.on = true
    if Native.vehicle(taken.driver) ~= nil then
        local ok = Native.call("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", taken.driver, 0, 0)
        Log.info("arrest: told to get out: " .. tostring(ok))
    end
    return c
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
    go(c, "follows")
    tell(c, "arrest.cuffed")
end

local function cuff(c: Custody, me: string)
    local pair = c.pair
    if c.step ~= "stands" or Custody.lost(c) then
        return
    elseif pair ~= nil and Cuffing.start(pair, me) then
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
    look()
end

local function book(c: Custody)
    if (c.step ~= "aboard" and c.step ~= "follows") or Custody.lost(c) then
        return
    end
    if Native.vehicle(c.taken.driver) ~= nil then
        put_out(c.taken.driver)
    end
    go(c, "booking")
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
local function beside(car: string, seat: number): { x: number, y: number }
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
    shut_door(c) -- the one of the seat that did not work
    if not find_seat(c, car) then
        go(c, "follows")
        return
    end
    c.car = car
    go(c, "boards")
    local spot = beside(car, SEATS[c.seat])
    c.spot = spot
    Native.call("TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY", "h,h,v3,f32,i32,f32,b,b,b,b,b->",
        c.taken.driver, car, spot.x, spot.y, 0, 1.5, -1, 0.4, false, true, false, false, false)
end

local function at_door(c: Custody, car: string): boolean
    local spot = c.spot
    local x, y, z = Native.position(c.taken.driver)
    if spot == nil or x == nil then
        return false
    end
    local ok, u, v = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", car, x, y, z)
    return ok and type(u) == "number" and type(v) == "number" and (u - spot.x) ^ 2 + (v - spot.y) ^ 2 <= AT_DOOR_M ^ 2
end

local function open_door(c: Custody, car: string)
    local door = DOORS[SEATS[c.seat]].id
    local ok, there = Native.call("VEHICLE::_DOES_VEHICLE_HAVE_DOOR", "h,i32->b", car, door)
    if ok and there == true and Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", car, door, false, false) then
        c.open = door
    end
end

local function follow(c: Custody, me: string, far: number, dt: number)
    local mine = my_car(c, me)
    if mine == nil then
        c.full = nil
        c.task -= dt
        if c.task <= 0 and Native.vehicle(me) == nil and far > FOLLOW_M then
            c.task = FOLLOW_S
            Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", c.taken.driver, me, -1, 2.0, if far > HURRY_M then 2.0 else 1.0)
        end
    elseif mine ~= c.full and far <= BOARD_M and Driving.speed(mine) < STILL_MPS then
        c.seat = 1
        board(c, mine)
    end
end

-- True once they sit in your car.
local function boards(c: Custody, me: string): boolean
    local car, ped = c.car, c.taken.driver
    if car == nil or not Native.exists(car) or my_car(c, me) ~= car then
        go(c, "follows") -- you got out again
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, -1) -- not on to the door
        return false
    end
    if Native.in_seat(car, SEATS[c.seat]) == ped then
        Log.info(string.format("arrest: in seat %d after %.0f s", SEATS[c.seat], c.time))
        go(c, "aboard")
        return true
    end
    local opened, put = c.opened, c.put
    if opened == nil then
        local there = at_door(c, car)
        if there or c.time >= BOARD_S then
            c.opened = c.time
            open_door(c, car)
            Log.info(string.format("arrest: %s, door %s", if there then "at the car" else "did not get to the car",
                if c.open ~= nil then "opened" else "not opened"))
        end
    elseif put == nil and c.time >= opened + OPEN_S then
        c.put = c.time
        Native.call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, car, SEATS[c.seat])
    elseif put ~= nil and c.time >= put + SEATED_S then
        Log.info(string.format("arrest: seat %d did not work", SEATS[c.seat]))
        c.seat += 1
        board(c, car)
    end
    return false
end

local function station_here(c: Custody): boolean
    local x, y = Native.position(c.taken.driver)
    if x == nil or y == nil then
        return false
    end
    local _, far = Places.nearest(x, y)
    return far <= STATION_M
end

-- With cuffs on, at a station: BOOK, once your car stands.
local function offer_booking(c: Custody, me: string, far: number, dt: number)
    local here = station_here(c)
    if here and not c.at_station then
        tell(c, "arrest.at_station")
    end
    c.at_station = here
    local car = if c.step == "aboard" then c.car else nil
    if here and far <= BOOK_M and Native.vehicle(me) == nil and (car == nil or Driving.speed(car) < STILL_MPS) then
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
        if c.pair == nil or Cuffing.tick(c.pair, me, dt) then
            put_cuffs(c)
        end
        return nil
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
        follow(c, me, far, dt)
        if c.step == "follows" and c.search ~= nil and far <= SEARCH_M and Native.vehicle(me) == nil then
            Prompt.offer(c.prompt, ped, t("arrest.search"), dt, function() search(c) end)
        elseif c.step == "follows" then
            offer_booking(c, me, far, dt)
        end
    elseif c.step == "boards" then
        if boards(c, me) then
            tell(c, "arrest.aboard")
            return "aboard"
        end
    elseif c.step == "aboard" then
        local car = c.car
        if car == nil or not Native.exists(car) or Native.in_seat(car, SEATS[c.seat]) ~= ped then
            Log.info("arrest: no longer in the car")
            go(c, "follows")
        else
            offer_booking(c, me, far, dt)
        end
    elseif c.step == "booking" and c.time >= BOOKING_S then
        if Native.vehicle(ped) == nil then
            Native.delete(ped) -- into the station. Ours since the stop began
            return "booked"
        elseif c.time >= BOOKING_MAX_S then
            return "booked" -- the game takes them back, see release
        end
    end
    return nil
end

-- Do they ride in a car that moves? Then this is no moment to let them go.
function Custody.moving(c: Custody): boolean
    local car = c.car
    return c.step == "aboard" and car ~= nil and Native.exists(car) and Driving.speed(car) >= STILL_MPS
end

-- Still in their own car: the stop can go on as if nothing had been said.
function Custody.cancel(c: Custody)
    shared.on, shared.car = false, nil
    Prompt.drop(c.prompt)
    shut_door(c)
    if c.pair ~= nil then
        Cuffing.stop(c.pair)
    end
end

-- Free again, from whatever step it was. at_once: no more ticks will come.
function Custody.release(c: Custody, at_once: boolean?)
    local taken, moving = c.taken, Custody.moving(c)
    Custody.cancel(c)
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
