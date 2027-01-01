--!strict
-- Short greetings in the speaking pedestrian's own voice. Contexts and the script
-- argument layout for 1.0.2.1 are documented by letilav0 in VISE (MIT, NOTICE.md).
-- No audio is read, saved or replaced. Leave the engine's choice of voice, line
-- variation, facial movement and whether a conversation may start alone.
local Native = require("lfr/world/native")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")

local Ambient = {}
local KIND: { [string]: number } = { hello = 0x9C023ECA, friendly = 0x9123729A, thanks = 0x697B520F, bye = 0x9AE2B3FC }

function Ambient.enabled(): boolean
    return Settings.get("voices") and (Settings.get("native_npc_only") or Settings.get("native_replies"))
end

export type Reply = {
    ped: string, model: string, context: number,
    asked: boolean, heard: boolean, elapsed: number,
    previous: number?, silent: boolean?,
}

function Ambient.offer(ped: string, kind: string): Reply?
    local context = KIND[kind]
    if context == nil or not Native.exists(ped) then return nil end
    local model = Native.model(ped)
    if model == nil then return nil end
    return { ped = ped, model = model, context = context, asked = false, heard = false, elapsed = 0 }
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

local function occupied(ped: string): boolean
    local ok, speaking = Native.call("AUDIO::IS_ANY_SPEECH_PLAYING", "h->b", ped)
    return ok and speaking == true
end

-- Caller has already checked the speaker is alive, present and audible.
-- "fallback" permits synthesis. "done" includes an unrelated conversation,
-- a disappearing speaker, or an uncertain read after submitting a request.
function Ambient.tick(r: Reply, dt: number, listener: string?): string
    if Native.model(r.ped) ~= r.model then return "done" end
    local ok, current = Native.call("AUDIO::_GET_PLAYING_SPEECH_CONTEXT", "h->u32", r.ped)
    if not ok or type(current) ~= "number" then return if r.asked then "done" else "fallback" end
    if not r.asked then
        if current ~= 0 or occupied(r.ped) then return "done" end
        r.previous = last(r.ped)
        local accepted = ask(r.ped, r.context, listener)
        if not accepted then
            -- Some voices have the regular greeting but no friendly variation.
            -- Only try a second context on a refusal, never on delayed playback.
            if accepted == false and r.context == KIND.friendly and ask(r.ped, KIND.hello, listener) then
                r.context = KIND.hello
                r.asked = true
                return "wait"
            end
            Log.once("voice.declined", "voice: ambient reply refused")
            return "fallback"
        end
        r.asked = true
        return "wait"
    end
    r.elapsed += dt
    if current == r.context then
        if not r.heard then
            Log.info(string.format("voice: ambient reply confirmed after %.2f s", r.elapsed))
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
            if r.heard then Log.info("voice: ambient reply confirmed between ticks") end
            return "done"
        end
        if occupied(r.ped) then return "done" end
        if not r.silent then
            Log.info("voice: ambient reply stayed silent")
            r.silent = true
        end
        return "fallback"
    end
    return "wait"
end

return Ambient
