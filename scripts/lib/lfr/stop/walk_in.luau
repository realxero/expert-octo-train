--!strict
-- A booked prisoner walks from your car toward the station and is gone at its door. The stop is over by then and the charges
-- are on record, so nothing here can undo the booking.
--
-- They are sent to a place seen by the car, the order that already brings them to its door (stop/car_door). So when the car
-- drives off, they are gone at once: the place would move along.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Places = require("lfr/duty/places")
local CarDoor = require("lfr/stop/car_door")
local Driving = require("lfr/stop/driving")

local WalkIn = {}

local THERE_M, FAR_M = 2.5, 60 -- from the station's door; farther than this is no walk
local WALK_S = 20
local CHECK_S = 0.2
local STILL_MPS = 1
local SPEED = 1.0

type Walk = { ped: string, model: string, car: string, x: number, y: number, time: number, check: number }

local walks: { Walk } = {}

local function same(w: Walk): boolean -- a handle can come to stand for somebody else
    return Native.exists(w.ped) and Native.model(w.ped) == w.model
end

-- False when there is no way to walk. Then nothing has happened to them.
function WalkIn.begin(ped: string, model: string, car: string?): boolean
    local x, y = Native.position(ped)
    if car == nil or x == nil or y == nil or not Native.exists(car) or Driving.speed(car) >= STILL_MPS then
        return false
    end
    local place, far = Places.nearest(x, y)
    if place == nil or far <= THERE_M or far > FAR_M then
        return false
    end
    local ok, u, v = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", car, place.x, place.y, place.z)
    if not ok or type(u) ~= "number" or type(v) ~= "number" then
        return false
    end
    CarDoor.walk_to(ped, car, u, v, SPEED)
    Log.info(string.format("arrest: walks to the station, %.0f m", far))
    table.insert(walks, { ped = ped, model = model, car = car, x = place.x, y = place.y, time = 0, check = 0 })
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
        if far <= THERE_M or w.time >= WALK_S or not Native.exists(w.car) or Driving.speed(w.car) >= STILL_MPS then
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
