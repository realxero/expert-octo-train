--!strict
-- Somebody holds their hands up, as long as you want it: at gunpoint, or while you search them. One at a time.
--
--   loads -> intro -> loop -> outro -> nobody
--
-- The clips are the game's own for an arrest, found by Florinida FR by ItsMK1. Without them the order still counts, only the
-- hands stay down.
local Log = require("lfr/core/log")
local Clips = require("lfr/world/clips")
local Native = require("lfr/world/native")

local Hands = {}

local MAN, WOMAN = 0x4E8AA0C8, 0x9B529090 -- gameplay@locomotion@male_type (female_type)@arrest@handsup@unarmed@normal
local INTRO, LOOP, OUTRO = 0xDA8F5F53, 0x4C633D07, 0x5D40B28D
local MOVE_S = 2.667 -- up, and down again
local LOAD_S = 2

type Up = { ped: string, model: string, dict: number, step: string, time: number, clip: number?, held: boolean }

local up: Up? = nil

local function owned(u: Up): boolean
    return Native.exists(u.ped) and Native.model(u.ped) == u.model and not Native.is_dead(u.ped)
end

-- At once: whatever comes next takes over from here.
function Hands.drop()
    local u = up
    up = nil
    if u == nil then
        return
    end
    if u.clip ~= nil and owned(u) then
        Clips.stop(u.ped, u.dict, u.clip)
    end
    if u.held then
        Clips.drop(u.dict)
    end
end

function Hands.up(ped: string)
    if up ~= nil and up.ped == ped and up.step ~= "outro" and owned(up) then
        return
    end
    Hands.drop()
    local model = if Native.exists(ped) then Native.model(ped) else nil
    if model == nil or Native.is_dead(ped) or Native.vehicle(ped) ~= nil then return end
    local ok, male = Native.call("PED::IS_PED_MALE", "h->b", ped)
    local dict = if ok and male == false then WOMAN else MAN
    up = { ped = ped, model = model, dict = dict, step = "loads", time = 0, clip = nil, held = Clips.ask(dict) }
end

-- True from the order on, also when the game shows nothing.
function Hands.are_up(ped: string): boolean
    return up ~= nil and up.ped == ped and up.step ~= "outro" and owned(up)
end

local function go(u: Up, step: string, clip: number?, seconds: number?)
    u.step, u.time, u.clip = step, 0, clip
    if clip ~= nil then
        Clips.play(u.ped, u.dict, clip, seconds)
    end
end

function Hands.down()
    local u = up
    if u == nil or u.step == "outro" then return end
    if u.clip == nil or not owned(u) or Native.vehicle(u.ped) ~= nil then
        Hands.drop()
        return
    end
    -- An accepted outro can be ignored. End the indefinite loop before
    -- replacing its handle, so even a failed transition leaves no loop.
    if u.clip == LOOP then Clips.stop(u.ped, u.dict, LOOP) end
    go(u, "outro", OUTRO, MOVE_S)
end

-- Every tick while they live.
function Hands.tick(dt: number)
    local u = up
    if u == nil then
        return
    end
    if not owned(u) or Native.vehicle(u.ped) ~= nil then
        Hands.drop()
        return
    end
    u.time += dt
    if u.step == "loads" then
        if u.held and Clips.here(u.dict) then
            go(u, "intro", INTRO, MOVE_S)
        elseif not u.held or u.time >= LOAD_S then
            Log.info("stop: hands up without the animation")
            u.step = "none"
        end
    elseif u.step == "intro" and u.time >= MOVE_S - 0.25 then -- before it blends out
        Log.info("stop: hands up: " .. tostring(Clips.plays(u.ped, u.dict, INTRO)))
        go(u, "loop", LOOP, nil)
    elseif u.step == "outro" and u.time >= MOVE_S then
        local ped = u.ped
        Hands.drop()
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, -1) -- the animation took the place of that order
    end
end

return Hands
