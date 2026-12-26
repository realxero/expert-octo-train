--!strict
-- The arrest the game's own officers play: both of you move together while the cuffs go on. Whenever anything is not as the
-- game needs it, this is over at once and the arrest goes on without the animation.
--
--   ready -> loads -> settles -> plays -> over
--
-- The clips, the place and turn they start from, their data block and the controls to switch off are from Leonida First
-- Responder and Florinida FR by ItsMK1. The log says what the game did, in lines with "arrest:".
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")

local Cuffing = {}

local DICT = 0xF89EC4E3 -- gameplay@grapple@unarmed@arrest@combat
local OFFICER, PRISONER = 0x70DE28AD, 0x9BD7A810 -- stand_arrest_v1_att and _vic
local LENGTH_S = 6.033
-- Where the prisoner stands when both clips begin, seen by the officer, and how far they are turned to the left of them.
local RIGHT_M, AHEAD_M, TURN = -0.16349, 0.16430, 1.5949
local SPAN_M = math.sqrt(RIGHT_M ^ 2 + AHEAD_M ^ 2)
local HEIGHT_M = 0.5 -- more than this between you: a wall, stairs or a roof
local LOAD_S = 2
local SETTLE_S = 0.5 -- the weapon goes away. A turn made as the clip starts did not stick (from Leonida First Responder)
local OFF_M, OFF_COS = 0.1, 0.96 -- as far as the two may be off their places, about 16 degrees
local PLACINGS = 2
local LOOK_S = 0.5 -- how often to look whether both still play. The end blends out, so not in the last
local BLEND_OUT = 0.0625
local CONTROLS = {
    0x4D8FB4C1, 0xFDA83190, 0x8FFC75D6, 0xD9D0E1C0, -- walk, sprint, jump
    0x07CE1E61, 0xF84FA74F, 0xE30CD707, 0xCEFD9220, -- attack, aim, reload, get in
    0xDB096B85, 0xB2F377E8, 0x215BD5F2, 0x72C288E6, -- crouch, melee, light and heavy attack
}

export type Pair = {
    ped: string,
    me: string?, -- once it has begun
    step: string,
    time: number, -- in this step
    look: number,
    placed: number,
    held: boolean, -- the clips are asked for
}

-- Asks for the clips, so that they are there when the cuffs go on.
function Cuffing.new(ped: string): Pair
    local p: Pair = { ped = ped, me = nil, step = "ready", time = 0, look = 0, placed = 0, held = false }
    if Settings.get("arrest_animation") then
        local ok, there = Native.call("STREAMING::DOES_ANIM_DICT_EXIST", "u32->b", DICT)
        p.held = ok and there == true and Native.call("STREAMING::REQUEST_ANIM_DICT", "u32->", DICT)
    end
    return p
end

local function go(p: Pair, step: string)
    p.step, p.time, p.look = step, 0, LOOK_S
end

-- From any step, and more than once. Only our own clips are ended, nothing else the two are doing.
function Cuffing.stop(p: Pair)
    local me = p.me
    if p.step == "plays" and me ~= nil then
        for ped, clip in { [me] = OFFICER, [p.ped] = PRISONER } do
            if Native.exists(ped) and not Native.is_dead(ped) then
                Native.call("TASK::STOP_ANIM_TASK", "h,u32,u32,f32->", ped, DICT, clip, BLEND_OUT)
            end
        end
    end
    p.step = "over"
    if p.held then
        p.held = false
        Native.call("STREAMING::REMOVE_ANIM_DICT", "u32->", DICT)
    end
end

-- False when there is no animation to play.
function Cuffing.start(p: Pair, me: string): boolean
    if p.step ~= "ready" or not p.held then
        Cuffing.stop(p)
        return false
    end
    p.me = me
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

-- Do both stand as the clips need it?
local function in_place(p: Pair, me: string): boolean
    local x, y = Native.position(me)
    local u, v = Native.position(p.ped)
    local fx, fy = facing(me)
    local gx, gy = facing(p.ped)
    if x == nil or y == nil or u == nil or v == nil or fx == nil or fy == nil or gx == nil or gy == nil then
        return false
    end
    local tx, ty = turned(fx, fy)
    local off = math.sqrt((x + RIGHT_M * fy + AHEAD_M * fx - u) ^ 2 + (y - RIGHT_M * fx + AHEAD_M * fy - v) ^ 2)
    local cos = tx * gx + ty * gy
    Log.info(string.format("arrest: %.2f m off the start of the animation, facing %.2f", off, cos))
    return off <= OFF_M and cos >= OFF_COS
end

local function put_weapon_away(me: string)
    local ok, none = Native.call("WEAPON::_GET_DEFAULT_UNARMED_WEAPON_HASH", "h->u32", me)
    if ok and type(none) == "number" and none ~= 0 then
        Native.call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, none, true, 0, false, false, 0)
    end
end

local function play(ped: string, clip: number): boolean
    local b = buffer.create(0x90)
    buffer.writeu32(b, 0x08, DICT)
    buffer.writeu32(b, 0x0C, clip)
    buffer.writef32(b, 0x14, 1)
    buffer.writef32(b, 0x18, 1) -- speed
    buffer.writef32(b, 0x20, 0.125) -- blend in
    buffer.writef32(b, 0x24, 0.125) -- and out
    buffer.writei32(b, 0x28, math.floor(LENGTH_S * 1000))
    buffer.writef32(b, 0x50, -1)
    return (Native.call("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,sbuf->", ped, b))
end

local function plays(ped: string, clip: number): boolean
    local ok, on = Native.call("ENTITY::IS_ENTITY_PLAYING_ANIM", "h,u32,u32,i32->b", ped, DICT, clip, 1)
    return ok and on == true
end

local function over(p: Pair, why: string): boolean
    Log.info("arrest: animation " .. why)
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
    if me ~= now or Native.vehicle(me) ~= nil or Native.vehicle(p.ped) ~= nil then
        return over(p, "not possible here")
    end
    for _, control in CONTROLS do -- for this tick only, so nothing has to be given back
        Native.call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, control, true)
    end
    if p.placed > 0 then
        Native.call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", me, p.ped, true) -- for this tick too
    end
    if p.step == "loads" then
        local ok, loaded = Native.call("STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", DICT)
        if ok and loaded == true then
            put_weapon_away(me)
            if not place(p, me) then
                return over(p, "not possible here")
            end
            go(p, "settles")
        elseif not ok or p.time >= LOAD_S then
            return over(p, "did not load")
        end
    elseif p.step == "settles" and p.time >= SETTLE_S then
        if in_place(p, me) then
            go(p, "plays")
            if not play(p.ped, PRISONER) or not play(me, OFFICER) then
                return over(p, "refused by the game")
            end
        elseif p.placed >= PLACINGS or not place(p, me) then
            return over(p, "not possible, the two do not stand right")
        else
            go(p, "settles")
        end
    elseif p.step == "plays" then
        if p.time >= LENGTH_S then
            return over(p, "played to the end")
        elseif p.time >= p.look and p.time < LENGTH_S - LOOK_S then
            p.look += LOOK_S
            local mine, theirs = plays(me, OFFICER), plays(p.ped, PRISONER)
            if not mine or not theirs then
                return over(p, string.format("broke off after %.1f s, you: %s, they: %s", p.time, tostring(mine), tostring(theirs)))
            end
        end
    end
    return false
end

return Cuffing
