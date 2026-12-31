--!strict
-- Acts out a sobriety test or a search: you go to the driver or to their car, and both of you move as the game's own officers
-- and drivers do. The callback tells the stop if the scene finished. An interrupted balance test can be tried again.
--
--   loads -> [ walks -> stands -> plays ] for each step -> over
--
-- Where there is a scene of our own (data/scenes, "own_"), that one is played. When the game does not show it as it was made,
-- the older scene takes over at once, and ours is left out until the game starts again.
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Clips = require("lfr/world/clips")
local Exhibits = require("lfr/stop/exhibits")
local InHand = require("lfr/world/in_hand")
local Native = require("lfr/world/native")
local Steer = require("lfr/world/steer")
local OwnClip = require("lfr/world/own_clip")
local Walking = require("lfr/world/walking")
local Own = require("lfr/data/own_clips")
local Scenes = require("lfr/data/scenes")
local Cuffing = require("lfr/stop/cuffing")
local Hands = require("lfr/stop/hands")

local Acting = {}

type Spot = { x: number, y: number }

local LOAD_S, WALK_S, STAND_S = 3, 5, 0.3
local LOOK_S = 0.5
local NEAR_M = 0.4 -- close enough to a door
local FAR_M = 6 -- from the driver: too far to walk there by itself
local HANDS_S = 2.7 -- until the hands are up
local MOVED = 0.5 -- ignore a resting stick
-- The doors on each side, the first one the car has, and where you stand for it, metres ahead of the middle. In the game on
-- 2026-12-27 door 1 was the left one at the back and door 2 the right one in front, not as in the older games.
type Door = { id: number, y: number }
local LEFT: { Door }, RIGHT: { Door } = { { id = 1, y = -0.7 }, { id = 0, y = 0.2 } }, { { id = 2, y = 0.2 }, { id = 3, y = -0.7 } }
local TRUNK = 5
local OUT_M = 0.35 -- in front of the car
local STUCK_S, STUCK_M = 1, 0.1 -- nobody comes any closer
local BY_CAR_M, FRONT_M, BACK_M = 4, 1, -1.5 -- the driver stands next to the car, and how far along it they may stay
local AT_DOOR_M = 1 -- farther from a door than this, your hands would go through thin air
local CORNER_M = 0.6 -- clear of the car's back corner on the way to the trunk
local ROOM, ROOM_M = { 1.1, 2, 2.9 }, 0.55 -- metres along the path after the first step, and radius to check
local BALANCE_LOOK_S = 0.25
local STEP_M = 0.5 -- the driver first steps this far to where they look
local SLIDE_M = 0.6 -- the last bit to the exact place, while everybody turns
local HEAD, HAND, LEFT_HAND = vise.joaat("SKEL_Head"), vise.joaat("SKEL_R_Hand"), vise.joaat("SKEL_L_Hand")
local LOOK_AT = 0.45 -- of the step: your hand is out then, and the log gets how far it is from their head
local WAY_S = 2
local AGAIN_S = 0.9 -- a clip that ends sooner than this does not work here
local SWING_S, SHUT_RATIO = 0.8, 0.1
-- Our own search of the car was made at a car this wide and long, with the hinge of the front door here, metres from its middle.
local HINGE: Spot, BACK_END_M = { x = 0.92, y = 0.88 }, -2.4
local HINGES = { [0] = vise.joaat("door_dside_f"), [2] = vise.joaat("door_pside_f") }
local TALL_M = 2.3 -- at trucks and buses our hands would go through the door
local OWN_SLIDE_M, OFF_M = 1, 0.1 -- this far to the start of our own clips, and as near as it has to be
local REST_S = 0.3 -- then nobody is moved any more: that would end the clip
local FACING, ABOUT, TRIES = 0.996, 0.992, 3 -- about five degrees, seven on the last attempt
local START_LIMIT_S = 1.1 -- two acknowledged tasks may still start on different frames
local EARLY_S = 4 -- until then the older scene may still take the place of ours

type Slide = { x: number, y: number, z: number, dx: number, dy: number }

