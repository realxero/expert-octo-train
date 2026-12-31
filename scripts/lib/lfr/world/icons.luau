--!strict
-- Our own pictures on the map. The pictures are in scripts/lfr/icons.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local GameUI = require("game_ui")

local Icons = {}

-- The blip styles ours are made from. The waypoint's stays on the rim of the small map at any distance and shows in the
-- world too; the safehouse's is on the big map, and on the small one only when it is near.
local WAYPOINT, SAFEHOUSE = 0x85C4987B, 0xFA79D23F

local styles: { [string]: number } = {}
local failed: { [string]: number } = {} -- tries so far
local MAX_TRIES = 5

-- The blip style with this picture. nil while the map is not ready for it, or when it does not work here.
local function style_of(icon: string, size: number, far: boolean): number?
    local key = icon .. (if far then "_far" else "")
    if styles[key] ~= nil or (failed[key] or 0) >= MAX_TRIES then
        return styles[key]
    end
    local name = "lfr_" .. icon
    local ok, style, err = pcall(function(): (number?, string?)
        local sprite, why = GameUI.map.sprite(name, { image = "lfr/icons/" .. icon .. ".png", frame = "none" })
        if sprite == nil then
            return nil, why
        end
        return GameUI.map.style("lfr_" .. key, { parent = if far then SAFEHOUSE else WAYPOINT, sprite = sprite, size = size })
    end)
    if ok and type(style) == "number" then
        styles[key] = style
        return style
    end
    failed[key] = (failed[key] or 0) + 1
    if failed[key] == MAX_TRIES then
        Log.info("map icon " .. key .. " does not work: " .. tostring(if ok then err else style))
    end
    return nil
end


-- Puts a picture on the map and returns its id. Without the picture the game's plain marker is used, without the
-- text hook it has no name. far = true keeps it off the small map until you are near.
function Icons.add(icon: string, size: number, x: number, y: number, z: number, name: string?, far: boolean?): number?
    local style = style_of(icon, size, far == true)
    if style == nil and (failed[icon .. (if far then "_far" else "")] or 0) < MAX_TRIES then
        return nil -- not settled yet: ask again later
    end
    local coords = { x = x, y = y, z = z }
    local id, err = GameUI.blip({ coords = coords, style = style or WAYPOINT, text = name })
    if id == nil and name ~= nil then
        Log.once("icons.name", "map icons without names: " .. tostring(err))
        id, err = GameUI.blip({ coords = coords, style = style or WAYPOINT })
    end
    if id == nil then
        Log.once("icons.add", "map icon refused: " .. tostring(err))
    end
    return id
end

function Icons.remove(id: number?)
    if id ~= nil then
        pcall(GameUI.remove_blip, id)
    end
end

-- Move an existing marker without deleting and redrawing it every update.
-- If the map rejected a stale id, retry with the same picture on the next update.
function Icons.follow(id: number?, icon: string, size: number, x: number, y: number, z: number, name: string): number?
    if id == nil then return Icons.add(icon, size, x, y, z, name) end
    local ok, moved = Native.call("MAP::SET_BLIP_COORDS", "i32,v3->b", id, x, y, z)
    if ok and moved ~= false then return id end
    Icons.remove(id)
    return nil
end

return Icons
