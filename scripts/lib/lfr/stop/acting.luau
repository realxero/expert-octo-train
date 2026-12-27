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
-- The doors on each side, the first one the car has, and where you stand for it, metres ahead of the middle. In the game on
-- 2026-12-27 door 1 was the left one at the back and door 2 the right one in front, not as in the older games.
type Door = { id: number, y: number }
local LEFT: { Door }, RIGHT: { Door } = { { id = 1, y = -0.7 }, { id = 0, y = 0.2 } }, { { id = 2, y = 0.2 }, { id = 3, y = -0.7 } }
local TRUNK = 5
local OUT_M = 0.35 -- in front of the car
local STUCK_S, STUCK_M = 1, 0.1 -- nobody comes any closer
local BY_CAR_M, FRONT_M, BACK_M = 4, 1, -1.5 -- the driver stands next to the car, and how far along it they may stay
local AT_CAR_M = 0.6 -- close enough to lean on it
local SLIDE_M = 0.6 -- the last bit to the exact place, while everybody turns
local HEAD, HAND, LEFT_HAND = vise.joaat("SKEL_Head"), vise.joaat("SKEL_R_Hand"), vise.joaat("SKEL_L_Hand")
local AT_WINDOW_M, FACE_M = 0.25, 0.2 -- in front of the car, and ahead of the driver's head: there their mouth is
local HIGH_M = 0.9 -- a head this far above your middle: a truck, nobody reaches that from the road
local LOOK_AT = 0.45 -- of the step: your hand is out then, and the log gets how far it is from their head
local AGAIN_S = 0.9 -- a clip that ends sooner than this does not work here
local SWING_S, SHUT_RATIO = 0.8, 0.1

type Spot = { x: number, y: number }

type Slide = { x: number, y: number, z: number, dx: number, dy: number }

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
    spot: Spot?, -- where you go, seen by the car: right and ahead
    theirs_at: Spot?, -- and the driver
    door: number?, -- the one you go to
    been: { number }, -- where the two of you were a moment ago
    window: boolean, -- you stand at the window of the driver, who sits
    slide: Slide?,
    measured: boolean,
    began: number, -- your clip, in the time of this step
    short: boolean, -- it ended early and that was logged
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
    if s.name == "prisoner" then
        Native.call("TASK::_CUFF_PED", "h->", s.driver) -- in the game on 2026-12-27 their arms hung in front afterwards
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

-- The scene that needs less, when this one does not work here. False when there is none.
local function instead(s: Scene, why: string): boolean
    local other = s.steps[1].other
    if other == nil then
        return false
    end
    Log.info("stop: scene " .. s.name .. " " .. why .. ", " .. other .. " instead")
    Acting.start(other, s.me, s.driver, s.car, s.car_model, s.outside, s.done)
    return true
end

-- outside: the driver stands next to the car. done: once, when it is over, at once if there is nothing to see.
function Acting.start(name: string, me: string, driver: string, car: string, car_model: string, outside: boolean, done: () -> ())
    Acting.stop()
    if name == "person" then
        local ok, male = Native.call("PED::IS_PED_MALE", "h->b", driver)
        name = if ok and male == false then "person_woman" else name
    end
    local steps = Scenes[name]
    local window = if steps ~= nil and not outside then steps[1].window else nil
    if window ~= nil then
        name, steps = window, Scenes[window]
    end
    if steps == nil or not Settings.get("check_animation") or Native.vehicle(me) ~= nil then
        done()
        return
    end
    local s: Scene = { name = name, steps = steps, me = me, driver = driver, car = car, car_model = car_model, outside = outside,
        done = done, at = 1, step = "loads", time = 0, look = 0, dicts = {}, spot = nil, theirs_at = nil, door = nil, been = {},
        window = false, slide = nil, measured = false, began = 0, short = false, open = nil, mine = nil, theirs = nil,
        thing = nil, released = false, swings = false }
    now = s
    for _, step in steps do
        if not ask(s, step.you) or not ask(s, step.driver) then
            if not instead(s, "is not in this game") then
                over(s, "is not in this game")
            end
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

-- A place, or where somebody is, seen by the car: right and ahead.
local function seen(s: Scene, x: number, y: number, z: number): Spot?
    local ok, a, b = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", s.car, x, y, z)
    return if ok and type(a) == "number" and type(b) == "number" then { x = a, y = b } else nil
