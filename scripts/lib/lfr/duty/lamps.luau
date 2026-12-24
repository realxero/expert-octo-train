--!strict
-- The turn signal on the light bar. A script cannot do that: the plugin lfr_lamps.asi does, and this module talks to it.
-- Without the plugin, or in a car whose lamps it does not know, can() says no and the game's own yellow pattern is used.
--
-- To the plugin: "hello", or "<side: 1 left, 2 right, 3 outwards> <alone> <car as 32 hex digits>", said again every second while it is wanted.
-- Back: "ready", "off" (another version of the game), "yes", "no" (not this car), "lost" (the game changed the lights).
local Types = require("lfr/core/types")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local Lamps = { name = "lamps", start = nil :: any, tick = nil :: any, stop = nil :: any }

Lamps.OFF, Lamps.LEFT, Lamps.RIGHT, Lamps.BOTH = 0, 1, 2, 3

local ASK, ANSWER = "lfr:lamps", "lfr:lamps.answer"
local AGAIN_S, HELLO_S = 1, 5
local HELLOS, LOSSES = 24, 3

local ready = false
local hellos, wait = 0, 0.0
local refused: { [string]: boolean } = {}
local car: string? = nil
local side, alone, losses = 0, false, 0

local function send(c: string, s: number, only: boolean)
    local hex = string.gsub(c, ".", function(byte: string)
        return string.format("%02x", string.byte(byte))
    end)
    vise.events.emit(ASK, string.format("%d %d %s", s, if only then 1 else 0, hex))
end

function Lamps.can(c: string): boolean
    return ready and #c == 16 and not refused[c]
end

-- only = the whole bar is yellow, front and back. Otherwise the front flashes red and blue.
function Lamps.show(c: string, s: number, only: boolean)
    if c ~= car then
        losses = 0
    end
    car, side, alone, wait = c, s, only, AGAIN_S
    send(c, s, only)
end

function Lamps.clear()
    local c = car
    if c ~= nil then
        car = nil
        send(c, Lamps.OFF, false)
    end
end

local function answered(word: any)
    if word == "ready" or word == "off" then
        ready, hellos = word == "ready", HELLOS
    elseif word == "no" or word == "lost" then
        losses += 1
        if car ~= nil and (word == "no" or losses >= LOSSES) then
            refused[car] = true
            car = nil
        end
    end
    Log.info("lamps: the plugin says " .. tostring(word))
end

function Lamps.start()
    vise.events.on(ANSWER, answered)
end

function Lamps.tick(dt: number)
    wait -= dt
    if wait > 0 then
        return
    end
    wait = AGAIN_S
    local c = car
    if not ready and hellos < HELLOS then
        hellos += 1
        wait = HELLO_S
        vise.events.emit(ASK, "hello")
    elseif c ~= nil and Native.exists(c) then
        send(c, side, alone)
    end
end

function Lamps.stop()
    Lamps.clear()
end

return Lamps :: typeof(Lamps) & Types.Module
