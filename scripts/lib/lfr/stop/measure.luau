--!strict
-- A test for building the arrest, started by hand in the F4 menu while a prisoner in cuffs is with you.
--
--   loads -> origin -> back -> plays -> over
--
-- The game's own officers cuff somebody, walk them to the car and put them in the back seat in one long pair of clips (seen in
-- game, 2026-12-27; names and length from ragetools/vi-data). To play that at your patrol car we must know where in the clips
-- each part is, and where the two stand. No list says so. So both clips are played once here, and the log gets lines with
-- "measure:". "origin" asks for the clips at one given place, which shows whether the game then puts both where they belong.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Cuffing = require("lfr/stop/cuffing")

local Measure = {}

local DICT = 0x8815E94B -- scripted@interactive_events@ie_duist@ig1_fail
local OFFICER, PRISONER = 0xD72BA5E0, 0x3929A597 -- arrest_cop, arrest_drunk
local LENGTH_S = 37
local LOAD_S = 3
local ORIGIN_S, BACK_S = 0.5, 0.3
local BEHIND_M = 1 -- where you start: behind them, facing the same way
local EVERY_S = 0.25
local BONES = { "SKEL_Pelvis", "SKEL_Head", "SKEL_L_Hand", "SKEL_R_Hand" }

type Place = { x: number, y: number, z: number, fx: number, fy: number }

export type Measure = {
    me: string,
    ped: string,
    step: string,
    time: number, -- in this step
    look: number,
    at: Place, -- where the prisoner stood, and how: everything in the log is seen from there
}

local function go(m: Measure, step: string)
    m.step, m.time, m.look = step, 0, 0
end

local function place_of(ped: string): Place?
    local x, y, z = Native.position(ped)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", ped)
    if x == nil or y == nil or z == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number" then
        return nil
    end
    local long = math.sqrt(fx * fx + fy * fy)
    return if long < 0.01 then nil else { x = x, y = y, z = z, fx = fx / long, fy = fy / long }
end

-- Nil when it cannot be done.
function Measure.begin(me: string, ped: string): Measure?
    local at = place_of(ped)
    local ok, there = Native.call("STREAMING::DOES_ANIM_DICT_EXIST", "u32->b", DICT)
    if at == nil or not ok or there ~= true or not Native.call("STREAMING::REQUEST_ANIM_DICT", "u32->", DICT) then
        Log.info("measure: the clips are not there")
        return nil
    end
    Cuffing.put_weapon_away(me)
    return { me = me, ped = ped, step = "loads", time = 0, look = 0, at = at }
end

local function end_clips(m: Measure)
    for ped, clip in { [m.me] = OFFICER, [m.ped] = PRISONER } do
        if Native.exists(ped) and not Native.is_dead(ped) then
            Native.call("TASK::STOP_ANIM_TASK", "h,u32,u32,f32->", ped, DICT, clip, 0.1)
        end
    end
end

local function put(ped: string, x: number, y: number, at: Place)
    Native.place(ped, x, y, at.z)
    local ok, heading = Native.call("MISC::GET_HEADING_FROM_VECTOR_2D", "f32,f32->f32", at.fx, at.fy) -- in the game's own unit
    if ok and type(heading) == "number" then
        Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", ped, heading)
    end
end

local function both_back(m: Measure)
    local at = m.at
    put(m.ped, at.x, at.y, at)
    put(m.me, at.x - BEHIND_M * at.fx, at.y - BEHIND_M * at.fy, at)
end

-- From any step, and more than once.
function Measure.stop(m: Measure)
    local step = m.step
    if step == "over" then
        return
    end
    m.step = "over"
    if step ~= "loads" then
        end_clips(m)
    end
    if step == "origin" and Native.exists(m.me) and Native.exists(m.ped) then
        both_back(m) -- the clips may have put them anywhere
    end
    Native.call("STREAMING::REMOVE_ANIM_DICT", "u32->", DICT)
end