end

local function where(s: Scene, ped: string): Spot?
    local x, y, z = Native.position(ped)
    return if x ~= nil and y ~= nil and z ~= nil then seen(s, x, y, z) else nil
end

local function off(s: Scene, ped: string, spot: Spot): number
    local at = where(s, ped)
    return if at ~= nil then math.sqrt((at.x - spot.x) ^ 2 + (at.y - spot.y) ^ 2) else math.huge
end

local function bone_at(ped: string, name: number): (number?, number?, number?)
    local ok, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", ped, name)
    if ok and type(bone) == "number" and bone > 0 then
        local at, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", ped, bone)
        if at and type(x) == "number" and type(y) == "number" and type(z) == "number" then
            return x, y, z
        end
    end
    return nil, nil, nil
end

-- Half the width of their car, and its back end.
local function size(s: Scene): (number?, number?)
    buffer.fill(low, 0, 0)
    buffer.fill(high, 0, 0)
    if not Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", s.car_model, low, high) then
        return nil, nil
    end
    local wide, back = buffer.readf32(high, 0), buffer.readf32(low, 4)
    return if wide > 0 then wide else nil, if back < 0 then back else nil
end

local function has_door(s: Scene, door: number): boolean
    local ok, there = Native.call("VEHICLE::_DOES_VEHICLE_HAVE_DOOR", "h,i32->b", s.car, door)
    return ok and there == true
end

-- Where to stand for a door of their car, on the side you are on: there may be a wall on the other one. And which door.
local function beside(s: Scene, walk: string): (Spot?, number?)
    local wide, back = size(s)
    if walk == "trunk" then
        if back ~= nil and has_door(s, TRUNK) then
            return { x = 0, y = back - OUT_M }, TRUNK
        end
        return nil, nil
    end
    local at = where(s, s.me)
    if wide == nil or at == nil then
        return nil, nil
    end
    local doors: { Door } = if at.x < 0 then LEFT else RIGHT
    for _, door in doors do
        if has_door(s, door.id) then
            return { x = (wide + OUT_M) * (if at.x < 0 then -1 else 1), y = door.y }, door.id
        end
    end
    return nil, nil
end

-- Where the two of you go when the driver needs room, or the car to lean on. nil: from where you stand.
local function places(s: Scene, step: Scenes.Step): (Spot?, Spot?)
    local out, near = step.out, step.near or 1
    local wide = size(s)
    local at, me = where(s, s.driver), where(s, s.me)
    if out == nil or not s.outside or wide == nil or at == nil or me == nil or math.abs(at.x) > wide + BY_CAR_M then
        return nil, nil
    end
    local side = if at.x < 0 then -1 else 1
    local theirs: Spot = { x = side * (wide + out), y = math.clamp(at.y, BACK_M, FRONT_M) }
    if step.facing == "car" then
        return { x = theirs.x + side * near, y = theirs.y }, theirs
    end
    return { x = theirs.x, y = theirs.y + (if me.y > theirs.y then near else -near) }, theirs
end

-- Right at the window, so that what you hold out is in front of their face. nil: from where you stand.
local function at_window(s: Scene): Spot?
    local x, y, z = bone_at(s.driver, HEAD)
    local _, _, high = Native.position(s.me)
    local wide, at = size(s), where(s, s.me)
    if x == nil or y == nil or z == nil or high == nil or wide == nil or at == nil or z - high > HIGH_M then
        return nil
    end
    local head = seen(s, x, y, z)
    if head == nil or head.x * at.x <= 0 then
        return nil -- you are on the other side
    end
    return { x = (wide + AT_WINDOW_M) * (if at.x < 0 then -1 else 1), y = head.y + FACE_M }
end

local function at_spot(s: Scene): boolean
    return s.spot ~= nil and off(s, s.me, s.spot) <= NEAR_M and (s.theirs_at == nil or off(s, s.driver, s.theirs_at) <= NEAR_M)
end

