--!strict
-- The officer and prisoner play the game's paired arrest. An unavailable
-- clip can use a close manual cuff. Losing contact returns to the prompt.
--
--   ready -> loads -> placed -> plays -> over
--
-- You take their arm, turn them round and put the cuffs on at arm's length: the first part of stop/arrest_clips. Until 2026-12-28
-- it was the clip in which officers wrestle somebody down, with the two bodies in each other. How the clips are started and
-- checked and the controls to switch off are from Leonida First Responder and Florinida FR by ItsMK1. The log says what the
-- game did, in lines with "arrest:".
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")
local Clips = require("lfr/stop/arrest_clips")

local Cuffing = {}

local FROM_S, TO_S = 2.5, 5.25 -- the seconds of the clips: from your hand on their arm to the first step away
local LENGTH_S = TO_S - FROM_S
-- Where the prisoner stands when both clips begin, seen by the officer, and how far they are turned to the left of them:
-- in front of you and facing you. Measured, see stop/arrest_clips.
local RIGHT_M, AHEAD_M, TURN = 0.346, 0.871, -3.068
local SPAN_M = math.sqrt(RIGHT_M ^ 2 + AHEAD_M ^ 2)
local HEIGHT_M = 0.5 -- more than this between you: a wall, stairs or a roof
local LOAD_S = 2
local HOLSTER_S, FACE_S = 0.8, 0.7 -- the weapon goes away and the two turn to each other, before anybody is moved
-- As far as the two may be off their places. Half a second after they were put there the game had moved them by up to 0.17 m
-- and 28 degrees (seen in game, 2026-12-27). So the clips begin as soon as both stand right, after a few tries also when they
-- are about right, and not at all when they are further off.
local OFF_M, OFF_COS = 0.05, 0.98
local ABOUT_M, ABOUT_COS = 0.25, 0.8
local AGAIN_S, PLACINGS = 0.1, 3
local LOOK_S = 0.5 -- how often to look whether both still play. The end blends out, so not in the last
local BLEND_S = 0.2
local CONTROLS = {
    0x4D8FB4C1, 0xFDA83190, 0x8FFC75D6, 0xD9D0E1C0, -- walk, sprint, jump
    0x07CE1E61, 0xF84FA74F, 0xE30CD707, 0xCEFD9220, -- attack, aim, reload, get in
    0xDB096B85, 0xB2F377E8, 0x215BD5F2, 0x72C288E6, -- crouch, melee, light and heavy attack
}

-- One moment of the officer's clip in the game's other arrest, with the right hand on the prisoner's arm, for that arm alone. And how prisoners stand with
-- cuffs on, for both arms alone. The clips, the moment and the filter of the one arm are from Florinida FR.
local DICT, OFFICER = 0xF89EC4E3, 0x70DE28AD -- gameplay@grapple@unarmed@arrest@combat, stand_arrest_v1_att
local HOLD_PHASE, ONE_ARM = 0.4641, 0x72BC0F25 -- rightarm_nospine_filter
local CUFFED_DICT, CUFFED = 0xF672DE2B, 0x71C21326 -- gameplay@locomotion@male_type@arrest@handcuffs@back@idle@stance_left, idle
local BOTH_ARMS = 0x16F1D420 -- botharms_filter
local ARMS_BLEND = 0.2

export type Intent = { neutral: boolean, push: number }

function Cuffing.intent(): Intent
    return { neutral = false, push = 0 }
end

-- Read the physical controls too. During a scene the movement actions
-- themselves are disabled, as they are in stop/acting.
function Cuffing.move_input(): number
    local most = math.max(math.abs(vise.input.pad_axis("LX")), math.abs(vise.input.pad_axis("LY")))
    for _, key in { "W", "A", "S", "D" } do
        if vise.input.is_down(key) then return 1 end
    end
    for _, control in { 0x4D8FB4C1, 0xFDA83190 } do
        local ok, v = Native.call("PAD::GET_CONTROL_NORMAL", "i32,u32->f32", 0, control)
        if ok and type(v) == "number" then most = math.max(most, math.abs(v)) end
    end
    return most
end

-- A key held while walking up and a little stick drift do not count.
function Cuffing.leaving(intent: Intent, dt: number): boolean
    local value = Cuffing.move_input()
    intent.neutral = intent.neutral or value < 0.4
    intent.push = if intent.neutral and value >= 0.7 then intent.push + dt else 0
    return intent.push >= 0.15
end

export type Pair = {
    ped: string,
    me: string?, -- once it has begun
    officer_model: string?, prisoner_model: string?, missed: boolean,
    step: string,
    time: number, -- in this step
    look: number,
    placed: number,
    held: boolean, -- the clips are asked for
    start: Clips.Start,
    intent: Intent,
    cancelled: boolean, -- offer CUFF again after a break in contact
    apart: { string }, -- how far apart the two are while it plays, for the log
}

