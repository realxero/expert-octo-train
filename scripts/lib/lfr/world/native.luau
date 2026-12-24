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

-- "0x" and 16 capital letters or digits, as the lists in data/ write it.
function Native.model(entity: string): string?
    local ok, model = Native.call("ENTITY::GET_ENTITY_MODEL", "h->u64", entity)
    return if ok and type(model) == "string" then "0x" .. string.upper(string.sub(model, 3)) else nil
end

-- The vehicle this ped sits in.
function Native.vehicle(ped: string): string?
    local ok, car = Native.call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    return if ok and vise.native.handle_valid(car) then car else nil
end

function Native.driver(vehicle: string): string?
    local ok, ped = Native.call("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", vehicle, -1)
    return if ok and vise.native.handle_valid(ped) and Native.exists(ped) then ped else nil
end

function Native.place(entity: string, x: number, y: number, z: number)
    Native.call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", entity, x, y, z, false, false, false, 0)
end

function Native.freeze(entity: string, on: boolean)
    Native.call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", entity, on)
end

local function boxed(entity: string): buffer
    local b = buffer.create(16)
    buffer.writestring(b, 0, entity)
    return b
end

-- Lets the game take back something we made: it drives off or disappears when nobody looks.
function Native.let_go(entity: string)
    if Native.exists(entity) then
        Native.call("ENTITY::SET_ENTITY_AS_NO_LONGER_NEEDED", "buf->", boxed(entity))
    end
end

-- Deletes a person or vehicle we made. The first natives empty the handle when they worked; after that it must not be
-- touched again. The last one works later in the same second (from Leonida Dispatch: one alone was not enough).
function Native.delete(entity: string)
    if not Native.exists(entity) then
        return
    end
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", entity, true, true)
    local ok, kind = Native.call("ENTITY::GET_ENTITY_TYPE", "h->i32", entity)
    local first = if ok and kind == 1 then "PED::DELETE_PED" elseif ok and kind == 2 then "VEHICLE::DELETE_VEHICLE" else nil
    for _, name in { first or "ENTITY::DELETE_ENTITY", "ENTITY::DELETE_ENTITY" } do
        local b = boxed(entity)
        if Native.call(name, "buf->", b) and buffer.readstring(b, 0, 16) == string.rep("\0", 16) then
            return
        end
    end
    Native.call("ENTITY::_DELETE_ENTITY_DEFERRED", "h->", entity)
end

return Native
