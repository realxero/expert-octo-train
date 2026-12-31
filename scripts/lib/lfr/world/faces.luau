--!strict
-- Where somebody looks, and their mouth while they speak. Both leave alone what the rest of the body does.
-- That heads turn with this function, also of people who sit, and its numbers are from ViceNET (MIT). That a face moves with
-- this function, without the game's own speech, is from Leonida Voices (GPL-3.0). The clips and their lengths are from vi-data.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Clips = require("lfr/world/clips")

local Faces = {}

local LOOK_MS, PRIORITY = 3500, 2
local DICT = vise.joaat("face@face_human@gen_male@moods@layering") -- the women's one has no talking in it
-- Mouth alone, the longest first.
local TALKS = {
    { clip = vise.joaat("gm_talking_01_m"), seconds = 3.75 },
    { clip = vise.joaat("gm_talking_02_m"), seconds = 3.0 },
    { clip = vise.joaat("gm_talking_03_m"), seconds = 1.333 },
}
local OVER_S = 0.3 -- so much longer than the voice a clip may be
local SHORT_S = 0.5 -- for less than this no clip begins any more

local asked, missing = false, false
local wait = 0.0 -- until the clip that plays is over

-- Turns their head to somebody for a few seconds. To keep it there, ask again before that is over.
function Faces.look(ped: string, at: string): boolean
    return (Native.call("TASK::TASK_LOOK_AT_ENTITY", "h,h,i32,b,i32->", ped, at, LOOK_MS, false, PRIORITY))
end

function Faces.look_away(ped: string)
    if Native.exists(ped) and not Native.is_dead(ped) then
        Native.call("TASK::TASK_CLEAR_LOOK_AT", "h->", ped)
    end
end

-- Somebody is about to speak: the clips take a moment to load.
function Faces.prepare()
    if asked or missing then
        return
    end
    asked = Clips.ask(DICT)
    missing = not asked
    if missing then
        Log.info("faces: the game does not have the talking clips, mouths stay shut")
    end
end

-- A new voice begins.
function Faces.begin()
    wait = 0
end

-- Leave measured pauses clear. Even the shortest stock talking clip lasts
-- 1.333s. Keep the single mouth movement on brief replies from older helpers
-- that provide only the length of the whole sentence.
function Faces.talk(ped: string, left: number, dt: number, unmarked_seconds: number?)
    wait -= dt
    if wait > 0 or left < SHORT_S or not asked then return end
    local pick = TALKS[#TALKS]
    if left + OVER_S < pick.seconds and (unmarked_seconds == nil or unmarked_seconds >= pick.seconds) then return end
    if not Clips.here(DICT) then return end
    for _, t in TALKS do
        if t.seconds <= left + OVER_S then
            pick = t
            break
        end
    end
    wait = pick.seconds
    local ok = Native.call("PED::PLAY_FACIAL_ANIM", "h,u32,u32->", ped, pick.clip, DICT)
    Log.once("faces.talk", "faces: a mouth moves: " .. tostring(ok))
end

-- Nobody speaks any more.
function Faces.drop()
    if asked then
        Clips.drop(DICT)
    end
    asked, missing, wait = false, false, 0
end

return Faces
