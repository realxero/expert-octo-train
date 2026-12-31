--!strict
-- Plays one of the game's own animation clips on somebody. The clips come from the game's files and have to be asked for first.
-- How a clip is started is from VISE's animation player and Florinida FR by ItsMK1.
local Native = require("lfr/world/native")

local Clips = {}

local requests: { [number]: number } = {}
local LOOP = 1 -- the animation flag
local BLEND_IN_S, BLEND_OUT_S = 0.25, 0.25

-- False when the game does not have them. Each one that was asked for has to be dropped again.
function Clips.ask(dict: number): boolean
    local n = requests[dict] or 0
    if n == 0 then
        local ok, there = Native.call("STREAMING::DOES_ANIM_DICT_EXIST", "u32->b", dict)
        if not ok or there ~= true or not Native.call("STREAMING::REQUEST_ANIM_DICT", "u32->", dict) then return false end
    end
    requests[dict] = n + 1
    return true
end

function Clips.here(dict: number): boolean
    local ok, loaded = Native.call("STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", dict)
    return ok and loaded == true
end

function Clips.drop(dict: number)
    local n = requests[dict] or 0
    if n == 0 then return end
    if n > 1 then
        requests[dict] = n - 1
        return
    end
    requests[dict] = nil
    Native.call("STREAMING::REMOVE_ANIM_DICT", "u32->", dict)
end

-- seconds: nil repeats it until it is stopped. from: the part of the clip that is left out at the start, 0 to 1.
function Clips.play(ped: string, dict: number, clip: number, seconds: number?, from: number?): boolean
    local b = buffer.create(0x90)
    buffer.writeu32(b, 0x08, dict)
    buffer.writeu32(b, 0x0C, clip)
    buffer.writef32(b, 0x10, from or 0)
    buffer.writef32(b, 0x14, 1) -- speed
    buffer.writef32(b, 0x18, 1) -- weight
    buffer.writef32(b, 0x20, BLEND_IN_S)
    buffer.writef32(b, 0x24, BLEND_OUT_S)
    buffer.writei32(b, 0x28, if seconds ~= nil then math.floor(seconds * 1000) else -1)
    buffer.writeu32(b, 0x38, if seconds == nil then LOOP else 0)
    buffer.writef32(b, 0x50, -1)
    return (Native.call("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,sbuf->", ped, b))
end

function Clips.plays(ped: string, dict: number, clip: number): boolean
    local ok, on = Native.call("ENTITY::IS_ENTITY_PLAYING_ANIM", "h,u32,u32,i32->b", ped, dict, clip, 1)
    return ok and on == true
end

-- Ends only this clip, nothing else they are doing.
function Clips.stop(ped: string, dict: number, clip: number)
    if Native.exists(ped) and not Native.is_dead(ped) then
        Native.call("TASK::STOP_ANIM_TASK", "h,u32,u32,f32->", ped, dict, clip, BLEND_OUT_S)
    end
end

-- Turns somebody to look along (x, y).
function Clips.face(ped: string, x: number, y: number)
    if x * x + y * y > 0.0001 then
        local ok, heading = Native.call("MISC::GET_HEADING_FROM_VECTOR_2D", "f32,f32->f32", x, y) -- in the game's own unit
        if ok and type(heading) == "number" then
            Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", ped, heading)
        end
    end
end

return Clips
