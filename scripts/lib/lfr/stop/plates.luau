--!strict
-- The text on a car's number plate. Scripts cannot read it, so the plugin does (plugins-source/lfr_lamps/src/plates.hpp).
-- It answers a moment later. No answer (an older plugin, another version of the game) or no text: then of() is nil.
local Log = require("lfr/core/log")

local Plates = {}

local ASK, ANSWER = "lfr:plate", "lfr:plate.answer"
local MAX = 8 -- characters, the game's own limit

local listening = false
local asked: string? = nil -- the car, in hex
local text: string? = nil

local function hex(car: string): string
    return (string.gsub(car, ".", function(byte: string)
        return string.format("%02x", string.byte(byte))
    end))
end

local function answered(word: any)
    local car = asked
    if type(word) ~= "string" or car == nil or string.sub(word, 1, #car) ~= car then
        return
    end
    local plate = string.match(string.sub(word, #car + 1), "^ ([A-Z0-9][A-Z0-9 ]*)$")
    if plate == nil or #plate > MAX then
        Log.once("plates.none", "plates: a car's plate could not be read")
    elseif text == nil then
        text = plate
        Log.info("plates: " .. plate)
    end
end

-- Asks once more, unless the plate is known already.
function Plates.again()
    if asked ~= nil and text == nil then
        vise.events.emit(ASK, asked)
    end
end

-- One car at a time. What was read before is forgotten: the game gives a handle to another car later on.
function Plates.ask(car: string)
    if not listening then
        vise.events.on(ANSWER, answered)
        listening = true
    end
    asked, text = hex(car), nil
    Plates.again()
end

function Plates.of(car: string): string?
    return if hex(car) == asked then text else nil
end

return Plates
