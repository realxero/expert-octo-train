--!strict
-- Acts out a sobriety test or a search: you go to the driver or to their car, and both of you move as the game's own officers
-- and drivers do. The result is never held up for good: when something is missing, breaks off or takes too long, or when you
-- walk away, `done` comes at once and the stop goes on.
--
--   loads -> [ walks -> stands -> plays ] for each step -> over
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Clips = require("lfr/world/clips")
local InHand = require("lfr/world/in_hand")
local Native = require("lfr/world/native")
local Scenes = require("lfr/data/scenes")
local Hands = require("lfr/stop/hands")

local Acting = {}

local LOAD_S, WALK_S, STAND_S = 3, 5, 0.3
local LOOK_S = 0.5
local NEAR_M = 0.4 -- close enough to a door
local FAR_M = 6 -- from the driver: too far to walk there by itself
local HANDS_S = 2.7 -- until the hands are up
local MOVE_LR, MOVE_UD, MOVED = 0x4D8FB4C1, 0xFDA83190, 0.25 -- your stick or keys for walking
local DOOR = { door = 1, trunk = 5 } -- the front door on the side away from the traffic
local OUT_M = 0.35 -- in front of the car
local SWING_S, SHUT_RATIO = 0.8, 0.1

type Scene = {
    name: string,
    steps: { Scenes.Step },
    me: string,
    driver: string,
    car: string,
    car_model: string,
    outside: boolean, -- the driver stands next to the car
    done: () -> (),
    at: number,
    step: string,
    time: number,
    look: number,
    dicts: { [number]: boolean }, -- asked for
    spot: { x: number, y: number }?, -- seen by the car
    open: number?, -- the door that is open
    swings: boolean, -- it was told to, and nobody looked yet
    mine: Scenes.Clip?, -- what plays now
    theirs: Scenes.Clip?,
    thing: InHand.Thing?,
    released: boolean, -- you let go of the stick since it began
}

local now: Scene? = nil
local low, high = buffer.create(16), buffer.create(16)

local function go(s: Scene, step: string)
    s.step, s.time, s.look = step, 0, LOOK_S
end

local function quiet(s: Scene)
    if s.mine ~= nil then
        Clips.stop(s.me, s.mine.dict, s.mine.clip)
    end
    if s.theirs ~= nil then
        Clips.stop(s.driver, s.theirs.dict, s.theirs.clip)
    end
    s.mine, s.theirs = nil, nil
    if s.open ~= nil and Native.exists(s.car) then
        Native.call("VEHICLE::SET_VEHICLE_DOOR_SHUT", "h,i32,b->", s.car, s.open, false)
    end
    s.open = nil
end

-- The stop ended: nobody hears `done` any more.
function Acting.stop()
    local s = now
    now = nil
    if s == nil then
        return
    end
    if s.step == "walks" and Native.exists(s.me) then
        Native.call("TASK::CLEAR_PED_TASKS", "h,b->", s.me, true)
    end
    quiet(s)
    if s.thing ~= nil then
        InHand.stop(s.thing)
    end
    for dict in s.dicts do
        Clips.drop(dict)
    end
    if s.outside and Native.exists(s.driver) and not Native.is_dead(s.driver) then
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", s.driver, -1) -- the animation took the place of that order
    end
end

local function over(s: Scene, why: string)
    Log.info("stop: scene " .. s.name .. " " .. why)
    Acting.stop()
    if s.steps[1].hands then
        Hands.down()
    end
    s.done()
end

-- False when the game does not have this clip.
local function ask(s: Scene, c: Scenes.Clip?): boolean
    if c ~= nil and not s.dicts[c.dict] then
        if not Clips.ask(c.dict) then
            return false
        end
        s.dicts[c.dict] = true
    end
    return true
end

function Acting.is_on(): boolean
    return now ~= nil
end

-- outside: the driver stands next to the car. done: once, when it is over, at once if there is nothing to see.
function Acting.start(name: string, me: string, driver: string, car: string, car_model: string, outside: boolean, done: () -> ())
    Acting.stop()
    local steps = Scenes[name]
    if steps == nil or not Settings.get("check_animation") or Native.vehicle(me) ~= nil then
        done()
        return
    end
    local s: Scene = { name = name, steps = steps, me = me, driver = driver, car = car, car_model = car_model, outside = outside,
        done = done, at = 1, step = "loads", time = 0, look = 0, dicts = {}, spot = nil, open = nil, mine = nil, theirs = nil,
        thing = nil, released = false, swings = false }
    now = s
    for _, step in steps do
        if not ask(s, step.you) or not ask(s, step.driver) then
            over(s, "is not in this game")
            return
        end
    end
    if not outside then
        return
    elseif steps[1].hands then
        Hands.up(driver)
    elseif Hands.are_up(driver) then
        Hands.drop() -- they need them now
    end
