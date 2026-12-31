--!strict
-- The game's own officers seat a prisoner behind the driver's side like this: you walk them to the door with a hand on their arm,
-- open it, turn them, keep their head down as they get in, and shut it. This is that part of stop/arrest_clips.
--
--   walks -> turns -> placed -> plays -> shuts -> over
--
-- Only for the left back door: the game has no such clips for the right. Whatever is not as it needs, stop/car_door does it in a
-- plainer way. The clips do not know the car, so its door is moved along with your hands, and at the end the prisoner is put in
-- the seat that they have just reached. The log has lines with "arrest: seating".
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")
local Driving = require("lfr/stop/driving")
local Clips = require("lfr/stop/arrest_clips")

local Seating = {}

Seating.SEAT = 1 -- behind the driver's side

-- Measured, see stop/arrest_clips: seen from the seat, right and ahead as the car points, and the turn to the left of it.
type Mark = { x: number, y: number, turn: number }
local MY_MARK: Mark = { x = -1.31, y = -0.04, turn = 2.97 }
local THEIR_MARK: Mark = { x = -1.07, y = -0.44, turn = -2.83 }
-- Seconds of the clips.
local FROM_S = 11 -- both at the shut door
local OPEN_FROM_S, OPEN_TO_S = 11.6, 12.8 -- your left hand draws the door open
local HEAD_S = 16 -- your right hand is at their head
local SAT_S = 17.4 -- they sit
local SURE_S = 18 -- and the game has had time to put them in the seat
local CUT_S, ON_S = 19, 23 -- in between you only stand there, and at both you stand in the same place
local SHUT_FROM_S, SHUT_TO_S = 23.3, 23.9
local TO_S = 24.1

local WALK_S, NEAR_M, SNAP_M = 7, 0.6, 1.5 -- as long as the walk may take, near enough, and the most that anybody is moved by hand
local TURN_S, LOAD_S = 0.7, 1.3
local TRIES, OFF_M, FACE = 3, 0.10, 0.985
local WALK = 1.0
local BLEND_S, BLEND_CUT_S = 0.25, 0.4
local HEIGHT_M = 0.5 -- more than this between you: a kerb is fine, a wall is not
local LOOK_S = 0.5
local OPEN_RATIO = 0.3 -- less than this open by now: the door does not swing for us
-- The seat, seen by the car. From its own bone, else from the hinge of the door, which the clips have this far ahead of it.
local SEAT_BONE, DOOR_BONE = "seat_dside_r", "door_dside_r"
local HINGE_X, HINGE_Y = -0.45, 0.65
local WIDE_M, LONG_M = 1, 2.5 -- farther from the middle of the car than this it is no seat

export type Seating = {
    me: string,
    ped: string,
    car: string,
    model: string?,
    door: number,
    x: number, -- the seat, seen by the car
    y: number,
    step: string,
    time: number, -- in this step
    at: number, -- the second of the clips
    look: number,
    opened: boolean,
    head: boolean,
    sat: boolean,
    sure: boolean,
    placed: number,
    start: Clips.Start,
}

local function seen_by(car: string, x: number, y: number, z: number): (number?, number?)
    local ok, u, v = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", car, x, y, z)
    if ok and type(u) == "number" and type(v) == "number" then
        return u, v
    end
    return nil, nil
end

local function bone(car: string, name: string): (number?, number?)
    local ok, id = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", car, vise.joaat(name))
    if not ok or type(id) ~= "number" or id <= 0 then
        return nil, nil
    end
    local at, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", car, id)
    if not at or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return nil, nil
    end
    return seen_by(car, x, y, z)
end

local function seat_of(car: string): (number?, number?)
    local x, y = bone(car, SEAT_BONE)
    local u, v = bone(car, DOOR_BONE)
    Log.info(string.format("arrest: seating, seat bone at %.2f %.2f, door bone at %.2f %.2f", x or 0, y or 0, u or 0, v or 0))
    if (x == nil or y == nil) and u ~= nil and v ~= nil then
        x, y = u - HINGE_X, v - HINGE_Y
    end
    if x == nil or y == nil or x >= 0 or x < -WIDE_M or math.abs(y) > LONG_M then
        return nil, nil
    end
    return x, y