type Scene = {
    name: string,
    steps: { Scenes.Step },
    me: string,
    me_model: string,
    driver: string,
    driver_model: string,
    car: string,
    car_model: string,
    outside: boolean, -- the driver stands next to the car
    done: (completed: boolean) -> (),
    at: number,
    step: string,
    time: number,
    look: number,
    dicts: { [number]: boolean }, -- asked for
    spot: Spot?, -- where you go, seen by the car: right and ahead
    via: Spot?, -- past this one
    theirs_at: Spot?, -- and the driver
    door: number?, -- the one you go to
    been: { number }, -- where the two of you were a moment ago
    slide: Slide?,
    measured: boolean,
    told: number, -- when the log heard last where the driver walks
    live: boolean, -- both requested parts have actually begun
    started: boolean, -- any confirmed playback, including a replaced first scene
    visited: boolean, -- at least one door or the trunk has been searched
    began: number, -- your clip, in the time of this step
    short: boolean, -- it ended early and that was logged
    open: number?, -- the door we were asked to move
    opened: boolean, -- confirmed open in this step, even after the clip shuts it
    forced: boolean,
    read_door: number,
    mine: Scenes.Clip?, -- what plays now
    theirs: Scenes.Clip?,
    contents: { string }?,
    exhibits: Exhibits.Group?,
    thing: InHand.Thing?,
    arm: Steer.Arm?, -- steered to their mouth
    released: boolean, -- you let go of the stick since it began
    ours: boolean, -- our own scene
    righted: boolean, -- the thing in your hand was looked at
    moved: Spot?, -- how much further right and ahead than in our scene its place at this car is
    runs: { OwnClip.Run },
    tries: number, -- how often the two of you were put in place for this step
}

local now: Scene? = nil
Acting.spoiled = {} :: { [string]: boolean } -- scenes of our own that did not work
local low, high = buffer.create(16), buffer.create(16)

local function go(s: Scene, step: string)
    s.step, s.time, s.look = step, 0, LOOK_S
end

-- A stop can end because the game reassigned a handle. Even teardown
-- must check each participant separately before changing its tasks.
local function same(h: string, model: string): boolean
    return Native.exists(h) and Native.model(h) == model
end

local function quiet(s: Scene)
    if s.exhibits ~= nil then
        Exhibits.stop(s.exhibits)
        s.exhibits = nil
    end
    if s.mine ~= nil and same(s.me, s.me_model) then
        Clips.stop(s.me, s.mine.dict, s.mine.clip)
    end
    if s.theirs ~= nil and same(s.driver, s.driver_model) then
        Clips.stop(s.driver, s.theirs.dict, s.theirs.clip)
    end
    s.mine, s.theirs, s.runs = nil, nil, {}
    if s.open ~= nil and same(s.car, s.car_model) then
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
    if s.step == "walks" and same(s.me, s.me_model) and not Native.is_dead(s.me) and Native.vehicle(s.me) == nil then
        Native.call("TASK::CLEAR_PED_TASKS", "h,b->", s.me, true)
    end
    quiet(s)
    if s.thing ~= nil then
        InHand.stop(s.thing)
    end
    for dict in s.dicts do
        Clips.drop(dict)
    end
    if s.outside and same(s.driver, s.driver_model) and not Native.is_dead(s.driver) and Native.vehicle(s.driver) == nil then
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", s.driver, -1) -- the animation took the place of that order
    end
end

local function over(s: Scene, why: string, completed: boolean?)
    Log.info("stop: scene " .. s.name .. " " .. why)
    Acting.stop()
    if s.steps[1].hands then
        Hands.down()
    end
    if s.name == "prisoner" and same(s.driver, s.driver_model) and not Native.is_dead(s.driver) then
        Native.call("TASK::_CUFF_PED", "h->", s.driver) -- in the game on 2026-12-27 their arms hung in front afterwards
    end
    s.done(completed == true)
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

local function is_tall(s: Scene): boolean
    return size(s) == nil or buffer.readf32(high, 8) - buffer.readf32(low, 8) > TALL_M
end

local function hands_first(s: Scene)
    if not s.outside then
        return
    elseif s.steps[1].hands then
        Hands.up(s.driver)
    elseif Hands.are_up(s.driver) then
        Hands.drop() -- they need them now
    end
end

local function ask_all(s: Scene): boolean
    for _, step in s.steps do
        if not ask(s, step.you) or not ask(s, step.driver) or not ask(s, step.you_right) then
            return false
        end
    end
    return true
end

-- A missing dictionary may still need the older manual interaction.
-- A played but interrupted search or test never uses this fallback.
local function unavailable(s: Scene, why: string)
    local manual = not s.started and s.at == 1 and s.name ~= "walk_turn" and s.name ~= "one_leg"
        and (s.step == "loads" or (s.step == "plays" and not s.live and (s.name == "eye" or s.name == "eye_signs" or s.name == "breath")))
    over(s, why .. (if manual then ", manual fallback" else ""), manual)
