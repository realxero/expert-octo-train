--!strict
-- Calls into the game. Only from a tick or an unload other than "shutdown", never from drawing code.
local Log = require("lfr/core/log")

local Native = {}

-- ok, then what the native returned. A failure is logged once per native and never raises.
function Native.call(name: string, signature: string, ...: any): (boolean, any, any, any)
    local ok, a, b, c = pcall(vise.native.call, name, signature, ...)
    if not ok then
        Log.once("native." .. name, "native " .. name .. " failed: " .. tostring(a))
        return false, nil, nil, nil
    end
    return true, a, b, c
end

function Native.player_ped(): string?
    local ok, ped = Native.call("PLAYER::PLAYER_PED_ID", "->h")
    return if ok and vise.native.handle_valid(ped) then ped else nil
end

function Native.exists(entity: string): boolean
    local ok, there = Native.call("ENTITY::DOES_ENTITY_EXIST", "h->b", entity)
    return ok and there == true
end

function Native.position(entity: string): (number?, number?, number?)
    local ok, x, y, z = Native.call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", entity, true)
    if ok and type(x) == "number" then
        return x, y, z
    end
    return nil, nil, nil
end

function Native.is_dead(ped: string): boolean
    local ok, dead = Native.call("PED::IS_PED_DEAD_OR_DYING", "h,b->b", ped, true)
    return ok and dead == true
end

return Native
