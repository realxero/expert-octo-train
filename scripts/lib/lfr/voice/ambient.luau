--!strict
-- Short contextual replies in the speaking pedestrian's own voice. Contexts and the script
-- argument layout for 1.0.2.1 are documented by letilav0 in VISE (MIT, NOTICE.md).
-- No audio is read, saved or replaced. Leave the engine's choice of voice, line
-- variation, facial movement and whether a conversation may start alone.
local Native = require("lfr/world/native")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")

local Ambient = {}
-- Additional variants are reported by RydeME Partner and OberDriver (MIT,
-- NOTICE.md). They may be missing for a given pedestrian. Only the game's
-- active or changed last context is counted as a match.
local KIND: { [string]: number } = {
    hello = 0x9C023ECA, friendly = 0x9123729A, thanks = 0x697B520F, bye = 0x9AE2B3FC, taunt = 0x7544FF0B,
    greet_back = 0x891C6839, whats_up = 0x0E4F9AFF, disappointed = 0xD8A99553,
    warm_thanks = 0x6BAB3DDF, farewell = 0x18628258,
}
local SIMPLER: { [string]: string } = { friendly = "hello", greet_back = "hello", warm_thanks = "thanks", farewell = "bye" }
local GREETING: { [string]: boolean } = { hello = true, friendly = true, greet_back = true, whats_up = true }

function Ambient.enabled(): boolean
    return Settings.get("voices") and (Settings.get("native_npc_only") or Settings.get("native_replies")
        or Settings.get("assigned_replies"))
end

export type Reply = {
    ped: string, model: string, kind: string, context: number,
    asked: boolean, heard: boolean, elapsed: number,
    previous: number?, silent: boolean?,
}

function Ambient.offer(ped: string, kind: string): Reply?
    local context = KIND[kind]
    if context == nil or not Native.exists(ped) then return nil end
    local model = Native.model(ped)
    if model == nil then return nil end
    return { ped = ped, model = model, kind = kind, context = context, asked = false, heard = false, elapsed = 0 }
end

local function ask(ped: string, context: number, listener: string?): boolean?
    local data = buffer.create(0x48)
    buffer.writeu32(data, 0x10, context)
    buffer.writei32(data, 0x18, -1)
    buffer.writeu32(data, 0x1C, 0xA7D938A5)
    buffer.writeu32(data, 0x24, 4)
    buffer.writeu32(data, 0x28, 2)
    -- The target is a script handle, never a pointer or a voice override.
    if listener ~= nil and #listener == 16 and listener ~= ped and Native.exists(listener) then
        buffer.writestring(data, 0x2C, listener)
    end
    buffer.writeu32(data, 0x40, 2)
    buffer.writeu32(data, 0x44, 0x00010101)
    -- No pointer, force flag or override. A true return can still be silent.
    local ok, accepted = Native.call("AUDIO::PLAY_PED_AMBIENT_SPEECH_NATIVE", "h,sbuf->b", ped, data)
    return if ok and type(accepted) == "boolean" then accepted else nil
end

local function last(ped: string): number?
    local ok, value = Native.call("AUDIO::_GET_LAST_PLAYED_SPEECH_FOR_PED", "h->u32", ped)
    return if ok and type(value) == "number" then value else nil
end

function Ambient.speaking(ped: string): boolean
    local ok, speaking = Native.call("AUDIO::IS_ANY_SPEECH_PLAYING", "h->b", ped)
    return ok and speaking == true
end

-- Game Greet/Provoke can already be in progress before AUDIO reports
-- a context. The checks are for this particular speaker and listener.
local function responding(ped: string, listener: string?, greeting: boolean): boolean
    if listener == nil or listener == ped or not Native.exists(listener) then return false end
    local yes, hostile = Native.call("PED::_GET_IS_PED_INSULTING_PED", "h,h->b", ped, listener)
    if yes and hostile == true then return true end
    if not greeting then return false end
    local ok, saying = Native.call("PED::_GET_IS_PED_SAYING_HELLO_TO_PED", "h,h->b", ped, listener)
    return ok and saying == true
end

-- Caller has already checked the speaker is alive, present and audible.
-- "fallback" permits synthesis. "done" includes an unrelated conversation,
-- a disappearing speaker, or an uncertain read after submitting a request.
function Ambient.tick(r: Reply, dt: number, listener: string?): string
    if Native.model(r.ped) ~= r.model then return "done" end
    local ok, current = Native.call("AUDIO::_GET_PLAYING_SPEECH_CONTEXT", "h->u32", r.ped)
    if not ok or type(current) ~= "number" then return if r.asked then "done" else "fallback" end
    if not r.asked then
        if responding(r.ped, listener, GREETING[r.kind] == true) then
            Log.info("voice: ambient reply interacting")
            return "done"
        end
        if current ~= 0 or Ambient.speaking(r.ped) then
            Log.info("voice: ambient reply busy")
            return "done"
        end
        local checked, disabled = Native.call("AUDIO::IS_AMBIENT_SPEECH_DISABLED", "h->b", r.ped)
        if checked and disabled == true then
            Log.info("voice: ambient reply disabled")
            return "fallback"
        end
        r.previous = last(r.ped)
        Log.info("voice: ambient reply requested " .. r.kind)
        local accepted = ask(r.ped, r.context, listener)
        local next_kind = SIMPLER[r.kind]
        -- A firm refusal alone permits one equivalent, simpler context.
        -- Never retry on silence, delayed playback or uncertain status.
        if accepted == false and next_kind ~= nil then
            r.kind, r.context = next_kind, KIND[next_kind]
            Log.info("voice: ambient reply retry " .. r.kind)
            accepted = ask(r.ped, r.context, listener)
        end
        if not accepted then
            Log.info("voice: ambient reply refused " .. r.kind)
            return "fallback"
        end
        r.asked = true
        return "wait"
    end
    r.elapsed += dt
    if current == r.context then
        if not r.heard then
            Log.info(string.format("voice: ambient reply confirmed after %.2f s %s", r.elapsed, r.kind))
            r.heard = true
        end
        return if r.elapsed < 8 then "wait" else "done"
    elseif r.heard or current ~= 0 then
        return "done"
    elseif r.elapsed >= 0.85 then
        -- A short utterance can start and finish between two polls. A stale
        -- match from before this request cannot confirm the current line.
        local recent = last(r.ped)
        if r.previous ~= nil and recent ~= nil and recent ~= 0 and recent ~= r.previous then
            r.heard = recent == r.context
            if r.heard then Log.info("voice: ambient reply confirmed between ticks " .. r.kind) end
            return "done"
        end
        if Ambient.speaking(r.ped) then return "done" end
        if not r.silent then
            Log.info("voice: ambient reply stayed silent " .. r.kind)
            r.silent = true
        end
        return "fallback"
    end
    return "wait"
end

return Ambient