-- True when neither of you has moved for a while: something is in the way.
local function stuck(s: Scene): boolean
    if s.time < s.look then
        return false
    end
    s.look = s.time + STUCK_S
    local x, y = Native.position(s.me)
    local u, v = Native.position(s.driver)
    local now_at = { x or 0, y or 0, u or 0, v or 0 }
    local moved = #s.been == 0
    for i, was in s.been do
        moved = moved or math.abs(now_at[i] - was) > STUCK_M
    end
    s.been = now_at
    return not moved
end

-- Where to step back to when the driver stands closer than the scene needs, as they do when they just got out next to you:
-- seen by the car, straight away from them.
local function back_off(s: Scene, near: number): Spot?
    local x, y, z = Native.position(s.me)
    local u, v = Native.position(s.driver)
    if x == nil or z == nil or u == nil or v == nil then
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
    return seen(s, u - dx / far * near, v - dy / far * near, z)
end

local function walk_to(s: Scene, ped: string, spot: Spot)
    Native.call("TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY", "h,h,v3,f32,i32,f32,b,b,b,b,b->",
        ped, s.car, spot.x, spot.y, 0, 1, WALK_S * 1000, 0.25, false, true, false, false, false)
end

local function begin_step(s: Scene)
    local step = s.steps[s.at]
    quiet(s)
    s.spot, s.theirs_at, s.door, s.been, s.window, s.slide = nil, nil, nil, {}, false, nil
    if step.walk == "driver" then
        s.spot, s.theirs_at = places(s, step)
        if step.facing == "car" and s.theirs_at == nil and instead(s, "is too far from the car") then
            return
        end
        local near = step.near or 1
        local far = apart(s.me, s.driver)
        if step.exact and not s.outside then
            s.spot = at_window(s)
            s.window = s.spot ~= nil
        end
        if s.spot == nil and far > near + (if step.exact and s.outside then 0.15 else 0.3) then
            Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", s.me, s.driver, WALK_S * 1000, near, 1)
        elseif s.spot == nil and far < near - 0.3 and s.outside then
            s.spot = back_off(s, near)
        end
    else
        s.spot, s.door = beside(s, step.walk)
    end
    if s.spot ~= nil then
        walk_to(s, s.me, s.spot)
    end
    if s.theirs_at ~= nil then
        walk_to(s, s.driver, s.theirs_at)
    end
    go(s, "walks")
    s.look = STUCK_S
end

-- Turns somebody to the side of the car they are on, or from behind it to the trunk.
local function to_car(s: Scene, ped: string, trunk: boolean?)
    local ok, x, y = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", s.car)
    local at = where(s, ped)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or at == nil then
        return
    elseif trunk then
        Clips.face(ped, x, y)
    elseif at.x < 0 then
        Clips.face(ped, y, -x)
    else
        Clips.face(ped, -y, x)
    end
end

-- From where the walk ended to the exact place. The walk is right to about 0.3 m only, too much for a hand at a mouth.
local function slide_to(s: Scene, near: number)
    local x, y, z = Native.position(s.me)
    local u, v = Native.position(s.driver)
    if x == nil or y == nil or z == nil or u == nil or v == nil then
        return
    end
    local dx, dy = 0, 0
    if s.window and s.spot ~= nil then
        local ok, a, b = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", s.car, s.spot.x, s.spot.y, 0)
        if ok and type(a) == "number" and type(b) == "number" then
            dx, dy = a - x, b - y
        end
    elseif s.outside then
        local far = math.sqrt((u - x) ^ 2 + (v - y) ^ 2)
        if far > 0.05 then
            dx, dy = (u - x) * (far - near) / far, (v - y) * (far - near) / far
        end
    end
    local far = math.sqrt(dx * dx + dy * dy)
    if far > 0.02 and far <= SLIDE_M then
        s.slide = { x = x, y = y, z = z, dx = dx, dy = dy }
    end
end

local function slide(s: Scene)
    local to = s.slide
    if to ~= nil then
        local part = math.min(1, s.time / STAND_S)
        Native.place(s.me, to.x + to.dx * part, to.y + to.dy * part, to.z)
    end
end

local function measure(s: Scene)
    s.measured = true
    local x, y, z = bone_at(s.me, if s.steps[s.at].fingers then LEFT_HAND else HAND)
    local u, v, w = bone_at(s.driver, HEAD)
    if x ~= nil and y ~= nil and z ~= nil and u ~= nil and v ~= nil and w ~= nil then
        Log.info(string.format("stop: scene %s, your hand is %.2f m from their head, %.2f m higher, you stand %.2f m apart", s.name,
            math.sqrt((u - x) ^ 2 + (v - y) ^ 2), z - w, (apart(s.me, s.driver))))
    end
