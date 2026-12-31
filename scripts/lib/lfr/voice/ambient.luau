--!strict
-- Short greetings in the speaking pedestrian's own voice. Contexts and the script
-- argument layout for 1.0.2.1 are documented by letilav0 in VISE (MIT, NOTICE.md).
-- No audio is read, saved or replaced. Leave the engine's choice of voice, line
-- variation, facial movement and whether a conversation may start alone.
local Native = require("lfr/world/native")
local Log = require("lfr/core/log")

local Ambient = {}
local KIND: { [string]: number } = { hello = 0x9C023ECA, thanks = 0x697B520F, bye = 0x9AE2B3FC }

export type Reply = {
    ped: string, model: string, context: number,
    asked: boolean, heard: boolean, elapsed: number,
}

function Ambient.offer(ped: string, kind: string): Reply?
    local context = KIND[kind]
    if context == nil or not Native.exists(ped) then return nil end
    local model = Native.model(ped)
    if model == nil then return nil end
    return { ped = ped, model = model, context = context, asked = false, heard = false, elapsed = 0 }
end

local function ask(ped: string, context: number): boolean
    local data = buffer.create(0x48)
    buffer.writeu32(data, 0x10, context)
    buffer.writei32(data, 0x18, -1)
    buffer.writeu32(data, 0x1C, 0xA7D938A5)
    buffer.writeu32(data, 0x24, 4)
    buffer.writeu32(data, 0x28, 2)
    buffer.writeu32(data, 0x40, 2)
    buffer.writeu32(data, 0x44, 0x00010101)
    -- No pointer, force flag or override. A true return can still be silent.
    local ok, accepted = Native.call("AUDIO::PLAY_PED_AMBIENT_SPEECH_NATIVE", "h,sbuf->b", ped, data)
    return ok and accepted == true
end

-- Caller has already checked the speaker is alive, present and audible.
-- "fallback" permits synthesis. "done" includes an unrelated conversation,
-- a disappearing speaker, or an uncertain read after submitting a request.
function Ambient.tick(r: Reply, dt: number): string
    if Native.model(r.ped) ~= r.model then return "done" end
    local ok, current = Native.call("AUDIO::_GET_PLAYING_SPEECH_CONTEXT", "h->u32", r.ped)
    if not ok or type(current) ~= "number" then return if r.asked then "done" else "fallback" end
    if not r.asked then
        if current ~= 0 then return "done" end
        if not ask(r.ped, r.context) then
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
        Log.info("voice: ambient reply stayed silent")
        return "fallback"
    end
    return "wait"
end

return Ambient
