--!strict
-- The badge that floats over the station door when you are near. The place on screen is worked out in the tick, because
-- drawing code may not call the game.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Settings = require("lfr/core/settings")
local Agencies = require("lfr/data/agencies")
local Places = require("lfr/duty/places")
local Native = require("lfr/world/native")

local Marker: Types.Module = { name = "station_marker" }

local FROM_M, TO_M = 2.5, 60 -- closer than this the prompt is enough
local HEIGHT_M = 1.6 -- over the floor
local NEAR_PX, FAR_PX = 52, 26 -- on a 1080 lines screen

local out_x, out_y = buffer.create(16), buffer.create(16)
local shown: { image: string, x: number, y: number, size: number }? = nil

function Marker.tick()
    shown = nil
    local player = State.now.player
    local me = player.ped
    if me == nil or not player.visible or not Settings.get("station_icons") then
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
    local d = math.sqrt((place.x - x) ^ 2 + (place.y - y) ^ 2 + (place.z - z) ^ 2)
    if d < FROM_M or d > TO_M then
        return
    end
    local ok, on = Native.call("GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "v3,buf,buf->b", place.x, place.y,
        place.z + HEIGHT_M, out_x, out_y)
    local sx, sy = buffer.readf32(out_x, 0), buffer.readf32(out_y, 0)
    local agency = Agencies.get(place.agency)
    if ok and on == true and agency ~= nil and sx >= 0 and sx <= 1 and sy >= 0 and sy <= 1 then
        local far = math.clamp(d / TO_M, 0, 1)
        shown = { image = "lfr/icons/" .. agency.kind .. ".png", x = sx, y = sy, size = NEAR_PX + (FAR_PX - NEAR_PX) * far }
    end
end

vise.ui.on_hud(function()
    local s = shown
    if s == nil then
        return
    end
    local w, h = vise.ui.viewport_size()
    local size = s.size * h / 1080
    vise.ui.draw_image(s.image, s.x * w - size / 2, s.y * h - size, size, size, 1, 1, 1, 0.95)
end)

return Marker
