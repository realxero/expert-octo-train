--!strict
-- Our own pictures on the map. The pictures are in scripts/lfr/icons.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local GameUI = require("game_ui")

local Icons = {}

local WAYPOINT = 0x85C4987B -- the blip style ours are made from: always on the map, at any distance

local styles: { [string]: number } = {}
local failed: { [string]: number } = {} -- tries so far
local MAX_TRIES = 5

-- The blip style with this picture. nil while the map is not ready for it, or when it does not work here.
local function style_of(icon: string, size: number): number?
    if styles[icon] ~= nil or (failed[icon] or 0) >= MAX_TRIES then
        return styles[icon]
    end
    local name = "lfr_" .. icon
    local ok, style, err = pcall(function(): (number?, string?)
        local sprite, why = GameUI.map.sprite(name, { image = "lfr/icons/" .. icon .. ".png", frame = "none" })
        if sprite == nil then
            return nil, why
        end
        return GameUI.map.style(name, { parent = WAYPOINT, sprite = sprite, size = size })
    end)
    if ok and type(style) == "number" then
        styles[icon] = style
        return style
    end
    failed[icon] = (failed[icon] or 0) + 1
    if failed[icon] == MAX_TRIES then
        Log.info("map icon " .. icon .. " does not work: " .. tostring(if ok then err else style))
    end
    return nil
end

-- True once asking again will not change anything.
function Icons.settled(icon: string): boolean
    return styles[icon] ~= nil or (failed[icon] or 0) >= MAX_TRIES
end

-- Puts a picture on the map and returns its id. Without the picture the game's plain marker is used, without the
-- text hook it has no name.
function Icons.add(icon: string, size: number, x: number, y: number, z: number, name: string?): number?
    local style = style_of(icon, size)
    if style == nil and not Icons.settled(icon) then
        return nil
    end
    local coords = { x = x, y = y, z = z }
    local id, err = GameUI.blip({ coords = coords, style = style or WAYPOINT, text = name })
    if id == nil and name ~= nil then
        Log.once("icons.name", "map icons without names: " .. tostring(err))
        id, err = GameUI.blip({ coords = coords, style = style or WAYPOINT })
    end
    if id ~= nil then
        -- VISE's notes call this "short range": on the small map only when it is near. Harmless if it is not that.
        Native.call("MAP::_SET_VERTICAL_INDICATOR_ON_BLIP", "i32,b->b", id, true)
    else
        Log.once("icons.add", "map icon refused: " .. tostring(err))
    end
    return id
end

function Icons.remove(id: number?)
    if id ~= nil then
        pcall(GameUI.remove_blip, id)
    end
end

return Icons
