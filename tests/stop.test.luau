--!nonstrict
-- The traffic stop, with a stand-in for the game: cars that drive, brake and forget their orders.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Offenses = require("lfr/data/offenses")
local Personalities = require("lfr/data/personalities")
local Person = require("lfr/stop/person")
local Lines = require("lfr/stop/lines")
local Target = require("lfr/stop/target")
local Driving = require("lfr/stop/driving")
local Talk = require("lfr/stop/talk")
local GameUI = require("game_ui")
local Stop = require("lfr/stop/stop")
local Lookup = require("lfr/stop/lookup")
local Settings = require("lfr/core/settings")
local Radar = require("lfr/stop/radar")
local Window = require("lfr/stop/window")
local CaseFile = require("lfr/stop/case_file")
local Records = require("lfr/records/records")
local Store = require("lfr/core/store")
local Checks = require("lfr/stop/checks")
local Data = require("lfr/data/evidence")
local Chase = require("lfr/stop/chase")
local Acting = require("lfr/stop/acting")
local Log = require("lfr/core/log")
local Own = require("lfr/data/own_clips")
local OwnClip = require("lfr/world/own_clip")

local ME, MINE, CAR, DRIVER, OTHER, OTHER_DRIVER = T.handle(1), T.handle(2), T.handle(3), T.handle(4), T.handle(5), T.handle(6)
local THING = T.handle(99) -- made by us, in your hand

-- the world: things[h] = { x, y, z, model, fx, fy, v, driver, seat, mission, cop, dead, brake, engine, task, blocked }
local walked = {} -- how often each was sent somewhere
local anim = { lacks = 0, there = false, loaded = false, held = 0, stiff = false, push = 0 }
-- the game has the arrest clips, they are here, asked for, nobody can be turned, and it moves who was put somewhere
local things, calls, refuse, told, spoken, ended, list, prompt, blips = {}, {}, {}, {}, {}, {}, nil, nil, {}
local function count(name, of)
    local n = 0
    for _, c in calls do if c[1] == name and (of == nil or c[2] == of) then n += 1 end end
    return n
end

local function get_out(h)
    local o = things[h]
    local car = things[o.seat]
    if car == nil then return end
    if car.driver == h then car.driver = nil end
    for i, who in car.riders or {} do if who == h then car.riders[i] = nil end end
    o.seat, o.x, o.y, o.z = nil, car.x - 2, car.y, car.z
end
local function get_in(h, car, seat)
    get_out(h)
    things[h].seat = car
    if seat == -1 then things[car].driver = h else
        things[car].riders = things[car].riders or {}
        things[car].riders[seat] = h
    end
end
Native.in_seat = function(h, seat) return if seat == -1 then things[h].driver else (things[h].riders or {})[seat] end
Native.delete = function(h) things[h] = nil; table.insert(calls, { "delete", h }) end
Native.exists = function(h) return things[h] ~= nil end
Native.is_dead = function(h) return things[h].dead == true end
Native.model = function(h) return things[h] and things[h].model end
Native.driver = function(h) return things[h] and things[h].driver end
Native.vehicle = function(h) return things[h] and things[h].seat end
Native.position = function(h)
    local o = things[h]
    if o == nil then return nil, nil, nil end
    if o.seat then local c = things[o.seat] return c.x + (o.sx or 0), c.y + (o.sy or 0), (c.z or 0) + (o.sz or 0) end
    return o.x, o.y, o.z or 0
