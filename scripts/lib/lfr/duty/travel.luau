--!strict
-- To the door of the station at the waypoint. VISE's own teleport drops you on the highest ground there, which at a
-- station is the roof; we know where the door is.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Places = require("lfr/duty/places")
local Native = require("lfr/world/native")

local Travel: Types.Module = { name = "travel" }

local STATION_M = 80 -- the waypoint may be this far from the door
local MIN_S, MAX_S = 1, 8 -- held in the air until the ground is there

local trip: { ped: string, x: number, y: number, z: number, waited: number }? = nil

local function say(id: string)
    Events.emit("notice", { topic = "travel", id = id })
end

local function go()
    local me = State.now.player.ped
    if me == nil or trip ~= nil then
        return
    elseif Native.vehicle(me) ~= nil then
        say("travel.on_foot")
        return
    end
    local ok, active = Native.call("MAP::IS_WAYPOINT_ACTIVE", "->b")
    if not ok or active ~= true then
        say("travel.no_waypoint")
        return
    end
    local ok_at, x, y = Native.call("MAP::_GET_WAYPOINT_COORDS", "->v3")
    local place, distance = nil :: Types.Place?, math.huge
    if ok_at and type(x) == "number" and type(y) == "number" then
        place, distance = Places.nearest(x, y)
    end
    if place == nil or distance > STATION_M then
        say("travel.not_a_station")
        return
    elseif not place.door then
        say("travel.no_door")
        return
    end
    Log.info("travel: to " .. place.id)
    trip = { ped = me, x = place.x, y = place.y, z = place.z, waited = 0 }
    Native.freeze(me, true)
    Native.place(me, place.x, place.y, place.z)
end

local function arrive()
    local t = trip
    trip = nil
    if t ~= nil and Native.exists(t.ped) then
        Native.freeze(t.ped, false)
    end
end

function Travel.start()
    Events.on("station.travel", go)
end

function Travel.tick(dt: number)
    local t = trip
    if t == nil then
        return
    end
    t.waited += dt
    Native.call("STREAMING::REQUEST_COLLISION_AT_COORD", "v3->", t.x, t.y, t.z)
    local ok, there = Native.call("ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY", "h->b", t.ped)
    if (t.waited >= MIN_S and ok and there == true) or t.waited >= MAX_S then
        Native.place(t.ped, t.x, t.y, t.z)
        arrive()
    end
end

function Travel.stop(reason: string)
    if reason ~= "shutdown" then
        arrive()
    end
end

return Travel