end

-- It cannot go on. Early on the older scene takes the place of ours, later it ends here. again: ours may be tried the next time.
local function fail(s: Scene, why: string, again: boolean?)
    if not s.ours then
        unavailable(s, why)
        return
    end
    Acting.spoiled[s.name] = Acting.spoiled[s.name] or not again
    if s.at > 1 or (s.step == "plays" and s.time > EARLY_S) then
        over(s, "of our own " .. why)
        return
    end
    Log.info("stop: scene " .. s.name .. " of our own " .. why .. ", the older one instead")
    quiet(s)
    if s.thing ~= nil then
        InHand.stop(s.thing)
        s.thing = nil
    end
    s.ours, s.steps, s.at, s.slide = false, Scenes[s.name], 1, nil
    go(s, "loads")
    if ask_all(s) then
        hands_first(s)
    else
        unavailable(s, "is not in this game")
    end
end

-- outside: the driver stands next to the car. done: once, when it is over, at once if there is nothing to see.
function Acting.start(name: string, me: string, driver: string, car: string, car_model: string, outside: boolean, done: (completed: boolean) -> (), contents: { string }?)
    Acting.stop()
    local steps = Scenes[name]
    local animate = Settings.get("check_animation")
    if steps == nil or not animate then
        done(not animate) -- an intentional menu-only test is complete
        return
    end
    local officer = if Native.exists(me) then Native.model(me) else nil
    local partner = if Native.exists(driver) then Native.model(driver) else nil
    if officer == nil or partner == nil or Native.is_dead(me) or Native.is_dead(driver) or Native.vehicle(me) ~= nil
        or (outside and Native.vehicle(driver) ~= nil) or (name ~= "prisoner" and not same(car, car_model)) then
        done(false)
        return
    end
    local s: Scene = { name = name, steps = steps, me = me, me_model = officer, driver = driver, driver_model = partner,
        car = car, car_model = car_model, outside = outside,
        done = done, at = 1, step = "loads", time = 0, look = 0, dicts = {}, spot = nil, via = nil, theirs_at = nil, door = nil,
        been = {}, slide = nil, measured = false, told = 0, live = false, started = false, visited = false, began = 0, short = false,
        open = nil, opened = false, forced = false, read_door = 0, mine = nil, theirs = nil,
        thing = nil, arm = nil, released = false, ours = false, righted = false, moved = nil, runs = {}, tries = 0 }
    if Settings.get("search_props") then s.contents = contents end
    now = s
    local own = Scenes["own_" .. name]
    if own ~= nil and not Acting.spoiled[name] and (if own[1].walk == "driver" then outside else not is_tall(s)) then
        s.ours, s.steps = true, own
        if not ask_all(s) then
            fail(s, "is not in this game")
            return
        end
        Cuffing.put_weapon_away(me)
    elseif not ask_all(s) then
        unavailable(s, "is not in this game")
        return
    end
    hands_first(s)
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

-- A place seen by the car, in the world.
local function in_world(s: Scene, spot: Spot): (number?, number?)
    local ok, x, y = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", s.car, spot.x, spot.y, 0)
    if ok and type(x) == "number" and type(y) == "number" then
        return x, y
    end
    return nil, nil
end

local function ahead_of(entity: string): (number?, number?)
    local ok, x, y = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", entity)
    if not ok or type(x) ~= "number" or type(y) ~= "number" then
        return nil, nil
    end
    local long = math.sqrt(x * x + y * y)
    if long < 0.01 then
        return nil, nil
    end
    return x / long, y / long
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

