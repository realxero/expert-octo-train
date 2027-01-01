--!strict
-- The player's settings: the list and the defaults are in data/settings, the choices are saved.
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local List = require("lfr/data/settings")

local Settings = {}

local values: { [string]: boolean } = {}

function Settings.get(id: string): boolean
    local v = values[id]
    if v == nil then
        error("unknown setting " .. id, 2)
    end
    return v
end

-- True when this version must not start what the setting is for, also when ON is saved. Unknown counts as locked.
function Settings.locked(id: string): boolean
    for _, s in List do
        if s.id == id then
            return s.locked == true
        end
    end
    return true
end

function Settings.set(id: string, value: boolean)
    if values[id] == nil or values[id] == value then
        return
    end
    values[id] = value
    Store.set("settings", values)
    Log.info("setting " .. id .. " = " .. tostring(value))
    Events.emit("setting.changed", { id = id, value = value })
end

do
    local saved = Store.get("settings")
    for _, s in List do
        local v = if type(saved) == "table" then saved[s.id] else nil
        -- Older saves have one NPC speech switch. Preserve both its
        -- local-only and mixed choices without writing a migration.
        if s.id == "native_npc_only" and v == nil and type(saved) == "table" and type(saved.native_replies) == "boolean" then
            v = false
        end
        values[s.id] = if type(v) == "boolean" then v else s.default
    end
end

return Settings
