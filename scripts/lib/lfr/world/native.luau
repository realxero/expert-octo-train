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

-- What was deleted. Its handle still leads to freed memory, and asking the game about it can crash it (from VISE's own
-- trainer), so for us it does not exist any more.
local deleted: { [string]: boolean } = {}

function Native.exists(entity: string): boolean
    if deleted[entity] then
        return false
    end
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

-- A read can fail briefly while the scene streams. A missing handle or
-- an actual mismatch is final. Never schedule work against a cached model.
function Native.same_model(entity: string, expected: string): boolean
    if not Native.exists(entity) then return false end
    local model = Native.model(entity)
    if model == nil and Native.exists(entity) then
        model = Native.model(entity)
    end
    return model ~= nil and model == expected
end

-- The vehicle this ped sits in.
function Native.vehicle(ped: string): string?
    local ok, car = Native.call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    return if ok and vise.native.handle_valid(car) then car else nil
end

-- -1 is the driver's seat, 0 the one next to it, then those behind.
function Native.in_seat(vehicle: string, seat: number): string?
    local ok, ped = Native.call("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", vehicle, seat)
    return if ok and vise.native.handle_valid(ped) and Native.exists(ped) then ped else nil
end

function Native.driver(vehicle: string): string?
    return Native.in_seat(vehicle, -1)
end

local EMPTY = string.rep("\0", 16) -- VISE h returns a 16-byte string, including a null handle

-- Native.driver and Native.vehicle both return nil on a refused read.
-- Before moving anyone, require the two raw handles to agree. Only an
-- independently confirmed free seat can be offered to a person on foot.
function Native.seat_state(car: string, ped: string, seat: number): string
    local ok, who = Native.call("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", car, seat)
    local read, vehicle = Native.call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    if not ok or not read or type(who) ~= "string" or #who ~= 16
        or type(vehicle) ~= "string" or #vehicle ~= 16 then return "unknown" end
    if who == ped and vehicle == car then return "seated" end
    if (who ~= EMPTY and who ~= ped) or (vehicle ~= EMPTY and vehicle ~= car) then
        return "changed"
    end
    if who == EMPTY and vehicle == EMPTY then
        local checked, free = Native.call("VEHICLE::IS_VEHICLE_SEAT_FREE", "h,i32->b", car, seat)
        if checked and free == true then return "outside" end
    end
    return "unknown"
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

local UNDER_M = 60

-- Deletes a person, vehicle or thing we made, or a prisoner who was booked, never another one of the game's own. Once: what is deleted must not be touched again.
-- A vehicle goes out of sight first and gets the one delete that VISE's trainer uses for its own cars. The usual
-- DELETE_VEHICLE before it left the car standing (seen in game, 2026-12-24).
function Native.delete(entity: string)
    if not Native.exists(entity) then
        return
    end
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", entity, true, true)
    local ok, kind = Native.call("ENTITY::GET_ENTITY_TYPE", "h->i32", entity)
    if ok and (kind == 1 or kind == 3) then
        for _, name in { if kind == 1 then "PED::DELETE_PED" else "OBJECT::DELETE_OBJECT", "ENTITY::DELETE_ENTITY" } do
            local b = boxed(entity)
            if Native.call(name, "buf->", b) and buffer.readstring(b, 0, 16) == string.rep("\0", 16) then
                deleted[entity] = true
                return
            end
        end
    else
        local x, y, z = Native.position(entity)
        Native.freeze(entity, true)
        Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", entity, false)
        Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", entity, false, false, false)
        if x ~= nil and y ~= nil and z ~= nil then
            Native.place(entity, x, y, z - UNDER_M)
        end
    end
    Native.call("ENTITY::_DELETE_ENTITY_DEFERRED", "h->", entity)
    deleted[entity] = true
end

return Native
