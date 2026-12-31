--!strict
-- Built-in, local animation names only. See NOTICE.md for vi-data and VISE.
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local InHand = require("lfr/world/in_hand")
local Clips = require("lfr/world/clips")
local Settings = require("lfr/core/settings")

local Performance = {}
local REPTILE = "ambient@scenarios@creatures@land@reptile@"
local STAND = "ambient@scenarios@stand@"
local PICKUP = "gameplay@interaction_prop@pickup@"
local reach: { [string]: number } = { small = 0.28, bag = 0.42, duffle = 0.42 }
local paths: { [string]: string } = {
    alligator = REPTILE .. "alligator@rest@head_down@idle",
    iguana = REPTILE .. "iguana@bask@idle",
    dance = STAND .. "dance@hiphop@med@",
    stress = STAND .. "stressed@",
    fold = STAND .. "armscrossed@",
    watch = STAND .. "police@guard@",
    inspect = STAND .. "inspect@",
    small = PICKUP .. "sml_item_generic@default@stand@rh@hold_rh_mid@ground",
    bag = PICKUP .. "med_gift_bag@default@stand@rh@ground",
    duffle = PICKUP .. "med_duffle@default@stand@rh@ground",
    aim = "gameplay@ai_combat@amb_m@shortarm@aggro@standing@aim@idle@stance_lw",
    kneel = "ambient@scenarios@kneel@inspect@ground@",
}

export type Cue = {
    role: string, ped: string, model: string, dict: number, name: number, duration: number?,
    time: number, sent: number?, checked: boolean, loaded: boolean,
    poll: number, retry: boolean, missed: boolean, hand: number, closest: number?, lifted: boolean,
}

local officer: Cue? = nil

function Performance.start(ped: string, role: string, duration: number?): Cue?
    local path = paths[role]
    if path == nil or not Settings.get("call_animation") or not Native.exists(ped) or Native.is_dead(ped) then return nil end
    local model = Native.model(ped)
    if model == nil then return nil end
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
    local name = if role == "aim" then "idle_v01" elseif role == "alligator" or role == "iguana" then "idle_b"
        elseif role == "small" or role == "bag" then "rf_base" else "base"
    local c: Cue = { role = role, ped = ped, model = model, dict = dict, name = vise.joaat(name), duration = duration,
        time = 0, sent = nil, checked = false, loaded = true,
        poll = 0, retry = false, missed = false, hand = 0, lifted = false }
    if State.now.player.ped == ped then
        officer, State.now.call.acting = c, ped
    end
    return c
end

function Performance.stop(c: Cue?)
    if c == nil or not c.loaded then return end
    c.loaded = false
    if officer == c then officer, State.now.call.acting = nil, nil end
    if c.sent ~= nil and Native.exists(c.ped) and Native.model(c.ped) == c.model then
        Clips.stop(c.ped, c.dict, c.name)
    end
    if reach[c.role] ~= nil then
        local gap = c.closest
        Log.info(string.format("calls: reach %s hand %s lifted=%s", c.role,
            if gap then string.format("%.0f cm", gap * 100) else "unread", tostring(c.lifted)))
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
    local elapsed = c.time
    local duration = c.duration
    if duration ~= nil and elapsed >= duration then
        Performance.stop(c)
        return
    end
    if elapsed < c.poll then return end
    local fell, down = Native.call("PED::IS_PED_RAGDOLL", "h->b", c.ped)
    if fell and down == true then
        Performance.stop(c)
        return
    end
    if c.sent == nil then
        if not Clips.here(c.dict) then
            if elapsed >= 1.25 then Performance.stop(c) end
            return
        end
        local left = if duration then duration - elapsed else nil
        if (left == nil or left > 0.4) and Clips.play(c.ped, c.dict, c.name, left) then
            c.sent, c.poll = elapsed, elapsed + 0.2
            return
        end
        Performance.stop(c)
        return
    end
    c.poll = elapsed + (if c.checked then 0.45 else 0.16)
    if Clips.plays(c.ped, c.dict, c.name) then
        if not c.checked then
            Log.info(string.format("calls: clip %s playing after %.2f s, retry=%s", c.role, elapsed, tostring(c.retry)))
        end
        c.checked, c.missed = true, false
        return
    end
    if not c.missed then c.missed = true; return end
    -- One missed start on a stationary actor can be retried. Never take
    -- control back after an interruption, and never repeat an armed threat.
    if not c.checked and not c.retry and c.role ~= "aim" and elapsed < 1.25 then
        local ok, speed = Native.call("ENTITY::GET_ENTITY_SPEED", "h->f32", c.ped)
        if ok and type(speed) == "number" and speed >= 0 and speed < 0.5 then
            Clips.stop(c.ped, c.dict, c.name)
            c.retry, c.missed, c.sent = true, false, nil
            return
        end
    end
    Log.info("calls: clip " .. c.role .. (if c.checked then " interrupted" else " did not start"))
    Performance.stop(c)
end

-- Called only after the scene owner has rechecked the exact prop and actor.
-- Sample until contact, leaving evidence in place if the rig never reaches it.
function Performance.lift(c: Cue?, ped: string, h: string): boolean
    if c == nil or not c.loaded or not c.checked or c.ped ~= ped or c.lifted or c.time < c.hand then return false end
    local radius = reach[c.role]
    local duration = c.duration
    if radius == nil or duration == nil or duration - c.time < 0.35 then return false end
    c.hand = c.time + 0.05
    if not Clips.plays(ped, c.dict, c.name) then return false end
    local held, gap = InHand.show(ped, h, radius)
    if gap ~= nil then
        c.closest = math.min(c.closest or math.huge, gap)
        if gap <= radius then c.hand = math.huge end -- do not fight a refused attachment
    end
    c.lifted = held
    return held
end

return Performance