-- The same for our own scene: where its clip begins at this car. Its front doors only, from where their hinges are.
local function beside_ours(s: Scene, step: Scenes.Step): (Spot?, number?)
    local wide, back = size(s)
    local at = where(s, s.me)
    if wide == nil or back == nil or at == nil then
        return nil, nil
    end
    local side = if at.x < 0 then -1 else 1
    local clip, door = step.you, if side < 0 then 0 else 2
    if step.walk == "trunk" then
        door = TRUNK
        s.moved = { x = 0, y = back - BACK_END_M }
    else
        clip = if side > 0 then step.you_right else clip
        local hinge: Spot = { x = side * wide, y = HINGE.y }
        local ok, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", s.car, HINGES[door])
        if ok and type(bone) == "number" and bone > 0 then
            local there, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", s.car, bone)
            local spot = if there and type(x) == "number" and type(y) == "number" and type(z) == "number" then seen(s, x, y, z) else nil
            if spot ~= nil and spot.x * side > 0.5 and spot.x * side < 1.5 and spot.y > 0 and spot.y < 2.5 then
                hinge = spot
            end
        end
        Log.info(string.format("stop: scene %s, the door's hinge is %.2f m right and %.2f m ahead", s.name, hinge.x, hinge.y))
        s.moved = { x = hinge.x - side * HINGE.x, y = hinge.y - HINGE.y }
    end
    local moved, own = s.moved, if clip ~= nil and clip.own ~= nil then Own[clip.own] else nil
    if moved == nil or own == nil or not has_door(s, door) then
        return nil, nil
    end
    return { x = own.start[1] + moved.x, y = own.start[2] + moved.y }, door
end

local function balance(s: Scene): boolean
    return s.name == "walk_turn" or s.name == "one_leg"
end

-- At the start of the clip also check for walls from the driver's
-- actual position, after the officer has stepped away.
local function clear(s: Scene, spot: Spot, ignore: string, sight: boolean): boolean
    local x, y = in_world(s, spot)
    local _, _, z = Native.position(s.driver)
    if x == nil or y == nil or z == nil then return false end
    local asked, taken = Native.call("MISC::IS_POSITION_OCCUPIED", "v3,f32,b,b,b,b,b,h,b->b",
        x, y, z, ROOM_M, false, true, true, false, false, ignore, false)
    if not asked or taken ~= false then return false end
    if not sight then return true end
    local ok, seen_from = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD", "h,v3,b,b->b", s.driver, x, y, z + 0.8, true, false)
    return ok and seen_from == true
end

local function has_room(s: Scene, from: Spot, way: number, ready: boolean): boolean
    for _, far in ROOM do
        local spot = { x = from.x + way * STEP_M, y = from.y + way * far }
        if not clear(s, spot, if ready then s.driver else s.me, ready) then return false end
    end
    return true
end

-- Both tests need room beside the car. Simply stepping back from the
-- driver can take the officer through a door. Try both directions.
local function places(s: Scene, step: Scenes.Step): (Spot?, Spot?)
    if not balance(s) or not s.outside then return nil, nil end
    local wide = size(s)
    local at, me = where(s, s.driver), where(s, s.me)
    if wide == nil or at == nil or me == nil or math.abs(at.x) > wide + BY_CAR_M then
        return nil, nil
    end
    local side = if at.x < 0 then -1 else 1
    local y = math.clamp(at.y, BACK_M, FRONT_M)
    local away = if me.y > y then -1 else 1
    for _, way in { away, -away } do
        local extra = if step.out ~= nil and way ~= side then STEP_M else 0
        local x = side * (wide + (step.out or 1.1) + extra)
        local theirs, mine = { x = x, y = y }, { x = x, y = y - way * (step.near or 1) }
        if clear(s, mine, s.me, false) and clear(s, theirs, s.driver, false)
            and (step.out == nil or has_room(s, theirs, way, false)) then
            return mine, theirs
        end
    end
    return nil, nil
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
    Walking.to_side(ped, s.car, spot.x, spot.y, 1, WALK_S)
end

local function begin_step(s: Scene)
    local step = s.steps[s.at]
    quiet(s)
    s.spot, s.via, s.theirs_at, s.door, s.been, s.slide, s.tries = nil, nil, nil, nil, {}, nil, 0
    s.opened, s.forced, s.read_door = false, false, 0
    if step.walk == "driver" then
        s.spot, s.theirs_at = places(s, step)
        if balance(s) and s.spot == nil then
            fail(s, "no safe space beside the car")
            return
        end
        local near = step.near or 1
        local far = apart(s.me, s.driver)
        if s.spot == nil and far > near + (if step.exact and s.outside then 0.15 else 0.3) then
            Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", s.me, s.driver, WALK_S * 1000, near, 1)
        elseif s.spot == nil and far < near - 0.3 and s.outside then
            s.spot = back_off(s, near)
        end
    else
        if s.ours then
            s.spot, s.door = beside_ours(s, step)
        else
            s.spot, s.door = beside(s, step.walk)
        end
        local wide, at = size(s), where(s, s.me)
        if step.walk == "trunk" and s.spot ~= nil and wide ~= nil and at ~= nil and at.y > s.spot.y + CORNER_M then
            s.via = { x = (wide + CORNER_M) * (if at.x < 0 then -1 else 1), y = s.spot.y }
        end
    end
    local first = s.via or s.spot
    if first ~= nil then
        walk_to(s, s.me, first)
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
local function slide_by(s: Scene, dx: number, dy: number)
    local x, y, z = Native.position(s.me)
    local far = math.sqrt(dx * dx + dy * dy)
    if x ~= nil and y ~= nil and z ~= nil and far > 0.02 and far <= (if s.ours then OWN_SLIDE_M else SLIDE_M) then
        s.slide = { x = x, y = y, z = z, dx = dx, dy = dy }
    end