end
Native.let_go = function(h) things[h].mission = false; table.insert(calls, { "let_go", h }) end
Nearby.vehicles = function() local out = {} for h, o in things do if o.fx and h ~= MINE then table.insert(out, h) end end return out end
local SEAT_DOOR = { [0] = 2, [1] = 1, [2] = 3 } -- how this game counts the doors
Native.call = function(name, _, ...)
    local a = { ... }
    table.insert(calls, { name, ... })
    if refuse[name] then return false end
    local o = things[a[1]]
    if name == "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE" then return true, if o.bar and a[2] == 0x3DF45510 then 0xB7EC0DD7 else 0 end
    if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, o.fx or o.hx or 0, o.fy or o.hy or 1, 0
    elseif name == "STREAMING::DOES_ANIM_DICT_EXIST" then return true, anim.there and a[1] ~= anim.lacks
    elseif name == "STREAMING::REQUEST_ANIM_DICT" then anim.held += 1
    elseif name == "STREAMING::REMOVE_ANIM_DICT" then anim.held -= 1
    elseif name == "STREAMING::HAS_ANIM_DICT_LOADED" then return true, anim.loaded
    elseif name == "MISC::GET_HEADING_FROM_VECTOR_2D" then return true, math.atan2(-a[1], a[2])
    elseif name == "ENTITY::SET_ENTITY_HEADING" then if not anim.stiff then o.hx, o.hy = -math.sin(a[2]), math.cos(a[2]) end
    elseif name == "ENTITY::SET_ENTITY_COORDS_NO_OFFSET" then o.x, o.y, o.z = a[2] + anim.push, a[3], a[4]
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then
        if o.ignore_clip == buffer.readu32(a[2], 0x0C) then return true end
        if buffer.readu32(a[2], 0x38) == 49 then -- on the arms alone
            o.arms = buffer.readu32(a[2], 0x0C)
        else
            if buffer.readu32(a[2], 0x08) == 0x8815E94B then
                o.from, o.long = buffer.readf32(a[2], 0x10) * 37, buffer.readi32(a[2], 0x28) / 1000 -- seconds of the clip
            end
            o.clip = buffer.readu32(a[2], 0x0C)
        end
    elseif name == "TASK::STOP_ANIM_TASK" then if o.clip == a[3] then o.clip = nil end; if o.arms == a[3] then o.arms = nil end
    elseif name == "VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO" then return true, if o.door == a[2] then (o.ratio or 1) else 0
    elseif name == "ENTITY::IS_ENTITY_PLAYING_ANIM" then return true, o.clip == a[3] or o.arms == a[3]
    elseif name == "WEAPON::IS_PED_ARMED" then return true, anim.gun == true
    elseif name == "PED::IS_PED_RAGDOLL" and o and o.fallen_during_arrest then return true, true
    elseif name == "PAD::GET_CONTROL_NORMAL" then return true, anim.stick or 0
    elseif name == "PED::IS_PED_MALE" then return true, not o.woman
    elseif name == "STREAMING::HAS_MODEL_LOADED" then return true, anim.models == true
    elseif name == "VISE::_CREATE_OBJECT" then things[THING] = { x = a[2], y = a[3], z = a[4], model = a[1], v = 0 }; return true, 1
    elseif name == "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" then
        local h = things[THING]
        return true, if h and h.model == a[5] and math.abs(h.x - a[1]) < a[4] then THING else nil
    elseif name == "ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY" then return true, o.on == a[2]
    elseif name == "ENTITY::DETACH_ENTITY" then o.on = nil
    elseif name == "ENTITY::ATTACH_ENTITY_TO_ENTITY" then o.on, o.bone, o.turn, o.up = a[2], a[3], a[7], a[8]
    elseif name == "TASK::_CUFF_PED" then o.pose = true
    elseif name == "TASK::UNCUFF_PED" then o.pose = nil
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, o.v
    elseif name == "PED::_IS_PED_A_COP" then return true, o.cop == true
    elseif name == "ENTITY::IS_ENTITY_A_MISSION_ENTITY" then return true, o.mission == true
    elseif name == "VEHICLE::IS_THIS_MODEL_A_BICYCLE" then return true, a[1] == "0xB1"
    elseif name == "VEHICLE::IS_THIS_MODEL_A_BIKE" then return true, a[1] == "0xB2"
    elseif name == "MISC::GET_MODEL_DIMENSIONS" then
        local wide, up = 0.95, 0.6
        if a[1] == "0xEE" then wide, up = 1.3, 1.2 end
        buffer.writef32(a[3], 8, if anim.tall then 2.5 else 0)
        buffer.writef32(a[2], 4, -2.4); buffer.writef32(a[2], 0, -wide); buffer.writef32(a[2], 8, -up); buffer.writef32(a[3], 0, wide)
    elseif name == "VEHICLE::ROLL_DOWN_WINDOW" then T.equal(a[2], 0); o.window = true
    elseif name == "VEHICLE::ROLL_UP_WINDOW" then T.equal(a[2], 0); o.window = false
    elseif name == "ENTITY::SET_ENTITY_AS_MISSION_ENTITY" then o.mission = true
    elseif name == "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS" then o.blocked = a[2]
    elseif name == "VEHICLE::SET_VEHICLE_HANDBRAKE" then o.brake = a[2]
    elseif name == "VEHICLE::SET_VEHICLE_ENGINE_ON" then o.engine = a[2]
    elseif name == "VEHICLE::BRING_VEHICLE_TO_HALT" then o.halt = true
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD" or name == "PATH::IS_POINT_ON_ROAD" then return true, true
    elseif name == "PATH::GET_POSITION_BY_SIDE_OF_ROAD" then
        buffer.writef32(a[5], 0, 3.5); buffer.writef32(a[5], 4, a[2])
        return true, true
    elseif name == "TASK::TASK_VEHICLE_DRIVE_TO_COORD" then things[a[2]].task = { x = a[3], y = a[4] }
    elseif name == "TASK::TASK_LEAVE_ANY_VEHICLE" then if not o.stuck then get_out(a[1]) end
    elseif name == "PED::_WARP_PED_OUT_OF_VEHICLE" then if not o.glued then get_out(a[1]) end
    elseif name == "TASK::TASK_FOLLOW_TO_OFFSET_OF_ENTITY" then T.fail("moves nobody in the game")
    elseif name == "TASK::TASK_GO_STRAIGHT_TO_COORD" then
        -- one block of 80 bytes, eight at a time
        local function half(k, high) return string.unpack("<f", string.pack("<I4", tonumber(string.sub(a[k], if high then 3 else 11, if high then 10 else 18), 16))) end
        T.equal(#a, 11); T.truthy(string.sub(a[4], 3, 10) ~= "00000000", "a time of 0 is refused")
        o.after = nil
        walked[a[1]] = (walked[a[1]] or 0) + 1
        local x, y = half(2, false), half(2, true)
        if not o.clumsy and not (o.slow and math.abs(x - o.x) > 5) then o.x, o.y = x, y end
    elseif name == "MISC::IS_POSITION_OCCUPIED" then return true, anim.crowd ~= nil and anim.crowd(a[1], a[2])
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS" then return true, a[2] - o.x, a[3] - o.y, 0
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then return true, o.x + a[2], o.y + a[3], o.z or 0
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then
        if o.back_seat and a[2] == vise.joaat("seat_dside_r") then return true, 8 end
        return true, if not o.bones or (o.no_tips and (a[2] == vise.joaat("SKEL_L_Finger02") or a[2] == vise.joaat("SKEL_L_Finger12"))) then -1 else 7
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then
        if o.reach_exhibit and things[THING] then return true, Native.position(THING) end
        if a[2] == 8 then return true, o.x + o.back_seat[1], o.y + o.back_seat[2], 0 end
        local x, y, z = Native.position(a[1]); return true, x + o.bones, y - 0.3, z + 0.5
    elseif name == "VEHICLE::_DOES_VEHICLE_HAVE_DOOR" then return true, not o.doorless and a[2] ~= o.lacks
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_OPEN" then if not o.jammed and (a[4] or not o.stiff) then o.door = a[2] end
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_CONTROL" then
        if not o.stiff then o.door = if a[4] > 0 then a[2] else nil; o.widest = math.max(o.widest or 0, a[4]) end
    elseif name == "VEHICLE::SET_VEHICLE_DOOR_SHUT" then if o.door == a[2] then o.door = nil end
    elseif name == "TASK::TASK_ENTER_VEHICLE" then o.after = nil
        T.truthy(a[1] ~= ME, "you get into the car yourself") -- as in the game on 2026-12-28
        T.truthy(not o.cuffs or things[a[2]].door == SEAT_DOOR[a[4]] or things[a[2]].doorless, "opens the door with cuffs on")
        if not o.clumsy then get_in(a[1], a[2], a[4]) end
    elseif name == "PED::SET_PED_INTO_VEHICLE" then if not (o.unseatable and a[3] == 1) then get_in(a[1], a[2], a[3]) end
    elseif name == "VEHICLE::IS_VEHICLE_SEAT_FREE" then return true, a[2] < (o.places or 3) and (o.riders or {})[a[2]] == nil
    elseif name == "TASK::TASK_GO_TO_ENTITY" then local x, y = Native.position(a[2]); o.x, o.y = x + 1, y; o.after = a[2]
    elseif name == "TASK::CLEAR_PED_TASKS" then o.after = nil
    elseif name == "PED::SET_ENABLE_HANDCUFFS" then o.cuffs = a[2]
    elseif name == "TASK::TASK_VEHICLE_DRIVE_WANDER" then things[a[2]].task = "wander" end
    return true, nil
end
GameUI.menu = function(rows, opts) list = { rows = rows, opts = opts } return true end
GameUI.close_menu = function() list = nil end
GameUI.prompt_on = function(_, text, _, press)
    local p = { gone = false, press = press, text = text }
    p.exists = function() return not p.gone end
    p.remove = function() p.gone = true end
    prompt = p
    return p
end
GameUI.prompt_at = function(x, y, z, text, press)
    local p = GameUI.prompt_on(nil, text, nil, press)
    p.at = { x, y, z }
    return p
end
GameUI.blip = function() table.insert(blips, true) return #blips end
GameUI.remove_blip = function(id) blips[id] = false return true end
local told_name = nil
Events.on("notice", function(e) table.insert(told, e.id); told_name = e.values and e.values.name end)
Events.on("speech", function(e) table.insert(spoken, e.body) end)
Events.on("stop.ended", function(e) table.insert(ended, e) end)

local function drive(o, dt)
    if o.driver == ME then return end
    if o.driver == nil then o.v = 0 return end
    if o.brake or o.engine == false or o.halt then
        o.v = math.max(0, o.v - 8 * dt)
        if o.v == 0 then o.halt = nil end
        return
    end
    if type(o.task) == "table" and not o.stubborn then
        local dx, dy = o.task.x - o.x, o.task.y - o.y
        local d = math.sqrt(dx * dx + dy * dy)
        o.v = if d < 1 then 0 else math.min(8, d * 2)
        if d > 0.01 then o.x += dx / d * o.v * dt; o.y += dy / d * o.v * dt end
        return
    end
    if o.task == "wander" and o.lazy and o.lazy > 0 then return end
    if o.task == "wander" then o.v = 12 end
    o.x += o.fx * o.v * dt; o.y += o.fy * o.v * dt
end
local function run(s)
    for i = 1, math.ceil(s / 0.1) do
        if i % 10 == 0 then T.wait(0) end -- a new tick: one has only so many steps
        for _, o in things do if o.fx then drive(o, 0.1) end end
        Stop.tick(0.1)
        Lookup.tick(0.1)
    end
end
local function world()
    State.now.duty.on = true
    Stop.stop("reload")
    table.clear(things); table.clear(calls); table.clear(refuse); table.clear(told); table.clear(spoken); table.clear(ended)
    table.clear(blips)
    list, prompt = nil, nil
    things[ME] = { model = "0xA", seat = MINE }
    things[MINE] = { x = 0, y = 0, fx = 0, fy = 1, v = 10, model = "0xC", driver = ME }
    things[DRIVER] = { model = "0xD", seat = CAR }
    things[CAR] = { x = 0, y = 15, fx = 0, fy = 1, v = 10, model = "0xE", driver = DRIVER }
    State.now.player.ped, State.now.player.visible = ME, true
end
local function key() Events.emit("key.stop") end
local function walk_up()
    things[ME].seat = nil
    things[ME].x, things[ME].y = things[CAR].x + 1, things[CAR].y
    run(0.5)
end
local function pick(text)
    for i, row in list.rows do
        if string.find(row.text, text, 1, true) then
            T.truthy(row.enabled, text .. " is grey")
            local opts = list.opts
            list = nil
            opts.on_select(i, row.text)
            run(0.6)
            return
        end
    end
    T.fail("no row " .. text)
end
local function clean() -- nothing of ours is left on the car, the driver, the map or the screen
    T.equal(things[CAR].mission, false); T.equal(things[DRIVER].mission, false)
    T.equal(things[DRIVER].blocked, false); T.equal(things[CAR].brake, false)
    T.truthy(not things[CAR].window)
    T.equal(list, nil)
    T.truthy(prompt == nil or prompt.gone)
    for _, there in blips do T.equal(there, false) end
end
-- What the driver carries: draws come from here in order, then `rest`. A first draw of 0 is a sober driver with nothing to hide.
local draws, rest = { 0 }, 0.999
local drawn = 0
Checks.random = function()
    drawn += 1
    return draws[drawn] or rest
end
local new_checks = Checks.new
Checks.new = function(personality) drawn = 0; return new_checks(personality) end
Chase.random = function() return 0.999 end -- nobody runs here, see chase.test
Stop.start()
Lookup.start()

T.test("content: every personality has a line for each moment of the talk, and so has each tone", function()
    for _, stage in { "approach", "id_request", "questioning", "warning", "citation", "release" } do
        for _, p in Personalities do
            T.truthy(Lines.pick("driver", stage, { personality = p.id }, math.random), stage .. " " .. p.id)
        end
        for _, tone in { "neutral", "friendly", "firm" } do
            T.truthy(Lines.pick("officer", stage, { tone = tone }, math.random), stage .. " " .. tone)
        end
    end
    T.equal(Lines.pick("driver", "no_such_stage", {}, math.random), nil)
end)

T.test("lines: the offense is filled in, a line that needs one is not used without, and none comes twice in a row", function()
    local mine = {
        { id = "a", speaker = "driver", stage = "x", text = "For {offense}? 100%" },
        { id = "b", speaker = "driver", stage = "x", text = "Oh." },
        { id = "c", speaker = "driver", stage = "x", text = "You again.", again = "good" },
    }
    T.equal(Lines.pick("driver", "x", {}, function() return 0 end, mine), "Oh.")
    T.equal(Lines.pick("driver", "x", { offense = "Speeding %1" }, function() return 0 end, mine), "For speeding %1? 100%")
    T.equal(Lines.pick("driver", "x", { offense = "Speeding" }, function() return 0 end, mine), "Oh.")
    local lie = { { id = "d", speaker = "driver", stage = "lying", text = "Renewed.", topic = "paperwork" } }
    T.equal(Lines.pick("driver", "lying", { topic = "property" }, math.random, lie), nil)
    T.equal(Lines.pick("driver", "lying", { topic = "paperwork" }, math.random, lie), "Renewed.")
    T.equal(Lines.pick("driver", "x", { again = "good" }, function() return 0 end, mine), "You again.")
end)

T.test("person: all they are found with is in the content, and the fine stays in its range", function()
    for i = 1, 300 do
        if i % 50 == 0 then T.wait(0) end
        local p = Person.make(math.random)
        T.truthy(p.age >= 18 and p.age < 75)
        for _, ids in { p.visible, p.papers } do
            for _, id in ids do T.truthy(Person.offense(id), id) end
        end
    end
    local low, high = Person.make(function() return 0 end), Person.make(function() return 0.999999 end)
    T.equal(low.license, "license.suspended"); T.equal(high.license, "license.valid"); T.equal(#high.papers, 0)
    for _, o in Offenses do
        local fine = Person.fine(o, math.random)
        T.truthy(fine >= o.fine_min and fine <= o.fine_max, o.id)
    end
end)

T.test("stop: the driver lowers the window when you walk up, once, and closes it before driving on", function()
    world(); key(); run(12)
    T.equal(count("VEHICLE::ROLL_DOWN_WINDOW"), 0)
    walk_up()
    T.equal(things[CAR].window, true)
    prompt.press(); run(3)
    T.equal(count("VEHICLE::ROLL_DOWN_WINDOW"), 1)
    key(); run(12)
    T.equal(count("VEHICLE::ROLL_UP_WINDOW"), 1)
    clean()
    world(); things[CAR].model = "0xB2"; key(); run(12); walk_up() -- a motorbike has none
    T.equal(count("VEHICLE::ROLL_DOWN_WINDOW"), 0)
    world(); key(); run(12); walk_up(); things[CAR] = nil; things[DRIVER] = nil; run(1)
    T.equal(count("VEHICLE::ROLL_UP_WINDOW"), 0)
end)

T.test("window: TALK is over the driver of a car, and outside the door of a truck, where you reach it from the road", function()
    world(); things[DRIVER].sx, things[DRIVER].sz = -0.4, 0.3; key(); run(12); walk_up()
    T.equal(prompt.at, nil)
    key(); run(4)
    world(); things[CAR].model = "0xEE"; things[DRIVER].sx, things[DRIVER].sy, things[DRIVER].sz = -0.5, 2, 0.9
    key(); run(12); walk_up()
    T.truthy(prompt.at)
    local seat = things[DRIVER].seat -- stepped out: over them again
    things[DRIVER].seat, things[DRIVER].x, things[DRIVER].y, things[DRIVER].z = nil, 0, 0, 5
    T.equal(Window.spot(CAR, DRIVER, "0xEE"), nil); things[DRIVER].seat = seat
    T.near(prompt.at[1], things[CAR].x - 1.55, 0.01); T.near(prompt.at[2], things[CAR].y + 2, 0.01); T.near(prompt.at[3], 0.2, 0.01)
    prompt.press(); run(0.2); T.equal(#spoken, 1); pick("Let the driver go"); run(4)
    world(); things[CAR].model = "0xEE"; things[DRIVER].sz = 0.9; refuse["MISC::GET_MODEL_DIMENSIONS"] = true -- not known: as before
    key(); run(12); walk_up(); T.equal(prompt.at, nil); key(); run(4)
    -- whichever way it points, and with the wheel on the right
    local x, y, z = Window.beside(0, 0, 2, 0.5, 10, 1, 0, 1.3)
    T.near(x, 2, 0.01); T.near(y, 1.55, 0.01); T.near(z, 11.4, 0.01)
    x, y = Window.beside(0, 0, 2, -0.5, 10, 1, 0, 1.3); T.near(y, -1.55, 0.01)
    x = Window.beside(0, 0, -0.5, 0, 0, 0, 1, 3); T.near(x, -1.8, 0.01)
end)

T.test("target: ahead and near, not beside, behind, far, or on the bridge above", function()
    T.truthy(Target.score(0, 15, 0, 0, 1, 1))
    T.equal(Target.score(0, -15, 0, 0, 1, 1), nil)
    T.equal(Target.score(15, 5, 0, 0, 1, 1), nil)
    T.equal(Target.score(0, 46, 0, 0, 1, 1), nil)
    T.equal(Target.score(0, 2, 0, 0, 1, 1), nil)
    T.equal(Target.score(0, 15, 8, 0, 1, 1), nil)
    T.truthy(Target.score(0, 20, 0, 0, 1, 1) < Target.score(6, 14, 0, 0, 1, 1), "the one straight ahead")
    T.truthy(Target.score(0, 30, 0, 0, 1, 1) < Target.score(-3, 15, 0, 0, 1, -1), "not the one that comes towards you")
end)

T.test("target: no officers, story people, bicycles or empty cars, and an unanswered question is a no", function()
    world()
    T.equal(Target.ahead(ME, MINE).car, CAR)
    things[DRIVER].cop = true; T.equal(Target.ahead(ME, MINE), nil); things[DRIVER].cop = nil
    things[CAR].mission = true; T.equal(Target.ahead(ME, MINE), nil); things[CAR].mission = nil
    things[CAR].model = "0xB1"; T.equal(Target.ahead(ME, MINE), nil); things[CAR].model = "0xE"
    refuse["PED::_IS_PED_A_COP"] = true; T.equal(Target.ahead(ME, MINE), nil); refuse["PED::_IS_PED_A_COP"] = nil
    things[CAR].driver = nil; T.equal(Target.ahead(ME, MINE), nil)
end)

T.test("target: no police cars, ambulances or fire trucks, but a tow truck with its roof lights, and the car behind one", function()
    world()
    for _, model in { "0x3B0670BEA7102573", "0x4987C27AFC041E6D", "0x9F174535F0776A5B", "0x0BB9FDEFC4BDE3DB" } do -- vise-validate: model-hash
        things[CAR].model = model; T.equal(Target.ahead(ME, MINE), nil, model)
    end
    things[CAR].model, things[CAR].bar = "0xE", true; T.equal(Target.ahead(ME, MINE), nil) -- a police car driven by anybody
    things[CAR].model = "0x3F0D910B190DB6FC"; T.equal(Target.ahead(ME, MINE).car, CAR) -- vise-validate: model-hash
    things[CAR].model = "0x3B0670BEA7102573"
    things[OTHER_DRIVER] = { model = "0xD", seat = OTHER }
    things[OTHER] = { x = 0, y = 25, fx = 0, fy = 1, v = 10, model = "0xE", driver = OTHER_DRIVER }
    T.equal(Target.ahead(ME, MINE).car, OTHER)
end)

T.test("driving: right is right, whichever way the car faces", function()
    local x, y = Driving.spot(0, 0, 0, 1, 10, 4); T.equal(x, 4); T.equal(y, 10)
    x, y = Driving.spot(0, 0, 1, 0, 10, 4); T.equal(x, 10); T.equal(y, -4)
    T.equal(Driving.right_of(x, y, 0, 0, 1, 0), 4)
end)

T.test("stop: not off duty, not on foot, and a word when nobody is ahead", function()
    world(); State.now.duty.on = false; key(); T.equal(told, { "car.off_duty" })
    world(); things[ME].seat = nil; things[ME].x, things[ME].y = 0, 0; key(); T.equal(told, { "stop.in_car" })
    world(); things[CAR].y = 200; key(); T.equal(told, { "stop.nobody" })
    T.equal(count("ENTITY::SET_ENTITY_AS_MISSION_ENTITY"), 0)
end)

T.test("stop: the native focus prompt talks to the stopped driver only and restores the window prompt", function()
    local Focus = require("lfr/contacts/focus")
    local first, provider = Native.call, Focus.provider
    local target, active, picked = MINE, nil, 0
    Focus.provider = function()
        return {
            generation = function() return 1 end,
            group = function(_, labels) active = labels; return 21 end,
            group_close = function() active = nil end,
            group_poll = function()
                if picked > 0 then active = nil end
                return picked
            end,
        }
    end
    Native.call = function(name, sig, ...)
        local a = { ... }
        if name == "PAD::IS_CONTROL_PRESSED" then return true, target ~= nil end
        if name == "PAD::DISABLE_CONTROL_ACTION" then return true end
        if name == "PLAYER::GET_PLAYER_INTERACTION_TARGET_ENTITY" and target then
            buffer.writestring(a[2], 0, target)
            return true, true
        end
        if name == "ENTITY::IS_ENTITY_A_PED" then return true, true end
        return first(name, sig, ...)
    end
    Settings.set("focus_contact", true)
    world(); key(); run(8); walk_up()
    T.equal(active, nil)
    target = DRIVER
    run(0.6)
    T.truthy(active and #active == 1)
    target = nil
    run(0.2); T.equal(active, nil); T.truthy(prompt and not prompt.gone)
    target = DRIVER
    run(0.5); T.truthy(active and prompt.gone)
    picked = 1
    run(0.2); T.equal(active, nil); T.truthy(list); T.equal(#spoken, 1)
    Settings.set("focus_contact", false)
    Native.call, Focus.provider = first, provider
    pick("Let the driver go"); run(6); clean()
end)

T.test("stop: the car goes to the right, stands, stays there, and drives on after the talk", function()
    world(); key(); run(8)
    T.equal(told, { "stop.pulling_over", "stop.parked" })
    T.truthy(things[CAR].x > 2, "to the right")
    T.equal(things[CAR].v, 0)
    T.equal(count("VEHICLE::SET_VEHICLE_UNDRIVEABLE"), 0)
    things[CAR].engine = true; run(2); T.equal(things[CAR].engine, false)
    T.equal(prompt, nil) -- still in your car
    walk_up()
    T.truthy(prompt and not prompt.gone)
    prompt.press(); run(0.2)
    T.truthy(prompt.gone); T.equal(#spoken, 1)
    pick("license and registration"); pick("what happened"); pick("Give a warning")
    T.equal(#spoken, 4)
    T.equal(list.rows[1].enabled, false); T.equal(list.rows[4].enabled, false)
    pick("Let the driver go")
    T.equal(#ended, 1); T.equal(ended[1].warned, true); T.equal(ended[1].improper, false); T.equal(ended[1].arrested, nil)
    run(4); T.truthy(things[CAR].v > 2); clean()
end)

T.test("stop: a driver knocked out of the seat is still stopped, one who is far off or dead is not", function()
    world(); key(); run(20); walk_up(); prompt.press(); run(0.2); T.truthy(list)
    get_out(DRIVER); run(1)
    T.equal(list, nil); T.equal(#ended, 0); T.equal(told[#told], "stop.stepped_out"); T.truthy(prompt and not prompt.gone)
    prompt.press(); run(0.2); pick("Let the driver go"); T.equal(#ended, 1); run(8); T.equal(things[CAR].driver, DRIVER); clean()
    world(); key(); run(2); get_out(DRIVER); run(1) -- before it stood
    T.equal(told[#told], "stop.stepped_out"); key(); run(8); clean()
    world(); key(); run(20); get_out(DRIVER); things[DRIVER].x = 90; run(1); T.equal(told[#told], "stop.gone")
end)

T.test("talk: what you only see at the window is not given as the reason for the stop", function()
    local person = Person.make(function() return 0.999999 end)
    person.visible = { "lfr.offense.seat_belt" }
    for i = 1, 30 do
        T.wait(0); table.clear(spoken)
        Talk.start(Talk.new_case(person, if i > 15 then { "lfr.offense.speeding" } else {}), function() end); Talk.close()
        T.equal(string.find(string.lower(spoken[1]), "belt", 1, true), nil)
        if i <= 15 then T.equal(string.find(spoken[1], "speeding", 1, true), nil) end
    end
end)

T.test("stop: a citation for what was found, once, with its fine", function()
    world(); things[CAR].v = 45; key(); run(12); walk_up()
    prompt.press(); run(0.2)
    pick("Write a citation"); pick("Speeding")
    T.truthy(table.find(told, "talk.cited"))
    if list.rows[5].enabled then
        pick("Write a citation")
        for _, row in list.rows do T.truthy(row.text ~= "Speeding") end
        pick("Back")
    end
    pick("Let the driver go")
    T.equal(ended[1].citations[1].id, "lfr.offense.speeding"); T.equal(ended[1].reason, true)
    T.truthy(ended[1].citations[1].fine >= 75)
    run(4); clean()
end)

local next_ped = 100
local function new_driver() -- another car with another driver
    world()
    next_ped += 1
    DRIVER = T.handle(next_ped)
    things[DRIVER] = { model = "0xD", seat = CAR }
    things[CAR].driver = DRIVER
end

local function row(text)
    for _, r in list.rows do if string.find(r.text, text, 1, true) then return r end end
    return nil
end
local function clean_driver() -- at the window, with a driver nothing is wrong with
    local make, chance = Person.make, Records.REPEAT_CHANCE
    Records.REPEAT_CHANCE = 0
    Person.make = function() return make(function() return 0.999999 end) end
    Stop.stop("reload"); new_driver(); key(); run(8); walk_up(); prompt.press(); run(0.2)
    Person.make, Records.REPEAT_CHANCE = make, chance
end

T.test("reason: with nothing to cite you pick what you stopped them for, and then you can cite it", function()
    clean_driver()
    pick("license and registration")
    T.equal(row("Write a citation").enabled, false)
    pick("Pick the reason"); T.equal(#list.rows, 12)
    pick("Back"); T.truthy(row("Pick the reason"))
    pick("Pick the reason"); local back = list.opts; list = nil; back.on_cancel(); run(0.6) -- the back button too
    T.equal(row("Write a citation").enabled, false)
    pick("Pick the reason"); pick("Reckless driving")
    T.truthy(row("Reason for the stop: Reckless driving"))
    pick("Write a citation"); T.equal(#list.rows, 2); pick("Reckless driving")
    T.equal(row("Write a citation").enabled, false)
    pick("Reason for the stop"); T.equal(row("Reckless driving").enabled, false)
    pick("red light"); pick("Give a warning"); pick("Let the driver go")
    T.equal(#ended[1].citations, 1); T.equal(ended[1].citations[1].id, "lfr.offense.reckless_driving")
    run(4); clean()
end)

T.test("reason: a car the radar had above the limit is stopped for speeding, also when it is slow by now", function()
    local of, reading = Radar.of, nil
    Radar.of = function(h) T.equal(h, CAR); return reading end
    local values
    Events.on("notice", function(e) if string.find(e.id, "stop.pulling_over", 1, true) then values = e end end)
    reading = { car = CAR, side = "front", mph = 52, limit = 35, over = true, at = 0 }
    clean_driver()
    T.equal(values.id, "stop.pulling_over.over"); T.equal(values.values.mph, 52); T.equal(values.values.limit, 35)
    T.truthy(row("Reason for the stop: Speeding")); T.truthy(row("Write a citation").enabled)
    pick("Let the driver go"); run(4)
    for _, r in { { mph = 38, limit = 35, over = false }, { mph = 60, over = false } } do
        reading = r; clean_driver()
        T.equal(values.id, "stop.pulling_over"); T.truthy(row("Pick the reason")); pick("Let the driver go"); run(4)
    end
    Radar.of = of
end)

T.test("reason: another one takes the place of the first, but not of what you know or have acted on", function()
    clean_driver()
    pick("Pick the reason"); pick("Speeding"); pick("Reason for the stop"); pick("stop sign")
    pick("Write a citation"); T.equal(#list.rows, 2); T.truthy(row("Running a stop sign")); pick("Back")
    pick("Give a warning"); pick("Reason for the stop"); pick("Speeding")
    pick("Write a citation"); T.equal(#list.rows, 3); T.truthy(row("Running a stop sign")); pick("Back")
    pick("Let the driver go"); run(4)
    clean_driver(); key(); run(4)
    things[CAR].x, things[CAR].y, things[CAR].v, things[CAR].task = 0, 15, 45, nil -- measured: it stays
    things[ME].seat, things[MINE].y = MINE, 0
    key(); run(12); walk_up(); prompt.press(); run(0.2)
    pick("Reason for the stop: Speeding"); pick("Careless driving")
    pick("Reason for the stop: Careless driving"); pick("red light")
    pick("Write a citation"); T.equal(#list.rows, 3); T.truthy(row("Speeding")); T.truthy(row("Running a red light")); pick("Back")
    pick("Let the driver go"); run(4)
end)

T.test("stop: the key lets the car go, while it pulls over and when it stands", function()
    world(); key(); run(1); key(); T.equal(told[#told], "stop.let_go"); run(4); clean()
    world(); key(); run(8); key(); run(4); T.truthy(things[CAR].v > 2); clean()
    T.equal(count("let_go", CAR), 1); T.equal(count("let_go", DRIVER), 1)
end)

T.test("stop: backing out of the list keeps the stop, and TALK comes back", function()
    world(); key(); run(8); walk_up(); prompt.press(); run(0.2)
    local opts = list.opts; list = nil; opts.on_cancel(); run(0.5)
    T.equal(Talk.is_on(), false); T.truthy(prompt and not prompt.gone)
    prompt.press(); run(0.2); T.equal(#spoken, 1) -- you have met already
    key(); run(4); clean()
end)

T.test("stop: a driver who ignores every approach is released without being braked in a lane", function()
    world(); things[CAR].stubborn = true
    things[MINE].fy = 1; key()
    for _ = 1, 45 do things[ME].seat = MINE; things[MINE].y = things[CAR].y - 15; run(1) end
    T.equal(count("VEHICLE::BRING_VEHICLE_TO_HALT"), 0)
    T.equal(table.find(told, "stop.parked"), nil)
    T.truthy(table.find(told, "stop.failed")); run(12)
    T.equal(things[CAR].mission, false); T.equal(things[DRIVER].mission, false)
end)

T.test("stop: the shift, the player's death and a drive away each end it cleanly", function()
    world(); key(); run(8); State.now.duty.on = false; Events.emit("duty.changed", { on = false }); run(4); clean()
    world(); key(); run(8); things[ME].dead = true; run(5); clean()
    world(); key(); run(8); things[MINE].y = 900; run(10); T.equal(told[#told], "stop.too_far"); run(8); clean()
end)

T.test("stop: what is gone is not touched, and neither is another car with the same handle", function()
    world(); key(); run(8); things[CAR], things[DRIVER] = nil, nil
    local before = #calls; run(1)
    T.equal(#calls, before); T.equal(told[#told], "stop.gone")
    world(); key(); run(8); things[CAR].model = "0xF0"; run(1)
    T.equal(count("let_go", CAR), 0); T.equal(count("let_go", DRIVER), 1)
    world(); key(); run(8); things[CAR].driver, things[DRIVER].seat = nil, nil
    things[DRIVER].x, things[DRIVER].y = 0, 0; run(1); clean() -- the driver got out
end)

T.test("stop: a car that does not get going is asked again, and handed back in the end", function()
    world(); key(); run(8); things[CAR].lazy = 1; key(); run(20)
    T.equal(count("TASK::TASK_VEHICLE_DRIVE_WANDER"), 5); clean()
end)

T.test("stop: a reload hands everything back at once, also a car that is just leaving", function()
    world(); key(); run(8); walk_up(); prompt.press(); run(0.2); Stop.stop("reload"); clean()
    T.equal(things[CAR].task, "wander")
    world(); key(); run(8); key(); run(0.2); T.equal(things[CAR].mission, true); Stop.stop("reload"); clean()
    world(); key(); run(1); table.clear(calls); Stop.stop("shutdown"); T.equal(#calls, 0); Stop.stop("reload")
end)

T.test("stop: a module that was switched off lets go as well", function()
    world(); key(); run(8); Events.emit("module.failed", "stop"); clean()
end)

T.test("stop: a driver you stop twice is the same person", function()
    world()
    local names = {}
    for i = 1, 2 do
        things[CAR].x, things[CAR].y, things[ME].seat, things[MINE].y = 0, 15, MINE, 0
        things[CAR].mission, things[CAR].task = false, nil
        key(); run(8); walk_up(); prompt.press(); run(0.2)
        Events.on("notice", function(e) if e.id == "talk.papers" then names[i] = names[i] or e.values.name end end)
        pick("license and registration"); key(); run(5)
    end
    T.truthy(names[1]); T.equal(names[2] , names[1])
end)

-- the records -------------------------------------------------------------------------------------------------------------

local NEVER = Records.REPEAT_CHANCE
local function no_records() -- a new game with an empty file, and nobody known from before
    Stop.stop("reload")
    Store.set("lfr.records", nil)
    CaseFile.start()
end
local function people() T.wait(0) return CaseFile.book().recent(32) end
local function stop_once(what) -- a whole stop of the car in front of you
    things[CAR].x, things[CAR].y, things[ME].seat, things[MINE].y = 0, 15, MINE, 0
    things[CAR].mission, things[CAR].task = false, nil
    key(); run(8); walk_up(); prompt.press(); run(0.2)
    for _, row in what do pick(row) end
end
T.test("records: nobody gets one before you talk, whatever ends the stop", function()
    no_records(); new_driver()
    key(); run(8); key(); run(4)
    T.equal(#people(), 0)
end)

T.test("records: a warning and a citation are written at once, and the stop is closed when you let them go", function()
    no_records(); new_driver(); things[CAR].v = 45
    stop_once({ "license and registration" })
    local p = people()[1]
    T.equal(p.history[1].status, "open"); T.equal(p.history[1].outcome.warnings, {})
    T.truthy(p.history[1].plate)
    pick("Give a warning")
    T.equal(people()[1].history[1].outcome.warnings, { "lfr.offense.speeding" })
    pick("Write a citation"); pick("Speeding")
    T.equal(people()[1].history[1].outcome.citations[1].id, "lfr.offense.speeding")
    pick("Let the driver go"); run(4); clean()
    p = people()[1]
    T.equal(p.history[1].status, "completed")
    T.equal(p.history[1].outcome.citations[1].fine, ended[1].citations[1].fine)
    T.equal(CaseFile.book().getVehicle(p.history[1].vehicle_id).model, "0xE")
end)

T.test("records: the eighth action fits and a ninth is unavailable at the window", function()
    for _, warning in { true, false } do
        T.wait(0)
        no_records(); clean_driver()
        local c = CaseFile.case()
        for _, id in { "red_light", "stop_sign", "careless_driving", "unsafe_lane_change", "no_signal", "following_close", "wrong_way" } do
            table.insert(c.cited, { id = "lfr.offense." .. id, fine = 120 })
        end
        pick("Pick the reason"); pick("Speeding")
        T.truthy(row("Give a warning").enabled); T.truthy(row("Write a citation").enabled)
        if warning then
            pick("Give a warning")
        else
            pick("Write a citation"); pick("Speeding")
        end
        T.wait(0)
        pick("Reason for the stop"); pick("Reckless driving")
        T.equal(row("Give a warning").enabled, false)
        T.equal(row("Write a citation").enabled, false)
        T.equal(row("Arrest the driver").enabled, false)
        pick("Let the driver go"); run(5); clean()
        local h = people()[1].history[1]
        T.equal(h.status, "completed")
        T.equal(#h.outcome.citations + #h.outcome.warnings, 8)
    end
end)

T.test("records: what ends a stop without you is an interruption, and the next stop is recorded again", function()
    for _, ending in {
        function() things[CAR], things[DRIVER] = nil, nil; run(1) end,
        function() Events.emit("duty.changed", { on = false }) end,
        function() things[ME].dead = true; run(1) end,
        function() Events.emit("module.failed", "stop") end,
        function() Stop.stop("reload") end,
    } do
        no_records(); new_driver()
        stop_once({ "Give a warning" }); ending()
        T.equal(people()[1].history[1].status, "interrupted")
        T.equal(people()[1].memory, nil)
        new_driver(); stop_once({}); T.equal(#people(), 2); key(); run(4)
    end
end)

T.test("records: the same driver again has the same record and car, remembers you, and you see what is on file", function()
    no_records(); new_driver()
    stop_once({ "license and registration", "Give a warning", "Radio dispatch", "Run the license" }); run(4)
    T.equal(Lookup.person.before, nil)
    pick("Let the driver go"); run(5)
    table.clear(spoken)
    local asked, pick_line = {}, Lines.pick
    Lines.pick = function(who, stage, wish, ...) asked[stage] = wish.again or "-" return pick_line(who, stage, wish, ...) end
    stop_once({ "license and registration", "Radio dispatch", "Run the license" }); run(4); pick("Let the driver go"); run(5)
    Lines.pick = pick_line
    T.equal(asked.repeat_encounter, "good"); T.equal(asked.approach, nil); T.equal(asked.release, "-")
    T.equal(Lookup.person.before, { stops = 1, warnings = 1, citations = 0, arrests = 0 })
    local all = people()
    T.equal(#all, 1); T.equal(#all[1].history, 2)
    T.equal(all[1].history[1].vehicle_id, all[1].history[2].vehicle_id)
end)

T.test("records: after a restart somebody you know can sit in another car, with their own papers", function()
    no_records()
    for _ = 1, 2 do new_driver(); stop_once({ "Let the driver go" }); run(5) end -- the last one never comes back at once
    local first = people()[2]
    CaseFile.start() -- read from what was saved
    for _ = 1, 50 do CaseFile.tick() end
    T.equal(people()[2], first)
    Records.REPEAT_CHANCE = 1
    new_driver(); things[CAR].model = "0xE2"
    stop_once({ "license and registration" })
    Records.REPEAT_CHANCE = NEVER
    local p = people()[1]
    T.equal(p.id, first.id); T.equal(p.license, first.license); T.equal(#p.history, 2)
    T.truthy(p.history[2].vehicle_id ~= p.history[1].vehicle_id)
    pick("Let the driver go"); run(5)
end)

T.test("records: somebody who is still around in another car does not sit in a second one", function()
    no_records()
    local before = {}
    for i = 1, 2 do new_driver(); stop_once({ "Let the driver go" }); run(5); before[i] = DRIVER end
    Records.REPEAT_CHANCE = 1
    new_driver()
    for _, h in before do things[h] = { model = "0xD", x = 900, y = 900 } end
    stop_once({ "Let the driver go" })
    Records.REPEAT_CHANCE = NEVER
    T.equal(#people(), 3)
end)

-- the plugin's part: plates[car] is what it reads there
local plates, questions = {}, 0
vise.events.on("lfr:plate", function(id)
    questions += 1
    for h, text in plates do
        local hex = string.gsub(h, ".", function(c) return string.format("%02x", string.byte(c)) end)
        if hex == id then vise.events.emit("lfr:plate.answer", if text == "" then id else id .. " " .. text) end
    end
end)
local function plate_now()
    local h = people()[1].history
    return h[#h].plate
end

T.test("plates: the record has the plate that is on the car, and a made-up one when it cannot be read", function()
    no_records(); new_driver(); plates[CAR] = "FWA 75V"
    stop_once({ "Let the driver go" }); run(5)
    T.equal(plate_now(), "FWA 75V")
    for _, text in { "", "TOO LONG 1", "a\"b", " X" } do
        no_records(); new_driver(); plates[CAR] = text
        stop_once({ "Let the driver go" }); run(5)
        T.truthy(string.match(plate_now(), "^%u%u%u %d%d%d$"), text)
    end
    no_records(); new_driver(); plates[CAR] = nil -- an older plugin
    local before = questions
    stop_once({ "Let the driver go" }); run(5)
    T.truthy(string.match(plate_now(), "^%u%u%u %d%d%d$")); T.equal(questions - before, 2)
end)

T.test("plates: checked while the car pulls over, before any talk, and nothing is on record yet", function()
    no_records(); new_driver(); plates[CAR] = "FWA 75V"
    T.equal(CaseFile.car(), nil)
    things[CAR].x, things[CAR].y, things[ME].seat, things[MINE].y = 0, 15, MINE, 0
    key(); run(1)
    T.equal(CaseFile.car().plate, "FWA 75V"); T.equal(#people(), 0); T.equal(CaseFile.current(), nil)
    key(); run(4)
    T.equal(CaseFile.car(), nil); T.equal(#people(), 0)
end)

T.test("plates: a car that was not ready at first is asked again, and an answer for another car does not count", function()
    no_records(); new_driver(); plates[CAR] = nil
    things[CAR].x, things[CAR].y, things[ME].seat, things[MINE].y = 0, 15, MINE, 0
    key(); run(1)
    vise.events.emit("lfr:plate.answer", string.rep("00", 16) .. " WRONG")
    plates[CAR] = "GOOD 1"
    run(7); walk_up(); prompt.press(); run(0.2); pick("Let the driver go"); run(5)
    T.equal(plate_now(), "GOOD 1")
end)

T.test("plates: the plate decides whether it is the same car, for the same driver and for another one", function()
    no_records(); new_driver(); plates[CAR] = "FWA 75V"
    stop_once({ "Let the driver go" }); run(5)
    plates[CAR] = "OTHER 2"; stop_once({ "Let the driver go" }); run(5)
    local h = people()[1].history
    T.equal(#h, 2); T.truthy(h[1].vehicle_id ~= h[2].vehicle_id); T.equal(plate_now(), "OTHER 2")
    new_driver(); plates[CAR] = "FWA 75V"
    stop_once({ "license and registration" })
    local p = people()[1]
    T.equal(#people(), 2); T.equal(p.history[1].vehicle_id, h[1].vehicle_id)
    T.equal(CaseFile.book().lookupPlate("FWA 75V").status, "match")
    pick("Let the driver go"); run(5)
    plates[CAR] = nil
end)

T.test("records: a file that cannot be used does not touch the stop", function()
    Stop.stop("reload"); Store.set("lfr.records", { version = 99 }); CaseFile.start()
    for _ = 1, 5 do CaseFile.tick() end
    local _, usable = CaseFile.book().status()
    T.equal(usable, false)
    new_driver(); stop_once({ "license and registration", "Give a warning", "Let the driver go" }); run(4); clean()
    T.equal(told[#told], "stop.done")
    T.truthy(table.find(told, "records.no_stop"))
    T.equal(Store.get("lfr.records"), { version = 99 }) -- left as it is
    no_records()
end)

T.test("records: the friendly tone is respectful, the firm one is not rude", function()
    for _, row in { { "neutral", "neutral" }, { "friendly", "respectful" }, { "firm", "neutral" } } do
        no_records(); new_driver()
        key(); run(8); walk_up()
        local case = Talk.new_case(Person.make(math.random), {})
        case.said, case.friendly = 4, if row[1] == "friendly" then 3 else 0
        CaseFile.meet(case, { ped = "", model = "", person = case.person }, "0xE")
        CaseFile.close(case, true)
        T.equal(people()[1].history[1].outcome.treatment, row[2])
        key(); run(4)
    end
end)

T.test("person: from the records the papers show what they say, and what the records do not know is drawn", function()
    local who = { name = "Ann Example", age = 40, personality = "lfr.personality.nervous", license = "license.suspended" }
    local p = Person.again(who, "registration.expired", "insurance.none", function() return 0.999999 end)
    T.equal(p.papers, { "lfr.offense.suspended_license", "lfr.offense.expired_registration", "lfr.offense.no_insurance_coverage" })
    T.equal(p.name, "Ann Example")
    p = Person.again(who, nil, nil, function() return 0.999999 end)
    T.equal(p.registration, "registration.valid"); T.equal(p.insurance, "insurance.valid"); T.equal(#p.papers, 1)
end)

-- the arrest --------------------------------------------------------------------------------------------------------------

local Places = require("lfr/duty/places")
local SUSPENDED = "lfr.offense.suspended_license"
local booked, shown = {}, {}
Events.on("stop.booked", function(e) table.insert(booked, e.charges) end)
Events.on("notice", function(e) shown[e.id] = e.values end)

local function run_name() pick("Radio dispatch"); pick("Run the license"); run(4.5) end -- dispatch answers
local function suspect(chosen) -- at the window, the name is run: the license is suspended
    local make = Person.make
    no_records()
    Person.make = function()
        local p = make(function() return 0.999999 end)
        p.license, p.papers = "license.suspended", { SUSPENDED }
        return p
    end
    new_driver(); key(); run(8); walk_up(); prompt.press(); run(0.2)
    Person.make = make
    pick("license and registration"); T.equal(row("Arrest the driver").enabled, false); run_name()
    for _, text in chosen or {} do pick(text) end
end
local function arrest(setup)
    suspect()
    if setup then setup() end
    pick("Arrest the driver"); pick("Knowingly driving")
end
local function step_up() -- next to the driver, on foot
    things[ME].seat = nil
    local x, y = Native.position(DRIVER)
    things[ME].x, things[ME].y = x + 1, y
    run(1.5)
end
local function cuffed(setup) arrest(setup); run(1); step_up(); prompt.press(); run(0.5) end
local function get_behind_wheel() things[ME].seat = MINE; things[MINE].driver = ME; things[MINE].v = 0
    things[MINE].x, things[MINE].y = things[CAR].x, things[CAR].y - 10 end
local function aboard(setup) cuffed(setup); get_behind_wheel(); run(2) end
local function drive_to(x, y) things[MINE].x, things[MINE].y = x, y; run(0.5) end
local function free() -- the driver has no cuffs, no orders and no mission left
    local o = things[DRIVER]
    T.truthy(not o.cuffs); T.truthy(not o.pose); T.equal(o.arms, nil); T.equal(things[ME].arms, nil) T.equal(anim.held, 0); T.equal(o.mission, false); T.equal(o.blocked, false); T.equal(o.after, nil)
    T.equal(State.now.custody.on, false); T.equal(State.now.custody.car, nil)
    T.truthy(prompt == nil or prompt.gone); T.equal(list, nil); T.equal(things[MINE].door, nil)
    for _, there in blips do T.equal(there, false) end
end

T.test("arrest: out of the car, cuffed, into yours, booked at a station, and on record", function()
    arrest()
    T.equal(told[#told - 1], "arrest.begin"); T.equal(told[#told], "arrest.out")
    T.equal(things[DRIVER].seat, nil)
    T.truthy(not things[DRIVER].cuffs)
    step_up(); T.truthy(prompt and not prompt.gone); prompt.press(); run(0.5)
    T.equal(things[DRIVER].cuffs, true); T.equal(told[#told], "arrest.cuffed")
    things[ME].y += 20; run(3); T.equal(things[DRIVER].y, things[ME].y) -- comes along
    T.equal(people()[1].history[1].outcome.charges, {}) -- not before the booking
    get_behind_wheel(); run(2)
    T.equal(things[MINE].riders[1], DRIVER); T.equal(told[#told], "arrest.aboard")
    T.equal(things[CAR].mission, false); T.equal(things[CAR].brake, false)
    T.equal(State.now.custody.car, MINE)
    local place = Places.list[1]
    things[MINE].v = 20; drive_to(place.x + 10, place.y)
    T.equal(told[#told], "arrest.at_station")
    T.truthy(prompt.gone)
    things[MINE].v = 0; step_up()
    T.truthy(not prompt.gone); prompt.press(); run(0.5)
    T.equal(things[DRIVER].seat, MINE); T.equal(things[MINE].door, 1) -- the door first
    run(0.8); T.equal(things[DRIVER].seat, nil); run(1.7)
    T.equal(things[MINE].door, nil); T.equal(things[DRIVER], nil); T.equal(count("delete"), 1)
    T.equal(told[#told], "arrest.booked"); T.equal(booked[#booked], { SUSPENDED })
    T.truthy(told_name ~= nil and told_name == people()[1].name)
    T.equal(count("let_go", CAR), 1)
    local h = people()[1].history[1]
    T.equal(h.outcome.charges, { SUSPENDED }); T.equal(h.status, "completed")
    T.equal(State.now.custody.on, false)
    for _, there in blips do T.equal(there, false) end
end)

T.test("arrest: only for what allows it, and for all of it when you want", function()
    clean_driver(); T.equal(row("Arrest the driver").enabled, false)
    pick("Pick the reason"); pick("Speeding"); T.equal(row("Arrest the driver").enabled, false)
    pick("Reason for the stop"); pick("Reckless driving"); T.equal(row("Arrest the driver").enabled, true)
    pick("Arrest the driver"); T.equal(#list.rows, 2); pick("Back"); pick("Let the driver go"); run(4)
    suspect({ "Pick the reason", "Reckless driving", "Arrest the driver", "Arrest for all" })
    T.equal(told[#told], "arrest.out")
    step_up(); prompt.press(); run(0.5); get_behind_wheel(); run(2); drive_to(Places.list[1].x, Places.list[1].y)
    step_up(); prompt.press(); run(3)
    T.equal(booked[#booked], { "lfr.offense.reckless_driving", SUSPENDED })
    suspect({ "Write a citation", "Knowingly driving" }) -- one of the two, not both
    T.equal(row("Arrest the driver").enabled, false); pick("Let the driver go"); run(4)
end)

T.test("arrest: who does not get out is put out, and when that fails the stop goes on", function()
    arrest(function() things[DRIVER].stuck = true end)
    run(5); T.equal(things[DRIVER].seat, CAR); run(4); T.equal(things[DRIVER].seat, nil)
    key(); key(); run(4)
    arrest(function() things[DRIVER].stuck, things[DRIVER].glued = true, true end)
    run(13); T.equal(told[#told], "arrest.stuck"); T.equal(State.now.custody.on, false)
    run(1); T.truthy(not prompt.gone); prompt.press(); run(0.2); pick("Let the driver go")
    run(4); T.truthy(things[CAR].v > 2); clean()
end)

T.test("arrest: CUFF is there once they stand, not while they get out", function()
    arrest(function() things[DRIVER].stuck = true end)
    things[DRIVER].stuck = nil; Native.call("PED::_WARP_PED_OUT_OF_VEHICLE", "h->", DRIVER)
    things[ME].seat = nil; things[ME].x, things[ME].y = things[DRIVER].x + 1, things[DRIVER].y
    run(1); T.truthy(prompt == nil or prompt.gone); run(1); T.truthy(not prompt.gone); key(); key(); run(4)
end)

T.test("arrest: they walk to the door, it opens for them and shuts again, and the cuffs stay on", function()
    for _, bones in { false, -0.9, 0.9 } do -- the last is on the wrong side: not believed
        cuffed(function() things[MINE].bones = bones or nil end); get_behind_wheel(); run(0.4)
        local them, car = things[DRIVER], things[MINE]
        T.equal(them.seat, nil); T.equal(car.door, 1); T.equal(them.pose, true)
        T.truthy(math.abs(them.x - car.x - (if bones == -0.9 then -1.7 else -1.9)) < 0.001)
        run(1.4); T.equal(car.riders[1], DRIVER); T.equal(car.door, nil); T.equal(them.cuffs, true); T.equal(them.pose, true)
        key(); key(); run(1); free()
    end
    cuffed(); get_behind_wheel(); run(0.4); T.equal(things[MINE].door, 1)
    things[ME].seat = nil; things[MINE].driver = nil; run(0.4) -- you get out again meanwhile
    T.equal(things[MINE].door, nil); T.equal(things[DRIVER].seat, nil)
    get_behind_wheel(); run(0.4); T.equal(things[MINE].door, 1); key(); key(); run(20); free()
    aboard(function() things[MINE].stiff = true end); T.equal(things[MINE].riders[1], DRIVER) -- a door that does not swing by itself
    key(); key(); run(1); free()
    aboard(function() things[MINE].doorless = true end); T.equal(things[MINE].riders[1], DRIVER)
    T.equal(count("VEHICLE::SET_VEHICLE_DOOR_OPEN"), 0); key(); key(); run(1); free()
end)

local OFFICER_CLIP, PRISONER_CLIP = 0xD72BA5E0, 0x3929A597 -- of the whole arrest
local HAND_CLIP = 0x70DE28AD -- your hand on their arm

local function at_back_door(setup) -- in cuffs, and you stand at the left back door of your car
    anim.there, anim.loaded = true, true
    cuffed(setup); run(8); State.now.kit.car = MINE
    things[MINE].driver, things[MINE].v = nil, 0
    things[ME].seat, things[ME].x, things[ME].y = nil, things[MINE].x - 2, things[MINE].y - 1
    things[DRIVER].x, things[DRIVER].y = things[ME].x - 1, things[ME].y
    run(0.5)
end

T.test("arrest: you open the back door, they climb in with their arms held back, and it shuts", function()
    at_back_door(); T.truthy(not prompt.gone)
    local them, car, me = things[DRIVER], things[MINE], things[ME]
    prompt.press(); T.truthy(prompt.gone); T.equal(them.seat, nil)
    T.equal(them.arms, 0x71C21326) -- from the start, also while they wait
    run(0.5); T.equal(car.door, 1); T.equal(them.seat, nil); T.truthy(count("PAD::DISABLE_CONTROL_ACTION") > 0)
    local before = #calls
    run(1)
    local arms = {}
    for i = before + 1, #calls do
        if calls[i][1] == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then arms[calls[i][2]] = buffer.readu32(calls[i][3], 0x0C) end
    end
    T.equal(arms, { [ME] = HAND_CLIP }) -- your hand is on them
    run(0.5); T.equal(car.riders[1], DRIVER); T.equal(told[#told], "arrest.aboard"); T.equal(car.door, nil)
    T.equal(them.arms, nil); T.equal(me.arms, nil); T.equal(me.seat, nil); T.equal(them.cuffs, true)
    local blocked = count("PAD::DISABLE_CONTROL_ACTION"); run(1); T.equal(count("PAD::DISABLE_CONTROL_ACTION"), blocked)
    key(); key(); run(1); free()
end)

T.test("arrest: at a station with your car beside you it is the booking, not the car", function()
    at_back_door(function()
        local place = Places.list[1]
        things[MINE].x, things[MINE].y = place.x, place.y
    end)
    T.truthy(not prompt.gone); T.equal(prompt.at, nil)
    key(); key(); run(20); free()
end)

local function at_back_seat(setup) -- the same, and the car knows where its seat is
    at_back_door(setup); things[MINE].back_seat = { -0.4, -0.7 }
end

T.test("arrest: behind the driver's side you seat them like the game's own officers", function()
    at_back_seat(); prompt.press(); run(1)
    local them, car, me = things[DRIVER], things[MINE], things[ME]
    T.equal(me.clip, OFFICER_CLIP); T.equal(them.clip, PRISONER_CLIP); T.equal(them.arms, nil)
    for _, o in { me, them } do T.truthy(math.abs(o.from - 11) < 0.001) end
    T.truthy(math.abs(me.x - car.x + 0.4 + 1.31) < 0.001 and math.abs(me.y - car.y + 0.7 + 0.04) < 0.001, "you at the door")
    T.truthy(math.abs(them.x - car.x + 0.4 + 1.07) < 0.001 and math.abs(them.y - car.y + 0.7 + 0.44) < 0.001, "they next to you")
    T.truthy(math.abs(me.hx + math.sin(2.97)) < 0.001 and math.abs(them.hx + math.sin(-2.83)) < 0.001, "turned to it")
    T.equal(car.door, nil); run(1); T.equal(car.door, 1); run(5); T.equal(them.seat, nil); T.truthy(car.widest > 0.95)
    run(0.6); T.equal(them.seat, MINE); T.equal(car.riders[1], DRIVER); T.equal(told[#told], "arrest.cuffed") -- the door is still open
    T.equal(car.door, 1); run(1.6); T.truthy(math.abs(me.from - 23) < 0.001)
    run(1.3); T.equal(told[#told], "arrest.aboard"); T.equal(car.door, nil)
    T.equal(me.clip, nil); T.equal(me.seat, nil); T.equal(them.cuffs, true)
    T.equal(count("VEHICLE::SET_VEHICLE_DOOR_OPEN"), 0); T.equal(count("TASK::TASK_ENTER_VEHICLE", DRIVER), 0)
    key(); key(); run(1); free()
    T.wait(0); at_back_seat(function() things[MINE].stiff = true end); prompt.press(); run(3) -- a door that does not swing
    T.equal(things[MINE].door, 1); run(8); T.equal(told[#told], "arrest.aboard"); key(); key(); run(1); free()
end)

T.test("arrest: seating that breaks off goes on in the plainer way", function()
    local cases = {
        { 0, function() Settings.set("arrest_animation", false) end, 4 },
        { 0, function() things[MINE].back_seat = { 0.4, -0.7 } end, 4 }, -- on the wrong side: not believed
        { 0, function() things[MINE].doorless = true end, 4 },
        { 0, function() anim.loaded = false end, 4 },
        { 0, function() things[ME].clumsy = true; things[ME].x -= 1; things[ME].y -= 1 end, 16 }, -- you do not get to the door
        { 0, function() things[ME].z = 3 end, 5 },
        { 0, function() refuse["MISC::GET_HEADING_FROM_VECTOR_2D"] = true end, 5 },
        { 0, function() refuse["TASK::PLAY_ENTITY_SCRIPTED_ANIM"] = true end, 5 },
        { 2, function() refuse["ENTITY::IS_ENTITY_PLAYING_ANIM"] = true end, 4 },
        { 3, function() things[ME].clip = nil end, 4 },
        { 6.5, function() things[DRIVER].clip = nil end, 4 },
        { 3, function() things[DRIVER].unseatable = true; things[DRIVER].later = true end, 9 },
    }
    for i, case in cases do
        T.wait(0); at_back_seat()
        if case[1] > 0 then prompt.press(); run(case[1]) end
        case[2](); T.equal(things[DRIVER].seat, nil)
        if case[1] == 0 then prompt.press() end
        run(case[3]); T.equal(things[MINE].riders and things[MINE].riders[1], DRIVER, "case " .. i); T.equal(things[ME].seat, nil)
        T.equal(told[#told], "arrest.aboard"); T.equal(things[MINE].door, nil); T.equal(things[ME].clip, nil)
        Settings.set("arrest_animation", true); key(); key(); run(1); free()
    end
end)

T.test("arrest: whatever goes wrong at the back door, they get in all the same", function()
    local cases = {
        { function() things[MINE].stiff = true end, 4 }, -- a door that does not swing
        { function() things[ME].clumsy = true end, 8 }, -- you do not step aside
        { function() anim.loaded = false end, 4 },
        { function() things[MINE].doorless = true end, 4 },
        { function() refuse["TASK::PLAY_ENTITY_SCRIPTED_ANIM"] = true end, 4 },
        { function() refuse["VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO"] = true end, 4 },
        { function() things[DRIVER].clumsy = true end, 9 }, -- put there
    }
    for _, case in cases do
        T.wait(0); at_back_door(); case[1](); prompt.press(); run(case[2])
        T.equal(things[MINE].riders[1], DRIVER); T.equal(things[ME].seat, nil); T.equal(things[MINE].door, nil)
        T.equal(told[#told], "arrest.aboard"); key(); key(); run(1); free()
    end
    at_back_door(); things[DRIVER].clumsy = true; prompt.press(); run(3); things[DRIVER].clumsy = nil; things[DRIVER].y -= 6
    T.equal(things[DRIVER].seat, nil); run(2.5); T.equal(things[MINE].riders[1], DRIVER) -- told a second time
    T.equal(count("PED::SET_PED_INTO_VEHICLE"), 0); key(); key(); run(1); free()
    at_back_door(); things[DRIVER].clumsy, things[DRIVER].unseatable = true, true; prompt.press(); run(12) -- a seat that does not work
    T.equal(things[DRIVER].seat, nil); T.equal(things[MINE].door, nil); T.truthy(not prompt.gone); key(); key(); run(20); free()
    at_back_door(); things[MINE].riders = { OTHER_DRIVER }; T.equal(prompt.text, "PUT IN CAR"); run(0.5); T.equal(prompt.text, "SEARCH"); key(); key(); run(20); free() -- taken
end)

T.test("arrest: whatever ends it at the back door, you are free and the door is shut", function()
    local endings = {
        function() key(); key() end,
        function() State.now.duty.on = false; Events.emit("duty.changed", { on = false }) end,
        function() things[ME].dead = true; run(0.5) end,
        function() Events.emit("module.failed", "stop") end,
        function() Stop.stop("reload") end,
    }
    for _, after in { 0.5, 3, 6.5, 7.8 } do -- in the middle of being seated
        for _, ending in endings do
            T.wait(0); at_back_seat(); prompt.press(); run(after)
            local inside = things[DRIVER].seat
            T.equal(inside ~= nil, after > 7); ending(); run(20)
            if things[ME].dead then things[ME].clip = nil end
            T.equal(things[ME].clip, nil); T.equal(things[DRIVER].clip, nil); T.truthy(things[DRIVER].seat ~= MINE); free()
        end
        T.wait(0); at_back_seat(); prompt.press(); run(after); things[DRIVER].dead = true; run(0.5)
        T.equal(told[#told], "arrest.gone"); T.equal(things[ME].clip, nil); T.equal(things[MINE].door, nil); T.equal(anim.held, 0)
    end
    for _, after in { 0, 0.5, 1.9 } do
        for _, ending in endings do
            T.wait(0); at_back_door(function() things[DRIVER].clumsy = true end)
            things[DRIVER].x, things[DRIVER].y = things[ME].x - 1, things[ME].y
            prompt.press(); run(after); ending(); run(20)
            if things[ME].dead then things[ME].arms = nil end
            free()
        end
        T.wait(0); at_back_door(); prompt.press(); run(math.min(after, 1.5)); things[MINE].v = 5 -- somebody drives it away
        things[MINE].driver = OTHER_DRIVER; run(0.5); T.equal(things[MINE].door, nil); T.equal(things[ME].arms, nil); key(); key(); run(20)
    end
    State.now.kit.car = nil; anim.there = false
end)

T.test("arrest: who does not get into your car is put there, in the next seat if one does not work", function()
    aboard(function() things[DRIVER].clumsy, things[DRIVER].unseatable = true, true end)
    T.equal(things[DRIVER].seat, nil); run(60)
    T.equal(things[MINE].riders[2], DRIVER)
    key(); key(); run(1); free()
end)

T.test("arrest: a car without a free seat is said once, and another one is taken", function()
    aboard(function() things[MINE].places = 0 end)
    T.equal(told[#told], "arrest.no_seat")
    local n = #told; run(5); T.equal(#told, n)
    things[ME].seat = nil; step_up(); things[MINE].places = nil; get_behind_wheel(); run(2)
    T.equal(told[#told], "arrest.aboard"); key(); key(); run(1); free()
end)

T.test("arrest: the key asks once more, not while you drive, and the driver walks back to the car and drives on", function()
    cuffed(); key(); T.equal(told[#told], "arrest.sure"); T.equal(things[DRIVER].cuffs, true)
    run(8); key(); T.equal(told[#told], "arrest.sure") -- too late, it asks again
    key(); T.equal(told[#told], "arrest.freed"); run(5)
    T.equal(things[CAR].driver, DRIVER); T.truthy(things[CAR].v > 2); clean(); free()
    T.equal(people()[1].history[1].outcome.charges, {})
    aboard(); things[MINE].v = 10; key(); key(); T.equal(told[#told], "arrest.moving"); T.equal(things[DRIVER].seat, MINE)
    things[MINE].v = 0; key(); key(); T.equal(told[#told], "arrest.freed"); T.equal(things[DRIVER].seat, nil); free()
end)

T.test("arrest: set free, who does not get back to the car is put in it, and who cannot is let go on foot", function()
    cuffed(function() things[DRIVER].clumsy = true end); key(); key()
    run(10); T.equal(things[CAR].driver, nil); T.equal(things[DRIVER].mission, true)
    run(10); T.equal(things[CAR].driver, DRIVER); T.truthy(things[CAR].v > 2); clean(); free()
    cuffed(function() things[DRIVER].clumsy = true end); key(); key(); things[CAR].driver = OTHER_DRIVER
    things[OTHER_DRIVER] = { model = "0xD", seat = CAR }; run(20)
    T.equal(things[CAR].driver, OTHER_DRIVER); T.equal(things[CAR].mission, false); free()
end)

T.test("arrest: whatever ends it from outside, nobody stays cuffed and nothing stays ours", function()
    local endings = {
        function() State.now.duty.on = false; Events.emit("duty.changed", { on = false }) end,
        function() things[ME].dead = true; run(0.5) end,
        function() Events.emit("module.failed", "stop") end,
        function() Stop.stop("reload") end,
    }
    for _, at in { arrest, cuffed, aboard } do
        for _, ending in endings do
            T.wait(0); at(); ending(); run(20); free()
            T.equal(things[CAR].mission, false); T.equal(things[CAR].brake, false)
            T.truthy(things[DRIVER].seat ~= MINE)
            T.equal(people()[1].history[1].status, "interrupted")
            T.equal(people()[1].history[1].outcome.charges, {})
        end
    end
end)

T.test("arrest: a prisoner who dies, disappears or is left behind", function()
    for _, at in { arrest, cuffed, aboard } do
        at(); things[DRIVER].dead = true; run(0.5)
        T.equal(told[#told], "arrest.gone"); T.equal(things[DRIVER].mission, false); T.equal(things[CAR].mission, false)
        at(); things[DRIVER] = nil; local before = #calls; run(0.1)
        T.equal(told[#told], "arrest.gone"); T.equal(things[CAR].mission, false)
        for i = before + 1, #calls do T.truthy(calls[i][2] ~= DRIVER) end
    end
    cuffed(); things[ME].y += 900; refuse["TASK::TASK_GO_TO_ENTITY"] = true; run(10)
    T.equal(told[#told], "arrest.too_far"); run(20); free()
    aboard(); things[DRIVER].seat = nil; things[MINE].riders = {}; things[DRIVER].x, things[DRIVER].y = things[MINE].x, things[MINE].y
    run(3); T.equal(things[MINE].riders[1], DRIVER) -- got out by themselves: back in
    key(); key(); run(1); free()
end)

T.test("arrest: without the game's handcuffs it goes on", function()
    suspect(); refuse["PED::SET_ENABLE_HANDCUFFS"] = true
    pick("Arrest the driver"); pick("Knowingly driving"); run(1); step_up(); prompt.press(); run(0.5)
    get_behind_wheel(); run(2); T.equal(told[#told], "arrest.aboard"); key(); key(); run(1); free()
end)

T.test("arrest: whatever goes wrong with getting out at the station, they are booked, or free when it ends before", function()
    local function at_station(setup)
        aboard(); drive_to(Places.list[1].x, Places.list[1].y); step_up(); setup(); prompt.press()
    end
    at_station(function() things[DRIVER].stuck = true end); run(4); T.equal(things[DRIVER].seat, MINE)
    run(3); T.equal(things[DRIVER], nil); T.equal(told[#told], "arrest.booked"); T.equal(things[MINE].door, nil) -- put out
    at_station(function() things[DRIVER].stuck, things[DRIVER].glued = true, true end)
    run(8); T.equal(told[#told], "arrest.booked"); T.equal(things[MINE].door, nil); T.equal(State.now.custody.on, false)
    at_station(function() things[MINE].doorless = true end); run(3); T.equal(told[#told], "arrest.booked")
    anim.there, anim.loaded = true, true
    cuffed(); run(8); get_behind_wheel(); run(3); T.equal(things[DRIVER].seat, MINE)
    drive_to(Places.list[1].x, Places.list[1].y); step_up(); prompt.press(); run(1.3)
    T.equal(things[DRIVER].seat, nil); T.equal(things[DRIVER].arms, 0x71C21326); run(2); T.equal(things[DRIVER], nil)
    anim.there = false
    for _, after in { 0.4, 1.4 } do
        at_station(function() end); run(after); key(); key(); run(2)
        T.equal(things[MINE].door, nil); T.equal(things[DRIVER].arms, nil); T.equal(things[DRIVER].seat, nil); free()
    end
end)

T.test("arrest: once booked they walk into the station, and nothing undoes the booking", function()
    local place = Places.list[1]
    local function walking()
        aboard(); drive_to(place.x + 20, place.y); step_up(); things[DRIVER].slow = true; prompt.press(); run(3)
        T.equal(told[#told], "arrest.booked"); T.truthy(things[DRIVER]); T.equal(things[DRIVER].seat, nil); T.equal(things[DRIVER].cuffs, true)
        T.equal(State.now.custody.on, false); T.equal(things[MINE].door, nil); T.equal(count("let_go", DRIVER), 0)
    end
    local before = #booked
    walking(); run(5); T.truthy(things[DRIVER]); things[DRIVER].x, things[DRIVER].y = place.x + 1, place.y; run(0.5); T.equal(things[DRIVER], nil)
    walking(); things[MINE].v = 5; run(30); T.truthy(things[DRIVER]) -- you may drive off meanwhile
    run(11); T.equal(things[DRIVER], nil) -- never got there
    walking(); things[DRIVER] = nil; run(1)
    walking(); State.now.duty.on = false; Events.emit("duty.changed", { on = false }); run(1); T.truthy(things[DRIVER]); run(40); T.equal(things[DRIVER], nil)
    State.now.duty.on = true
    walking(); Stop.stop("reload"); T.equal(things[DRIVER], nil)
    T.equal(#booked, before + 5)
end)

T.test("arrest: the next time you see on file that they were arrested", function()
    aboard(); drive_to(Places.list[1].x, Places.list[1].y); step_up(); prompt.press(); run(3)
    local id = people()[1].id
    local case = Talk.new_case(Person.make(math.random), {})
    CaseFile.meet(case, { ped = "", model = "", person = case.person, record = id }, "0xE")
    T.equal(case.before, { stops = 1, warnings = 0, citations = 0, arrests = 1 }); T.equal(case.again, "bad")
    CaseFile.close(case, true)
end)

-- to court -----------------------------------------------------------------------------------------------------------------

local closed = {}
Events.on("case.closed", function(c) table.insert(closed, c) end)

T.test("court: a citation goes there with how you know of it: seen, or measured, and seen as well when they still race", function()
    for i, x in { { 29, "observation" }, { 5, "measurement", 60, 35 }, { 30, "measurement", 66, 35, "observation" } } do
        no_records(); clean_driver(); key(); run(4)
        local of = Radar.of
        if x[3] then Radar.of = function() return { car = CAR, mph = x[3], limit = x[4], line = x[4], over = true, at = 0 } end end
        new_driver(); things[CAR].v = x[1]; key(); Radar.of = of
        run(12); walk_up(); prompt.press(); run(0.2)
        table.clear(closed)
        if i == 1 then pick("reason for the stop"); pick("Speeding") end
        pick("Write a citation"); pick("Speeding"); pick("Let the driver go")
        T.equal(#closed, 1); T.equal(closed[1].citations[1].id, "lfr.offense.speeding"); T.equal(closed[1].charges, {})
        T.equal(closed[1].proof["lfr.offense.speeding"], { x[2], x[5] })
        T.equal(closed[1].person, people()[1].id); T.equal(closed[1].name, people()[1].name)
        run(4)
    end
end)

T.test("court: a warning or nothing does not go there, an arrest does once they are booked, with the check as evidence", function()
    table.clear(closed)
    clean_driver(); pick("Give a warning"); pick("Let the driver go"); run(4)
    cuffed(); key(); key(); run(5)
    T.equal(closed, {})
    aboard(); drive_to(Places.list[1].x, Places.list[1].y); step_up(); prompt.press(); run(3)
    T.equal(#closed, 1); T.equal(closed[1].charges, { SUSPENDED }); T.equal(closed[1].proof[SUSPENDED], { "record" })
end)

T.test("court: a warrant comes back with the name, is enough for an arrest, and is served by the booking", function()
    no_records()
    local make = Person.make
    Person.make = function() return make(function() return 0.999999 end) end
    new_driver(); key(); run(8); walk_up(); prompt.press(); run(0.2)
    Person.make = make
    CaseFile.book().setWarrant(people()[1].id, { status = "active", reference = "c-000000007" })
    pick("license and registration"); T.equal(row("Arrest the driver").enabled, false)
    run_name(); T.equal(shown["talk.can_arrest"].offense, "Active warrant")
    local answer = string.lower(spoken[#spoken])
    T.truthy(string.find(answer, "license is valid", 1, true) and string.find(answer, "confirm", 1, true))
    T.equal(string.find(answer, "possible", 1, true), nil)
    T.equal(string.find(answer, "no flags", 1, true), nil)
    table.clear(closed)
    pick("Arrest the driver"); pick("Active warrant"); run(1)
    step_up(); prompt.press(); run(0.5); get_behind_wheel(); run(2)
    drive_to(Places.list[1].x, Places.list[1].y); step_up(); prompt.press(); run(3)
    T.equal(told[#told], "arrest.booked"); T.equal(shown["arrest.booked"].charges, "Active warrant")
    local p = people()[1]
    T.equal(p.warrant, { status = "cleared", reference = "c-000000007" })
    T.equal(p.history[1].outcome.warrant_arrest, true); T.equal(p.history[1].outcome.charges, {}); T.equal(closed, {})
end)

T.test("warrants: a possible match or a changed reference never unlocks an arrest", function()
    T.wait(0)
    no_records(); clean_driver(); pick("license and registration")
    local b, id = CaseFile.book(), people()[1].id
    b.setWarrant(id, { status = "possible", reference = "A" })
    run_name()
    local answer = spoken[#spoken]
    T.truthy(string.find(answer, "license is valid", 1, true) and string.find(answer, "not confirmed", 1, true))
    T.equal(row("Arrest the driver").enabled, false)
    b.setWarrant(id, { status = "active", reference = "A" })
    Lookup.run("name", "radio"); run(1)
    b.setWarrant(id, { status = "active", reference = "B" }); run(4)
    T.equal(Lookup.person.warrant, "possible")
    T.equal(row("Arrest the driver").enabled, false)
    run_name(); pick("Arrest the driver")
    b.setWarrant(id, { status = "cleared", reference = "B" })
    pick("Active warrant") -- the old row still on the screen must recheck the warrant
    T.equal(State.now.custody.on, false)
    T.equal(row("Arrest the driver").enabled, false)
    run_name()
    T.equal(Lookup.person.warrant, "cleared")
    T.truthy(string.find(spoken[#spoken], "No active warrant", 1, true))
    pick("Let the driver go"); run(4)
end)

T.test("warrants: a changed subject gets no return and a late clearance prevents a warrant-only booking", function()
    T.wait(0)
    no_records(); clean_driver(); pick("license and registration")
    local b, id = CaseFile.book(), people()[1].id
    b.setWarrant(id, { status = "active", reference = "A" })
    Lookup.run("name", "radio"); run(1)
    local c = CaseFile.case()
    local original = c.person
    c.person = table.clone(original) -- even somebody with the same name and age must run separately
    run(4)
    T.equal(Lookup.person, nil); T.equal(c.ran.name, nil)
    c.person = original
    run_name(); pick("Arrest the driver"); pick("Active warrant"); run(1)
    step_up(); prompt.press(); run(0.5); get_behind_wheel(); run(2)
    drive_to(Places.list[1].x, Places.list[1].y); step_up(); prompt.press()
    local n = #booked
    b.setWarrant(id, { status = "cleared", reference = "A" }); run(3)
    T.equal(told[#told], "arrest.warrant_changed"); T.equal(#booked, n)
    T.equal(count("delete", DRIVER), 0); T.equal(State.now.custody.on, false)
    T.equal(people()[1].history[1].outcome.warrant_arrest, false)
end)

T.test("warrants: booking on another charge does not serve an unchecked warrant", function()
    T.wait(0)
    aboard()
    local id = people()[1].id
    CaseFile.book().setWarrant(id, { status = "active", reference = "B" })
    drive_to(Places.list[1].x, Places.list[1].y); step_up(); prompt.press(); run(3)
    local p = people()[1]
    T.equal(p.warrant, { status = "active", reference = "B" })
    T.equal(p.history[1].outcome.warrant_arrest, false)
    T.equal(p.history[1].outcome.charges, { SUSPENDED })
end)

-- the animation of the cuffing --------------------------------------------------------------------------------------------

local function pressed(setup) -- the game has the clips, and CUFF was just pressed
    anim.there, anim.loaded, anim.stiff, anim.push = true, true, false, 0
    arrest(); run(1); step_up()
    if setup then setup() end
    prompt.press()
end
local function plain() -- cuffs on, no clip left, nothing asked for
    T.equal(things[DRIVER].cuffs, true); T.equal(things[DRIVER].pose, true); T.equal(told[#told], "arrest.cuffed"); anim.push = 0
    T.equal(things[ME].clip, nil); T.equal(things[DRIVER].clip, nil); T.equal(anim.held, 3) -- the arms, and the way into the car
end

T.test("cuffing: both play their part from the right places, then the cuffs are on", function()
    pressed(); T.equal(anim.held, 1)
    local x, y = things[ME].x, things[ME].y
    local stood = things[DRIVER].x
    run(0.3); T.equal(things[ME].clip, nil); T.equal(things[DRIVER].x, stood) -- nobody is moved before the weapon is away
    T.truthy(count("PAD::DISABLE_CONTROL_ACTION") > 0)
    T.equal(count("TASK::TASK_TURN_PED_TO_FACE_ENTITY"), 2)
    run(0.8); T.equal(things[ME].clip, OFFICER_CLIP); T.equal(things[DRIVER].clip, PRISONER_CLIP)
    local me, them = things[ME], things[DRIVER]
    T.equal({ me.x, me.y }, { x, y }) -- you are not moved
    local dx, dy = them.x - x, them.y - y
    T.truthy(math.abs(dx * me.hy - dy * me.hx - 0.346) < 0.001, "to the right of you")
    T.truthy(math.abs(dx * me.hx + dy * me.hy - 0.871) < 0.001, "at arm's length")
    T.truthy(me.hx * them.hx + me.hy * them.hy < -0.99, "facing you")
    for _, o in { me, them } do T.truthy(math.abs(o.from - 2.5) < 0.001); T.equal(o.long, 2.75) end
    T.truthy(dx < 0 and math.abs(dy) < 0.001) -- on the side where they stood
    run(2.2); T.truthy(not them.cuffs); run(0.8); plain()
    local blocked = count("PAD::DISABLE_CONTROL_ACTION"); run(1); T.equal(count("PAD::DISABLE_CONTROL_ACTION"), blocked)
    get_behind_wheel(); run(2); T.equal(told[#told], "arrest.aboard"); key(); key(); run(1); free()
end)

T.test("cuffing: the manual fallback still works for unavailable clips at arm's length", function()
    local cases = {
        { 0, function() anim.loaded = false end, 2.5 },
        { 0, function() anim.stiff = true; things[DRIVER].hx, things[DRIVER].hy = 0, -1 end, 2 },
        { 0, function() anim.push = 0.4 end, 2 },
        { 0, function() refuse["MISC::GET_HEADING_FROM_VECTOR_2D"] = true end, 1.2 },
        { 0, function() refuse["TASK::PLAY_ENTITY_SCRIPTED_ANIM"] = true end, 1.4 },
    }
    for _, case in cases do
        T.wait(0)
        if case[1] == 0 then pressed(case[2]) else pressed(); run(case[1]); case[2]() end
        run(case[3]); plain(); key(); key(); run(20); free()
    end
    anim.there = false; cuffed(); plain(); key(); key(); run(20)
end)

T.test("cuffing: losing contact interrupts the action and a new attempt can finish", function()
    for _, why in { "clip", "read", "car", "walk", "distance", "height", "fall" } do
        T.wait(0)
        pressed()
        run(1.4)
        local me, them = things[ME], things[DRIVER]
        local x = me.x
        T.equal(me.clip, OFFICER_CLIP)
        T.equal(them.clip, PRISONER_CLIP)
        if why == "clip" then them.clip = nil
        elseif why == "read" then refuse["ENTITY::IS_ENTITY_PLAYING_ANIM"] = true
        elseif why == "car" then me.seat = MINE
        elseif why == "walk" then anim.stick = 0.9
        elseif why == "distance" then me.x += 4
        elseif why == "height" then me.z = 3
        else them.fallen_during_arrest = true end
        run(1.2)
        T.truthy(not them.cuffs, why)
        T.equal(me.clip, nil)
        T.equal(them.clip, nil)
        T.equal(count("TASK::_CUFF_PED"), 0)
        me.x, me.z, me.seat, anim.stick = x, nil, nil, 0
        refuse["ENTITY::IS_ENTITY_PLAYING_ANIM"], them.fallen_during_arrest = nil, false
        step_up()
        T.truthy(prompt and not prompt.gone)
        prompt.press()
        run(4.5)
        plain()
        T.equal(count("TASK::_CUFF_PED"), 1)
        key(); key(); run(20); free()
    end
    anim.there = false
end)

T.test("cuffing: one missing playback sample does not abort a healthy pair", function()
    pressed()
    run(1.3)
    refuse["ENTITY::IS_ENTITY_PLAYING_ANIM"] = true
    run(0.1)
    refuse["ENTITY::IS_ENTITY_PLAYING_ANIM"] = nil
    run(3)
    plain()
    key(); key(); run(20); free()
    anim.there = false
end)

T.test("cuffing: a stale press cannot apply cuffs through a floor even in manual mode", function()
    Settings.set("arrest_animation", false)
    pressed(function() things[ME].z = 3 end)
    run(0.5)
    T.truthy(not things[DRIVER].cuffs)
    T.equal(count("TASK::_CUFF_PED"), 0)
    things[ME].z = nil
    step_up(); prompt.press(); run(0.3)
    plain()
    key(); key(); run(20); free()
    Settings.set("arrest_animation", true)
    anim.there = false
end)

T.test("cuffing: about in place is good enough, as the game left them on 2026-12-27", function()
    pressed(function() anim.push = 0.17 end); run(1.3)
    T.equal(things[ME].clip, OFFICER_CLIP); T.equal(things[DRIVER].clip, PRISONER_CLIP)
    run(6.5); plain(); key(); key(); run(20); free()
end)

T.test("cuffing: the setting turns it off", function()
    Settings.set("arrest_animation", false)
    pressed(); T.equal(anim.held, 3); run(0.2); plain(); key(); key(); run(20); free()
    Settings.set("arrest_animation", true)
end)

T.test("cuffing: whatever ends the arrest meanwhile ends the animation", function()
    local endings = {
        function() key(); key() end,
        function() State.now.duty.on = false; Events.emit("duty.changed", { on = false }) end,
        function() things[ME].dead = true; run(0.5) end,
        function() Events.emit("module.failed", "stop") end,
        function() Stop.stop("reload") end,
    }
    for _, after in { 0, 0.3, 3 } do
        for _, ending in endings do
            T.wait(0); pressed(); run(after); ending()
            if not things[ME].dead then T.equal(things[ME].clip, nil) end
            T.equal(things[DRIVER].clip, nil); run(20); free()
        end
        pressed(); run(after); things[DRIVER].dead = true; run(0.1)
        T.equal(told[#told], "arrest.gone"); T.equal(things[ME].clip, nil); T.equal(anim.held, 0)
        pressed(); run(after); things[DRIVER] = nil; run(0.1); T.equal(things[ME].clip, nil); T.equal(anim.held, 0)
    end
    anim.there = false
end)

-- tests and searches ------------------------------------------------------------------------------------------------------

local DUI, DRUGS, GUN = "lfr.offense.dui", "lfr.offense.drug_possession", "lfr.offense.unlawful_concealed_firearm"
-- A driver of that profile, at the window with the list open. wish: what they do, over what the draws would give.
local FRIENDLY = "lfr.personality.friendly"
local function meet(profile, wish)
    wish = wish or {}
    local first, sum = nil, 0
    for _, p in Data.profiles do
        if p.id == "lfr.evidence.profile." .. profile then first = sum + p.weight / 2 end
        sum += p.weight
    end
    T.truthy(first, profile)
    draws = { first, 0.5, 0.999 } -- profile, alcohol, drugs at work in them
    local function add(n) table.insert(draws, n) end
    for _ in Data.items do add(0.999); add(if wish.in_view then 0 else 0.999) end
    for _ in Data.clues do add(if wish.signs then 0 else 0.999) end
    for _ = 1, 2 do add(if wish.refuses then 0 else 0.999) end
    for _ = 1, 3 do add(if wish.refuses then 0 else 0.999); add(if wish.fails then 0 else 0.999) end
    add(if wish.refuses then 0 else 0.999)
    local make = Person.make
    no_records()
    Person.make = function()
        local p = make(function() return 0.999999 end)
        p.personality = FRIENDLY
        return p
    end
    new_driver(); key(); run(8); walk_up(); prompt.press(); run(0.2)
    Person.make, draws = make, { 0 }
end
local function grey(text) T.equal(row(text).enabled, false, text) end
local function step_out()
    pick("step out"); run(1)
    T.equal(things[DRIVER].seat, nil); T.equal(told[#told], "stop.stepped_out")
    step_up(); prompt.press(); run(0.2)
end
local function open_checks(profile, wish) meet(profile, wish); pick("Sobriety tests and searches") end

T.test("checks: a sober driver passes, nothing is found, and they drive on", function()
    open_checks("sober"); T.equal(#list.rows, 10)
    for _, text in { "Eye test", "Breath test", "Walk and turn", "Stand on one leg" } do grey(text .. ": they must step out first") end
    grey("Search the driver"); grey("Search the car")
    pick("Ask to search the car"); T.truthy(row("Ask to search the car: they agreed"))
    grey("Search the car: they must step out first")
    step_out() -- the list opens on the same page again
    pick("Eye test"); T.truthy(row("Eye test: nothing unusual")); grey("Eye test")
    pick("Breath test"); T.truthy(row("Breath test: 0.000"))
    Settings.set("check_animation", false)
    pick("Walk and turn"); grey("Walk and turn: nothing unusual")
    pick("one leg"); grey("Stand on one leg: nothing unusual")
    Settings.set("check_animation", true)
    pick("Search the car: they agreed"); grey("Search the car: done")
    grey("Search the driver: needs their yes")
    pick("Back"); T.equal(row("Arrest the driver").enabled, false); T.equal(row("Write a citation").enabled, false)
    pick("Let the driver go"); run(5)
    T.equal(things[CAR].driver, DRIVER); T.truthy(things[CAR].v > 2); clean()
end)

T.test("checks: drunk without a breath number takes a sign and two failed tests, then the arrest goes on from next to the car", function()
    meet("alcohol_over_limit", { signs = true, fails = true })
    T.truthy(shown["talk.seen"].offenses:find("Smell of alcohol", 1, true))
    T.equal(row("Arrest the driver").enabled, false)
    pick("Sobriety tests and searches"); step_out(); pick("Eye test"); T.truthy(row("Eye test: signs found")); grey("Search the car")
    Settings.set("check_animation", false); pick("Walk and turn"); Settings.set("check_animation", true)
    T.equal(told[#told], "talk.can_arrest"); T.truthy(row("Search the car: you have a reason").enabled)
    pick("Back"); pick("Arrest the driver"); pick("Driving under the influence"); run(1)
    T.equal(told[#told], "arrest.out"); T.equal(count("TASK::TASK_LEAVE_ANY_VEHICLE"), 1)
    step_up(); prompt.press(); run(0.5); T.equal(things[DRIVER].cuffs, true)
    get_behind_wheel(); run(2); drive_to(Places.list[1].x, Places.list[1].y); step_up(); prompt.press(); run(3)
    T.equal(booked[#booked], { DUI }); T.equal(people()[1].history[1].outcome.charges, { DUI })
end)

T.test("checks: a breath number over the limit is enough", function()
    open_checks("alcohol_over_limit"); step_out(); pick("Breath test"); T.truthy(row("Breath test: 0.150"))
    pick("Back"); T.equal(row("Arrest the driver").enabled, true); pick("Let the driver go"); run(5); clean()
end)

T.test("checks: who refuses everything gives no reason by that", function()
    open_checks("possession_vehicle", { refuses = true })
    step_out(); pick("Eye test"); T.truthy(row("Eye test: refused")); pick("Breath test"); pick("Ask to search the car")
    pick("Ask to search the driver"); grey("Search the car: needs"); grey("Search the driver: needs")
    pick("Back"); T.equal(row("Arrest the driver").enabled, false); pick("Let the driver go"); run(5); clean()
end)

T.test("checks: drugs in the car, found with their yes, can be charged and are a reason to search the driver", function()
    open_checks("possession_vehicle"); pick("Ask to search the car"); step_out()
    pick("Search the car"); T.truthy(table.find(told, "check.list")); T.equal(told[#told], "talk.can_arrest")
    T.truthy(row("Search the driver: you have a reason").enabled)
    pick("Back"); pick("Arrest the driver"); T.truthy(row("Drug possession")); pick("Back"); pick("Let the driver go"); run(5); clean()
end)

T.test("checks: an open can in sight is a citation and a reason to search the car", function()
    meet("open_container", { in_view = true })
    T.truthy(shown["talk.in_car"].items:find("Opened beer can", 1, true))
    pick("Write a citation"); T.truthy(row("Open alcohol container")); pick("Back")
    pick("Sobriety tests and searches"); step_out(); T.truthy(row("Search the car: you have a reason").enabled)
    pick("Back"); pick("Let the driver go"); run(5); clean()
    meet("open_container"); T.equal(row("Write a citation").enabled, false); pick("Let the driver go"); run(5) -- not in sight
end)

T.test("checks: a gun in sight allows a pat down, not a search", function()
    open_checks("prohibited_carry_vehicle", { in_view = true }); step_out()
    T.equal(row("Search the driver"), nil); grey("Search the car")
    pick("Pat the driver down: you saw a gun"); grey("Pat the driver down: done")
    pick("Ask to search the driver"); T.truthy(row("Search the driver: they agreed").enabled)
    pick("Back"); pick("Let the driver go"); run(5); clean()
end)

local function arrest_of(profile, before) -- in cuffs for reckless driving
    meet(profile)
    pick("Pick the reason"); pick("Reckless driving")
    if before then before() end
    pick("Arrest the driver"); pick("Reckless driving"); run(1); step_up(); prompt.press(); run(0.5)
end

T.test("checks: a prisoner is searched once, and what is found is added to the charges", function()
    for profile, offense in { possession = DRUGS, prohibited_carry = GUN } do
        arrest_of(profile); step_up(); prompt.press(); run(0.5)
        T.equal(told[#told], "arrest.added"); T.truthy(prompt.gone)
        get_behind_wheel(); run(2); drive_to(Places.list[1].x, Places.list[1].y); step_up(); prompt.press(); run(3)
        T.equal(booked[#booked], { "lfr.offense.reckless_driving", offense })
        T.equal(people()[1].history[1].outcome.charges, { "lfr.offense.reckless_driving", offense })
    end
    arrest_of("sober"); step_up(); prompt.press(); run(0.5); T.equal(told[#told], "arrest.cuffed"); key(); key(); run(20); free()
end)

T.test("checks: who was searched before the arrest is not searched again", function()
    arrest_of("sober", function()
        pick("Sobriety tests and searches"); pick("Ask to search the driver"); step_out(); pick("Search the driver"); pick("Back")
    end)
    run(1); T.truthy(prompt.gone); key(); key(); run(20); free()
end)

T.test("checks: the charges never outgrow what the records take", function()
    local case = Talk.new_case(Person.make(math.random), {})
    draws = { 0.9675 }; rest = 0.999
    case.checks = Checks.new(FRIENDLY)
    draws = { 0 }
    for i = 1, 7 do table.insert(case.cited, { id = "x" .. i, fine = 1 }) end
    local charges = { "lfr.offense.reckless_driving" }
    case.play = function(_, done) done(true) end
    Talk.search_prisoner(case, charges, function() T.fail("a finished search cannot be retried") end)
    T.equal(#charges, 1)
    T.equal(Checks.can_search_prisoner(case.checks), false)
end)

T.test("checks: the same driver stopped again still has what they had", function()
    open_checks("alcohol_over_limit"); step_out(); pick("Breath test"); pick("Back"); pick("Let the driver go"); run(5)
    things[CAR].x, things[CAR].y, things[ME].seat, things[MINE].y = 0, 15, MINE, 0
    things[CAR].mission, things[CAR].task = false, nil
    key(); run(8); walk_up(); prompt.press(); run(0.2)
    pick("Sobriety tests and searches"); T.truthy(row("Breath test: 0.150")); pick("Back"); pick("Let the driver go"); run(5); clean()
end)

T.test("step out: who does not get out is put out, and who cannot stays in the car", function()
    open_checks("sober"); things[DRIVER].stuck = true; pick("step out"); run(5); T.equal(things[DRIVER].seat, CAR)
    T.truthy(prompt.gone); run(4); T.equal(things[DRIVER].seat, nil); T.equal(told[#told], "stop.stepped_out"); key(); run(5); clean()
    open_checks("sober"); things[DRIVER].stuck, things[DRIVER].glued = true, true; pick("step out"); run(13)
    T.equal(told[#told], "stop.step_out.stuck"); prompt.press(); run(0.2); T.equal(row("step out").enabled, true)
    pick("Back"); pick("Let the driver go"); run(5); clean()
end)

T.test("step out: from a truck TALK moves from the door to the driver, and stays with them", function()
    meet("sober"); key(); run(5)
    local spot, at = Window.spot, nil
    local on, there = GameUI.prompt_on, GameUI.prompt_at
    GameUI.prompt_on = function(...) at = "driver"; return on(...) end
    GameUI.prompt_at = function(_, _, _, text, press) at = "door"; return on(nil, text, nil, press) end
    Window.spot = function(_, driver) if things[driver].seat ~= nil then return 1, 2, 3 end return nil, nil, nil end
    open_checks("sober"); T.equal(at, "door"); step_out(); T.equal(at, "driver")
    Window.spot, GameUI.prompt_on, GameUI.prompt_at = spot, on, there
    pick("Back"); pick("Let the driver go"); run(5); clean()
end)

T.test("step out: whatever ends the stop, on the way out or next to the car, nothing stays ours", function()
    local endings = {
        function() key() end,
        function() State.now.duty.on = false; Events.emit("duty.changed", { on = false }) end,
        function() things[ME].dead = true; run(0.5) end,
        function() Events.emit("module.failed", "stop") end,
        function() Stop.stop("reload") end,
        function() things[DRIVER].dead = true; run(0.5) end,
        function() things[MINE].x, things[ME].x = 900, 900; run(10) end,
    }
    for _, stuck in { true, false } do
        for _, ending in endings do
            T.wait(0); open_checks("sober"); things[DRIVER].stuck = stuck; pick("step out"); run(1); ending(); run(20); T.wait(0)
            T.equal(things[CAR].mission, false); T.equal(things[DRIVER].mission, false); T.equal(things[CAR].brake, false)
            T.truthy(prompt == nil or prompt.gone); T.equal(list, nil)
        end
        for _, car_gone in { true, false } do
            T.wait(0); open_checks("sober"); things[DRIVER].stuck = stuck; pick("step out"); run(1)
            local gone = if car_gone then CAR else DRIVER
            if car_gone then things[DRIVER].seat, things[DRIVER].x, things[DRIVER].y = nil, 0, 0 else things[CAR].driver = nil end
            things[gone] = nil; run(1); T.equal(told[#told], "stop.gone")
            for _, h in { CAR, DRIVER } do if things[h] then T.equal(things[h].mission, false) end end
        end
    end
end)

T.test("checks: without the content the stop goes on, and the row is grey", function()
    local new = Checks.new
    Checks.new = function() return nil end
    clean_driver(); grey("Sobriety tests"); pick("Let the driver go"); run(5); clean()
    Checks.new = new
end)

-- acting out -------------------------------------------------------------------------------------------------------------

local OFFICER_ACTS, DRIVER_ACTS, REACHES = 0x615E042D, 0xE2C086F4, 0x49F4AC81
local HANDS_IN, HANDS_LOOP, HANDS_OUT = 0xDA8F5F53, 0x4C633D07, 0x5D40B28D
-- The older scenes, unless a test asks for ours.
local function ours(on) for _, name in { "eye", "eye_signs", "breath", "person", "prisoner", "vehicle" } do Acting.spoiled[name] = not on end end
local function game_has(what) ours(false); anim.there, anim.loaded, anim.models, anim.stick, anim.gun = what, what, what, 0, false end
local function tap(text) -- like pick, without the time it takes
    for i, r in list.rows do
        if string.find(r.text, text, 1, true) then
            T.truthy(r.enabled, text .. " is grey")
            local opts = list.opts
            list = nil; opts.on_select(i, r.text)
            return
        end
    end
    T.fail("no row " .. text)
end
local function calm() -- nothing plays, nothing is asked for, nothing is in your hand
    T.truthy(not State.now.stop.acting)
    T.equal(things[ME].clip, nil); if things[DRIVER] then T.equal(things[DRIVER].clip, nil) end
    T.equal(anim.held, 0); T.equal(things[THING], nil); T.equal(things[CAR] and things[CAR].door, nil)
end
local function out_there(profile, wish) open_checks(profile, wish); step_out() end
local function let_go() pick("Back"); pick("Let the driver go"); run(6); clean() end

T.test("acting: the breath test, with the tester in your hand, and the result after it", function()
    game_has(true); out_there("alcohol_over_limit"); things[ME].bones = 1; tap("Breath test"); run(3)
    T.equal(things[ME].clip, OFFICER_ACTS); T.equal(things[DRIVER].clip, DRIVER_ACTS)
    T.equal(things[THING].on, ME); T.equal(things[THING].model, "0x1D6A46E6DAD581D1") -- vise-validate: model-hash
    T.equal(list, nil); T.equal(table.find(told, "check.breath.told"), nil); T.truthy(prompt.gone); T.truthy(State.now.stop.acting)
    run(18); T.equal(told[#told], "talk.can_arrest"); T.truthy(table.find(told, "check.breath.told")); calm()
    T.truthy(row("Breath test: 0.150")); let_go(); game_has(false)
end)

T.test("acting: the arm is steered until the tester is at their mouth, and only while the clip holds it out", function()
    game_has(true); out_there("sober"); local me, them = things[ME], things[DRIVER]; me.bones, them.bones = 0.1, 0.1
    local real, by, asked, late = Native.call, { 0, 0, 0 }, 0, {}
    local tip: { number } = {}
    -- the hand goes where it is told, but 0.1 m next to it, and the thing is with the hand
    Native.call = function(name, sig, ...)
        local a = { ... }
        if name == "PED::SET_IK_TARGET" then
            asked += 1; T.equal(a[1], ME); T.equal(a[2], 4); T.equal(a[3], DRIVER); table.insert(late, { a[5] + 0.1, a[6] - 0.1, 0 })
            by = late[math.max(1, #late - 5)] -- half a second later, as slow as it may be in the game
            return true, nil
        elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" and a[1] == ME then
            return true, them.x + 0.2, them.y - 0.2, 0.4 -- where the clip has the hand
        elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" and a[1] == THING then
            tip = { them.x + by[1], them.y + by[2], (them.z or 0) + 0.45 }; return true, tip[1], tip[2], tip[3]
        end
        return real(name, sig, ...)
    end
    tap("Breath test"); run(3); T.equal(asked, 0); T.truthy(things[THING])
    run(6); T.truthy(asked > 30)
    T.near(tip[1], them.x + 0.1 + them.hx * 0.1, 0.02); T.near(tip[2], them.y - 0.3 + them.hy * 0.1, 0.02)
    run(5); local last = asked; run(2); T.equal(asked, last); Native.call = real
    run(8); calm(); let_go(); game_has(false)
end)

T.test("acting: next to the car both move, and they walk along the car, not into you", function()
    game_has(true); out_there("sober")
    tap("Walk and turn"); run(3); T.equal(things[ME].clip, OFFICER_ACTS); T.equal(things[DRIVER].clip, DRIVER_ACTS)
    T.near(math.abs(things[DRIVER].hx), 1, 0.01) -- the clip turns them left: then they walk along the car
    T.truthy(things[DRIVER].hx * (things[DRIVER].y - things[ME].y) >= 0) -- away from you
    run(28); calm(); T.truthy(row("Walk and turn: nothing unusual"))
    tap("one leg"); run(3); T.equal(things[DRIVER].clip, DRIVER_ACTS); run(23); calm()
    pick("Back"); pick("Let the driver go"); run(6); clean(); game_has(false)
end)

T.test("acting: a driver who gets out right next to you gets room first", function()
    for _, gap in { 0.5, 0 } do
        game_has(true); out_there("sober"); local me, them = things[ME], things[DRIVER]
        me.x, me.y = them.x, them.y - gap
        tap("Walk and turn"); run(3); T.equal(me.clip, OFFICER_ACTS); T.near(math.sqrt((me.x - them.x) ^ 2 + (me.y - them.y) ^ 2), 2, 0.3)
        T.truthy(me.hx * (them.x - me.x) + me.hy * (them.y - me.y) > 0) -- and look at them
        run(28); calm(); pick("Back"); pick("Let the driver go"); run(6); clean()
    end
    game_has(false)
end)

T.test("acting: next to the car you stand exactly as far away as the hand needs, wherever the walk ended", function()
    for _, gap in { 0.5, 1, 1.4 } do
        for what, near in { ["Breath test"] = 0.9, ["Eye test"] = 1.3 } do
            game_has(true); out_there("sober"); local me, them = things[ME], things[DRIVER]
            me.x, me.y, me.bones = them.x - gap, them.y, 0.5; tap(what); run(3); T.equal(me.clip, if what == "Eye test" then 0x8FDBFD98 else OFFICER_ACTS)
            T.near(math.sqrt((me.x - them.x) ^ 2 + (me.y - them.y) ^ 2), near, 0.011); T.near(me.hx * (them.x - me.x), near, 0.02)
            T.near(things[THING].turn, 0, 0.001) -- the turn around x
            run(20); calm(); pick("Back"); pick("Let the driver go"); run(6); clean()
        end
    end
    game_has(false)
end)

T.test("acting: the eye test next to the car is the game's own, with a pencil upright between two fingers", function()
    for profile, theirs in { sober = false, alcohol_over_limit = 0x896CCB74 } :: { [string]: any } do
        for _, tips in { true, false } do
            game_has(true); out_there(profile, if theirs then { signs = true, fails = true } else nil); local me, them = things[ME], things[DRIVER]
            me.bones, me.no_tips = 0.5, not tips
            tap("Eye test"); run(3)
            local signs = them.clip ~= nil
            T.equal(me.clip, 0x8FDBFD98); T.equal(them.clip, theirs or nil)
            local pencil = things[THING]
            T.equal(pencil.model, "0xCB62B6984BBE7C87"); T.equal(pencil.on, ME) -- vise-validate: model-hash
            T.equal(pencil.bone, if tips then -1 else 7); T.near(pencil.up, -math.pi / 2, 0.001)
            local puts = count("ENTITY::ATTACH_ENTITY_TO_ENTITY"); run(1)
            T.equal(count("ENTITY::ATTACH_ENTITY_TO_ENTITY") > puts, tips) -- it follows the fingers
            run(7); calm(); T.truthy(row(if signs then "Eye test: signs found" else "Eye test: nothing unusual"))
            me.no_tips = nil; pick("Back"); pick("Let the driver go"); run(6); clean()
        end
    end
    -- a game without that scene
    game_has(true); out_there("sober"); anim.lacks = 0x8815E94B; tap("Eye test"); run(1); anim.lacks = 0
    T.truthy(row("Eye test: nothing unusual")); calm(); let_go(); game_has(false)
end)

-- Our own clips, in a game that shows them as they were made, but for `wrong` metres. body.go is like run, and knows how late it is.
local NAMES = {}
for name in Own do NAMES[vise.joaat(name)] = name end
local ROWS = { [vise.joaat("SKEL_R_Hand")] = 2, [vise.joaat("SKEL_L_Hand")] = 5, [vise.joaat("SKEL_Head")] = 8, [vise.joaat("SKEL_Pelvis")] = 11 }
local function with_bodies(wrong, test)
    local real, time, began, placed = Native.call, 0, {}, {}
    local logged = {}
    local info = Log.info
    Log.info = function(text) T.truthy(#text <= 251, "VISE cuts this line: " .. #text); table.insert(logged, text) end
    Native.call = function(name, sig, ...)
        local a = { ... }
        local o = things[a[1]]
        local own = o and o.clip and NAMES[o.clip]
        if name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then began[a[1]] = time
        elseif name == "ENTITY::SET_ENTITY_COORDS_NO_OFFSET" and own then table.insert(placed, own)
        elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" and own and ROWS[a[2]] then return true, 100 + ROWS[a[2]]
        elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" and a[2] > 100 then
            local at, best = time - began[a[1]], nil
            for _, look in Own[own].looks do if best == nil or math.abs(look[1] - at) < math.abs(best[1] - at) then best = look end end
            local r, f, u = best[a[2] - 100], best[a[2] - 99], best[a[2] - 98]
            local x, y, z = Native.position(a[1])
            return true, x + r * o.hy + f * o.hx, y - r * o.hx + f * o.hy, z + u + wrong
        end
        return real(name, sig, ...)
    end
    local body = { logged = logged, placed = placed }
    function body.go(s) for i = 1, math.round(s / 0.1) do time += 0.1; run(0.1); if i % 4 == 0 then T.wait(0) end end end
    function body.has(what) local n = 0; for _, l in logged do if string.find(l, what, 1, true) then n += 1 end end; return n end
    game_has(true); ours(true)
    test(body)
    Native.call, Log.info = real, info
    game_has(false)
end
local function plays(h, name) T.equal(NAMES[things[h].clip or 0], name) end

T.test("own clips: the eye test and the breath test, both where they were made to stand, and nobody is moved meanwhile", function()
    for _, case in { { "Eye test", "own_eye", 1, 16, "0xCB62B6984BBE7C87" }, { "Breath test", "own_breath", 0.8, 12, "0x1D6A46E6DAD581D1" } } do -- vise-validate: model-hash
        with_bodies(0, function(body)
            out_there("sober"); things[ME].bones = 1; tap(case[1]); body.go(3); local me, them = things[ME], things[DRIVER]
            plays(ME, case[2] .. "_you"); plays(DRIVER, case[2] .. "_them")
            T.near(math.sqrt((me.x - them.x) ^ 2 + (me.y - them.y) ^ 2), case[3], 0.02); T.near(me.hx * them.hx + me.hy * them.hy, -1, 0.01)
            T.equal(things[THING].model, case[5]); T.equal(things[THING].on, ME)
            body.go(case[4] - 4); plays(ME, case[2] .. "_you"); T.equal(list, nil); T.equal(#body.placed, 0); body.go(6); T.truthy(list); calm()
            T.truthy(body.has("stop: clip " .. case[2] .. "_you, second") >= 5 and body.has("played to the end") == 1); let_go()
        end)
    end
end)

T.test("own clips: a driver with signs sways, a tester upside down is turned over", function()
    with_bodies(0, function(body)
        out_there("alcohol_over_limit", { signs = true, fails = true }); tap("Eye test"); body.go(3)
        plays(DRIVER, if things[DRIVER].clip == vise.joaat("own_eye_them") then "own_eye_them" else "own_eye_drunk_them"); body.go(18); calm()
        local real, turns = Native.call, {}
        Native.call = function(name, sig, ...)
            local a = { ... }
            if name == "ENTITY::ATTACH_ENTITY_TO_ENTITY" then table.insert(turns, a[7])
            elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" and a[1] == THING then
                local o = things[THING]; return true, o.x, o.y, (o.z or 0) - 0.9
            end
            return real(name, sig, ...)
        end
        things[ME].bones = 1; tap("Breath test"); body.go(17); Native.call = real
        T.equal(#turns, 2); T.near(turns[1], math.pi / 2, 0.001); T.near(turns[2], -math.pi / 2, 0.001); calm(); let_go()
    end)
end)

T.test("own clips: a pat-down with the arms out, the older one for the arms in the cuffs has its own", function()
    with_bodies(0, function(body)
        out_there("sober"); pick("Ask to search the driver"); tap("Search the driver"); body.go(3); local me, them = things[ME], things[DRIVER]
        plays(ME, "own_patdown_you"); plays(DRIVER, "own_patdown_them")
        T.near(math.sqrt((me.x - them.x) ^ 2 + (me.y - them.y) ^ 2), 0.947, 0.02); T.near(me.hx * them.hx + me.hy * them.hy, 1, 0.01)
        body.go(20); T.truthy(list); calm(); T.equal(#body.placed, 0); let_go()
    end)
    arrest_of("possession"); step_up()
    with_bodies(0, function(body)
        prompt.press(); body.go(3); plays(ME, "own_frisk_you"); T.truthy(NAMES[things[DRIVER].clip or 0] == nil)
        body.go(16); T.truthy(table.find(told, "arrest.added"))
    end)
    key(); key(); run(20); free()
end)

T.test("own clips: you open the front door on your side, search, shut it, and go on to the trunk", function()
    for _, side in { -1, 1 } do
        with_bodies(0, function(body)
            out_there("possession_vehicle"); local me, car = things[ME], things[CAR]
            me.x = car.x + side * 1.6; pick("Ask to search the car"); tap("Search the car"); body.go(1.4)
            plays(ME, if side < 0 then "own_front_you" else "own_front_right_you"); T.equal(car.door, nil)
            T.near(me.x - car.x, side * (0.95 - 0.92 + 1.338), 0.02); T.near(me.y - car.y, -0.31, 0.02); T.near(me.hx, -side, 0.01) -- 1.9 m wide
            body.go(2); T.equal(car.door, if side < 0 then 0 else 2); body.go(12.5); T.equal(car.door, 5)
            body.go(3); plays(ME, "own_trunk_you"); T.near(me.y - car.y, -3.2, 0.02); T.near(me.hy, 1, 0.01)
            body.go(12); T.truthy(table.find(told, "check.list")); calm(); T.equal(#body.placed, 0); let_go()
        end)
    end
end)

T.test("own clips: a partially opened door counts after the closing gesture even when there is no trunk", function()
    with_bodies(0, function(body)
        out_there("possession_vehicle")
        local car = things[CAR]
        car.lacks, car.ratio = 5, 0.25
        things[ME].x = car.x - 1.6
        pick("Ask to search the car"); tap("Search the car"); body.go(3)
        plays(ME, "own_front_you"); T.equal(car.door, 0)
        T.equal(table.find(told, "check.list"), nil)
        body.go(15)
        T.truthy(table.find(told, "check.list")); T.equal(car.door, nil)
        T.equal(count("VEHICLE::SET_VEHICLE_DOOR_OPEN", CAR), 0)
        calm(); let_go()
    end)
end)

T.test("own clips: a failed replacement scene cannot turn an interrupted search into a manual find", function()
    with_bodies(0, function(body)
        out_there("possession_vehicle")
        things[ME].x = things[CAR].x - 1.6
        pick("Ask to search the car"); tap("Search the car"); body.go(2.4)
        plays(ME, "own_front_you")
        things[ME].clip = nil
        anim.lacks = 0xF52FB58A -- the older reach
        body.go(1.5)
        anim.lacks = 0
        T.equal(body.has("the older one instead"), 1)
        T.equal(table.find(told, "check.list"), nil)
        T.equal(told[#told], "check.interrupted"); T.truthy(row("Search the car").enabled)
        calm(); let_go()
    end)
end)

T.test("own clips: your controls are off while you act, a resting stick does not end it, a pushed one does", function()
    with_bodies(0, function(body)
        out_there("sober"); tap("Breath test"); body.go(3); local before = count("PAD::DISABLE_CONTROL_ACTION"); body.go(1)
        T.truthy(count("PAD::DISABLE_CONTROL_ACTION") >= before + 20)
        anim.stick = 0.3; body.go(1); plays(ME, "own_breath_you"); T.equal(body.has("turned 0, cm off"), #body.logged > 0 and body.has("stop: clip"))
        anim.stick = 0; T.pad_axis("LY", 0.9); body.go(0.2); T.pad_axis("LY", 0)
        calm(); body.go(1); T.equal(told[#told], "check.interrupted"); T.truthy(row("Breath test").enabled); let_go()
        before = count("PAD::DISABLE_CONTROL_ACTION"); body.go(1); T.equal(count("PAD::DISABLE_CONTROL_ACTION"), before)
    end)
end)

T.test("own clips: when you do not stand or look right at first, you are put in place again, and the older scene comes only after three tries", function()
    local real, off = Native.call, 1
    with_bodies(0, function(body)
        local inner = Native.call
        Native.call = function(name, sig, ...)
            if name == "TASK::CLEAR_PED_TASKS" then off -= 1 end
            if name == "ENTITY::SET_ENTITY_HEADING" and ... == ME and off >= 0 then return true end -- the game does not turn you yet
            return inner(name, sig, ...)
        end
        out_there("sober"); things[ME].hx, things[ME].hy = 0.6, 0.8; off = 1; tap("Breath test"); body.go(5)
        plays(ME, "own_breath_you"); T.equal(body.has("scene breath, try 1"), 1); T.equal(body.has("the older one instead"), 0)
        body.go(12); calm(); let_go()
        out_there("sober"); things[ME].hx, things[ME].hy = 0.6, 0.8; off = 99; tap("Breath test"); body.go(8)
        T.equal(things[ME].clip, OFFICER_ACTS); T.equal(body.has("scene breath, try 3"), 1); T.equal(body.has("the older one instead"), 1)
        T.truthy(not Acting.spoiled.breath); body.go(20); calm(); let_go()
        Native.call = inner
    end)
    T.equal(Native.call, real)
end)

T.test("own clips: a late front search cannot swing the door or lift evidence before playback", function()
    with_bodies(0, function(body)
        out_there("possession_vehicle")
        local me, car, inner = things[ME], things[CAR], Native.call
        me.x = car.x - 1.6
        local pending, delayed = true, 0
        Native.call = function(name, sig, ...)
            if name == "ENTITY::IS_ENTITY_PLAYING_ANIM" and pending and me.clip == vise.joaat("own_front_you") then
                delayed += 1
                return true, false
            end
            return inner(name, sig, ...)
        end
        pick("Ask to search the car"); tap("Search the car")
        for i = 1, 26 do
            body.go(0.1)
            if delayed >= 9 then break end
        end
        T.equal(delayed, 9)
        T.equal(car.door, nil)
        T.equal(things[THING], nil)
        pending = false
        body.go(0.5)
        T.equal(car.door, nil)
        body.go(1.5)
        T.equal(car.door, 0)
        T.equal(body.has("scene vehicle playing after"), 1)
        T.equal(#body.placed, 0)
        Native.call = inner
        T.pad_axis("LX", 1); body.go(0.2); T.pad_axis("LX", 0)
        body.go(0.7); calm(); let_go()
    end)
end)

T.test("own clips: a partner still angled twelve degrees off gets another placement, never a misaligned clip", function()
    with_bodies(0, function(body)
        out_there("sober")
        local attempts, inner = 0, Native.call
        Native.call = function(name, sig, ...)
            local h, heading = ...
            if name == "ENTITY::SET_ENTITY_HEADING" and h == DRIVER then
                attempts += 1
                return inner(name, sig, h, heading + math.rad(12))
            end
            return inner(name, sig, ...)
        end
        tap("Breath test"); body.go(6)
        T.truthy(attempts >= 3)
        T.equal(body.has("the older one instead"), 1)
        T.truthy(not Acting.spoiled.breath)
        T.equal(things[ME].clip, OFFICER_ACTS)
        Native.call = inner
        -- The fallback runs for 18.667 s after it has positioned both actors.
        for _ = 1, 20 do
            if not State.now.stop.acting then break end
            body.go(1)
        end
        calm(); let_go()
    end)
end)

T.test("own clips: one that does not look right gives way to the older scene, from then on too", function()
    with_bodies(0.5, function(body)
        out_there("sober"); tap("Breath test"); body.go(7); T.equal(things[ME].clip, OFFICER_ACTS); T.equal(things[DRIVER].clip, DRIVER_ACTS)
        T.equal(body.has("does not look as it was made, the older one instead"), 1); body.go(20)
        T.truthy(row("Breath test: 0.000")); calm(); let_go(); T.truthy(Acting.spoiled.breath)
    end)
end)

T.test("own clips: whatever is missing, the result comes, and a truck is searched the older way", function()
    local cases = {
        function() anim.lacks = vise.joaat("lfr_own_breath_you") end, function() refuse["ENTITY::IS_ENTITY_PLAYING_ANIM"] = true end,
        function() anim.loaded = false end, function() refuse["ENTITY::GET_ENTITY_FORWARD_VECTOR"] = true end, function() anim.push = 0.4 end,
    }
    for i, case in cases do
        with_bodies(0, function(body)
            out_there("sober"); case(); tap("Breath test"); body.go(28); T.truthy(list, "case " .. i .. table.concat(body.logged, "|")); T.truthy(row("Breath test: 0.000")); calm()
            table.clear(refuse); anim.lacks, anim.push = 0, 0; let_go()
        end)
    end
    with_bodies(0, function(body)
        out_there("sober"); anim.tall = true; pick("Ask to search the car"); tap("Search the car"); body.go(1)
        T.equal(NAMES[things[ME].clip or 0], nil); body.go(12); T.truthy(list); calm(); anim.tall = nil; let_go()
    end)
end)

T.test("acting: a held stick does not cancel, walking away cancels without a breath result", function()
    game_has(true); out_there("sober"); anim.stick = 1; tap("Breath test"); run(4); T.equal(things[ME].clip, OFFICER_ACTS)
    anim.stick = 0; run(0.2); anim.stick = -0.6; run(0.1); calm(); T.equal(told[#told], "check.interrupted")
    T.equal(table.find(told, "check.breath.told"), nil)
    anim.stick = 0; run(0.6); T.truthy(row("Breath test").enabled)
    tap("Breath test"); run(20); T.truthy(row("Breath test: 0.000")); let_go(); game_has(false)
end)

T.test("acting: for a search they turn away with the hands up and you are right behind them", function()
    for _, gap in { 0.5, 1, 3 } do
        game_has(true); out_there("sober"); local me, them = things[ME], things[DRIVER]
        me.x, me.y = them.x + gap, them.y
        pick("Ask to search the driver"); tap("Search the driver"); run(1); T.equal(them.clip, HANDS_IN); run(3)
        T.equal(them.clip, HANDS_LOOP); T.equal(me.clip, REACHES)
        T.near(me.hx * them.hx + me.hy * them.hy, 1, 0.01) -- both look the same way
        T.equal(list, nil); run(12); T.truthy(list); calm(); let_go()
    end
    game_has(false)
end)

T.test("acting: a hands-down task that is ignored or refused still ends the hands-up loop", function()
    for _, ignored in { true, false } do
        game_has(true); out_there("sober")
        pick("Ask to search the driver"); tap("Search the driver"); run(4)
        T.equal(things[DRIVER].clip, HANDS_LOOP)
        if ignored then
            things[DRIVER].ignore_clip = HANDS_OUT
        else
            refuse["TASK::PLAY_ENTITY_SCRIPTED_ANIM"] = true
        end
        anim.stick = 0.8; run(0.1); anim.stick = 0
        T.equal(things[DRIVER].clip, nil)
        table.clear(refuse); run(4)
        T.equal(told[#told], "check.interrupted"); T.truthy(row("Search the driver").enabled)
        calm(); let_go()
    end
    game_has(false)
end)

T.test("acting: a packet really goes from the car to the hand, before the finding", function()
    game_has(true); out_there("possession_vehicle")
    things[ME].bones = 1
    pick("Ask to search the car")
    T.equal(things[THING], nil)
    tap("Search the car"); run(1.5)
    T.truthy(things[THING])
    T.equal(things[THING].on, CAR)
    T.equal(things[THING].model, "0xA1360BD78B054A34") -- vise-validate: model-hash
    things[ME].reach_exhibit = true
    run(1.8); T.equal(things[THING].on, ME)
    T.equal(table.find(told, "check.list"), nil)
    run(7); calm(); T.truthy(table.find(told, "check.list"))
    let_go(); game_has(false)
end)

T.test("acting: walking away from a visible packet clears it without a charge and a retry can finish", function()
    game_has(true); out_there("possession_vehicle")
    pick("Ask to search the car"); tap("Search the car"); run(1.6)
    T.equal(things[THING].on, CAR)
    anim.stick = -0.7; run(0.1); anim.stick = 0; run(0.6)
    T.equal(things[THING], nil); T.equal(things[CAR].door, nil)
    T.equal(table.find(told, "check.list"), nil); T.equal(table.find(told, "talk.can_arrest"), nil)
    T.equal(told[#told], "check.interrupted"); T.truthy(row("Search the car").enabled)
    pick("Back"); grey("Arrest the driver"); pick("Sobriety tests and searches")
    tap("Search the car"); run(12); T.truthy(table.find(told, "check.list"))
    T.equal(told[#told], "talk.can_arrest"); calm(); let_go(); game_has(false)
end)

T.test("acting: stopping a vehicle search removes its object and never gives a weapon", function()
    game_has(true); out_there("possession_vehicle")
    pick("Ask to search the car"); tap("Search the car"); run(1.6)
    T.equal(things[THING].on, CAR)
    Stop.stop("reload")
    T.equal(things[THING], nil); T.equal(things[CAR].door, nil)
    T.equal(count("WEAPON::GIVE_WEAPON_TO_PED"), 0)
    game_has(false)
end)

T.test("acting: the car is searched from the side you are on, at a door it has, and at the trunk", function()
    -- where you are, a door the car lacks, the door that opens, how far along the car
    for _, case in { { 1, nil, 2, 0.2 }, { -1, nil, 1, -0.7 }, { -1, 1, 0, 0.2 }, { 1, 2, 3, -0.7 } } :: { { any } } do
        game_has(true); out_there("possession_vehicle"); local me, car = things[ME], things[CAR]
        me.x = car.x + case[1] * 1.6; car.lacks = case[2]; pick("Ask to search the car"); tap("Search the car"); run(0.8)
        T.equal(car.door, case[3]); T.near(me.x - car.x, case[1] * 1.3, 0.01); T.near(me.y - car.y, case[4], 0.01)
        T.near(me.hx, -case[1], 0.01); T.equal(table.find(told, "check.list"), nil); walked[ME] = 0
        run(4.2); T.equal(car.door, 5); T.near(me.y - car.y, -2.75, 0.01); T.near(me.hy, 1, 0.01); run(4)
        T.equal(walked[ME], 2) -- around the corner of the car, not through it
        T.truthy(table.find(told, "check.list")); T.equal(told[#told], "talk.can_arrest"); calm()
        pick("Back"); pick("Let the driver go"); run(6); clean()
    end
    game_has(false)
end)

T.test("acting: a reaching clip that ends early starts over, one that never plays does not hold you up", function()
    game_has(true); out_there("sober"); pick("Ask to search the car"); tap("Search the car"); run(2)
    T.equal(things[ME].clip, REACHES); things[ME].clip = nil; run(0.7); T.equal(things[ME].clip, REACHES)
    T.equal(list, nil); run(8); T.truthy(list); calm()
    refuse["TASK::PLAY_ENTITY_SCRIPTED_ANIM"] = true; pick("Ask to search the driver"); tap("Search the driver"); run(6)
    T.truthy(list); table.clear(refuse); run(4); calm()
    pick("Back"); pick("Let the driver go"); run(6); clean(); game_has(false)
end)

T.test("acting: a blocked approach never searches from a distance and the same permission can be retried", function()
    game_has(true); out_there("possession_vehicle"); things[ME].clumsy = true; things[ME].x = things[CAR].x - 4
    pick("Ask to search the car"); tap("Search the car")
    for _ = 1, 50 do run(0.1); T.truthy(things[ME].clip ~= REACHES); T.equal(things[CAR].door, nil) end
    T.equal(table.find(told, "check.list"), nil); T.equal(told[#told], "check.interrupted")
    things[ME].clumsy = nil; calm()
    T.truthy(row("Search the car: they agreed").enabled); grey("Search the driver")
    pick("Back"); grey("Arrest the driver"); pick("Sobriety tests and searches")
    tap("Search the car"); run(14); T.truthy(table.find(told, "check.list")); calm(); let_go(); game_has(false)
end)

T.test("acting: before the walking test they step out from the car, and you stand clear of their way", function()
    for _, side in { -1, 1 } do
        game_has(true); out_there("sober"); local me, them, car = things[ME], things[DRIVER], things[CAR]
        them.x, them.y = car.x + side * 1.1, car.y; me.x, me.y = car.x + side * 1.1, car.y - 1
        tap("Walk and turn"); run(3); T.equal(them.clip, DRIVER_ACTS)
        T.near(them.x - car.x, side * (if side == 1 then 2.25 else 2.75), 0.01) -- on the left they step towards the car first
        T.near(me.x, them.x, 0.01); T.near(them.y - me.y, 2, 0.01)
        T.near(them.hx, 1, 0.01); T.near(me.hy, 1, 0.01) -- to their left is the way along the car, away from you, and you look at them
        run(28); calm(); pick("Back"); pick("Let the driver go"); run(6); clean()
    end
    game_has(false)
end)

T.test("acting: the walking test goes the way that is free", function()
    for _, case in { { 1, -1 }, { -1, 1 } } do -- an obstruction beyond the officer's position, ahead or back
        game_has(true); out_there("sober"); local me, them, car = things[ME], things[DRIVER], things[CAR]
        them.x, them.y = car.x + 1.1, car.y; me.x, me.y = car.x + 1.1, car.y - 1
        anim.crowd = function(_, y) return (y - car.y) * case[1] > 2.5 end
        tap("Walk and turn"); run(3); T.equal(them.clip, DRIVER_ACTS)
        T.near(them.hx, case[2], 0.01); T.near(them.y - me.y, 2 * case[2], 0.01); anim.crowd = nil
        run(28); calm(); let_go()
    end
    game_has(false)
end)

T.test("balance: an interrupted walk cannot give cause to search or arrest, a completed retry can", function()
    game_has(true); out_there("alcohol_over_limit", { signs = true, fails = true })
    Settings.set("check_animation", false); pick("Eye test"); Settings.set("check_animation", true)
    grey("Eye test: signs found"); grey("Search the car")
    tap("Walk and turn"); run(3); T.equal(things[DRIVER].clip, DRIVER_ACTS)
    things[DRIVER].clip = nil; run(1.5); calm()
    T.equal(told[#told], "check.interrupted"); T.truthy(row("Walk and turn").enabled); grey("Search the car")
    pick("Back"); grey("Arrest the driver"); pick("Sobriety tests and searches")
    tap("Walk and turn"); run(31); calm(); grey("Walk and turn: signs found")
    T.truthy(row("Search the car: you have a reason").enabled); T.equal(told[#told], "talk.can_arrest")
    pick("Back"); T.truthy(row("Arrest the driver").enabled); pick("Let the driver go"); run(6); clean()
    game_has(false)
end)

T.test("balance: a refusal is an answer without a clip or a retry", function()
    game_has(true); out_there("sober", { refuses = true })
    local before = count("TASK::PLAY_ENTITY_SCRIPTED_ANIM")
    pick("Walk and turn"); grey("Walk and turn: refused")
    pick("one leg"); grey("Stand on one leg: refused")
    T.equal(count("TASK::PLAY_ENTITY_SCRIPTED_ANIM"), before); calm(); let_go(); game_has(false)
end)

T.test("acting: a jammed door or missing angle cannot show evidence or authorize an arrest", function()
    for _, jammed in { true, false } do
        game_has(true); out_there("possession_vehicle")
        things[CAR].jammed = jammed
        refuse["VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO"] = not jammed
        pick("Ask to search the car"); tap("Search the car"); run(12)
        T.equal(count("VISE::_CREATE_OBJECT"), 0)
        T.equal(table.find(told, "check.list"), nil); T.equal(table.find(told, "talk.can_arrest"), nil)
        T.equal(told[#told], "check.interrupted"); T.truthy(row("Search the car").enabled); calm()
        if jammed then T.equal(count("VEHICLE::SET_VEHICLE_DOOR_OPEN", CAR), 4) end -- each door gets one immediate retry
        table.clear(refuse); things[CAR].jammed = false
        tap("Search the car"); run(12); T.truthy(table.find(told, "check.list"))
        calm(); let_go()
    end
    game_has(false)
end)

T.test("acting: a delayed door reading defers the packet until the door is confirmed", function()
    game_has(true); out_there("possession_vehicle")
    things[CAR].lacks = 5
    refuse["VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO"] = true
    pick("Ask to search the car"); tap("Search the car"); run(1.5)
    T.truthy(things[CAR].door ~= nil); T.equal(things[THING], nil)
    refuse["VEHICLE::GET_VEHICLE_DOOR_ANGLE_RATIO"] = nil
    run(0.8); T.truthy(things[THING]); run(4)
    T.truthy(table.find(told, "check.list")); calm(); let_go(); game_has(false)
end)

T.test("acting: a car door that does not swing open is opened at once", function()
    game_has(true); out_there("possession_vehicle"); things[CAR].stiff = true; pick("Ask to search the car")
    tap("Search the car"); run(0.8); T.equal(things[CAR].door, nil); run(1); T.equal(things[CAR].door, 1); run(8); calm()
    T.truthy(table.find(told, "check.list"))
    pick("Back"); pick("Let the driver go"); run(6); clean(); game_has(false)
end)

T.test("acting: an interrupted prisoner search leaves cuffs on and restores the search prompt", function()
    game_has(false); arrest_of("possession"); step_up(); game_has(true)
    prompt.press(); run(3); T.equal(things[ME].clip, REACHES)
    anim.stick = 0.9; run(0.1); anim.stick = 0; run(0.8)
    T.equal(things[DRIVER].cuffs, true)
    T.equal(table.find(told, "arrest.added"), nil)
    T.truthy(not prompt.gone)
    prompt.press(); run(12)
    T.truthy(table.find(told, "arrest.added"))
    key(); key(); run(20); free(); game_has(false)
end)

T.test("acting: a prisoner is searched in cuffs, does not walk off meanwhile, and the find is charged after it", function()
    game_has(false); arrest_of("possession"); step_up(); game_has(true); local before = count("TASK::TASK_GO_TO_ENTITY")
    prompt.press(); run(3); T.equal(things[ME].clip, REACHES); T.truthy(prompt.gone); T.truthy(told[#told] ~= "arrest.added"); things[DRIVER].pose = nil
    T.truthy(string.find(spoken[#spoken], "You", 1, true)); T.truthy(count("TASK::TASK_GO_TO_ENTITY") <= before + 1)
    run(8); T.truthy(table.find(told, "arrest.added")); T.equal(anim.held, 3); anim.held -= 3; calm(); anim.held += 3 -- the arms and the way into the car
    T.equal(things[DRIVER].cuffs, true); T.equal(things[DRIVER].pose, true)
    key(); key(); run(20); free(); game_has(false)
end)

T.test("acting: whatever the game does not do, the result comes all the same", function()
    local cases = {
        function() anim.there = false end, function() anim.loaded = false end,
        function() refuse["TASK::PLAY_ENTITY_SCRIPTED_ANIM"] = true end, function() refuse["ENTITY::IS_ENTITY_PLAYING_ANIM"] = true end,
        function() refuse["STREAMING::REQUEST_ANIM_DICT"] = true end, function() Settings.set("check_animation", false) end,
        function() anim.models = false; run(1); refuse["ENTITY::IS_ENTITY_PLAYING_ANIM"] = true end,
        function() refuse["ENTITY::SET_ENTITY_HEADING"] = true; refuse["ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME"] = true end,
    }
    for i, case in cases do
        T.wait(0); game_has(true); out_there("sober"); case(); tap("Breath test"); run(24)
        T.truthy(row("Breath test: 0.000"), "case " .. i); calm(); T.equal(told[#told], "check.breath.told")
        Settings.set("check_animation", true); table.clear(refuse); let_go()
    end
    game_has(false)
end)

T.test("acting: a replacement car keeps its door, and the original driver is released from the stand order", function()
    game_has(true); out_there("possession_vehicle")
    pick("Ask to search the car"); tap("Search the car"); run(1.6)
    T.truthy(things[CAR].door ~= nil); T.equal(things[THING].on, CAR)
    local before = #calls
    things[CAR].model, things[CAR].door = "0xCA", nil
    run(0.6)
    local freed, kept = false, true
    for i = before + 1, #calls do
        local c = calls[i]
        T.truthy(c[1] ~= "VEHICLE::SET_VEHICLE_DOOR_SHUT" or c[2] ~= CAR)
        if c[1] == "TASK::CLEAR_PED_TASKS" and c[2] == DRIVER then freed = true end
        if c[1] == "PED::SET_PED_KEEP_TASK" and c[2] == DRIVER then kept = c[3] end
    end
    T.truthy(freed); T.equal(kept, false); T.equal(things[DRIVER].blocked, false)
    T.equal(table.find(told, "check.list"), nil); calm(); game_has(false)
end)

T.test("acting: a replacement driver inherits neither a clip stop nor an indefinite stand order", function()
    for _, search in { true, false } do
        game_has(true); out_there("sober")
        if search then
            pick("Ask to search the driver"); tap("Search the driver"); run(4)
            T.equal(things[DRIVER].clip, HANDS_LOOP)
        else
            tap("Breath test"); run(3); T.equal(things[DRIVER].clip, DRIVER_ACTS)
        end
        local before = #calls
        things[DRIVER].model, things[DRIVER].clip = "0xDB", nil
        run(0.6)
        for i = before + 1, #calls do
            local c = calls[i]
            if c[2] == DRIVER then
                T.truthy(c[1] ~= "TASK::STOP_ANIM_TASK" and c[1] ~= "TASK::TASK_STAND_STILL", c[1])
                T.truthy(c[1] ~= "TASK::CLEAR_PED_TASKS" and c[1] ~= "PED::SET_PED_KEEP_TASK", c[1])
            end
        end
        T.equal(table.find(told, "check.breath.told"), nil); calm()
    end
    game_has(false)
end)

T.test("acting: replacing the officer during approach or playback releases controls without redirecting tasks", function()
    for _, walking in { true, false } do
        game_has(true); out_there("sober")
        local action = if walking then "Walk and turn" else "Breath test"
        tap(action); run(if walking then 0.1 else 3)
        T.truthy(State.now.stop.acting)
        if not walking then T.equal(things[ME].clip, OFFICER_ACTS) end
        local before = #calls
        things[ME].model, things[ME].clip = "0xAF", nil
        run(0.7)
        for i = before + 1, #calls do
            local c = calls[i]
            T.truthy(c[1] ~= "PAD::DISABLE_CONTROL_ACTION")
            if c[2] == ME then T.truthy(c[1] ~= "TASK::STOP_ANIM_TASK" and c[1] ~= "TASK::CLEAR_PED_TASKS", c[1]) end
        end
        T.equal(told[#told], "check.interrupted"); T.truthy(row(action).enabled)
        calm(); let_go()
    end
    game_has(false)
end)

T.test("acting: whatever ends the stop meanwhile, nobody keeps moving and nothing is left", function()
    local endings = {
        function() key() end,
        function() State.now.duty.on = false; Events.emit("duty.changed", { on = false }) end,
        function() things[ME].dead = true; run(0.5) end,
        function() Events.emit("module.failed", "stop") end,
        function() Stop.stop("reload") end,
        function() things[DRIVER].dead = true; run(0.5) end,
    }
    for _, after in { 0, 0.4, 5 } do
        for i, ending in endings do
            for _, what in { "Breath test", "Search the car" } do
                T.wait(0); game_has(true); out_there("sober"); things[ME].bones = 1; pick("Ask to search the car")
                local results = #told
                tap(what); run(after); ending()
                if not things[ME].dead and not things[DRIVER].dead then calm() end
                T.equal(anim.held, 0); T.equal(things[THING], nil); run(20)
                for k = results + 1, #told do T.truthy(told[k] ~= "check.breath.told" and told[k] ~= "check.list") end
                T.equal(list, nil); T.equal(things[DRIVER].mission, false); T.equal(things[CAR].mission, false)
            end
        end
    end
    game_has(false)
end)

T.test("gunpoint: the key orders them out, hands up until your gun is away, and then you talk", function()
    game_has(true); no_records(); world(); key(); run(8); things[ME].seat = nil; things[ME].x, things[ME].y = things[CAR].x + 1, things[CAR].y - 10
    Events.emit("key.order"); run(0.2); T.equal(things[DRIVER].seat, CAR) -- no gun, no order
    anim.gun = true; run(0.2); T.equal(told[#told], "stop.gun")
    Events.emit("key.order"); T.equal(#spoken, 1); run(0.5); T.equal(told[#told], "stop.hands_up"); T.equal(things[DRIVER].seat, nil)
    T.equal(things[DRIVER].clip, HANDS_IN); run(3); T.equal(things[DRIVER].clip, HANDS_LOOP)
    local said = #spoken; Events.emit("key.order"); T.equal(#spoken, said) -- they are up
    anim.gun = false; run(1); T.equal(things[DRIVER].clip, HANDS_LOOP); run(0.8); T.equal(things[DRIVER].clip, HANDS_OUT); run(3); calm()
    anim.gun = true; run(0.2); Events.emit("key.order"); T.equal(#spoken, said + 1); run(4); T.equal(things[DRIVER].clip, HANDS_LOOP)
    step_up(); prompt.press(); run(0.2); T.truthy(list) -- TALK also with their hands up
    key(); T.equal(things[DRIVER].clip, nil); T.equal(anim.held, 0); run(10); clean(); game_has(false)
end)

T.test("gunpoint: the hands go up although the order put your gun away, and again when you draw it again", function()
    game_has(true); no_records(); world(); key(); run(8); things[ME].seat = nil; things[ME].x, things[ME].y = things[CAR].x + 1, things[CAR].y - 10
    things[DRIVER].stuck = true; anim.gun = true; run(0.2); Events.emit("key.order"); anim.gun = false; run(2.5) -- they take their time
    things[DRIVER].stuck = nil; get_out(DRIVER); run(0.5); T.equal(told[#told], "stop.hands_up"); T.equal(things[DRIVER].clip, HANDS_IN)
    run(3); T.equal(things[DRIVER].clip, HANDS_LOOP); run(1.6); T.equal(things[DRIVER].clip, HANDS_OUT); run(3); calm()
    anim.gun = true; run(0.5); T.equal(things[DRIVER].clip, nil); run(1); T.equal(things[DRIVER].clip, HANDS_IN)
    key(); run(20); clean(); calm(); game_has(false)
end)

T.test("gunpoint: close by the button gives the order, not from the list, a car or too far away", function()
    game_has(true); no_records(); world(); key(); run(8); anim.gun = true
    Events.emit("key.order"); T.equal(things[DRIVER].seat, CAR) -- you sit
    walk_up(); prompt.press(); run(0.5); T.equal(list, nil); T.equal(things[DRIVER].seat, nil); T.equal(told[#told], "stop.hands_up")
    key(); run(20); clean(); calm()
    world(); key(); run(8); things[ME].seat = nil; things[ME].x, things[ME].y = things[CAR].x, things[CAR].y - 20
    anim.gun = true; run(0.5); Events.emit("key.order"); run(1); T.equal(things[DRIVER].seat, CAR); key(); run(5); clean()
    game_has(false)
end)

T.test("content: everybody has something to say when ordered out, and you before a search", function()
    for _, stage in { "step_out", "step_out_gun", "hands_up" } do
        for _, p in Personalities do T.truthy(Lines.pick("driver", stage, { personality = p.id }, math.random), stage .. p.id) end
    end
    for _, stage in { "step_out", "step_out_gun", "hands_up", "search_person", "search_prisoner", "search_vehicle" } do
        for _, tone in { "neutral", "friendly", "firm" } do T.truthy(Lines.pick("officer", stage, { tone = tone }, math.random), stage) end
    end
end)
-- plates and names --------------------------------------------------------------------------------------------------------

local function carries(fields) -- the next driver has these papers
    local make = Person.make
    no_records(); new_driver()
    local license, registration, insurance = fields.license or "license.valid", fields.registration or "registration.valid", fields.insurance or "insurance.valid"
    Person.make = function()
        local p = make(function() return 0.999999 end)
        return Person.again({ name = p.name, age = p.age, personality = p.personality, license = license }, registration, insurance, function() return 0.999999 end)
    end
    return function() Person.make = make end
end
local function has(id) return table.find(CaseFile.case().found, id) ~= nil end

T.test("lookup: dispatch runs the plate of the car you stopped, says what is on file, and you can cite it", function()
    local done = carries({ registration = "registration.expired", insurance = "insurance.none" })
    plates[CAR] = "FWA 75V"
    key(); run(8); table.clear(spoken)
    Events.emit("radio.run", "plate"); run(1)
    T.equal(#spoken, 1); T.truthy(string.find(spoken[1], "FWA 75V", 1, true)); T.equal(has("lfr.offense.expired_registration"), false)
    Events.emit("radio.run", "name"); T.equal(told[#told], "lookup.busy")
    run(4)
    T.equal(#spoken, 2); T.truthy(string.find(spoken[2], "expired", 1, true)); T.truthy(string.find(spoken[2], "insurance", 1, true))
    T.truthy(string.find(spoken[2], "FWA 75V", 1, true))
    T.truthy(has("lfr.offense.expired_registration") and has("lfr.offense.no_insurance_coverage"))
    walk_up(); prompt.press(); run(0.2); pick("license and registration")
    T.equal(has("lfr.offense.no_insurance_proof"), false) -- the worse one is known already
    done(); pick("Let the driver go"); run(5); plates[CAR] = nil
end)

T.test("lookup: the car ahead before you stop it, on the computer without a word, and it is the reason for the stop", function()
    local done = carries({ registration = "registration.expired" })
    plates[CAR] = "FWA 75V"; table.clear(spoken)
    Lookup.run("plate", "computer"); run(2)
    T.equal(Lookup.plate.plate, "FWA 75V"); T.equal(Lookup.plate.registration, "registration.expired"); T.equal(#spoken, 0)
    local owner = Lookup.plate.owner_name
    T.equal(CaseFile.case(), nil); T.equal(#people(), 0)
    done() -- from here on others have other papers, but this driver keeps theirs
    key(); run(8)
    T.equal(CaseFile.case().reason, "lfr.offense.expired_registration"); T.equal(CaseFile.car().owner_name, owner)
    key(); run(5); plates[CAR] = nil
end)

T.test("lookup: a radio return after the stop waits for a matching plate and records the reason once", function()
    T.wait(0)
    local done = carries({ registration = "registration.expired" })
    plates[CAR] = "FWA 75V"
    Lookup.run("plate", "radio"); run(0.5); done()
    plates[CAR] = nil
    key(); run(4)
    local c = CaseFile.case()
    T.equal(c.ran.plate, nil)
    local hex = string.gsub(CAR, ".", function(ch) return string.format("%02x", string.byte(ch)) end)
    vise.events.emit("lfr:plate.answer", hex .. " FWA 75V"); run(4)
    T.truthy(c.ran.plate); T.equal(c.reason, "lfr.offense.expired_registration")
    T.equal(c.found, { c.reason }); T.equal(c.proof[c.reason], { "record" })
    key(); run(4)
end)

T.test("lookup: a late plate read cannot apply another car's return after contact", function()
    T.wait(0)
    local done = carries({ registration = "registration.expired" })
    plates[CAR] = "FWA 75V"
    Lookup.run("plate", "radio"); run(0.5); done()
    plates[CAR] = nil
    key(); run(8)
    walk_up(); prompt.press(); run(0.2)
    local c, filed = CaseFile.case(), CaseFile.car().plate
    T.truthy(CaseFile.current() ~= nil and filed ~= "FWA 75V")
    local hex = string.gsub(CAR, ".", function(ch) return string.format("%02x", string.byte(ch)) end)
    vise.events.emit("lfr:plate.answer", hex .. " FWA 75V"); run(0.5)
    T.equal(CaseFile.car().plate, filed); T.equal(Lookup.plate, nil)
    T.equal(c.ran.plate, nil); T.equal(c.reason, nil)
    T.equal(c.proof["lfr.offense.expired_registration"], nil)
    pick("Let the driver go"); run(5)
end)

T.test("lookup: a late return is discarded on a different car, changed plate or cancellation", function()
    for _, change in { "car", "plate", "cancel" } do
        T.wait(0)
        local done = carries({ insurance = "insurance.none" })
        plates[CAR], plates[OTHER] = "FWA 75V", "FWA 75V"
        Lookup.run("plate", "radio"); run(0.5); done()
        if change == "car" then
            things[OTHER] = table.clone(things[CAR])
            get_in(DRIVER, OTHER, -1)
            things[CAR].y = 300
        elseif change == "plate" then
            plates[CAR] = "DIFF 2"
        else
            key(); run(0.5); key(); run(5)
            things[CAR].x, things[CAR].y, things[MINE].y = 0, 15, 0
            things[CAR].mission, things[CAR].task = false, nil
        end
        key(); run(6)
        T.equal(CaseFile.case().ran.plate, nil, change)
        T.equal(has("lfr.offense.no_insurance_coverage"), false, change)
        key(); run(5)
        plates[CAR], plates[OTHER] = nil, nil
    end
end)

T.test("lookup: a card that is missing, and what the name check makes of it", function()
    for license, id in { ["license.none"] = "lfr.offense.no_license", ["license.not_carried"] = "lfr.offense.license_not_carried" } do
        local done = carries({ license = license })
        key(); run(8); walk_up(); prompt.press(); run(0.2)
        done()
        Lookup.run("name", "computer"); T.equal(told[#told], "lookup.no_name")
        pick("license and registration")
        T.truthy(has("lfr.offense.license_not_carried"))
        Lookup.run("name", "computer"); run(2)
        T.equal(Lookup.person.license, license); T.truthy(has(id))
        T.equal(has("lfr.offense.license_not_carried"), license == "license.not_carried")
        pick("Let the driver go"); run(5)
    end
end)

T.test("lookup: nobody ahead, a plate that is not read, off duty, and forgotten when the shift ends", function()
    no_records(); new_driver(); plates[CAR] = nil
    Lookup.run("plate", "radio"); run(3); T.equal(told[#told], "lookup.no_plate"); T.equal(Lookup.busy(), nil)
    things[CAR].y = 300; Lookup.run("plate", "radio"); T.equal(told[#told], "lookup.nobody")
    Lookup.hold({ name = "Ana Test", age = 41, license = "license.valid" })
    table.clear(spoken); Lookup.run("name", "radio"); run(5)
    T.equal(#spoken, 2); T.truthy(string.find(spoken[1], "Ana Test", 1, true)); T.equal(Lookup.person.id, nil)
    T.equal(Lookup.person.warrant, "unknown"); T.truthy(string.find(spoken[2], "not available", 1, true))
    Events.emit("duty.changed", { on = false }); T.equal(Lookup.holds(), nil); T.equal(Lookup.person, nil)
    State.now.duty.on = false; Lookup.run("plate", "radio"); T.equal(told[#told], "car.off_duty")
    State.now.duty.on = true
end)

T.test("lookup: the name of a prisoner whose papers you never asked for", function()
    local done = carries({ license = "license.suspended" })
    key(); run(8); walk_up(); prompt.press(); run(0.2); done()
    pick("Pick the reason"); pick("Reckless driving")
    Lookup.run("name", "computer"); T.equal(told[#told], "lookup.no_name")
    pick("Arrest the driver"); pick("Reckless driving"); run(1); step_up(); prompt.press(); run(0.5); get_behind_wheel(); run(2)
    T.equal(told[#told], "arrest.aboard")
    local name = people()[1].name
    table.clear(told)
    Lookup.run("name", "computer"); run(2)
    T.equal(Lookup.person.name, name); T.equal(Lookup.person.license, "license.suspended"); T.truthy(has("lfr.offense.suspended_license"))
    T.equal(table.find(told, "talk.can_arrest"), nil) -- they are under arrest already
    key(); key(); run(6)
    T.equal(Lookup.holds(), nil)
end)

T.test("stop: a driver who stands is told once to wait, not to drive, and gets a new order when it goes on", function()
    world(); key(); run(1)
    T.equal(count("TASK::TASK_VEHICLE_TEMP_ACTION"), 0) -- it still drives to the side
    run(14)
    T.equal(count("TASK::TASK_VEHICLE_TEMP_ACTION", DRIVER), 1)
    local order, on = 0, 0
    for i, c in calls do
        if c[1] == "TASK::TASK_VEHICLE_TEMP_ACTION" then order = i; T.equal(c[3], CAR); T.equal(c[4], 1); T.equal(c[5], -1) end
    end
    for i, c in calls do if i > order and string.find(c[1], "TASK_VEHICLE_DRIVE", 1, true) then on += 1 end end
    T.equal(on, 0)
    key(); run(6)
    T.truthy(count("TASK::TASK_VEHICLE_DRIVE_WANDER") >= 1)
    T.equal(count("TASK::TASK_VEHICLE_TEMP_ACTION"), 1)
    clean()
end)

T.test("stop: the driver looks at you while you are near, and no longer when you walk off or it is over", function()
    local LOOK, AWAY = "TASK::TASK_LOOK_AT_ENTITY", "TASK::TASK_CLEAR_LOOK_AT"
    world(); key(); run(12)
    T.equal(count(LOOK), 0) -- you are still in your car
    walk_up()
    T.equal(count(LOOK, DRIVER), 1)
    for _, c in calls do if c[1] == LOOK then T.equal(c[3], ME) end end
    run(5)
    T.truthy(count(LOOK) >= 2 and count(LOOK) <= 4, "asked again before it ends, not all the time")
    T.equal(count(AWAY), 0)
    things[ME].x += 30; run(0.5)
    T.equal(count(AWAY, DRIVER), 1)
    local before = count(LOOK)
    run(5)
    T.equal(count(LOOK), before)
    things[ME].x -= 30; run(0.5)
    T.equal(count(LOOK), before + 1)
    key(); run(1)
    T.equal(count(AWAY), 2)
    before = count(LOOK); run(5)
    T.equal(count(LOOK), before)
    world(); key(); run(12); walk_up(); things[CAR] = nil; things[DRIVER] = nil; run(1)
    T.equal(count(AWAY), 0) -- nobody there to be asked
end)