-- Asks for the clips, so that they are there when the cuffs go on.
function Cuffing.new(ped: string): Pair
    local p: Pair = { ped = ped, me = nil, step = "ready", time = 0, look = 0, placed = 0, held = false, apart = {},
        start = Clips.start(), intent = Cuffing.intent(), cancelled = false, missed = false }
    if Settings.get("arrest_animation") then
        local ok, there = Native.call("STREAMING::DOES_ANIM_DICT_EXIST", "u32->b", Clips.DICT)
        p.held = ok and there == true and Native.call("STREAMING::REQUEST_ANIM_DICT", "u32->", Clips.DICT)
    end
    return p
end

local function go(p: Pair, step: string)
    p.step, p.time, p.look = step, 0, LOOK_S
end

local function matches(ped: string, expected: string?): boolean
    if expected == nil or not Native.exists(ped) then return false end
    local model = Native.model(ped)
    if model == nil and Native.exists(ped) then model = Native.model(ped) end
    return model == expected
end

-- The officer must be able to reach the same, standing person even if
-- the optional paired animation isn't installed. Reject stacked floors.
function Cuffing.reachable(me: string, ped: string, limit: number): boolean
    local x, y, z = Native.position(me)
    local a, b, c = Native.position(ped)
    if x == nil or y == nil or z == nil or a == nil or b == nil or c == nil
        or not (math.abs(z-c) <= HEIGHT_M and (x-a)^2 + (y-b)^2 <= limit^2) then return false end
    local read, down = Native.call("PED::IS_PED_RAGDOLL", "h->b", me)
    if read and down == true then return false end
    local seen, fallen = Native.call("PED::IS_PED_RAGDOLL", "h->b", ped)
    return not (seen and fallen == true)
end

-- From any step, and more than once. Only our own clips are ended, nothing else the two are doing.
function Cuffing.stop(p: Pair)
    local me = p.me
    if p.step == "plays" and me ~= nil then
        if matches(me, p.officer_model) then Clips.stop(me, Clips.OFFICER, BLEND_S) end
        if matches(p.ped, p.prisoner_model) then Clips.stop(p.ped, Clips.PRISONER, BLEND_S) end
    end
    p.step = "over"
    if p.held then
        p.held = false
        Native.call("STREAMING::REMOVE_ANIM_DICT", "u32->", Clips.DICT)
    end
end

function Cuffing.put_weapon_away(me: string)
    local ok, none = Native.call("WEAPON::_GET_DEFAULT_UNARMED_WEAPON_HASH", "h->u32", me)
    if ok and type(none) == "number" and none ~= 0 then
        Native.call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, none, true, 0, false, false, 0)
    end
end

-- You stand where you are. For this tick only, so nothing has to be given back.
function Cuffing.hold_controls()
    for _, control in CONTROLS do
        Native.call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, control, true)
    end
end

-- False when there is no animation to play.
function Cuffing.start(p: Pair, me: string): boolean
    if p.step ~= "ready" or not p.held or not Settings.get("arrest_animation") then
        Cuffing.stop(p)
        return false
    end
    p.officer_model, p.prisoner_model = Native.model(me), Native.model(p.ped)
    if p.officer_model == nil or p.prisoner_model == nil then
        Cuffing.stop(p)
        return false
    end
    p.me = me
    Cuffing.put_weapon_away(me)
    for ped, other in { [me] = p.ped, [p.ped] = me } do
        Native.call("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", ped, other, math.floor(FACE_S * 1000), 0, 0, 0)
    end
    go(p, "loads")
    return true
end

-- The direction somebody faces, flat and one long.
local function facing(ped: string): (number?, number?)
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

local function face(ped: string, x: number, y: number): boolean
    local ok, heading = Native.call("MISC::GET_HEADING_FROM_VECTOR_2D", "f32,f32->f32", x, y) -- in the game's own unit
    return ok and type(heading) == "number" and Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", ped, heading)
end

local function turned(x: number, y: number): (number, number)
    return x * math.cos(TURN) - y * math.sin(TURN), x * math.sin(TURN) + y * math.cos(TURN)
end