end

local function slide_to(s: Scene, near: number)
    local far, dx, dy = apart(s.me, s.driver)
    if s.outside and far > 0.05 and far < math.huge then
        slide_by(s, dx * (far - near) / far, dy * (far - near) / far)
    end
end

local function slide(s: Scene)
    local to = s.slide
    if to ~= nil then
        local t = math.min(1, s.time / STAND_S)
        local part = t * t * (3 - 2 * t)
        Native.place(s.me, to.x + to.dx * part, to.y + to.dy * part, to.z)
        if part >= 1 then
            s.slide = nil
        end
    end
end

local function aim(s: Scene, at: Steer.Aim, dt: number)
    local arm = s.arm or Steer.new()
    s.arm = arm
    Steer.tick(arm, s.me, if s.thing ~= nil then s.thing.made else nil, s.driver, at, dt)
end

local function measure(s: Scene)
    s.measured = true
    local x, y, z = bone_at(s.me, if s.steps[s.at].fingers then LEFT_HAND else HAND)
    local u, v, w = bone_at(s.driver, HEAD)
    if x ~= nil and y ~= nil and z ~= nil and u ~= nil and v ~= nil and w ~= nil then
        Log.info(string.format("stop: scene %s, your hand is %.2f m from their head, %.2f m higher, you stand %.2f m apart", s.name,
            math.sqrt((u - x) ^ 2 + (v - y) ^ 2), z - w, (apart(s.me, s.driver))))
        if s.arm ~= nil and s.arm.off ~= nil then
            Log.info(string.format("stop: scene %s, its end is %.2f m from their mouth, before: %s", s.name, s.arm.off,
                table.concat(s.arm.offs, " ")))
        end
    end
end

-- Next to their car the driver must not walk into it: the log says where they are, seen by the car.
local function tell_way(s: Scene)
    s.told += WAY_S
    local at, wide = where(s, s.driver), size(s)
    if at ~= nil then
        Log.info(string.format("stop: scene %s, %.0f s: the driver is %.2f m right and %.2f m ahead of the car, half as wide as %.2f m",
            s.name, s.time, at.x, at.y, wide or 0))
    end
end

-- Everybody turns the right way; the clips begin a moment later, or the turn does not stick.
local function stand(s: Scene)
    local step = s.steps[s.at]
    Native.call("TASK::CLEAR_PED_TASKS", "h,b->", s.me, true)
    s.tries += 1
    if s.theirs_at ~= nil or (s.ours and s.outside and step.walk == "driver" and step.exact) then
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", s.driver, -1)
    end
    if step.walk == "driver" then
        local _, dx, dy = apart(s.me, s.driver)
        Clips.face(s.me, dx, dy)
        if step.exact then
            slide_to(s, step.near or 1)
        end
        if s.outside and step.facing == "you" then
            Clips.face(s.driver, -dx, -dy)
        elseif s.outside and step.facing == "away" then
            Clips.face(s.driver, dx, dy)
        elseif s.outside and step.facing == "aside" then
            local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", s.car)
            if ok and type(fx) == "number" and type(fy) == "number" then
                local way = if fx * dx + fy * dy >= 0 then 1 else -1 -- not into you
                Clips.face(s.driver, fy * way, -fx * way)
            end
        end
    else
        to_car(s, s.me, step.walk == "trunk")
        local door, spot = s.door, s.spot
        if s.ours and spot ~= nil then
            local x, y = in_world(s, spot)
            local u, v = Native.position(s.me)
            if x ~= nil and y ~= nil and u ~= nil and v ~= nil then
                slide_by(s, x - u, y - v)
            end
        end
        if step.swing ~= nil then
            s.open = door -- in the clip, see swing
        elseif door ~= nil and Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", s.car, door, false, false) then
            s.open = door
        end
    end
    if step.prop ~= nil and s.thing == nil then
        s.thing = InHand.new(step.prop, s.me, step.grip, step.fingers)
    end
    go(s, "stands")
