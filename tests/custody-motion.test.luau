--!nonstrict
-- A delayed or one-sided start, bad alignment, a lost seat and a walk-away
-- are all different from a game which accepts every request immediately.
local T = require("vise_test")
local Settings = require("lfr/core/settings")
local State = require("lfr/core/state")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")
local Driving = require("lfr/stop/driving")
local CarDoor = require("lfr/stop/car_door")
local Cuffing = require("lfr/stop/cuffing")
local Custody = require("lfr/stop/custody")
local Acting = require("lfr/stop/acting")
local Places = require("lfr/duty/places")
local Pickup = require("lfr/services/pickup")

local ME, PED, CAR, OTHER = T.handle(1), T.handle(2), T.handle(3), T.handle(4)
local world, bodies, calls = {}, {}, {}
local function reset()
    table.clear(calls)
    world = { loaded = true, held = 0, ready = true, stick = 0 }
    bodies = {
        [ME] = { x = -1.8, y = -0.8, z = 0, fx = 0, fy = 1, model = "officer", speed = 0 },
        [PED] = { x = -1.1, y = -1.3, z = 0, fx = 0, fy = 1, model = "driver", speed = 0 },
        [CAR] = { x = 0, y = 0, z = 0, fx = 0, fy = 1, model = "unit", speed = 0 },
    }
    Settings.set("arrest_animation", true)
    State.now.player.ped = ME
    State.now.kit.car, State.now.lights.car = nil, nil
end

local function count(name) return calls[name] or 0 end
local function note(name) calls[name] = count(name) + 1 end
Native.exists = function(h) return bodies[h] ~= nil end
Native.model = function(h) return bodies[h] and bodies[h].model end
Native.is_dead = function(h) return bodies[h].dead == true end
Native.driver = function() return nil end
Native.vehicle = function(h) return bodies[h].inside end
Native.in_seat = function(car, seat) return if car == CAR and seat == 1 then world.occupant else nil end
Native.position = function(h) local o = bodies[h]; return o.x, o.y, o.z end
Walking.to_side = function(h, _, x, y)
    note("walk to car")
    if world.walk_refused == h then return false end
    bodies[h].x, bodies[h].y = x, y
    return true
end
Walking.to = function(h, x, y, z, speed, seconds)
    T.equal(h, PED); T.truthy(speed <= 1.8 and seconds <= 1)
    note("escort step")
    world.goal = { x, y, z }
    return true
end
Places.nearest = function() return nil, math.huge end
Pickup.bind = function() end
Pickup.advance = function() return world.pickup end