end

-- Where somebody is, seen from the seat.
local function from_seat(s: Seating, ped: string): (number?, number?)
    local x, y, z = Native.position(ped)
    if x == nil or y == nil or z == nil then
        return nil, nil
    end
    local u, v = seen_by(s.car, x, y, z)
    if u == nil or v == nil then
        return nil, nil
    end
    return u - s.x, v - s.y
end

local function off_mark(s: Seating, ped: string, mark: Mark): number
    local x, y = from_seat(s, ped)
    return if x == nil or y == nil then math.huge else math.sqrt((x - mark.x) ^ 2 + (y - mark.y) ^ 2)
end

local function go(s: Seating, step: string)
    s.step, s.time = step, 0
end

local function walk(s: Seating, ped: string, mark: Mark): boolean
    return Walking.to_side(ped, s.car, s.x + mark.x, s.y + mark.y, WALK, WALK_S)
end

-- The mark in world space. Compare the actual direction against this
-- vector on the next tick since a requested heading need not stick.
local function direction(s: Seating, mark: Mark): (number?, number?)
    local ok, x, y = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", s.car, 0, 0, 0)
    local there, u, v = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", s.car, -math.sin(mark.turn), math.cos(mark.turn), 0)
    if not ok or not there or type(x) ~= "number" or type(y) ~= "number" or type(u) ~= "number" or type(v) ~= "number" then
        return nil, nil
    end
    return u - x, v - y
end

local function aligned(s: Seating, ped: string, mark: Mark): boolean
    if off_mark(s, ped, mark) > OFF_M then return false end
    local x, y = direction(s, mark)
    local ok, u, v = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", ped)
    if x == nil or y == nil or not ok or type(u) ~= "number" or type(v) ~= "number" then return false end
    local length = math.sqrt((x * x + y * y) * (u * u + v * v))
    return length > 0.1 and (x * u + y * v) >= FACE * length
end

local function heading_of(s: Seating, mark: Mark): number?
    local x, y = direction(s, mark)
    if x == nil or y == nil then return nil end
    local known, heading = Native.call("MISC::GET_HEADING_FROM_VECTOR_2D", "f32,f32->f32", x, y)
    return if known and type(heading) == "number" then heading else nil
end

local function turn(s: Seating, ped: string, mark: Mark)
    local heading = heading_of(s, mark)
    if heading ~= nil then
        Native.call("TASK::TASK_ACHIEVE_HEADING", "h,f32,i32->", ped, heading, math.floor(TURN_S * 1000))
    end
end

local function put(s: Seating, ped: string, mark: Mark): boolean
    local _, _, z = Native.position(ped)
    local heading = heading_of(s, mark)
    local ok, x, y = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", s.car, s.x + mark.x, s.y + mark.y, 0)
    if z == nil or heading == nil or not ok or type(x) ~= "number" or type(y) ~= "number" then
        return false
    end
    Native.place(ped, x, y, z)
    return Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", ped, heading)
end

local function place(s: Seating): boolean
    local _, _, z = Native.position(s.me)
    local _, _, w = Native.position(s.ped)
    if z == nil or w == nil or math.abs(z - w) > HEIGHT_M or off_mark(s, s.me, MY_MARK) > SNAP_M
        or off_mark(s, s.ped, THEIR_MARK) > SNAP_M then return false end
    s.placed += 1
    return put(s, s.me, MY_MARK) and put(s, s.ped, THEIR_MARK)
end

-- Nil when it is not to be done like this. The clips are asked for when the cuffs go on, see Cuffing.load_arms.
function Seating.begin(me: string, ped: string, car: string, seat: number, door: number): Seating?
    if seat ~= Seating.SEAT or not Settings.get("arrest_animation") then
        return nil
    end
    if not Clips.loaded() then
        local known, available = Native.call("STREAMING::DOES_ANIM_DICT_EXIST", "u32->b", Clips.DICT)
        if not known or available ~= true then return nil end
    end
    local ok, there = Native.call("VEHICLE::_DOES_VEHICLE_HAVE_DOOR", "h,i32->b", car, door)
    local x, y = seat_of(car)
    if not ok or there ~= true or x == nil or y == nil then
        return nil
    end
    local s: Seating = { me = me, ped = ped, car = car, model = Native.model(car), door = door, x = x, y = y, step = "walks", time = 0, at = FROM_S, look = 0,
        opened = false, head = false, sat = false, sure = false, start = Clips.start(), placed = 0 }
    if not walk(s, me, MY_MARK) or not walk(s, ped, THEIR_MARK) then
        Log.info("arrest: seating, approach refused")
        return nil
    end
    return s