end

-- An accepted opening task can leave the door shut. Give it the normal
-- swing, then make at most one immediate request. Only a later angle
-- can confirm access. The front-door clip closes it before the step ends.
local function check_door(s: Scene, times: { number }?, clock: number)
    local door = s.open
    if door == nil or s.opened or clock < s.read_door then return end
    if times ~= nil and (clock < times[1] or clock >= times[3]) then return end
    s.read_door = clock + 0.12
    local ok, ratio = Native.call("VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO", "h,i32->f32", s.car, door)
    if not ok or type(ratio) ~= "number" then return end
    if ratio >= SHUT_RATIO then
        s.opened = true
    elseif not s.forced and clock >= (if times ~= nil then times[2] else SWING_S) then
        s.forced = true
        Log.info("stop: scene " .. s.name .. ", door stayed shut, requesting immediate open")
        Native.call("VEHICLE::SET_VEHICLE_DOOR_OPEN", "h,i32,b,b->", s.car, door, false, true)
    end
end

-- Our own clips only fit when both stand where they begin, and you look the right way: 15 degrees are 20 cm at your hands.
local function stands_right(s: Scene, step: Scenes.Step): boolean
    local fx, fy = ahead_of(s.me)
    local x: number?, y: number?, far: number? = nil, nil, nil -- the way you should look
    if step.walk == "driver" then
        local m, dx, dy = apart(s.me, s.driver)
        x, y, far = dx, dy, math.abs(m - (step.near or 1))
    elseif s.spot ~= nil then
        local cx, cy = ahead_of(s.car)
        far = off(s, s.me, s.spot)
        if step.walk == "trunk" or cx == nil or cy == nil then
            x, y = cx, cy
        elseif s.spot.x < 0 then
            x, y = cy, -cx
        else
            x, y = -cy, cx
        end
    end
    if fx == nil or fy == nil or x == nil or y == nil or far == nil then
        return false
    end
    local length = math.max(0.01, math.sqrt(x * x + y * y))
    local facing, other = (fx * x + fy * y) / length, 1
    if s.outside and step.walk == "driver" and (step.facing == "you" or step.facing == "away") then
        local dx, dy = ahead_of(s.driver)
        other = if dx ~= nil and dy ~= nil then (dx * x + dy * y) / length else -1
        if dx ~= nil and dy ~= nil and step.facing == "you" then other = -other end
    end
    local right = far <= OFF_M and math.min(facing, other) >= (if s.tries < TRIES then FACING else ABOUT)
    if not right or s.tries > 1 then
        Log.info(string.format("stop: scene %s, try %d: %.2f m off your place, facing %.3f, partner %.3f",
            s.name, s.tries, far, facing, other))
    end
    return right
end

-- Check the result of the walk and turn orders before the game takes
-- over both characters. A short delay is common when a task changes.
local function balance_problem(s: Scene, step: Scenes.Step): string?
    local gap, dx, dy = apart(s.me, s.driver)
    if not at_spot(s) or math.abs(gap - (step.near or 1)) > 0.6 then
        return string.format("bad test positions, %.2f m apart", gap)
    end
    local mine, theirs = where(s, s.me), where(s, s.driver)
    if mine == nil or theirs == nil or not clear(s, mine, s.me, false) or not clear(s, theirs, s.driver, false) then
        return "test positions occupied"
    end
    local fx, fy = ahead_of(s.me)
    local tx, ty = ahead_of(s.driver)
    if fx == nil or fy == nil or tx == nil or ty == nil or (fx * dx + fy * dy) / gap < 0.97 then
        return "officer did not turn"
    end
    if step.out ~= nil then
        local cx, cy = ahead_of(s.car)
        if cx == nil or cy == nil then return "road direction lost" end
        local way = if theirs.y > mine.y then 1 else -1
        if (cy * tx - cx * ty) * way < ABOUT then return "driver did not turn along the car" end
        if not has_room(s, theirs, way, true) then return "walking path blocked" end
    elseif -(tx * dx + ty * dy) / gap < 0.97 then
        return "driver did not face the officer"
    end
    return nil
end

