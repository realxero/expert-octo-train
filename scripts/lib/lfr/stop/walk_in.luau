--!strict
-- A booked prisoner walks from your car toward the station and is gone at its door. The stop is over by then and the charges
-- are on record, so nothing here can undo the booking.
--
-- Until 2026-12-28 they were sent there by an order that moved nobody, see world/walking.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Places = require("lfr/duty/places")
local Walking = require("lfr/world/walking")

local WalkIn = {}

local THERE_M, FAR_M = 2.5, 60 -- from the station's door; farther than this is no walk
local WALK_S = 40 -- the doors were some 30 m away in the game
local CHECK_S = 0.2
local SPEED = 1.0

type Walk = { ped: string, model: string, x: number, y: number, time: number, check: number }

local walks: { Walk } = {}

local function same(w: Walk): boolean -- a handle can come to stand for somebody else
    return Native.exists(w.ped) and Native.model(w.ped) == w.model
end

-- False when there is no way to walk. Then nothing has happened to them.
function WalkIn.begin(ped: string, model: string): boolean
    local x, y = Native.position(ped)
    if x == nil or y == nil then
        return false
    end
    local place, far = Places.nearest(x, y)
    if place == nil or far <= THERE_M or far > FAR_M or not Walking.to(ped, place.x, place.y, place.z, SPEED, WALK_S) then
        return false
    end
    Log.info(string.format("arrest: walks to the station, %.0f m", far))
    table.insert(walks, { ped = ped, model = model, x = place.x, y = place.y, time = 0, check = 0 })
    return true
end

function WalkIn.tick(dt: number)
    for i = #walks, 1, -1 do
        local w = walks[i]
        w.time += dt
        w.check += dt
        if w.check < CHECK_S then
            continue
        end
        w.check = 0
        if not same(w) then
            table.remove(walks, i)
            continue
        end
        local x, y = Native.position(w.ped)
        local far = if x ~= nil and y ~= nil then math.sqrt((x - w.x) ^ 2 + (y - w.y) ^ 2) else 0
        if far <= THERE_M or w.time >= WALK_S then
            Log.info(string.format("arrest: gone into the station after %.0f s, %.0f m from its door", w.time, far))
            table.remove(walks, i)
            Native.delete(w.ped)
        end
    end
end

-- No more ticks will come.
function WalkIn.stop()
    for _, w in walks do
        if same(w) then
            Native.delete(w.ped)
        end
    end
    table.clear(walks)
end

return WalkIn