-- at: the place of the whole scene, with no turn, so that no unit of angles has to be known.
local function play(ped: string, clip: number, rate: number, seconds: number, at: Place?): boolean
    local b = buffer.create(0x90)
    buffer.writeu32(b, 0x08, DICT)
    buffer.writeu32(b, 0x0C, clip)
    buffer.writef32(b, 0x14, rate)
    buffer.writef32(b, 0x18, 1)
    buffer.writei32(b, 0x28, math.floor(seconds * 1000))
    buffer.writef32(b, 0x50, -1)
    if at ~= nil then
        buffer.writef32(b, 0x58, at.x)
        buffer.writef32(b, 0x5C, at.y)
        buffer.writef32(b, 0x60, at.z)
    end
    return (Native.call("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,sbuf->", ped, b))
end

-- Right, ahead and up of where the prisoner stood at the start.
local function seen(at: Place, x: number, y: number, z: number): string
    local dx, dy = x - at.x, y - at.y
    return string.format("%.3f %.3f %.3f", dx * at.fy - dy * at.fx, dx * at.fx + dy * at.fy, z - at.z)
end

local function write(m: Measure, who: string, ped: string, clip: number)
    local now = place_of(ped)
    if now == nil then
        return
    end
    local at = m.at
    local ok, phase = Native.call("ENTITY::GET_ENTITY_ANIM_CURRENT_TIME", "h,u32,u32->f32", ped, DICT, clip)
    local turn = math.atan2(at.fx * now.fy - at.fy * now.fx, at.fx * now.fx + at.fy * now.fy)
    local parts = { string.format("measure: %s %s %.4f at %s turn %.3f", m.step, who, if ok and type(phase) == "number" then phase else -1,
        seen(at, now.x, now.y, now.z), turn) }
    for _, name in BONES do
        local known, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", ped, vise.joaat(name))
        if known and type(bone) == "number" and bone > 0 then
            local there, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", ped, bone)
            if there and type(x) == "number" then
                table.insert(parts, string.sub(name, 6) .. " " .. seen(at, x, y, z))
            end
        end
    end
    Log.info(table.concat(parts, " | "))
end

local function write_both(m: Measure)
    write(m, "officer", m.me, OFFICER)
    write(m, "prisoner", m.ped, PRISONER)
end

-- Every tick, while both live. now: your ped, which the game can change. True when it is over.
function Measure.tick(m: Measure, now: string, dt: number): boolean
    m.time += dt
    if m.step == "over" or now ~= m.me or Native.vehicle(m.me) ~= nil or Native.vehicle(m.ped) ~= nil then
        Measure.stop(m)
        return true
    end
    Cuffing.hold_controls()
    Native.call("ENTITY::SET_ENTITY_NO_COLLISION_ENTITY", "h,h,b->", m.me, m.ped, true) -- for this tick
    if m.step == "loads" then
        local ok, loaded = Native.call("STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", DICT)
        if ok and loaded == true then
            Log.info(string.format("measure: the prisoner faces %.4f %.4f", m.at.fx, m.at.fy))
            go(m, "origin")
            play(m.ped, PRISONER, 0, ORIGIN_S + 1, m.at)
            play(m.me, OFFICER, 0, ORIGIN_S + 1, m.at)
        elseif not ok or m.time >= LOAD_S then
            Log.info("measure: the clips did not load")
            Measure.stop(m)
            return true
        end
    elseif m.step == "origin" and m.time >= ORIGIN_S then
        write_both(m)
        end_clips(m)
        both_back(m)
        go(m, "back")
    elseif m.step == "back" and m.time >= BACK_S then
        go(m, "plays")
        play(m.ped, PRISONER, 1, LENGTH_S)
        play(m.me, OFFICER, 1, LENGTH_S)
    elseif m.step == "plays" then
        if m.time >= LENGTH_S then
            Log.info("measure: done")
            Measure.stop(m)
            return true
        elseif m.time >= m.look then
            m.look += EVERY_S
            write_both(m)
        end
    end
    return false
end

return Measure