local function play(s: Scene)
    local step = s.steps[s.at]
    local mine, theirs = step.you, if s.outside then step.driver else nil
    if balance(s) then
        local problem = balance_problem(s, step)
        if problem ~= nil then
            if s.tries < TRIES then
                stand(s)
            else
                fail(s, problem)
            end
            return
        end
    end
    if s.ours then
        if s.door == 2 and step.you_right ~= nil then
            mine = step.you_right
        end
        if not stands_right(s, step) then
            if s.tries < TRIES then
                stand(s)
                return
            end
            fail(s, "cannot begin, you do not stand right", true)
            return
        end
        s.runs = {}
        for i, clip in { mine or false, theirs or false } :: { any } do
            local run = if clip and clip.own ~= nil then OwnClip.begin(clip.own, if i == 1 then s.me else s.driver) else nil
            if run ~= nil then
                table.insert(s.runs, run)
            end
        end
    end
    go(s, "plays")
    s.live = false
    if s.contents ~= nil and s.door ~= nil and s.open ~= nil then
        local wide, back = size(s)
        if wide ~= nil and back ~= nil then
            s.exhibits = Exhibits.begin(s.contents, s.me, s.car, s.car_model, s.door, wide, back,
                if s.ours then s.moved else nil, buffer.readf32(low, 8),
                if s.door == TRUNK then not s.visited else not has_door(s, TRUNK))
        end
    end
    s.began, s.short, s.measured, s.told, s.arm = 0, false, false, 0, nil
    if mine ~= nil then
        s.mine = mine
        if not Clips.play(s.me, mine.dict, mine.clip, step.seconds, mine.from) then
            fail(s, "officer clip refused", true)
            return
        end
    end
    if theirs ~= nil then
        s.theirs = theirs
        if not Clips.play(s.driver, theirs.dict, theirs.clip, step.seconds, theirs.from) then
            fail(s, "driver clip refused", true)
            return
        end
    end
end

-- The door goes with your hand: 0 is shut.
local function swing(s: Scene, times: { number }, t: number)
    local door = s.open
    if door == nil or t < times[1] then
        return
    end
    local function part(from: number, to: number): number
        local p = math.clamp((t - from) / (to - from), 0, 1)
        return p * p * (3 - 2 * p)
    end
    if t >= times[4] then
        s.open = nil
        Native.call("VEHICLE::SET_VEHICLE_DOOR_SHUT", "h,i32,b->", s.car, door, false)
    elseif t < times[2] or t >= times[3] then
        Native.call("VEHICLE::SET_VEHICLE_DOOR_CONTROL", "h,i32,i32,f32->", s.car, door, 1, part(times[1], times[2]) - part(times[3], times[4]))
    end
end

local function next_step(s: Scene)
    if s.step == "plays" and s.live and s.opened then s.visited = true end
    s.at += 1
    if s.steps[s.at] == nil then
        if s.name == "vehicle" and not s.visited then
            over(s, "no accessible door")
            return
        end
        over(s, "played to the end", true)
    else
        begin_step(s)
    end
end

