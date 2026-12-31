--!strict
-- The arrest that the game's own officers play when somebody fails the sobriety test: one long pair of clips, in which they
-- turn the driver round and cuff them, walk them to the back door of the police car, seat them and shut the door.
-- stop/cuffing and stop/seating each play their part of it.
--
-- The names and the length are from ragetools/vi-data. When each part comes and where the two and the car stand is in no list:
-- it was measured in the game on 2026-12-28, by playing both clips next to each other and writing down hips, heads and hands.
-- Fitting the officer's hands to the prisoner's wrists gave how the two belong together. The officer's hand then also comes to
-- the prisoner's head as they get in, and the officer's last place is a driver's seat in front of them, as in the game's scene.
local Native = require("lfr/world/native")

local ArrestClips = {}

ArrestClips.DICT = 0x8815E94B -- scripted@interactive_events@ie_duist@ig1_fail
ArrestClips.OFFICER, ArrestClips.PRISONER = 0xD72BA5E0, 0x3929A597 -- arrest_cop, arrest_drunk
local LENGTH_S = 37

-- From one second of the clip to another. They go on from where they stand: the clip moves them.
function ArrestClips.play(ped: string, clip: number, from: number, to: number, blend: number): boolean
    local b = buffer.create(0x90)
    buffer.writeu32(b, 0x08, ArrestClips.DICT)
    buffer.writeu32(b, 0x0C, clip)
    buffer.writef32(b, 0x10, from / LENGTH_S)
    buffer.writef32(b, 0x14, 1)
    buffer.writef32(b, 0x18, 1) -- speed
    buffer.writef32(b, 0x20, blend) -- in
    buffer.writef32(b, 0x24, blend) -- and out
    buffer.writei32(b, 0x28, math.floor((to - from) * 1000 + 0.5))
    buffer.writef32(b, 0x50, -1)
    return (Native.call("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,sbuf->", ped, b))
end

function ArrestClips.stop(ped: string, clip: number, blend: number)
    if Native.exists(ped) and not Native.is_dead(ped) then
        Native.call("TASK::STOP_ANIM_TASK", "h,u32,u32,f32->", ped, ArrestClips.DICT, clip, blend)
    end
end

function ArrestClips.plays(ped: string, clip: number): boolean
    local ok, on = Native.call("ENTITY::IS_ENTITY_PLAYING_ANIM", "h,u32,u32,i32->b", ped, ArrestClips.DICT, clip, 1)
    return ok and on == true
end

-- Sending both tasks together does not prove either clip has started.
-- Give a streaming delay a short grace period, but never draw out a scene
-- with one actor moving on their own. Advance the scene clock only once
-- both parts have actually been seen playing.
export type Start = { elapsed: number, alone: number, ready: boolean }

function ArrestClips.start(): Start
    return { elapsed = 0, alone = 0, ready = false }
end

function ArrestClips.check(start: Start, me: string, ped: string, dt: number): string
    if start.ready then return "ready" end
    local mine = ArrestClips.plays(me, ArrestClips.OFFICER)
    local theirs = ArrestClips.plays(ped, ArrestClips.PRISONER)
    if mine and theirs then
        start.ready = true
        return "ready"
    end
    start.elapsed += dt
    if mine or theirs then start.alone += dt end
    if start.alone >= 0.25 then return "one clip did not start" end
    if start.elapsed >= 0.65 then return "clips did not start" end
    return "waiting"
end

function ArrestClips.loaded(): boolean
    local ok, loaded = Native.call("STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", ArrestClips.DICT)
    return ok and loaded == true
end

return ArrestClips