end

local function apart(a: string, b: string): (number, number, number)
    local x, y = Native.position(a)
    local u, v = Native.position(b)
    if x == nil or y == nil or u == nil or v == nil then
        return math.huge, 0, 0
    end
    return math.sqrt((u - x) ^ 2 + (v - y) ^ 2), u - x, v - y
end

-- Where to stand for a door of their car, seen by the car: right and ahead.
local function beside(s: Scene, walk: string): { x: number, y: number }?
    buffer.fill(low, 0, 0)
    buffer.fill(high, 0, 0)
    if not Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", s.car_model, low, high) then
        return nil
    end
    local wide, back = buffer.readf32(high, 0), buffer.readf32(low, 4)
    if walk == "door" and wide > 0 then
        return { x = wide + OUT_M, y = 0 }
    elseif walk == "trunk" and back < 0 then
        return { x = 0, y = back - OUT_M }
    end
    return nil
end

local function at_spot(s: Scene): boolean
    local x, y, z = Native.position(s.me)
    local spot = s.spot
    if spot == nil or x == nil then
        return false
    end
    local ok, u, v = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", s.car, x, y, z)
    return ok and type(u) == "number" and type(v) == "number" and (u - spot.x) ^ 2 + (v - spot.y) ^ 2 <= NEAR_M ^ 2
end

-- Where to step back to when the driver stands closer than the scene needs, as they do when they just got out next to you:
-- seen by the car, straight away from them.
local function back_off(s: Scene, near: number): { x: number, y: number }?
    local x, y, z = Native.position(s.me)
    local u, v = Native.position(s.driver)
    if x == nil or u == nil or v == nil then
        return nil
    end
    local far, dx, dy = apart(s.me, s.driver)
    if far < 0.05 then
        local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", s.car)
        if not ok or type(fx) ~= "number" or type(fy) ~= "number" then
            return nil
        end
        far, dx, dy = 1, -fx, -fy
    end
    local ok, a, b = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", s.car,
        u - dx / far * near, v - dy / far * near, z)
    return if ok and type(a) == "number" and type(b) == "number" then { x = a, y = b } else nil
end

local function walk_to_spot(s: Scene, spot: { x: number, y: number })
    s.spot = spot
    Native.call("TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY", "h,h,v3,f32,i32,f32,b,b,b,b,b->",
        s.me, s.car, spot.x, spot.y, 0, 1, WALK_S * 1000, 0.25, false, true, false, false, false)
end

local function begin_step(s: Scene)
    local step = s.steps[s.at]
    quiet(s)
    s.spot = nil
    if step.walk == "driver" then
        local near = step.near or 1
        local far = apart(s.me, s.driver)
        if far > near + 0.3 then
            Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", s.me, s.driver, WALK_S * 1000, near, 1)
        elseif far < near - 0.3 and s.outside then
            local spot = back_off(s, near)
            if spot ~= nil then
                walk_to_spot(s, spot)
            end
        end
    else
        local door = DOOR[step.walk]
        local ok, there = Native.call("VEHICLE::_DOES_VEHICLE_HAVE_DOOR", "h,i32->b", s.car, door)
        local spot = if ok and there == true then beside(s, step.walk) else nil
        if spot ~= nil then
            walk_to_spot(s, spot)
        end
    end
    go(s, "walks")
end

-- Everybody turns the right way; the clips begin a moment later, or the turn does not stick.
local function stand(s: Scene)
    local step = s.steps[s.at]
    Native.call("TASK::CLEAR_PED_TASKS", "h,b->", s.me, true)
    if step.walk == "driver" then
        local _, dx, dy = apart(s.me, s.driver)
        Clips.face(s.me, dx, dy)
        if s.outside and step.facing == "you" then
            Clips.face(s.driver, -dx, -dy)
        elseif s.outside and step.facing == "away" then
            Clips.face(s.driver, dx, dy)
        elseif s.outside and step.facing == "along" then
            local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", s.car)
            if ok and type(fx) == "number" and type(fy) == "number" then
                local way = if fx * dx + fy * dy >= 0 then 1 else -1 -- not into you
                Clips.face(s.driver, fx * way, fy * way)
            end
        end
    else
        local _, dx, dy = apart(s.me, s.car)
        local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", s.car)
        if ok and type(fx) == "number" and type(fy) == "number" then
            dx, dy = if step.walk == "door" then -fy else fx, if step.walk == "door" then fx else fy
        end
        Clips.face(s.me, dx, dy)
        local door = DOOR[step.walk]
        if Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", s.car, door, false, false) then
            s.open, s.swings = door, true
        end
    end
    if step.prop ~= nil then
        s.thing = InHand.new(step.prop, s.me)
    end
    go(s, "stands")
