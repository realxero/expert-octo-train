--!strict
-- A test, started by hand in the F4 menu: plays scenes with a person made for it, and writes to the log where all their joints
-- and the thing in the hand are, ten times a second.
--
-- From these lines tools outside the game can draw the scenes and work out the places to stand, so nobody has to guess a
-- distance and try it again. Nothing about the places of the joints is in ragetools/vi-data, only names and lengths.
-- The first recording (2026-12-30) had the game's own scenes. This second one has the breath test with the steered arm, the joints
-- the first one missed, and our own clips (tools/scene-clips.py): do they come out in the game as they do in Blender?
--
--   makes -> [ sets -> plays ] for each take -> over
--
-- Lines, all numbers in millimetres seen from where you stood at the start (right, ahead, up), angles in milliradians:
--   rec: take NAME near N seconds N you DICT CLIP them DICT CLIP
--   rec: y1 MS PHASE | x y z heading | x y z of the joints ... (y: you, t: them; 1 and 2: the halves of BONES)
--   rec: j WHO JOINT | x y z | the ends of its x and its y axis, 1000 mm long (how that joint is turned)
--   rec: size | the lowest and the highest corner of the thing in the hand, seen by itself
--   rec: mouth off MS N | how far the tester is from their mouth
--   rec: p MS | x y z | the ends of its x and its y axis, 100 mm long (the thing in the hand)
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local State = require("lfr/core/state")
local People = require("lfr/calls/people")
local Own = require("lfr/data/own_clips")
local Scenes = require("lfr/data/scenes")
local Clips = require("lfr/world/clips")
local InHand = require("lfr/world/in_hand")
local Native = require("lfr/world/native")
local Steer = require("lfr/world/steer")

local EVERY_S = 0.1
local LOAD_S, SET_S = 5, 0.6
local LEVEL_M = 0.15 -- the ground may differ by this much
local AWAY_M = 4 -- where they stand while nothing plays
local AXIS_M = 0.1
local PATH_HZ = 5 -- places in data/own_clips
local STILL_M = 0.002
local BONES = { "SKEL_Pelvis", "SKEL_Spine3", "SKEL_Neck", "SKEL_Head", "SKEL_L_UpperArm", "SKEL_L_Forearm", "SKEL_L_Hand",
    "SKEL_R_UpperArm", "SKEL_R_Forearm", "SKEL_R_Hand", "SKEL_L_Thigh", "SKEL_L_Calf", "SKEL_L_Foot", "SKEL_R_Thigh",
    "SKEL_R_Calf", "SKEL_R_Foot" }
-- How these are turned, for clips of our own. An axis of a joint cannot be asked for in a way whose order of angles is known,
-- so the thing in the hand is put on one joint after the other and shows it.
local JOINTS = { "SKEL_ROOT", "SKEL_Pelvis", "SKEL_Spine0", "SKEL_Spine1", "SKEL_Spine2", "SKEL_Spine3", "SKEL_Head",
    "SKEL_L_Clavicle", "SKEL_L_UpperArm", "SKEL_L_Forearm", "SKEL_L_Hand", "PH_L_Hand", "SKEL_R_Clavicle", "SKEL_R_UpperArm",
    "SKEL_R_Forearm", "SKEL_R_Hand", "SKEL_L_Thigh", "SKEL_L_Calf", "SKEL_L_Foot", "SKEL_R_Thigh", "SKEL_R_Calf", "SKEL_R_Foot",
    -- what may be between the upper back and the head: SKEL_NECK1 and 2 are named in the game's own settings, the others are guesses
    "SKEL_Spine_Root", "SKEL_Spine4", "SKEL_Spine5", "SKEL_Spine6", "SKEL_Neck0", "SKEL_Neck1", "SKEL_Neck2", "SKEL_Neck3",
    "SKEL_Neck4", "SKEL_Neck5", "SKEL_L_Toe0", "SKEL_R_Toe0",
    "SKEL_L_Finger00", "SKEL_L_Finger01", "SKEL_L_Finger02", "SKEL_L_Finger10", "SKEL_L_Finger11", "SKEL_L_Finger12",
    "SKEL_L_Finger20", "SKEL_L_Finger30", "SKEL_L_Finger40",
    "SKEL_R_Finger00", "SKEL_R_Finger01", "SKEL_R_Finger02", "SKEL_R_Finger10", "SKEL_R_Finger11", "SKEL_R_Finger12" }