end

-- From any step, and more than once. The door is not shut here.
function Seating.stop(s: Seating)
    local step = s.step
    s.step = "over"
    if step == "over" then
        return
    elseif step == "plays" or step == "shuts" then
        Clips.stop(s.me, Clips.OFFICER, BLEND_S)
        Clips.stop(s.ped, Clips.PRISONER, BLEND_S)
        if not s.sure and s.at >= HEAD_S and Native.exists(s.ped) and not Native.is_dead(s.ped)
            and Native.vehicle(s.ped) == nil and Native.exists(s.car) and s.model ~= nil and Native.model(s.car) == s.model
            and (Driving.measured(s.car) or math.huge) < 1
            and Native.in_seat(s.car, Seating.SEAT) ~= s.ped and off_mark(s, s.ped, THEIR_MARK) <= SNAP_M then
            put(s, s.ped, THEIR_MARK) -- halfway in a stationary car after an interrupted entry
        end
    elseif Native.exists(s.me) and not Native.is_dead(s.me) and Native.vehicle(s.me) == nil then
        Native.call("TASK::CLEAR_PED_TASKS", "h,b->", s.me, true) -- the walk
    end
end

local function over(s: Seating, why: string, result: string): string
    Log.info("arrest: seating " .. why)
    Seating.stop(s)
    return result
end

local function swing(s: Seating, ratio: number)
    Native.call("VEHICLE::SET_VEHICLE_DOOR_CONTROL", "h,i32,i32,f32->", s.car, s.door, 1, math.clamp(ratio, 0, 1))
end

-- 0 at the first second, 1 at the second one, slow at both ends.
local function part(at: number, from: number, to: number): number
    local u = math.clamp((at - from) / (to - from), 0, 1)
    return u * u * (3 - 2 * u)
end

local function move_door(s: Seating)
    if s.step == "plays" then
        if s.at >= OPEN_FROM_S and s.at < OPEN_TO_S then
            swing(s, part(s.at, OPEN_FROM_S, OPEN_TO_S))
        elseif s.at >= OPEN_TO_S and not s.opened then
            s.opened = true
            local ok, ratio = Native.call("VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO", "h,i32->f32", s.car, s.door)
            local open = ok and type(ratio) == "number" and ratio >= OPEN_RATIO
            Log.info(string.format("arrest: seating, door %d is %s open%s", s.door, tostring(ratio), if open then "" else ", opened at once"))
            if not open then
                Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", s.car, s.door, false, true)
            end
        end
    elseif s.at >= SHUT_FROM_S and s.at < SHUT_TO_S then
        swing(s, 1 - part(s.at, SHUT_FROM_S, SHUT_TO_S)) -- and shut for good by the arrest, once this is over
    end
end

local function where(s: Seating): string
    local x, y = from_seat(s, s.me)
    local u, v = from_seat(s, s.ped)
    return string.format("you at %.2f %.2f, they at %.2f %.2f", x or 0, y or 0, u or 0, v or 0)
end

