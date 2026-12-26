--!strict
-- The stations: a picture on the map for each one, and a prompt at the door to go on or off duty.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local Agencies = require("lfr/data/agencies")
local Places = require("lfr/duty/places")
local Native = require("lfr/world/native")
local Icons = require("lfr/world/icons")
local GameUI = require("game_ui")

local t = Text.t

local Stations: Types.Module = { name = "stations" }

local CHECK_S = 0.5
local ICON_SIZE = 1.5
local PROMPT_M = 25 -- the prompt exists from here on, the game shows it when you are close enough to press it
local PROMPT_HEIGHT_M = 8
local AREA_M = 40 -- where the door is not known, the prompt is at your feet anywhere this close to the building
local FOLLOW_M = 1.5
local NEAR_M, FAR_M = 250, 300 -- the badge over the door comes at the first distance and goes at the second

local next_check = 0.0
local blips: { [string]: number } = {}
local near: string? = nil -- the station whose badge also shows in the world
local prompt: { id: string, handle: any, x: number, y: number }? = nil

local function drop_prompt()
    local p = prompt
    prompt = nil
    if p ~= nil then
        pcall(p.handle.remove, p.handle)
    end
end

local function drop_icons()
    for id, blip in blips do
        Icons.remove(blip)
        blips[id] = nil
    end
end

-- Only the closest station gets the badge you see in the world: that kind stays on the rim of the small map, and
-- nineteen of them hid it.
local function choose_near(me: string)
    local x, y = Native.position(me)
    if x == nil or y == nil then
        return
    end
    local place, m = Places.nearest(x, y)
    local now = if place ~= nil and m < (if near == place.id then FAR_M else NEAR_M) then place.id else nil
    if now ~= near then
        for _, id in { near or "", now or "" } do
            Icons.remove(blips[id])
            blips[id] = nil
        end
        near = now
    end
end

local function add_icons()
    local missing = 0
    for _, place in Places.list do
        local agency = Agencies.get(place.agency)
        if blips[place.id] == nil and agency ~= nil then
            local blip = Icons.add(agency.kind, ICON_SIZE, place.x, place.y, place.z, agency.name, place.id ~= near)
            if blip == nil then
                missing += 1
            else
                blips[place.id] = blip
            end
        end
    end
    if missing == 0 then
        Log.once("stations.icons", "stations: " .. #Places.list .. " on the map")
    end
end

local function words(): string
    return if State.now.duty.on then t("station.go_off") else t("station.go_on")
end

local function update_prompt(me: string)
    local x, y, z = Native.position(me)
    local place, distance = nil :: Types.Place?, math.huge
    if x ~= nil and y ~= nil then
        place, distance = Places.nearest(x, y)
    end
    -- with a prisoner the prompt at the station is the one for the booking
    if State.now.custody.on or place == nil or x == nil or y == nil or z == nil or Native.vehicle(me) ~= nil
        or distance > (if place.door then PROMPT_M else AREA_M)
        or (place.door and math.abs(place.z - z) > PROMPT_HEIGHT_M) then
        drop_prompt()
        return
    end
    local px, py, pz = place.x, place.y, place.z
    if not place.door then
        px, py, pz = x, y, z
    end
    local p = prompt
    if p ~= nil and p.id == place.id and p.handle:exists() and math.sqrt((p.x - px) ^ 2 + (p.y - py) ^ 2) <= FOLLOW_M then
        return
    end
    drop_prompt()
    local agency = place.agency
    local handle, err = GameUI.prompt_at(px, py, pz, words(), function()
        Events.emit("duty.at_station", { agency = agency })
    end)
    if handle == nil then
        Log.once("stations.prompt", "stations: no prompt at the door: " .. tostring(err))
        return
    end
    prompt = { id = place.id, handle = handle, x = px, y = py }
    Log.once("stations.prompt." .. place.id, "stations: prompt at " .. place.id)
end

local function move_here()
    local me = State.now.player.ped
    if me == nil then
        return
    end
    local x, y, z = Native.position(me)
    if x == nil or y == nil or z == nil then
        return
    end
    local place = Places.nearest(x, y)
    if place == nil then
        return
    end
    Log.info(string.format("stations: %s moved from %.2f, %.2f, %.2f to %.2f, %.2f, %.2f", place.id, place.x, place.y,
        place.z, x, y, z))
    Places.move(place, x, y, z)
    Icons.remove(blips[place.id])
    blips[place.id] = nil
    drop_prompt()
    next_check = 0
    local agency = Agencies.get(place.agency)
    Events.emit("notice", { topic = "station", id = "station.moved", values = { agency = if agency then agency.name else "" } })
end

function Stations.start()
    Events.on("duty.changed", drop_prompt) -- it comes back with the other words
    Events.on("station.move_here", move_here)
    Events.on("setting.changed", function(e: any)
        if e.id == "station_icons" and not e.value then
            drop_icons()
        end
    end)
end

function Stations.tick(dt: number)
    GameUI.update()
    next_check -= dt
    local player = State.now.player
    if next_check > 0 or player.ped == nil or not player.visible then
        return
    end
    next_check = CHECK_S
    if Settings.get("station_icons") then
        choose_near(player.ped)
        add_icons()
    end
    update_prompt(player.ped)
end

function Stations.stop(reason: string)
    if reason ~= "shutdown" then
        drop_prompt()
        drop_icons()
    end
end

return Stations
