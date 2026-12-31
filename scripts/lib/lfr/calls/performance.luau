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

type Pickup = {
    h: string, model: string, x: number, y: number, z: number, deadline: number,
}

export type Cue = {
    role: string, ped: string, model: string, dict: number, name: number, duration: number?,
    time: number, sent: number?, checked: boolean, loaded: boolean,
    poll: number, retry: boolean, missed: boolean, hand: number, closest: number?, lifted: boolean,
    interrupted: boolean, item: Pickup?,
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
        poll = 0, retry = false, missed = false, hand = 0, lifted = false, interrupted = false }
    if State.now.player.ped == ped then
        officer, State.now.call.acting = c, ped
    end
    return c
end

-- A rejected request leaves the staged object in place. An accepted one
-- may be delayed. Keep responsibility for it until we see whose hand has
-- it or return it to its original position. Never move a replacement.
local function same(item: Pickup): boolean
    return Native.exists(item.h) and Native.model(item.h) == item.model
end

local function put_back(c: Cue)
    local item = c.item
    c.item = nil
    if item == nil or not same(item) then return end
    local h = item.h
    local ok, parent = Native.call("ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", h)
    if ok and type(parent) == "string" and vise.native.handle_valid(parent) and parent ~= c.ped then return end
    Native.call("ENTITY::DETACH_ENTITY", "h,b,b->", h, true, false)
    Native.place(h, item.x, item.y, item.z)
    Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", h, true, true, false)
end

local function confirm(c: Cue, item: Pickup): boolean
    if not same(item) then return false end
    local ok, held = Native.call("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", item.h, c.ped)
    if ok and held == true then
        c.lifted = true
        return true
    end
    if c.time >= item.deadline then put_back(c) end
    return false
end

function Performance.stop(c: Cue?)
    if c == nil or not c.loaded then return end
    c.loaded = false
    put_back(c)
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
    if not Settings.get("call_animation") then
        Performance.stop(c)
        return
    end
    if not Native.exists(c.ped) or Native.is_dead(c.ped) or Native.model(c.ped) ~= c.model
        or Native.vehicle(c.ped) ~= nil or (officer == c and State.now.player.ped ~= c.ped) then
        c.interrupted = true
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
        c.interrupted = true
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
    -- A supported gesture that stopped early is different from an
    -- unavailable clip. Leave some room for the natural blend out.
    c.interrupted = c.checked and (duration == nil or elapsed < duration - 0.45)
    Log.info("calls: clip " .. c.role .. (if c.interrupted then " interrupted" elseif c.checked then " finished" else " did not start"))
    Performance.stop(c)
end

-- Called only after the scene owner has rechecked the exact prop and actor.
-- Sample until contact, leaving evidence in place if the rig never reaches it.
function Performance.lift(c: Cue?, ped: string, h: string): boolean
    if c == nil or not c.loaded or not c.checked or c.ped ~= ped or c.lifted then return false end
    local pending = c.item
    if pending ~= nil then return pending.h == h and confirm(c, pending) end
    if c.time < c.hand then return false end
    local radius = reach[c.role]
    local duration = c.duration
    if radius == nil or duration == nil or duration - c.time < 0.35 then return false end
    c.hand = c.time + 0.05
    if not Clips.plays(ped, c.dict, c.name) then return false end
    local model = Native.model(h)
    local x, y, z = Native.position(h)
    if model == nil or x == nil or y == nil or z == nil or not (math.abs(x) + math.abs(y) + math.abs(z) < 1e6) then return false end
    local held, gap = InHand.show(ped, h, radius)
    if gap ~= nil then
        c.closest = math.min(c.closest or math.huge, gap)
        if gap <= radius then c.hand = math.huge end -- do not fight a refused attachment
    end
    if not held then return false end
    local item: Pickup = { h = h, model = model, x = x, y = y, z = z, deadline = c.time + 0.35 }
    c.item = item
    return confirm(c, item)
end

return Performance