-- You stay where you are and only turn: that place is free. The prisoner is put right in front of you.
local function place(p: Pair, me: string): boolean
    local x, y, z = Native.position(me)
    local u, v, w = Native.position(p.ped)
    if x == nil or y == nil or z == nil or u == nil or v == nil or w == nil or math.abs(z - w) > HEIGHT_M then
        return false
    end
    local dx, dy = u - x, v - y
    local far = math.sqrt(dx * dx + dy * dy)
    if far > 2.35 then
        p.cancelled = true
        return false
    end
    local fx: number?, fy: number? = nil, nil
    if far > 0.05 then
        dx, dy = dx / far, dy / far
        fx, fy = (AHEAD_M * dx - RIGHT_M * dy) / SPAN_M, (RIGHT_M * dx + AHEAD_M * dy) / SPAN_M
    else
        fx, fy = facing(me)
    end
    if fx == nil or fy == nil then
        return false
    end
    p.placed += 1
    Native.call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", me, p.ped, true)
    Native.place(p.ped, x + RIGHT_M * fy + AHEAD_M * fx, y - RIGHT_M * fx + AHEAD_M * fy, z)
    return face(me, fx, fy) and face(p.ped, turned(fx, fy))
end

-- How far the prisoner is from where the clips need them, and the cosine of how far they are turned from it.
local function off_place(p: Pair, me: string): (number, number)
    local x, y = Native.position(me)
    local u, v = Native.position(p.ped)
    local fx, fy = facing(me)
    local gx, gy = facing(p.ped)
    if x == nil or y == nil or u == nil or v == nil or fx == nil or fy == nil or gx == nil or gy == nil then
        return math.huge, -1
    end
    local tx, ty = turned(fx, fy)
    local off = math.sqrt((x + RIGHT_M * fy + AHEAD_M * fx - u) ^ 2 + (y - RIGHT_M * fx + AHEAD_M * fy - v) ^ 2)
    return off, tx * gx + ty * gy
end

-- The clips for the arms and for the way into the car (stop/seating), from the cuffs on to the end of the arrest.
local arms_held: { [number]: boolean } = {}

function Cuffing.load_arms()
    for _, dict in { DICT, CUFFED_DICT, Clips.DICT } do
        if not arms_held[dict] and Native.call("STREAMING::REQUEST_ANIM_DICT", "u32->", dict) then
            arms_held[dict] = true
        end
    end
end

function Cuffing.drop_arms()
    for dict in arms_held do
        Native.call("STREAMING::REMOVE_ANIM_DICT", "u32->", dict)
    end
    table.clear(arms_held)
end

-- A clip on the arms alone, over whatever the rest of the body does, until it is stopped.
local function arms(ped: string, dict: number, clip: number, phase: number, rate: number, filter: number): boolean
    local ok, loaded = Native.call("STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", dict)
    if not ok or loaded ~= true then
        return false
    end
    local b = buffer.create(0x90)
    buffer.writeu32(b, 0x08, dict)
    buffer.writeu32(b, 0x0C, clip)
    buffer.writef32(b, 0x10, phase)
    buffer.writef32(b, 0x14, rate)
    buffer.writef32(b, 0x18, 1)
    buffer.writeu32(b, 0x1C, filter)
    buffer.writef32(b, 0x20, ARMS_BLEND)
    buffer.writef32(b, 0x24, ARMS_BLEND)
    buffer.writei32(b, 0x28, -1)
    buffer.writeu32(b, 0x38, 49) -- again and again, the upper body, next to what else they do
    buffer.writeu32(b, 0x40, 1)
    buffer.writef32(b, 0x50, -1)
    return (Native.call("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,sbuf->", ped, b))
end

-- Both escorts use the same fixed right-arm pose. The width alone does
-- not rule out someone across a barrier, up a step or turning away.
function Cuffing.beside(me: string, ped: string, right: number, ahead: number, up: number, fx: number?, fy: number?): boolean
    if not (right >= 0.42 and math.abs(ahead) <= 0.45 and math.abs(up) <= 0.35
        and right^2 + ahead^2 + up^2 <= 0.92^2) then return false end
    if fx == nil or fy == nil then fx, fy = facing(me) end
    local px, py = facing(ped)
    if fx == nil or fy == nil or px == nil or py == nil or not (px * fx + py * fy > 0.75) then return false end
    for _, actor in { me, ped } do
        local read, down = Native.call("PED::IS_PED_RAGDOLL", "h->b", actor)
        if not read or down ~= false then return false end
    end
    local sight, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", me, ped, true, false)
    return sight and clear == true
end

-- Your right hand on their arm.
function Cuffing.hold(me: string): boolean
    return arms(me, DICT, OFFICER, HOLD_PHASE, 0, ONE_ARM)
end

function Cuffing.holding(me: string): boolean
    local ok, on = Native.call("ENTITY::IS_ENTITY_PLAYING_ANIM", "h,u32,u32,i32->b", me, DICT, OFFICER, 1)
    return ok and on == true
