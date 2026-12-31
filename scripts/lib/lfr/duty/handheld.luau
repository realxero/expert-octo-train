--!strict
-- You take the radio from your belt while you talk to dispatch, and put it back when all is said. Only on foot with empty
-- hands: in the car the radio is built in. Without the clips or the radio the words are all the same.
--
--   idle -> loads -> comes -> up -> down -> idle
--
-- The clips, their data block, the radio and how it sits in the hand are from Florinida FR by ItsMK1, whose authors saw them
-- work in the game. The log says what the game did, in lines with "radio:".
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")

local t = Text.t

local Handheld = { name = "handheld", start = nil :: any, tick = nil :: any, stop = nil :: any }

local DICT = 0x3C635AB7 -- ambient@iteminteraction@clothing@rh@from_hip@walkietalkie
local INTRO, BASE, OUTRO = 0xDA8F5F53, 0x44E21C90, 0x5D40B28D
local INTRO_S, OUTRO_S = 1.867, 2.133
local RADIO = "0x811A343152CA7CAF" -- prop_am_walkie_talkie_01a -- vise-validate: model-hash
local HANDLE, HAND = 0x81D2D8BE, vise.joaat("SKEL_R_Hand") -- PH_R_Hand is made for things, the hand is not
local TURN = math.pi -- its speaker to your face. In radians, by VISE's notes on this function; not seen in the game yet
local LOAD_S, FIND_S = 2, 1
local FOUND_M = 0.3
local LOOK_S = 0.3
local LINE_MIN_S, LINE_CHAR_S = 2.5, 0.06 -- as the HUD reads
local MOST_S = 25 -- then it goes back whatever happens
local STUCK_S, WALK_MPS, STICK = 0.5, 0.5, 0.25 -- you want to walk, and the clip holds you
local ARMED = 4 -- guns

type Voice = { over: boolean, spoken: boolean }

local now = State.now
local step, time, look = "idle", 0.0, 0.0
local me: string? = nil
local actor_model: string? = nil
local prop: string? = nil
local clip: number? = nil
local loaded = false -- we asked for the clips and the radio
type Point = { x: number, y: number, z: number }
local pending: Point? = nil
local remaining = 0
local at: Point? = nil -- where the radio is made
local left, most = 0.0, 0.0
local voices: { Voice } = {}
local stuck = 0.0
local off = false -- not in this version of the game

local function go(name: string)
    step, time, look = name, 0, LOOK_S
end

local function find(spot: { x: number, y: number, z: number }): string?
    for _, mission in { true, false } do
        local ok, h = Native.call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", spot.x, spot.y, spot.z, FOUND_M,
            RADIO, 0, mission)
        if ok and type(h) == "string" and vise.native.handle_valid(h) and Native.exists(h) and Native.model(h) == RADIO then
            return h
        end
    end
    return nil
end

-- A canceled request can materialize after the voice stops. No new
-- request can reuse the same spot until this one is settled.
local function collect(dt: number)
    local spot = pending
    if spot == nil then return end
    remaining -= dt
    local h = find(spot)
    if h ~= nil then Native.delete(h) end
    if h ~= nil or remaining <= 0 then pending = nil end
end

local function stop_clip()
    local ped, c = me, clip
    clip = nil
    if ped ~= nil and c ~= nil and Native.exists(ped) and Native.model(ped) == actor_model and not Native.is_dead(ped) then
        Native.call("TASK::STOP_ANIM_TASK", "h,u32,u32,f32->", ped, DICT, c, 0.125)
    end
end

-- From any step, and more than once.
local function put_away(why: string)
    if step == "idle" then
        return
    end
    Log.info("radio: " .. why)
    stop_clip()
    local h = prop
    if h ~= nil then
        if Native.exists(h) and Native.model(h) == RADIO then Native.delete(h) end
        prop = nil
    elseif at ~= nil then
        pending, remaining = at, math.max(0, FIND_S - time)
        collect(0)
    end
    if loaded then
        loaded = false
        Native.call("STREAMING::REMOVE_ANIM_DICT", "u32->", DICT)
        Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", RADIO)
    end
    me, actor_model, at, voices, left, stuck = nil, nil, nil, {}, 0, 0
    go("idle")
