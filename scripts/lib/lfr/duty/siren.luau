--!strict
-- Siren sounds of our own in place of the game's, heard from where the car is. duty/lights says when a siren is on and
-- keeps the game's quiet meanwhile. Without the sound files everything is as before.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local List = require("lfr/data/sirens")
local Native = require("lfr/world/native")

local Siren = { name = "siren", start = nil :: any, tick = nil :: any, stop = nil :: any }

local SAVED = "siren_tone"
-- As loud as the game's own siren, measured in a recording with both (2026-12-24). All files are equally loud, see
-- tools/siren-loops.py.
local VOLUME = { volume = 0.205, near = 8, far = 220 }
local CAM_ORDER = 2

Siren.audio = vise.audio :: any -- the tests put a stand-in here

local tone = 1
local broken: { [string]: boolean } = {}
local playing: number? = nil
local fading: number? = nil -- previous round, still audible during its fade-out
local played = 0.0 -- how long this round has been going

local function file(): string?
    local f = List[tone].file
    return if f ~= nil and not broken[f] then f else nil
end

function Siren.custom(): boolean
    return file() ~= nil
end

-- The text id of its name.
function Siren.tone(): string
    return List[tone].text
end

local function stop_fading()
    if fading ~= nil then
        Siren.audio.stop(fading)
        fading = nil
    end
end

local function hush()
    stop_fading()
    if playing ~= nil then
        Siren.audio.stop(playing)
        playing = nil
    end
    played = 0
end

-- The ears are at the camera.
local function listen()
    local ok, x, y, z = Native.call("CAMERA::GET_FINAL_RENDERED_CAM_COORD", "->v3")
    local ok_r, _, _, heading = Native.call("CAMERA::GET_FINAL_RENDERED_CAM_ROT", "i32->v3", CAM_ORDER)
    if ok and ok_r and type(x) == "number" and type(heading) == "number" then
        Siren.audio.listener(x, y, z, heading)
    end
end

function Siren.start()
    local saved = Store.get(SAVED)
    for i, t in List do
        if t.id == saved then
            tone = i
        end
    end
    Events.on("siren.next", function()
        hush()
        tone = tone % #List + 1
        table.clear(broken) -- the files may be there by now
        Store.set(SAVED, List[tone].id)
        Log.info("siren: " .. List[tone].id)
        Events.emit("siren.changed")
    end)
end

function Siren.tick(dt: number)
    local lights, f = State.now.lights, file()
    local car = lights.car
    if not lights.siren or f == nil or car == nil or not Native.exists(car) then
        hush()
        return
    end
    local x, y, z = Native.position(car)
    if x == nil or y == nil or z == nil then
        return
    end
    listen()
    if fading ~= nil then
        if Siren.audio.playing(fading) then
            Siren.audio.move(fading, x, y, z)
        else
            fading = nil -- finished naturally
        end
    end
    played += dt
    local round = List[tone].round
    if playing ~= nil and Siren.audio.playing(playing) then
        Siren.audio.move(playing, x, y, z)
        if round == nil or played + dt / 2 < round then
            return
        end
        -- the next round starts while this one fades out by itself
    else
        playing = nil -- finished naturally
    end
    -- Bound the overlap even if an older round has not finished as expected.
    stop_fading()
    local ok, id = pcall(Siren.audio.play_at, f, x, y, z, VOLUME)
    if not ok or type(id) ~= "number" then
        hush() -- stop the still-owned previous round before enabling native fallback
        broken[f] = true
        Log.info("siren: could not play " .. f .. ", the game's siren sounds instead")
        Events.emit("siren.changed")
        return
    end
    fading = if playing ~= id then playing else nil
    playing = id
    played = if round ~= nil and played + dt / 2 >= round and played < round + 0.5 then played - round else 0
end

function Siren.stop(_reason: string)
    hush()
end

return Siren :: typeof(Siren) & Types.Module