Native.call = function(name, sig, ...)
    note(name)
    if world.refuse == name then return false end
    local a = { ... }
    local b = bodies[a[1]]
    if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, b.fx, b.fy, 0
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, b.speed
    elseif name == "PED::IS_PED_RAGDOLL" then return true, b.fallen == true
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS" or name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then
        return true, a[2], a[3], a[4]
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then return true, if a[2] == vise.joaat("seat_dside_r") then 8 else -1
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then return true, -0.4, -0.7, 0.5
    elseif name == "ENTITY::SET_ENTITY_COORDS_NO_OFFSET" then
        T.equal(b.clip, nil, "never move either actor while a full-body clip is running")
        b.x, b.y, b.z = a[2], a[3], a[4]
    elseif name == "ENTITY::SET_ENTITY_HEADING" then
        if not b.stiff then b.fx, b.fy = -math.sin(a[2]), math.cos(a[2]) end
    elseif name == "MISC::GET_HEADING_FROM_VECTOR_2D" then return true, math.atan2(-a[1], a[2])
    elseif name == "MISC::GET_MODEL_DIMENSIONS" then
        buffer.writef32(a[2], 4, -2.4); buffer.writef32(a[3], 0, 0.95)
    elseif name == "MISC::IS_POSITION_OCCUPIED" then
        return true, world.busy == true or (world.traffic == true and math.abs(a[2]) > 2.5)
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD" or name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return true, not world.wall
    elseif name == "PAD::GET_CONTROL_NORMAL" then return true, world.stick
    elseif name == "WEAPON::IS_PED_ARMED" then return true, world.armed == true
    elseif name == "STREAMING::DOES_ANIM_DICT_EXIST" then return true, not world.missing
    elseif name == "STREAMING::HAS_ANIM_DICT_LOADED" then return true, world.loaded
    elseif name == "STREAMING::REQUEST_ANIM_DICT" then
        if world.refused == a[1] then return false end
        world.held += 1
    elseif name == "STREAMING::REMOVE_ANIM_DICT" then world.held -= 1
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then
        local clip = buffer.readu32(a[2], 0x0C)
        if buffer.readu32(a[2], 0x38) == 49 then b.arm = clip else b.clip = clip end
    elseif name == "TASK::STOP_ANIM_TASK" then
        if b.arm == a[3] then b.arm = nil end
        if b.clip == a[3] then b.clip = nil end
    elseif name == "TASK::CLEAR_PED_TASKS" then
        T.equal(sig, "h,b->"); T.equal(#a, 2)
    elseif name == "ENTITY::IS_ENTITY_PLAYING_ANIM" then
        if b.delay ~= nil and b.delay > 0 then
            b.delay -= 1
            return true, false
        end
        return true, world.ready and not b.delayed and (b.clip == a[3] or b.arm == a[3])
    elseif name == "VEHICLE::_DOES_VEHICLE_HAVE_DOOR" then return true, true
    elseif name == "VEHICLE::IS_VEHICLE_SEAT_FREE" then return true, world.occupant == nil
    elseif name == "VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO" then return true, world.ratio or 0
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_CONTROL" then world.ratio = a[4]
    elseif name == "PED::SET_PED_INTO_VEHICLE" then
        T.equal(world.occupant, nil)
        world.occupant, b.inside = a[1], a[2]
    end
    return true, nil
end

local function run(steps, fn)
    for i = 1, steps do
        if i % 8 == 0 then T.wait(0) end
        local result = fn(0.1)
        if result then return result end
    end
    return nil
end

local function custody()
    local c = Custody.begin(Driving.on_foot(PED), "Prisoner", { "test" })
    c.cuffed, c.step = true, "follows"
    Cuffing.load_arms()
    return c
end

local function begin_door()
    return CarDoor.begin(ME, PED, CAR, 1, 1, { x = -1.8, y = -1.3 })
end

local function door(d, n)
    return run(n, function(dt)
        local result = CarDoor.tick(d, ME, dt)
        if result == "off" or result == "ready" then return result end
    end)
end

T.test("the cuffing clock waits for both actors, then measures the full contact", function()
    reset()
    local p = Cuffing.new(PED)
    T.truthy(Cuffing.start(p, ME))
    local function tick(dt) return Cuffing.tick(p, ME, dt) end
    world.ready = false
    T.equal(run(14, tick), nil)
    T.equal(p.step, "plays")
    world.ready = true
    T.equal(run(25, tick), nil)
    T.truthy(run(5, tick))
    T.equal(bodies[ME].clip, nil); T.equal(bodies[PED].clip, nil); T.equal(world.held, 0)
end)

T.test("a one-sided start stops both clips and a departing prisoner cannot be snapped back", function()
    reset()
    local p = Cuffing.new(PED)
    bodies[PED].delayed = true
    T.truthy(Cuffing.start(p, ME))
    T.truthy(run(15, function(dt) return Cuffing.tick(p, ME, dt) end))
    T.equal(bodies[ME].clip, nil); T.equal(bodies[PED].clip, nil); T.equal(world.held, 0)
    reset()
    p = Cuffing.new(PED)
    Cuffing.start(p, ME)
    bodies[PED].x += 8
    T.truthy(run(10, function(dt) return Cuffing.tick(p, ME, dt) end))
    T.truthy(p.cancelled)
    T.equal(count("ENTITY::SET_ENTITY_COORDS_NO_OFFSET"), 0)
    T.equal(world.held, 0)
end)

T.test("a held key or light stick drift cannot break the scene, deliberate movement before contact can", function()
    reset()
    local c = Custody.begin(Driving.on_foot(PED), "Prisoner", { "test" })
    c.step, c.pair = "cuffing", Cuffing.new(PED)
    Cuffing.start(c.pair, ME)
    local function tick(dt) return Custody.tick(c, ME, 1, dt) end
    world.stick = 1; run(3, tick)
    world.stick = 0.3; run(2, tick)
    T.equal(c.step, "cuffing")
    world.stick = 1; run(2, tick)
    T.equal(c.step, "out")
    T.equal(c.cuffed, false)
    T.equal(count("ENTITY::SET_ENTITY_COORDS_NO_OFFSET"), 0)
    Custody.cancel(c)
    T.equal(world.held, 0)
end)

T.test("the seat scene tolerates late dictionary streaming and retries the angle before playing", function()
    reset()
    world.loaded = false
    local d = begin_door()
    door(d, 9)
    T.equal(bodies[ME].clip, nil)
    world.loaded = true
    bodies[PED].stiff = true
    door(d, 2)
    T.equal(bodies[ME].clip, nil)
    bodies[PED].stiff = false
    door(d, 3)
    T.truthy(bodies[ME].clip and bodies[PED].clip)
    local moves = count("ENTITY::SET_ENTITY_COORDS_NO_OFFSET")
    T.truthy(moves >= 4 and moves <= 6)
    door(d, 15)
    T.equal(count("ENTITY::SET_ENTITY_COORDS_NO_OFFSET"), moves)
    CarDoor.stop(d)
    T.equal(bodies[ME].clip, nil); T.equal(bodies[PED].clip, nil)
end)

T.test("a persistently wrong turn falls back to the plain door sequence with no misplaced pair", function()
    reset()
    bodies[ME].stiff = true
    local d = begin_door()
    T.equal(door(d, 35), "ready")
    T.equal(count("ENTITY::SET_ENTITY_COORDS_NO_OFFSET"), 6)
    T.equal(bodies[ME].clip, nil); T.equal(bodies[PED].clip, nil)
    T.truthy(count("TASK::CLEAR_PED_TASKS") > 0)
    CarDoor.stop(d)
end)

T.test("the door waits for a delayed pair and never forces a prisoner into a seat taken meanwhile", function()
    reset()
    world.ready = false
    local d = begin_door()
    door(d, 15)
    T.equal(world.ratio, nil)
    world.ready = true
    door(d, 3)
    T.equal(world.ratio, nil)
    door(d, 10)
    T.truthy(world.ratio > 0)
    world.occupant = OTHER
    T.equal(door(d, 65), "off")
    T.equal(count("PED::SET_PED_INTO_VEHICLE"), 0)
    T.equal(world.occupant, OTHER)
    T.equal(bodies[ME].clip, nil); T.equal(bodies[PED].clip, nil)
end)

T.test("an interruption after seating never starts the walk again or keeps the officer locked", function()
    reset()
    local d = begin_door()
    door(d, 78)
    T.equal(world.occupant, PED)
    bodies[ME].clip = nil
    door(d, 7)
    T.equal(CarDoor.busy(d), false)
    local held = count("PAD::DISABLE_CONTROL_ACTION")
    door(d, 3)
    T.equal(count("PAD::DISABLE_CONTROL_ACTION"), held)
    T.equal(count("walk to car"), 2)
    T.equal(world.occupant, PED)
    CarDoor.stop(d)
end)

T.test("disappearing from the seat during the door close releases the officer without a second entry", function()
    reset()
    local d = begin_door()
    door(d, 94)
    T.equal(world.occupant, PED)
    world.occupant, bodies[PED].inside = nil, nil
    T.equal(door(d, 5), "off")
    T.equal(count("walk to car"), 2)
    T.equal(count("PED::SET_PED_INTO_VEHICLE"), 1)
    T.equal(bodies[ME].clip, nil); T.equal(bodies[PED].clip, nil)
end)

T.test("a walk-away, a moving car and a missing speed reading all unwind the door scene", function()
    for _, change in {
        function() world.stick = 1 end,
        function() bodies[CAR].speed = 4 end,
        function() bodies[CAR].speed = nil end,
    } do
        reset()
        local d = begin_door()
        door(d, 63)
        local before = count("ENTITY::SET_ENTITY_COORDS_NO_OFFSET")
        change()
        T.equal(door(d, 3), "off")
        if world.stick == 0 then T.equal(count("ENTITY::SET_ENTITY_COORDS_NO_OFFSET"), before) end
        T.equal(count("PED::SET_PED_INTO_VEHICLE"), 0)
        T.equal(bodies[ME].clip, nil); T.equal(bodies[PED].clip, nil)
    end
end)

T.test("the walking hand appears only beside a cuffed person and releases for a search, weapon or pickup", function()
    reset()
    local c, me, ped = custody(), bodies[ME], bodies[PED]
    me.speed = 1.2
    ped.x, ped.y = me.x + 0.68, me.y
    local function step() Custody.tick(c, ME, 0.7, 0.2) end
    step()
    T.equal(me.arm, 0x70DE28AD)
    T.equal(count("escort step"), 1)
    T.near(world.goal[1], me.x + 0.68, 0.01)
    T.equal(count("ENTITY::SET_ENTITY_COORDS_NO_OFFSET"), 0)
    world.armed = true; step()
    T.equal(me.arm, nil)
    world.armed = false
    for _ = 1, 8 do step() end
    T.truthy(me.arm)
    Custody.wait(c); T.equal(me.arm, nil)
    for _ = 1, 8 do step() end
    T.truthy(me.arm)
    world.pickup = "wait"; step()
    T.equal(me.arm, nil)
    Custody.cancel(c)
    T.equal(world.held, 0)
end)

T.test("no forced shoulder step through a wall or person, no arm overlay on a distant prisoner", function()
    reset()
    local c, me, ped = custody(), bodies[ME], bodies[PED]
    me.speed = 1.25
    ped.x, ped.y = me.x + 1.5, me.y - 1
    world.wall = true
    Custody.tick(c, ME, 1.8, 0.5)
    world.wall, world.busy = false, true
    Custody.tick(c, ME, 1.8, 0.5)
    T.equal(count("escort step"), 0)
    T.equal(me.arm, nil)
    world.busy = false
    Custody.tick(c, ME, 1.8, 0.5)
    T.equal(count("escort step"), 1)
    T.equal(me.arm, nil)
    Settings.set("arrest_animation", false)
    Custody.tick(c, ME, 1.8, 0.5)
    T.equal(count("escort step"), 1)
    Custody.cancel(c)
    Settings.set("arrest_animation", true)
end)

T.test("refusing one arrest dictionary does not release an unowned request", function()
    reset()
    world.refused = 0xF89EC4E3
    Cuffing.load_arms(); Cuffing.load_arms()
    T.equal(world.held, 2)
    Cuffing.drop_arms(); Cuffing.drop_arms()
    T.equal(world.held, 0)
end)

T.test("escort: keep the arm through one missing playback read, release for a fall or loss of reach", function()
    reset()
    local c, me, ped = custody(), bodies[ME], bodies[PED]
    me.speed = 1.2
    ped.x, ped.y = me.x + 0.68, me.y
    local function step() Custody.tick(c, ME, 0.7, 0.2) end
    step(); step(); step()
    T.equal(me.arm, 0x70DE28AD)
    me.delay = 1
    local starts = count("TASK::PLAY_ENTITY_SCRIPTED_ANIM")
    step(); step()
    T.equal(me.arm, 0x70DE28AD)
    T.equal(count("TASK::PLAY_ENTITY_SCRIPTED_ANIM"), starts)
    ped.fallen = true
    step()
    T.equal(me.arm, nil)
    ped.fallen = false
    ped.x, ped.y = me.x + 0.9, me.y + 0.4
    for _ = 1, 8 do step() end
    T.equal(me.arm, nil)
    Custody.cancel(c)
    T.equal(world.held, 0)
end)

T.test("the ordinary entry puts a reachable prisoner on the officer's right at either rear door", function()
    for _, side in { -1, 1 } do
        reset()
        Settings.set("arrest_animation", false)
        local x = side * 1.9
        local d = CarDoor.begin(ME, PED, CAR, if side < 0 then 1 else 2, if side < 0 then 1 else 3, { x = x, y = -1.3 })
        T.equal(door(d, 16), "ready")
        local me, them = bodies[ME], bodies[PED]
        local dx, dy = x - me.x, -1.3 - me.y
        local right = ((them.x - me.x) * dy - (them.y - me.y) * dx) / math.sqrt(dx^2 + dy^2)
        T.truthy(right >= 0.5 and right <= 0.9)
        T.equal(me.arm, 0x70DE28AD)
        CarDoor.stop(d)
        T.equal(me.arm, nil)
    end
    Settings.set("arrest_animation", true)
end)

T.test("a refused walk falls back right away without reaching for a distant prisoner", function()
    reset()
    world.walk_refused, bodies[PED].x = PED, -5
    local d = begin_door()
    T.equal(door(d, 15), "ready")
    T.equal(bodies[ME].arm, nil)
    T.equal(count("ENTITY::SET_ENTITY_COORDS_NO_OFFSET"), 0)
    CarDoor.stop(d)
end)

-- The balance scenes share the same two actors, car and walking tasks.
-- Keep their movement checks here, and exercise the evidence and menu
-- through the complete traffic stop in stop.test.luau.
local function roadside()
    reset()
    Settings.set("check_animation", true)
    bodies[ME].x, bodies[ME].y = -1, 0 -- between driver and door
    bodies[PED].x, bodies[PED].y = -2, 0
end

local function start_test(name)
    world.finished = nil
    Acting.start(name, ME, PED, CAR, "unit", true, function(completed)
        T.equal(world.finished, nil)
        world.finished = completed
    end)
end

local function tick_test(steps)
    run(steps, function(dt) Acting.tick(ME, dt) end)
end

local function test_ended(completed)
    T.equal(world.finished, completed)
    T.equal(Acting.is_on(), false)
    T.equal(bodies[ME].clip, nil); T.equal(bodies[PED].clip, nil)
    T.equal(world.held, 0)
end

T.test("balance: both ways blocked, a new obstruction and a refused sight check leave the test open", function()
    for _, mode in { "both", "late", "wall", "unknown" } do
        roadside()
        if mode == "both" then world.traffic = true
        elseif mode == "wall" then world.wall = true
        elseif mode == "unknown" then world.refuse = "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD" end
        start_test("walk_turn"); tick_test(2)
        if mode == "late" then world.busy = true end
        tick_test(30); test_ended(false)
        T.equal(count("TASK::PLAY_ENTITY_SCRIPTED_ANIM"), 0)
        world.busy, world.traffic, world.wall, world.refuse = nil, nil, nil, nil
        start_test("walk_turn"); tick_test(30)
        T.truthy(bodies[PED].clip); T.truthy(bodies[ME].clip)
        tick_test(280); test_ended(true)
    end
end)

T.test("balance: one leg needs both people to arrive, turn and play", function()
    for _, mode in { "stuck", "turn", "missing", "silent", "walk" } do
        roadside()
        if mode == "stuck" then world.walk_refused = ME
        elseif mode == "turn" then bodies[PED].stiff = true
        elseif mode == "missing" then world.missing = true
        elseif mode == "silent" then bodies[PED].delayed = true end
        start_test("one_leg"); tick_test(40)
        if mode == "walk" then
            T.truthy(bodies[ME].clip); world.stick = 1; tick_test(10)
        elseif mode ~= "silent" then
            T.equal(count("TASK::PLAY_ENTITY_SCRIPTED_ANIM"), 0)
        end
        test_ended(false)
    end
end)

T.test("balance: stand beside the car and count from the second actor's first frame", function()
    roadside()
    local me, them = bodies[ME], bodies[PED]
    them.delay = 5
    start_test("one_leg"); tick_test(30)
    T.equal(them.delay, 0); T.truthy(them.clip)
    T.truthy(me.x < -1.5 and them.x < -1.5)
    T.near(math.abs(me.y - them.y), 1.8, 0.01); T.near(me.fy * them.fy, -1, 0.01)
    tick_test(207); T.equal(world.finished, nil); T.truthy(Acting.is_on())
    tick_test(20); test_ended(true)
end)

T.test("balance: losing either participant before the last movement prevents a result", function()
    for _, who in { ME, PED } do
        roadside()
        start_test("one_leg"); tick_test(220)
        T.truthy(bodies[who].clip); bodies[who].clip = nil
        tick_test(30); test_ended(false)
    end
end)