local JOINT_S, JOINT_AXIS_M = 0.1, 1
local HALF = 8 -- of them in one line, which VISE cuts at 256 bytes
-- Your ways to move, aim and strike, as in stop/cuffing.
local CONTROLS = {
    0x4D8FB4C1, 0xFDA83190, 0x8FFC75D6, 0xD9D0E1C0, -- walk, sprint, jump
    0x07CE1E61, 0xF84FA74F, 0xE30CD707, 0xCEFD9220, -- attack, aim, reload, get in
    0xDB096B85, 0xB2F377E8, 0x215BD5F2, 0x72C288E6, -- crouch, melee, light and heavy attack
}

-- scene, at: whose clips. own: a clip of ours instead (data/own_clips), both move along its path. from: the part of the clips left out.
-- try: "joints" shows how the joints are turned while both stand or hold a pose, "steer" brings the tester to their mouth.
type Take = { name: string, scene: string?, at: number?, own: { string }?, prop: string?, grip: { number }?, seconds: number,
    try: string?, from: number?, away: boolean? }

local PENCIL = "0xCB62B6984BBE7C87" -- vise-validate: model-hash; as in data/scenes
local PEN_GRIP = { 0.039, 0.095, -0.015, 0, 0, math.pi / 2 } -- upright between the thumb and the first finger, held below its middle
local TAKES: { Take } = {
    { name = "breath_steer", scene = "breath", at = 1, seconds = 12, try = "steer" },
    { name = "joints", scene = "breath", at = 1, seconds = JOINT_S * (2 * #JOINTS + 1) + 1, try = "joints" },
    { name = "pose", scene = "breath", at = 1, own = { "own_pose", "own_pose" }, seconds = JOINT_S * (2 * #JOINTS + 1) + 1, try = "joints" },
    { name = "own_eye", own = { "own_eye_you", "own_eye_them" }, prop = PENCIL, grip = PEN_GRIP, seconds = 16 },
    { name = "own_cuff", own = { "own_cuff_you", "own_cuff_them" }, seconds = 11 },
    { name = "own_patdown", own = { "own_patdown_you", "own_patdown_them" }, seconds = 19.5 },
    { name = "own_front", own = { "own_front_you" }, seconds = 14 },
    { name = "own_trunk", own = { "own_trunk_you" }, seconds = 12 },
}

type Origin = { x: number, y: number, z: number, fx: number, fy: number }
type Run = {
    me: string,
    at: Origin,
    group: People.Group,
    ped: string?,
    step: string,
    time: number,
    look: number,
    take: number,
    dicts: { [number]: boolean },
    thing: InHand.Thing?,
    mine: Scenes.Clip?,
    theirs: Scenes.Clip?,
    ways: { [string]: Own.Own }, -- by ped, where our own clips take them
    arm: Steer.Arm,
    joint: number, -- the one the thing is on, first yours, then theirs
    bones: { [string]: { number } }, -- of each of you, in the order of BONES, 0 for one the game does not have
}

local Recorder = { name = "recorder", start = nil :: any, tick = nil :: any, stop = nil :: any, takes = TAKES,
    random = math.random :: () -> number }
local now: Run? = nil

local function tell(id: string)
    Events.emit("notice", { topic = "recorder", id = id, slow = true })
end

local function mm(v: number): number
    return math.round(v * 1000)
end

local function forward(ped: string): (number?, number?)
    local ok, x, y = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", ped)
    if not ok or type(x) ~= "number" or type(y) ~= "number" then
        return nil, nil
    end
    local long = math.sqrt(x * x + y * y)
    if long < 0.01 then
        return nil, nil
    end
    return x / long, y / long
end

-- Seen from the start: right, ahead, up.
local function seen(at: Origin, x: number, y: number, z: number): string
    local dx, dy = x - at.x, y - at.y
    return string.format("%d %d %d", mm(dx * at.fy - dy * at.fx), mm(dx * at.fx + dy * at.fy), mm(z - at.z))
end

-- Somebody goes to a place seen from the start and looks ahead (1) or back (-1).
local function put(r: Run, ped: string, ahead: number, way: number)
    local at = r.at
    Native.place(ped, at.x + at.fx * ahead, at.y + at.fy * ahead, at.z)
    Clips.face(ped, at.fx * way, at.fy * way)
end

-- Where one of our own clips has somebody now. They keep their height.
local function follow(r: Run, ped: string, own: Own.Own, time: number)
    local at, path = r.at, own.path
    local n = math.clamp(time * PATH_HZ, 0, #path - 1)
    local a, b, p = path[math.floor(n) + 1], path[math.ceil(n) + 1], n % 1
    local right, ahead, turn = a[1] + (b[1] - a[1]) * p, a[2] + (b[2] - a[2]) * p, a[3] + (b[3] - a[3]) * p
    local x, y = at.x + at.fy * right + at.fx * ahead, at.y - at.fx * right + at.fy * ahead
    local nx, ny, z = Native.position(ped)
    if nx ~= nil and ny ~= nil and z ~= nil and math.abs(nx - x) + math.abs(ny - y) > STILL_M then
        Native.place(ped, x, y, z)
    end
    if #path > 1 or time == 0 then
        local c, s = math.cos(turn), math.sin(turn)
        Clips.face(ped, at.fx * c - at.fy * s, at.fy * c + at.fx * s)
    end
end

-- As in stop/cuffing.
local function put_weapon_away(me: string)
    local ok, none = Native.call("WEAPON::_GET_DEFAULT_UNARMED_WEAPON_HASH", "h->u32", me)
    if ok and type(none) == "number" and none ~= 0 then
        Native.call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, none, true, 0, false, false, 0)
    end
end

-- You stand where you are, for this tick.
local function hold_controls()
    for _, control in CONTROLS do
        Native.call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, control, true)
    end
end

local function bones_of(ped: string): { number }
    local list: { number } = {}
    for i, name in BONES do
        local ok, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", ped, vise.joaat(name))
        list[i] = if ok and type(bone) == "number" and bone > 0 then bone else 0
    end
    return list
end

local function end_clips(r: Run)
    if r.mine ~= nil then
        Clips.stop(r.me, r.mine.dict, r.mine.clip)
    end
    if r.theirs ~= nil and r.ped ~= nil then
        Clips.stop(r.ped, r.theirs.dict, r.theirs.clip)
    end
    if r.thing ~= nil then
        InHand.stop(r.thing)
    end
    r.mine, r.theirs, r.thing, r.ways, r.arm = nil, nil, nil, {}, Steer.new()
end

local function over(why: string, id: string)
    local r = now
    now = nil
    if r == nil then
        return
    end
    Log.info("rec: over, " .. why)
    end_clips(r)
    for dict in r.dicts do
        Clips.drop(dict)
    end
    People.release(r.group)
    tell(id)
end

local function step_of(take: Take): Scenes.Step?
    local scene = if take.scene ~= nil then Scenes[take.scene] else nil
    return if scene ~= nil then scene[take.at or 1] else nil
end

-- 1 is yours, 2 is theirs.
local function clip_of(take: Take, who: number): Scenes.Clip?
    local own, step = take.own, step_of(take)
    if own ~= nil then
        local name = own[who]
        return if name ~= nil then { dict = vise.joaat("lfr_" .. name), clip = vise.joaat(name) } else nil
    elseif take.try == "joints" or step == nil then
        return nil
    end
    return if who == 1 then step.you else step.driver
end

local function ask(r: Run, c: Scenes.Clip?): boolean
    if c == nil or r.dicts[c.dict] then
        return true
    elseif not Clips.ask(c.dict) then
        return false
    end
    r.dicts[c.dict] = true
    return true
end

local function begin(me: string)
    local x, y, z = Native.position(me)
    local fx, fy = forward(me)
    if x == nil or y == nil or z == nil or fx == nil or fy == nil then
        return
    end
    local r: Run = { me = me, at = { x = x, y = y, z = z, fx = fx, fy = fy }, group = People.new(x, y, { "subject" }, Recorder.random),
        ped = nil, step = "makes", time = 0, look = 0, take = 0, dicts = {}, thing = nil, mine = nil, theirs = nil, ways = {}, arm = Steer.new(), joint = 0, bones = {} }
    now = r
    for _, take in TAKES do
        if not (ask(r, clip_of(take, 1)) and ask(r, clip_of(take, 2))) then
            if take.own == nil then
                over("a clip is not in this game: " .. take.name, "recorder.failed")
                return
            end
            Log.info("rec: our own clip is not in the game, left out: " .. take.name) -- mods/stream is missing
        end
    end
    tell("recorder.begin")
end

local function next_take(r: Run)
    end_clips(r)
    r.take += 1
    local take = TAKES[r.take]
    local ped = r.ped
    if take == nil or ped == nil then
        over("done", "recorder.done")
        return
    end
    local yours, theirs = clip_of(take, 1), clip_of(take, 2)
    if yours ~= nil and not r.dicts[yours.dict] or theirs ~= nil and not r.dicts[theirs.dict] then
        next_take(r)
        return
    end
    r.step, r.time, r.look = "sets", 0, 0
    local step = step_of(take)
    put(r, r.me, 0, 1)
    put(r, ped, if step ~= nil then step.near or 1 else 1, if take.away or step == nil then 1 else -1)
    local own = take.own
    if own ~= nil and take.try == nil then
        for who, one in { r.me, ped } do
            local name = own[who]
            if name ~= nil then
                r.ways[one] = Own[name]
                follow(r, one, Own[name], 0)
            end
        end
    end
    if take.prop ~= nil then
        r.thing = InHand.new(take.prop, r.me, take.grip, false)
    elseif step ~= nil and step.prop ~= nil then
        r.thing = InHand.new(step.prop, r.me, step.grip, step.fingers)
    end
end

local function name_of(c: Scenes.Clip?): string
    return if c ~= nil then string.format("0x%08X 0x%08X", c.dict, c.clip) else "- -"
end

local function play(r: Run, ped: string)
    local take = TAKES[r.take]
    local step = step_of(take)
    r.step, r.time, r.look, r.joint = "plays", 0, 0, 0
    r.mine, r.theirs = clip_of(take, 1), clip_of(take, 2)
    -- no length given: the end comes from here
    if r.mine ~= nil then
        Clips.play(r.me, r.mine.dict, r.mine.clip, nil, take.from)
    end
    if r.theirs ~= nil then
        Clips.play(ped, r.theirs.dict, r.theirs.clip, nil, take.from)
    end
    Log.info(string.format("rec: take %s near %d seconds %.1f you %s them %s", take.name,
        mm(if step ~= nil then step.near or 1 else 1), take.seconds, name_of(r.mine), name_of(r.theirs)))
end

local function write_body(r: Run, who: string, ped: string, c: Scenes.Clip?)
    local x, y, z = Native.position(ped)
    local fx, fy = forward(ped)
    if x == nil or y == nil or z == nil or fx == nil or fy == nil then
        return
    end
    local at = r.at
    local phase = -1
    if c ~= nil then
        local ok, p = Native.call("ENTITY::GET_ENTITY_ANIM_CURRENT_TIME", "h,u32,u32->f32", ped, c.dict, c.clip)
        phase = if ok and type(p) == "number" then mm(p) else -1
    end
    local turn = mm(math.atan2(at.fx * fy - at.fy * fx, at.fx * fx + at.fy * fy))
    for half = 0, 1 do
        local parts = { string.format("rec: %s%d %d %d | %s %d |", who, half + 1, mm(r.time), phase, seen(at, x, y, z), turn) }
        for i = half * HALF + 1, (half + 1) * HALF do
            local bone, text = r.bones[ped][i], "-"
            if bone ~= 0 then
                local ok, u, v, w = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", ped, bone)
                if ok and type(u) == "number" and type(v) == "number" and type(w) == "number" then
                    text = seen(at, u, v, w)
                end
            end
            table.insert(parts, text)
        end
        Log.info(table.concat(parts, " "))
    end
end

local function write_axes(r: Run, head: string, long: number)
    local h = if r.thing ~= nil then r.thing.made else nil
    if h == nil or not Native.exists(h) then
        return
    end
    local parts = { head }
    for _, off in { { 0, 0 }, { long, 0 }, { 0, long } } do
        local ok, x, y, z = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", h, off[1], off[2], 0)
        if ok and type(x) == "number" and type(y) == "number" and type(z) == "number" then
            table.insert(parts, seen(r.at, x, y, z))
        end
    end
    Log.info(table.concat(parts, " | "))
end

local function write_size(h: string)
    local model = Native.model(h)
    local low, high = buffer.create(16), buffer.create(16)
    if model ~= nil and Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", model, low, high) then
        local function corner(b: buffer): string
            return string.format("%d %d %d", mm(buffer.readf32(b, 0)), mm(buffer.readf32(b, 4)), mm(buffer.readf32(b, 8)))
        end
        Log.info("rec: size | " .. corner(low) .. " | " .. corner(high))
    end
end

-- Writes down the joint the thing is on and puts it on the next one.
local function next_joint(r: Run, ped: string)
    local h = if r.thing ~= nil then r.thing.made else nil
    if h == nil or not Native.exists(h) or r.time < r.look then
        return
    end
    r.look = r.time + JOINT_S
    local function of(n: number): (string, string, string?)
        local mine = n <= #JOINTS
        return if mine then "y" else "t", if mine then r.me else ped, JOINTS[if mine then n else n - #JOINTS]
    end
    if r.joint == 0 then
        write_size(h)
    else
        local who, _, name = of(r.joint)
        if name ~= nil then
            write_axes(r, "rec: j " .. who .. " " .. name, JOINT_AXIS_M)
        end
    end
    repeat
        r.joint += 1
        local _, whose, name = of(r.joint)
        if name ~= nil then
            local ok, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", whose, vise.joaat(name))
            if ok and type(bone) == "number" and bone >= 0 and (bone > 0 or name == "SKEL_ROOT") then
                Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", h, whose, bone, 0, 0, 0, 0, 0, 0,
                    false, false, false, false, 2)
                return
            end
        end
    until name == nil
    r.look = math.huge
end

local function made(r: Run)
    local ped = People.of(r.group, "subject")
    if ped == nil then
        over("nobody was made", "recorder.failed")
        return
    end
    r.ped = ped
    put(r, ped, AWAY_M, -1)
    r.bones = { [r.me] = bones_of(r.me), [ped] = bones_of(ped) }
    for who, list in r.bones do
        local missing: { string } = {}
        for i, bone in list do
            if bone == 0 then
                table.insert(missing, BONES[i])
            end
        end
        Log.info(string.format("rec: %s are %s, joints not there: %s", if who == r.me then "you" else "they",
            tostring(Native.model(who)), if #missing == 0 then "none" else table.concat(missing, " ")))
    end
    r.step, r.time = "loads", 0
end

function Recorder.tick(dt: number)
    local r = now
    if r == nil then
        return
    end
    r.time += dt
    if Native.player_ped() ~= r.me or Native.is_dead(r.me) or Native.vehicle(r.me) ~= nil or State.now.stop.driver ~= nil then
        over("not possible here", "recorder.failed")
        return
    end
    if r.step == "makes" then
        local state = People.tick(r.group, r.me, dt)
        if state == "ready" then
            made(r)
        elseif state == "failed" then
            over("nobody could be made", "recorder.failed")
        end
        return
    end
    local ped = r.ped
    if ped == nil or People.lost(r.group) then
        over("the other one is gone", "recorder.failed")
        return
    end
    hold_controls()
    Native.call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", r.me, ped, true) -- for this tick
    if r.thing ~= nil then
        InHand.tick(r.thing, dt)
    end
    if r.step == "loads" then
        local all = true
        for dict in r.dicts do
            all = all and Clips.here(dict)
        end
        if all and r.time >= SET_S then
            local _, _, z = Native.position(ped)
            if z == nil or math.abs(z - r.at.z) > LEVEL_M then
                over("the ground is not level", "recorder.level")
                return
            end
            put_weapon_away(r.me)
            next_take(r)
        elseif r.time >= LOAD_S then
            over("the clips did not load", "recorder.failed")
        end
        return
    end
    local take = TAKES[r.take]
    if r.step == "sets" then
        if r.time >= SET_S then
            play(r, ped)
        end
        return
    end
    local mouth = Scenes.breath[1].mouth
    if take.try == "steer" and mouth ~= nil and r.time >= mouth.from and r.time < mouth.to then
        Steer.tick(r.arm, r.me, if r.thing ~= nil then r.thing.made else nil, ped, mouth.aim, dt)
    end
    for who, own in r.ways do
        follow(r, who, own, r.time)
    end
    if r.time >= take.seconds then
        next_take(r)
    elseif take.try == "joints" then
        next_joint(r, ped)
    elseif r.time >= r.look then
        r.look += EVERY_S
        write_body(r, "y", r.me, r.mine)
        write_body(r, "t", ped, r.theirs)
        write_axes(r, string.format("rec: p %d", mm(r.time)), AXIS_M)
        if r.arm.off ~= nil then
            Log.info(string.format("rec: mouth off %d %d", mm(r.time), mm(r.arm.off)))
        end
    end
end

function Recorder.is_on(): boolean
    return now ~= nil
end

function Recorder.start()
    Events.on("recorder.toggle", function()
        local me = Native.player_ped()
        if now ~= nil then
            over("stopped by hand", "recorder.stopped")
        elseif me == nil or Native.is_dead(me) or Native.vehicle(me) ~= nil or State.now.stop.driver ~= nil then
            tell("recorder.not_here")
        else
            begin(me)
        end
    end)
end

function Recorder.stop()
    over("the script ends", "recorder.stopped")
end

return Recorder