-- Every tick, while both live. "plays" as the clips begin. At the end "seated", or "off" when it has to be done another way.
function Seating.tick(s: Seating, dt: number): string?
    if s.step == "over" then
        return "off"
    end
    local me, ped, car = s.me, s.ped, s.car
    if Native.vehicle(me) ~= nil or (not s.sat and Native.vehicle(ped) ~= nil) then
        return over(s, "not possible, one of you sits in a car", "off")
    end
    s.time += dt
    if s.step == "walks" then
        local mine, theirs = off_mark(s, me, MY_MARK), off_mark(s, ped, THEIR_MARK)
        if (mine <= NEAR_M and theirs <= NEAR_M) or s.time >= WALK_S then
            Log.info(string.format("arrest: seating, %.2f and %.2f m off after %.1f s", mine, theirs, s.time))
            local _, _, z = Native.position(me)
            local _, _, w = Native.position(ped)
            if math.max(mine, theirs) > SNAP_M or z == nil or w == nil or math.abs(z - w) > HEIGHT_M then
                return over(s, "not possible, you do not get to the door", "off")
            end
            go(s, "turns")
            turn(s, me, MY_MARK)
            turn(s, ped, THEIR_MARK)
        end
        return nil
    elseif s.step == "turns" then
        if s.time < TURN_S then
            return nil
        end
        if not Clips.loaded() then
            if s.time < LOAD_S then return nil end
            return over(s, "clips did not load", "off")
        end
        go(s, "placed")
        if not place(s) then
            return over(s, "not possible, the car gives no place", "off")
        end
        return nil
    elseif s.step == "placed" then
        if not aligned(s, me, MY_MARK) or not aligned(s, ped, THEIR_MARK) then
            if s.time < 0.1 then return nil end
            Log.info(string.format("arrest: seating, off mark or turned, try %d, %s", s.placed, where(s)))
            if s.placed >= TRIES or not place(s) then return over(s, "alignment refused", "off") end
            s.time = 0
            return nil
        end
        go(s, "plays")
        if not Clips.play(ped, Clips.PRISONER, FROM_S, SAT_S + BLEND_S, BLEND_S)
            or not Clips.play(me, Clips.OFFICER, FROM_S, CUT_S + BLEND_CUT_S, BLEND_S) then
            return over(s, "refused by the game", "off")
        end
        return "plays"
    end
    if not s.start.ready then
        local result = Clips.check(s.start, me, ped, dt)
        if result == "waiting" then return nil end
        if result ~= "ready" then return over(s, result, "off") end
        if s.start.elapsed > 0 then
            Log.info(string.format("arrest: seating started %.2f s late", s.start.elapsed))
        end
    end
    if s.sure and Native.in_seat(car, Seating.SEAT) ~= ped then
        return over(s, "seat lost before door shut", "lost")
    end
    s.at += dt
    if not s.sat then
        Native.call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", ped, car, true) -- for this tick: the clip takes them in
    end
    move_door(s)
    if s.step == "plays" then
        s.look += dt
        if s.look >= LOOK_S then
            s.look = 0
            local mine, theirs = Clips.plays(me, Clips.OFFICER), s.sat or Clips.plays(ped, Clips.PRISONER)
            if not mine or not theirs then
                local result = if s.sat and Native.in_seat(car, Seating.SEAT) == ped then "seated" else "off"
                return over(s, string.format("broke off at %.1f s, you: %s, they: %s, %s", s.at, tostring(mine), tostring(theirs), where(s)), result)
            end
        end
        if not s.head and s.at >= HEAD_S then
            s.head = true
            Log.info("arrest: seating, your hand at their head, " .. where(s))
        elseif not s.sat and s.at >= SAT_S then
            local ok, free = Native.call("VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", car, Seating.SEAT)
            if not ok or free ~= true or Native.in_seat(car, Seating.SEAT) ~= nil then
                return over(s, "seat taken during entry", "lost")
            end
            Log.info("arrest: seating, asking for the seat, " .. where(s))
            if not Native.call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", ped, car, Seating.SEAT) then
                return over(s, "seat request refused", "off")
            end
            s.sat = true
        elseif s.sat and not s.sure and s.at >= SURE_S then
            if Native.in_seat(car, Seating.SEAT) ~= ped then
                return over(s, "stopped, the seat did not take them", "off")
            end
            s.sure = true
        elseif s.at >= CUT_S then
            go(s, "shuts")
            s.at = ON_S
            if not Clips.play(me, Clips.OFFICER, ON_S, TO_S, BLEND_CUT_S) then
                return over(s, "without shutting the door", "seated")
            end
        end
    elseif s.at >= TO_S then
        return over(s, "played to the end, " .. where(s), "seated")
    end
    return nil
end

return Seating
