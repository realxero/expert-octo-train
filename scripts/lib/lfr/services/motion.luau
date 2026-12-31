--!strict
-- Names and lengths only, from ragetools/vi-data for build 1.0.2.1.
-- The game streams its own clips. Never task a patient, suspect or pilot.
local Settings = require("lfr/core/settings")
local Log = require("lfr/core/log")
local Clips = require("lfr/world/clips")
local InHand = require("lfr/world/in_hand")
local Native = require("lfr/world/native")

local Motion = {}
type Clip = { dict: number, clip: number, seconds: number }
local function clip(dict: string, name: string, seconds: number): Clip
    return { dict = vise.joaat(dict), clip = vise.joaat(name), seconds = seconds }
end

local actions: { [string]: Clip } = {
    revive = clip("gameplay@interaction_ped@revive@buddy", "revive", 3.5),
    examine = clip("ambient@scenarios@kneel@inspect@ground@male_a@average@idles@idle_lo", "idle_b", 6.7),
    check = clip("ambient@scenarios@stand@inspect@male_a@average@base", "base", 4),
    connect = clip("ambient@scenarios@kneel@inspect@ground@male_a@average@base", "base", 4),
    hook = clip("gameplay@interaction_prop@ambient@lever_tow_truck@default@stand@right_side@rh@mid", "rf_base", 3.9),
    spray = clip("ambient@scenarios@stand@hose@driveway@male_a@average@idles@idle_lo", "idle_a", 7.233),
    cover = clip("ambient@scenarios@stand@hose@driveway@male_a@average@idles@idle_med", "idle_f", 4.967),
}
local NOZZLE = "0x" .. string.upper(string.sub(vise.mm3_64("prop_am_ped_gardenhose_wand_anim_01a"), 3))
local refs: { [number]: number } = {}

type Session = {
    ped: string, model: string?, role: string, spec: Clip, age: number, delay: number,
    sent: number?, confirmed: boolean, prop: InHand.Thing?,
}
export type Group = { Session }

local function available(ped: string): boolean
    return Native.exists(ped) and not Native.is_dead(ped) and Native.vehicle(ped) == nil
end

function Motion.start(group: Group, ped: string, role: string, delay: number)
    if not Settings.get("service_animation") or not available(ped) then return end
    local spec = actions[role]
    local dict = spec.dict
    if refs[dict] == nil and not Clips.ask(dict) then
        Log.info("services: animation unavailable " .. role)
        return
    end
    refs[dict] = (refs[dict] or 0) + 1
    table.insert(group, { ped = ped, model = Native.model(ped), role = role, spec = spec, age = 0, delay = delay,
        sent = nil, confirmed = false, prop = nil })
end

local function release(s: Session)
    local dict = s.spec.dict
    if s.sent ~= nil and Native.exists(s.ped) and Native.model(s.ped) == s.model then Clips.stop(s.ped, dict, s.spec.clip) end
    if s.prop ~= nil then InHand.stop(s.prop) end
    if refs[dict] == 1 then
        refs[dict] = nil
        Clips.drop(dict)
    else
        refs[dict] -= 1
    end
end

local function advance(s: Session, dt: number): boolean
    s.age += dt
    local c, ped, sent = s.spec, s.ped, s.sent
    if not Settings.get("service_animation") or not available(ped) or Native.model(ped) ~= s.model then return false end
    if sent == nil then
        if s.age < s.delay then return true end
        if not Clips.here(c.dict) then
            if s.age < 1.5 then return true end
            Log.info("services: animation load timeout " .. s.role)
            return false
        end
        if not Clips.play(ped, c.dict, c.clip, c.seconds, nil) then
            Log.info("services: animation refused " .. s.role)
            return false
        end
        s.sent = s.age
    elseif s.age - sent >= c.seconds then
        return false
    elseif s.age - sent >= 0.15 then
        if Clips.plays(ped, c.dict, c.clip) then
            if not s.confirmed then
                s.confirmed = true
                Log.info(string.format("services: animation %s playing after %.2fs", s.role, s.age))
                if s.role == "spray" or s.role == "cover" then
                    s.prop = InHand.new(NOZZLE, ped, nil, false)
                end
            end
        elseif s.confirmed or s.age - sent >= 0.9 then
            Log.info(string.format("services: animation %s absent after %.2fs", s.role, s.age))
            return false
        end
    end
    local prop = s.prop
    if prop ~= nil and not prop.over then
        InHand.tick(prop, dt)
        if prop.over then
            Log.info("services: " .. s.role .. (if prop.made ~= nil then " nozzle acquired" else " nozzle missing"))
        end
    end
    return true
end

function Motion.tick(group: Group, dt: number)
    for i = #group, 1, -1 do
        local s = group[i]
        if not advance(s, dt) then
            release(s)
            table.remove(group, i)
        end
    end
end

function Motion.stop(group: Group)
    for _, s in group do release(s) end
    table.clear(group)
end

return Motion