end

-- Everybody turns the right way; the clips begin a moment later, or the turn does not stick.
local function stand(s: Scene)
    local step = s.steps[s.at]
    Native.call("TASK::CLEAR_PED_TASKS", "h,b->", s.me, true)
    if s.theirs_at ~= nil then
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", s.driver, -1)
    end
    if step.walk == "driver" then
        local _, dx, dy = apart(s.me, s.driver)
        if s.window then
            to_car(s, s.me)
        else
            Clips.face(s.me, dx, dy)
        end
        if step.exact then
            slide_to(s, step.near or 1)
        end
        if s.outside and step.facing == "you" then
            Clips.face(s.driver, -dx, -dy)
        elseif s.outside and step.facing == "away" then
            Clips.face(s.driver, dx, dy)
        elseif s.outside and step.facing == "car" then
            to_car(s, s.driver)
            to_car(s, s.me)
        elseif s.outside and step.facing == "along" then
            local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", s.car)
            if ok and type(fx) == "number" and type(fy) == "number" then
                local way = if fx * dx + fy * dy >= 0 then 1 else -1 -- not into you
                Clips.face(s.driver, fx * way, fy * way)
            end
        end
    else
        to_car(s, s.me, step.walk == "trunk")
        local door = s.door
        if door ~= nil and Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", s.car, door, false, false) then
            s.open, s.swings = door, true
        end
    end
    if step.prop ~= nil then
        s.thing = InHand.new(step.prop, s.me, step.grip, step.fingers)
    end
    go(s, "stands")
end

local function play(s: Scene)
    local step = s.steps[s.at]
    go(s, "plays")
    s.began, s.short, s.measured = 0, false, false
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
        elseif s.time >= LOAD_S and not instead(s, "did not load") then
            over(s, "did not load")
        end
    elseif s.step == "walks" then
        local there: boolean
        if step.walk == "driver" and s.spot == nil then
            there = apart(s.me, s.driver) <= (step.near or 1) + (if step.exact and s.outside then 0.15 else 0.3)
        else
            there = s.spot == nil or at_spot(s)
        end
        if step.walk ~= "driver" and s.spot == nil then
            next_step(s) -- no such door
        elseif there or s.time >= WALK_S or stuck(s) then
            if not there then
                Log.info(string.format("stop: scene %s, did not get there after %.1f s, %.1f m from the driver", s.name, s.time,
                    (apart(s.me, s.driver))))
                if step.facing == "car" and s.theirs_at ~= nil and off(s, s.driver, s.theirs_at) > AT_CAR_M
                    and instead(s, "is too far from the car") then
                    return
                end
            end
            stand(s)
        end
    elseif s.step == "stands" then
        slide(s)
        if s.time >= (if step.facing ~= nil and step.hands then HANDS_S else STAND_S) then
            play(s)
        end
    elseif s.time >= step.seconds then
        next_step(s)
    elseif step.exact and not s.measured and s.time >= step.seconds * LOOK_AT then
        measure(s)
    elseif s.time >= s.look and s.time < step.seconds - LOOK_S then
        s.look += LOOK_S
        local mine, theirs = s.mine, s.theirs
        local you = mine == nil or Clips.plays(s.me, mine.dict, mine.clip)
        local they = theirs == nil or Clips.plays(s.driver, theirs.dict, theirs.clip)
        if not you and mine ~= nil and step.again and s.time - s.began >= AGAIN_S then
            if not s.short then
                Log.info(string.format("stop: scene %s, your clip ended after %.1f s, once more", s.name, s.time - s.began))
            end
            s.short, s.began, you = true, s.time, true
            Clips.play(s.me, mine.dict, mine.clip, step.seconds - s.time, mine.from)
        end
        if (not you or not they) and not (s.at == 1 and s.time < AGAIN_S and instead(s, "did not play")) then
            over(s, string.format("broke off after %.1f s, you: %s, they: %s", s.time, tostring(you), tostring(they)))
        end
    end
end

return Acting