end

local function play(ped: string, name: number, seconds: number?): boolean
    local b = buffer.create(0x90)
    buffer.writeu32(b, 0x08, DICT)
    buffer.writeu32(b, 0x0C, name)
    buffer.writef32(b, 0x14, 1)
    buffer.writef32(b, 0x18, 1) -- speed
    buffer.writeu32(b, 0x1C, 0x52768EF6)
    buffer.writef32(b, 0x20, 1) -- blend in
    buffer.writef32(b, 0x24, 0.125) -- and out
    buffer.writei32(b, 0x28, if seconds ~= nil then math.floor(seconds * 1000) else -1)
    buffer.writeu32(b, 0x38, if seconds == nil then 1 else 0) -- again and again
    buffer.writeu32(b, 0x40, 1) -- next to walking, not instead of it
    buffer.writef32(b, 0x50, -1)
    buffer.writeu32(b, 0x84, 2)
    if not Native.call("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,sbuf->", ped, b) then return false end
    clip = name
    return true
end

local function plays(ped: string): boolean
    local ok, on = Native.call("ENTITY::IS_ENTITY_PLAYING_ANIM", "h,u32,u32,i32->b", ped, DICT, clip, 1)
    return ok and on == true
end

local function armed(ped: string): boolean
    local ok, yes = Native.call("WEAPON::IS_PED_ARMED", "h,i32->b", ped, ARMED)
    return not ok or yes == true
end

-- On foot, with nothing else to do.
local function may(ped: string): boolean
    return now.player.visible and Native.exists(ped) and not Native.is_dead(ped) and Native.vehicle(ped) == nil
        and not now.kit.changing and not now.custody.on and not now.stop.acting
        and now.call.acting ~= ped and not armed(ped)
end

local function bone(ped: string): number?
    for _, name in { HANDLE, HAND } do
        local ok, index = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", ped, name)
        if ok and type(index) == "number" and index > 0 then
            return index
        end
    end
    return nil
end

local function take_out()
    local ped = now.player.ped
    if off or pending ~= nil or step ~= "idle" or ped == nil or not Settings.get("radio_animation") or not may(ped) then
        return
    end
    local ok, there = Native.call("STREAMING::DOES_ANIM_DICT_EXIST", "u32->b", DICT)
    if not ok or type(there) ~= "boolean" then return end
    if not there then
        off = true
        Log.info("radio: the clips are not in this version of the game")
        return
    end
    actor_model = Native.model(ped)
    if actor_model == nil then return end
    me, loaded, most, left = ped, true, MOST_S, 0
    Native.call("STREAMING::REQUEST_ANIM_DICT", "u32->", DICT)
    Native.call("STREAMING::REQUEST_MODEL", "u64->", RADIO)
    go("loads")
end

local function ready(): boolean
    local ok, clips = Native.call("STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", DICT)
    local ok_m, model = Native.call("STREAMING::HAS_MODEL_LOADED", "u64->b", RADIO)
    return ok and ok_m and clips == true and model == true
end

-- The game does not say what it made: it is the one of that model right where it was asked for.
local function make(ped: string): boolean
    local index = bone(ped)
    if index == nil then
        return false
    end
    local ok, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", ped, index)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return false
    end
    local spot = { x = x, y = y, z = z }
    if find(spot) ~= nil then -- somebody else's
        return false
    end
    local asked, taken = Native.call("VISE::_CREATE_OBJECT", "u64,v3,b->i32", RADIO, x, y, z, false)
    if not asked or taken ~= 1 then return false end
    at = spot
    return true
end

local function hold(ped: string, h: string): boolean
    local index = bone(ped)
    if index == nil then return false end
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", h, true, true)
    Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", h, false, false, false)
    return (Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", h, ped, index, 0, 0, 0, 0, 0, TURN,
        false, false, false, false, 2))
