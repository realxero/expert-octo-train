--!strict
-- Built-in, local animation names only. See NOTICE.md for vi-data and VISE.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Clips = require("lfr/world/clips")
local Settings = require("lfr/core/settings")

local Performance = {}
local REPTILE = "ambient@scenarios@creatures@land@reptile@"
local STAND = "ambient@scenarios@stand@"
local paths: { [string]: string } = {
    alligator = REPTILE .. "alligator@rest@head_down@idle",
    iguana = REPTILE .. "iguana@bask@idle",
    dance = STAND .. "dance@hiphop@med@",
    stress = STAND .. "stressed@",
    fold = STAND .. "armscrossed@",
    watch = STAND .. "police@guard@",
    inspect = STAND .. "inspect@male_a@average@base",
    aim = "gameplay@ai_combat@amb_m@shortarm@aggro@standing@aim@idle@stance_lw",
    kneel = "ambient@scenarios@kneel@inspect@ground@male_a@average@base",
}

export type Cue = {
    role: string, ped: string, model: string?, dict: number, name: number, duration: number?,
    time: number, sent: number?, checked: boolean, loaded: boolean,
}

function Performance.start(ped: string, role: string, duration: number?): Cue?
    local path = paths[role]
    if path == nil or not Settings.get("call_animation") or not Native.exists(ped) or Native.is_dead(ped) then return nil end
    if role == "aim" then
        local ok, male = Native.call("PED::IS_PED_MALE", "h->b", ped)
        if ok and male == false then path = string.gsub(path, "@amb_m@", "@amb_f@") end
    elseif string.sub(path, -1) == "@" then
        local ok, male = Native.call("PED::IS_PED_MALE", "h->b", ped)
        path ..= if ok and male == false then "female_a@average@base" else "male_a@average@base"
    end
    local dict = vise.joaat(path)
    if not Clips.ask(dict) then
        Log.once("field." .. role, "calls: no clip for " .. role)
        return nil
    end
    local name = if role == "aim" then "idle_v01" elseif role == "alligator" or role == "iguana" then "idle_b" else "base"
    return { role = role, ped = ped, model = Native.model(ped), dict = dict, name = vise.joaat(name), duration = duration,
        time = 0, sent = nil, checked = false, loaded = true }
end

function Performance.stop(c: Cue?)
    if c == nil or not c.loaded then return end
    c.loaded = false
    if c.sent ~= nil and Native.exists(c.ped) and Native.model(c.ped) == c.model then
        Clips.stop(c.ped, c.dict, c.name)
    end
    Clips.drop(c.dict)
end

function Performance.tick(c: Cue?, dt: number)
    if c == nil or not c.loaded then return end
    c.time += dt
    if not Settings.get("call_animation") or not Native.exists(c.ped) or Native.is_dead(c.ped)
        or Native.model(c.ped) ~= c.model or Native.vehicle(c.ped) ~= nil then
        Performance.stop(c)
        return
    end
    if c.sent == nil then
        if Clips.here(c.dict) then
            if Clips.play(c.ped, c.dict, c.name, c.duration) then
                c.sent = c.time
                return
            end
        elseif c.time < 1.25 then
            return
        end
        Performance.stop(c)
    elseif not c.checked and c.time - c.sent > 0.25 then
        c.checked = true
        Log.info("calls: clip " .. c.role .. " playing=" .. tostring(Clips.plays(c.ped, c.dict, c.name)))
    end
end

return Performance