-- Walking away always wins. What you held already when it began does not count. Your controls are off meanwhile, so the keys and
-- the stick are asked as well.
local function you_walk(s: Scene): boolean
    local most = Cuffing.move_input()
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
    if s.me ~= me or not same(s.me, s.me_model) or not same(s.driver, s.driver_model)
        or Native.is_dead(me) or Native.is_dead(s.driver) or Native.vehicle(me) ~= nil
        or (s.outside and Native.vehicle(s.driver) ~= nil) or (s.name ~= "prisoner" and not same(s.car, s.car_model)) then
        over(s, "not possible here")
        return
    elseif you_walk(s) then
        over(s, "cut short, you walked")
        return
    end
    if s.step == "stands" or s.step == "plays" then
        -- A stick that was not quite still turned you by 10 to 17 degrees in the game on 2026-12-31, and your hands with you.
        Cuffing.hold_controls()
    end
    if s.thing ~= nil then
        InHand.tick(s.thing, dt)
    end
    local step = s.steps[s.at]
    if s.ours and (s.step == "plays" or s.step == "stands") then
        Native.call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", s.me, if step.walk == "driver" then s.driver else s.car, true)
    end
    -- No handoff, test result, exhibit or door motion on the strength of a
    -- task request alone. Wait briefly for the actual participants.
    if s.step == "plays" and not s.live then
        local mine, theirs = s.mine, s.theirs
        local you = mine == nil or Clips.plays(s.me, mine.dict, mine.clip)
        local they = theirs == nil or Clips.plays(s.driver, theirs.dict, theirs.clip)
        if not you or not they then
            if s.time >= START_LIMIT_S then
                fail(s, string.format("did not start, officer=%s partner=%s", tostring(you), tostring(they)), true)
            end
            return
        end
        if s.time > 0.25 then
            Log.info(string.format("stop: scene %s playing after %.2f s", s.name, s.time))
        end
        s.time, s.live, s.started = math.min(dt, 0.1), true, true
    end
    -- Check both actors through the last half second, allowing the
    -- natural blend out. Distance logging must not suppress this poll.
    if balance(s) and s.step == "plays" and s.time >= s.look and s.look < step.seconds - LOOK_S then
        s.look = s.time + BALANCE_LOOK_S
        local mine, theirs = s.mine, s.theirs
        local you = mine ~= nil and Clips.plays(s.me, mine.dict, mine.clip)
        local they = theirs ~= nil and Clips.plays(s.driver, theirs.dict, theirs.clip)
        if not you or not they then
            fail(s, string.format("interrupted after %.1f s, officer=%s partner=%s", s.time, tostring(you), tostring(they)))
            return
        end
    end
    local clock = s.time
    if s.ours and s.step == "plays" then
        for _, run in s.runs do
            local when = OwnClip.clock(run, s.time)
            if run.ped == s.me then clock = when end
            if when < step.seconds and not OwnClip.tick(run, when) then
                fail(s, "does not look as it was made")
                return
            end
        end
    end
    if s.step == "plays" then
        if step.swing ~= nil then swing(s, step.swing, clock) end
        check_door(s, step.swing, clock)
        if s.opened and s.exhibits ~= nil then
            Exhibits.tick(s.exhibits, dt, clock / step.seconds)
        end
    end
    local thing = s.thing
    if step.upright ~= nil and thing ~= nil and not s.righted and s.step == "plays" and clock >= step.upright then
        local up = InHand.up(thing)
        if up ~= nil then
            s.righted = true
            Log.info(string.format("stop: scene %s, the thing in your hand points %.2f up", s.name, up))
            if up < 0 then
                InHand.turn_over(thing)
            end
        end
    end
    local mouth = step.mouth
    if mouth ~= nil and s.step == "plays" and s.outside and s.time >= mouth.from and s.time < mouth.to then
        aim(s, mouth.aim, dt)
    end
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
            fail(s, "did not load", true)
        end
    elseif s.step == "walks" then
        local there: boolean
        if step.walk == "driver" and s.spot == nil then
            there = apart(s.me, s.driver) <= (step.near or 1) + (if step.exact and s.outside then 0.15 else 0.3)
        else
            there = s.spot == nil or at_spot(s)
        end
        if s.via ~= nil and s.spot ~= nil and off(s, s.me, s.via) <= NEAR_M then
            s.via, s.time, s.been, s.look = nil, 0, {}, STUCK_S
            walk_to(s, s.me, s.spot)
        elseif step.walk ~= "driver" and s.spot == nil then
            if s.ours and step.walk == "door" and beside(s, "door") ~= nil then
                fail(s, "using another door", true)
            else
                next_step(s) -- no such door
            end
        elseif there or s.time >= WALK_S or stuck(s) then
            if not there then
                Log.info(string.format("stop: scene %s, did not get there after %.1f s, %.1f m from the driver", s.name, s.time,
                    (apart(s.me, s.driver))))
                if balance(s) or (step.walk == "driver" and apart(s.me, s.driver) > (step.near or 1) + SLIDE_M) then
                    over(s, "could not reach the test positions")
                    return
                end
                if step.walk ~= "driver" and s.spot ~= nil and off(s, s.me, s.spot) > AT_DOOR_M then
                    over(s, "could not reach the car")
                    return
                end
            end
            stand(s)
        end
    elseif s.step == "stands" then
        slide(s)
        if s.time >= (if step.facing ~= nil and step.hands then HANDS_S elseif s.ours then STAND_S + REST_S else STAND_S) then
            play(s)
        end
    elseif clock >= step.seconds or s.time >= step.seconds + 0.6 then
        next_step(s)
    elseif step.out ~= nil and s.outside and s.time >= s.told then
        tell_way(s)
    elseif step.exact and not s.measured and clock >= step.seconds * LOOK_AT then
        measure(s)
    elseif not balance(s) and s.time >= s.look and s.time < step.seconds - LOOK_S then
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
        if not you or not they then
            fail(s, string.format("broke off after %.1f s, you: %s, they: %s", s.time, tostring(you), tostring(they)), true)
        end
    end
end

return Acting