end

local function wants_to_walk(): boolean
    for _, control in { 0x4D8FB4C1, 0xFDA83190 } do
        local ok, push = Native.call("PAD::GET_CONTROL_NORMAL", "i32,u32->f32", 0, control)
        if ok and type(push) == "number" and math.abs(push) > STICK then
            return true
        end
    end
    return false
end

-- True when the clip keeps you from walking.
local function holds_you(ped: string, dt: number): boolean
    local ok, mps = Native.call("ENTITY::GET_ENTITY_SPEED", "h->f32", ped)
    if ok and type(mps) == "number" and mps < WALK_MPS and wants_to_walk() then
        stuck += dt
    else
        stuck = 0
    end
    return stuck >= STUCK_S
end

local function all_said(): boolean
    for _, v in voices do
        if not v.over then
            return false
        end
    end
    return left <= 0
end

function Handheld.start()
    -- after voice/voice, which adds who is heard
    Events.on("speech", function(e: any)
        if e.title ~= t("call.radio") then
            return
        end
        local mine = t("talk.you", { line = "" })
        local seconds, yours = 0, false
        for _, part in string.split(e.body, "\n") do
            seconds += math.max(LINE_MIN_S, #part * LINE_CHAR_S)
            yours = yours or string.sub(part, 1, #mine) == mine
        end
        if yours then
            take_out()
        end
        if step ~= "idle" and step ~= "down" then
            for _, v in e.voices or {} do
                table.insert(voices, v)
            end
            left = math.max(left, if e.voices ~= nil and next(e.voices) ~= nil then LINE_MIN_S else seconds)
        end
    end)
    Events.on("radio.wait", function(seconds: any)
        left = math.max(left, seconds + 1)
    end)
    Events.on("module.failed", function(name: any)
        if name == Handheld.name then
            put_away("switched off")
        end
    end)
end

function Handheld.tick(dt: number)
    collect(dt)
    local ped = me
    if step == "idle" or ped == nil then
        return
    end
    time += dt
    left -= dt
    most -= dt
    if ped ~= now.player.ped or not Settings.get("radio_animation") or not may(ped) or Native.model(ped) ~= actor_model then
        put_away("put away, your hands are needed")
        return
    end
    if step == "loads" then
        if ready() then
            if make(ped) then
                go("comes")
            else
                put_away("the game made no radio")
            end
        elseif time > LOAD_S then
            put_away("the clips did not load")
        end
        return
    elseif step == "comes" then
        local h = if at ~= nil then find(at) else nil
        if h ~= nil then
            prop = h
            if not hold(ped, h) or not play(ped, INTRO, INTRO_S) then
                put_away("could not take out the radio")
                return
            end
            go("up")
        elseif time > FIND_S then
            put_away("the radio did not come")
        end
        return
    end
    local held = prop
    if held == nil or not Native.exists(held) or Native.model(held) ~= RADIO then
        put_away("radio lost")
        return
    end
    if holds_you(ped, dt) then
        put_away("put away, it kept you from walking")
        return
    elseif step == "up" then
        if clip == INTRO and time >= INTRO_S then
            if not play(ped, BASE, nil) then put_away("hold refused"); return end
            look = time + LOOK_S
        elseif time >= look then
            look = time + LOOK_S
            if not plays(ped) then
                put_away("the game ended the animation")
                return
            end
        end
        if clip == BASE and (all_said() or most <= 0) then
            -- OUTRO can be accepted without displacing the endless BASE.
            -- End our own loop while we still know which clip is running.
            stop_clip()
            if not play(ped, OUTRO, OUTRO_S) then put_away("put-away refused"); return end
            go("down")
        end
    elseif time >= OUTRO_S then
        put_away("played to the end")
    end
end

function Handheld.stop(reason: string)
    if reason ~= "shutdown" then
        put_away("the mod goes away")
        collect(FIND_S)
    end
end

return Handheld :: typeof(Handheld) & Types.Module