end

local function play(s: Scene)
    local step = s.steps[s.at]
    go(s, "plays")
    if step.you ~= nil then
        s.mine = step.you
        Clips.play(s.me, step.you.dict, step.you.clip, step.seconds, step.you.from)
    end
    if step.driver ~= nil and s.outside then
        s.theirs = step.driver
        Clips.play(s.driver, step.driver.dict, step.driver.clip, step.seconds, step.driver.from)
    end
end

-- In the game on 2026-12-27 a door told to swing open stayed shut. Then it is opened at once.
local function check_door(s: Scene, door: number)
    s.swings = false
    local ok, ratio = Native.call("VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO", "h,i32->f32", s.car, door)
    if ok and type(ratio) == "number" and ratio < SHUT_RATIO then
        Log.info("stop: scene " .. s.name .. ", the door stayed shut, opened at once")
        Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", s.car, door, false, true)
    end
end

local function next_step(s: Scene)
    s.at += 1
    if s.steps[s.at] == nil then
        over(s, "played to the end")
    else
        begin_step(s)
    end
end

-- Walking away always wins. What you held already when it began does not count.
local function you_walk(s: Scene): boolean
    local most = 0
    for _, control in { MOVE_LR, MOVE_UD } do
        local ok, v = Native.call("PAD::GET_CONTROL_NORMAL", "i32,u32->f32", 0, control)
        if ok and type(v) == "number" then
            most = math.max(most, math.abs(v))
        end
    end
    s.released = s.released or most < MOVED
    return s.released and most >= MOVED
end

-- Every tick while the stop goes on and the driver is there. me: your ped, which the game can change.
function Acting.tick(me: string, dt: number)
    local s = now
    if s == nil then
        return
    end
    s.time += dt
    if s.me ~= me or Native.vehicle(me) ~= nil then
        over(s, "not possible here")
        return
    elseif you_walk(s) then
        over(s, "cut short, you walked")
        return
    end
    if s.thing ~= nil then
        InHand.tick(s.thing, dt)
    end
    if s.swings and s.open ~= nil and s.step == "plays" and s.time >= SWING_S then
        check_door(s, s.open)
    end
    local step = s.steps[s.at]
    if s.step == "loads" then
        local all = true
        for dict in s.dicts do
            all = all and Clips.here(dict)
        end
        if apart(s.me, s.driver) > FAR_M then
            over(s, "too far away")
        elseif all then
            begin_step(s)
        elseif s.time >= LOAD_S then
            over(s, "did not load")
        end
    elseif s.step == "walks" then
        local there: boolean
        if step.walk == "driver" and s.spot == nil then
            there = apart(s.me, s.driver) <= (step.near or 1) + 0.3
        else
            there = s.spot == nil or at_spot(s)
        end
        if step.walk ~= "driver" and s.spot == nil then
            next_step(s) -- no such door
        elseif there or s.time >= WALK_S then
            if not there then
                Log.info("stop: scene " .. s.name .. ", did not get there")
            end
            stand(s)
        end
    elseif s.step == "stands" then
        if s.time >= (if step.facing ~= nil and step.hands then HANDS_S else STAND_S) then
            play(s)
        end
    elseif s.time >= step.seconds then
        next_step(s)
    elseif s.time >= s.look and s.time < step.seconds - LOOK_S then
        s.look += LOOK_S
        local mine, theirs = s.mine, s.theirs
        local you = mine == nil or Clips.plays(s.me, mine.dict, mine.clip)
        local they = theirs == nil or Clips.plays(s.driver, theirs.dict, theirs.clip)
        if not you or not they then
            over(s, string.format("broke off after %.1f s, you: %s, they: %s", s.time, tostring(you), tostring(they)))
        end
    end
end

return Acting
