--!strict
-- The gates of the police stations open for an officer on duty, on foot or in a car, and close behind you.
--
-- A gate is a door to the game. The plugin lists the doors that are loaded (id, flags, how far open, handle), because the
-- game has no function for that. Opening follows VISE's notes, checked there in game (2026-12-10): a locked door ignores
-- everything, so the lock goes first, by a request and never by hand, and then it takes about three seconds.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Places = require("lfr/duty/places")
local Native = require("lfr/world/native")

local Gates: Types.Module = { name = "gates" }

local ASK, ANSWER = "lfr:doors", "lfr:doors.answer"
local ASK_S = 0.5
local STATION_M = 130 -- the yard behind the building belongs to it too
local WIDE_M = 1.6 -- a door in a house is narrower
local FOOT_M, CAR_M = 7, 16
local CLOSE_M = 8 -- so much further away it closes
local LOCKED = 1 -- in the door's flags

local wait = 0.0
local open: { [string]: boolean } = {} -- the ones we opened
local widths: { [string]: number } = {} -- by model
local told: { [string]: boolean } = {}
local low, high = buffer.create(16), buffer.create(16)

local function width(model: string): number
    local known = widths[model]
    if known == nil then
        buffer.fill(low, 0, 0)
        buffer.fill(high, 0, 0)
        local ok = Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", model, low, high)
        known = if ok then math.max(buffer.readf32(high, 0) - buffer.readf32(low, 0),
            buffer.readf32(high, 4) - buffer.readf32(low, 4)) else 0
        widths[model] = known
    end
    return known
end

local function move(id: string, flags: number, ratio: number)
    if ratio > 0 and flags % 2 == LOCKED then
        Native.call("OBJECT::_REQUEST_SET_DOOR_FLAGS", "u64,b,i32,i32,i32->", id, true, LOCKED, 0, 0)
    end
    Native.call("OBJECT::_SET_DOOR_OPEN_RATIO", "u64,f32,b,i32->", id, ratio, false, 2)
end

local function door(id: string, flags: number, ratio: number, handle: string, x: number, y: number, reach: number)
    local model = if Native.exists(handle) then Native.model(handle) else nil
    if model == nil or width(model) < WIDE_M then
        return
    end
    local dx, dy = Native.position(handle)
    if dx == nil or dy == nil then
        return
    end
    local place, from_station = Places.nearest(dx, dy)
    if place == nil or from_station > STATION_M then
        return
    end
    local far = math.sqrt((dx - x) ^ 2 + (dy - y) ^ 2)
    if not told[id] then
        told[id] = true
        Log.info(string.format("gates: %s at %s, model %s, %.1f m wide, flags %08X, open %.2f, %.0f m away", id, place.id, model,
            width(model), flags, ratio, far))
    end
    if far <= reach and math.abs(ratio) < 0.9 then
        if not open[id] then
            open[id] = true
            Log.info(string.format("gates: opening %s, flags %08X", id, flags))
        end
        move(id, flags, 1) -- again each time until it is open: the lock takes a moment to go
    elseif open[id] and far > reach + CLOSE_M then
        open[id] = nil
        Log.info(string.format("gates: closing %s, it got to %.2f", id, ratio))
        move(id, flags, 0)
    end
end

local function answered(text: any)
    local me = State.now.player.ped
    if type(text) ~= "string" or me == nil or not State.now.duty.on then
        return
    end
    local x, y = Native.position(me)
    if x == nil or y == nil then
        return
    end
    local reach = if Native.vehicle(me) ~= nil then CAR_M else FOOT_M
    for id: any, flags: any, ratio: any, hex: any in string.gmatch(text, "(%x+) (%x+) (%-?%d+) (%x+);") do
        if #id == 16 and #hex == 32 then
            local handle = string.gsub(hex, "%x%x", function(byte: string)
                return string.char(tonumber(byte, 16) :: number)
            end)
            door("0x" .. id, tonumber(flags, 16) :: number, (tonumber(ratio) :: number) / 1000, handle, x, y, reach)
        end
    end
end

function Gates.start()
    vise.events.on(ANSWER, answered)
end

function Gates.tick(dt: number)
    wait -= dt
    local me = State.now.player.ped
    if wait > 0 or me == nil or not State.now.duty.on or not Settings.get("gates") then
        return
    end
    wait = ASK_S
    local x, y = Native.position(me)
    if x == nil or y == nil then
        return
    end
    local place, m = Places.nearest(x, y)
    if place ~= nil and m <= STATION_M + CAR_M + CLOSE_M * 2 then
        vise.events.emit(ASK)
    end
end

return Gates