end

function Cuffing.let_go(me: string)
    Native.call("TASK::STOP_ANIM_TASK", "h,u32,u32,f32->", me, DICT, OFFICER, ARMS_BLEND)
end

-- Their hands stay behind the back, whatever the game lets the rest of them do.
function Cuffing.keep_arms(ped: string): boolean
    return arms(ped, CUFFED_DICT, CUFFED, 0, 1, BOTH_ARMS)
end

function Cuffing.arms_kept(ped: string): boolean
    local ok, on = Native.call("ENTITY::IS_ENTITY_PLAYING_ANIM", "h,u32,u32,i32->b", ped, CUFFED_DICT, CUFFED, 1)
    return ok and on == true
end

function Cuffing.free_arms(ped: string)
    Native.call("TASK::STOP_ANIM_TASK", "h,u32,u32,f32->", ped, CUFFED_DICT, CUFFED, ARMS_BLEND)
end

local function over(p: Pair, why: string): boolean
    Log.info("arrest: animation " .. why .. (if #p.apart > 0 then ", m apart: " .. table.concat(p.apart, " ") else ""))
    Cuffing.stop(p)
    return true
end

-- Every tick once it has begun, while both live. now: your ped, which the game can change. True when it is over, whether it
-- was played or not.
function Cuffing.tick(p: Pair, now: string, dt: number): boolean
    local me = p.me
    if me == nil or p.step == "over" then
        return true
    end
    p.time += dt
    if me ~= now or not matches(me, p.officer_model) or not matches(p.ped, p.prisoner_model)
        or Native.vehicle(me) ~= nil or Native.vehicle(p.ped) ~= nil or not Cuffing.reachable(me, p.ped, 2.35) then
        p.cancelled = true
        return over(p, "not possible here")
    end
    if Cuffing.leaving(p.intent, dt) then
        p.cancelled = true
        return over(p, "cut short by walking")
    end
    Cuffing.hold_controls()
    if p.placed > 0 then
        Native.call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", me, p.ped, true) -- for this tick too
    end
    if p.step == "loads" then
        local loaded = Clips.loaded()
        if loaded and p.time >= HOLSTER_S then
            if not place(p, me) then
                return over(p, "not possible here")
            end
            go(p, "placed")
        elseif not loaded and p.time >= LOAD_S then
            return over(p, "did not load")
        end
    elseif p.step == "placed" then -- from the next tick on: a turn made as the clip starts did not stick
        local off, cos = off_place(p, me)
        local right = off <= OFF_M and cos >= OFF_COS
        if not right and p.time < AGAIN_S then
            return false
        end
        Log.info(string.format("arrest: %.2f m off the start of the animation, facing %.2f, try %d", off, cos, p.placed))
        if right or (p.placed >= PLACINGS and off <= ABOUT_M and cos >= ABOUT_COS) then
            go(p, "plays")
            if not Clips.play(p.ped, Clips.PRISONER, FROM_S, TO_S, BLEND_S) or not Clips.play(me, Clips.OFFICER, FROM_S, TO_S, BLEND_S) then
                return over(p, "refused by the game")
            end
        elseif p.placed >= PLACINGS or not place(p, me) then
            return over(p, "not possible, the two do not stand right")
        else
            go(p, "placed")
        end
    elseif p.step == "plays" then
        if not p.start.ready then
            local result = Clips.check(p.start, me, p.ped, dt)
            if result == "waiting" then
                p.time = 0
                return false
            elseif result ~= "ready" then
                p.cancelled = p.start.alone > 0
                return over(p, result)
            elseif p.start.elapsed > 0 then
                Log.info(string.format("arrest: cuffing started %.2f s late", p.start.elapsed))
            end
        end
        if p.time >= LENGTH_S then
            return over(p, "played to the end")
        elseif p.time >= p.look and p.time < LENGTH_S - LOOK_S then
            p.look += LOOK_S
            local x, y = Native.position(me)
            local u, v = Native.position(p.ped)
            if x ~= nil and y ~= nil and u ~= nil and v ~= nil then
                table.insert(p.apart, string.format("%.2f", math.sqrt((u - x) ^ 2 + (v - y) ^ 2)))
            end
            local mine, theirs = Clips.plays(me, Clips.OFFICER), Clips.plays(p.ped, Clips.PRISONER)
            if not mine or not theirs then
                if not p.missed then
                    p.missed, p.look = true, p.time + 0.10
                    return false
                end
                p.cancelled = true
                return over(p, string.format("broke off after %.1f s, you: %s, they: %s", p.time, tostring(mine), tostring(theirs)))
            end
            p.missed = false
        end
    end
    return false
end

return Cuffing
