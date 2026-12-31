--!strict
-- This code is for a single actor created by calls/people. Never a player,
-- an ambient ped or a witness. Inventory calls follow duty/gear and VISE's MIT trainer.
local Native = require("lfr/world/native")
local Log = require("lfr/core/log")
local State = require("lfr/core/state")

local Kit = {}
local PISTOL, KNIFE = 0x5875B5DC, 0xDB21AC8C
local BOUGHT = 0xE5191663

export type Item = {
    ped: string, model: string, weapon: number, requested: boolean, filled: boolean, ready: boolean,
    dropping: boolean, gone: boolean, age: number, next: number,
}

function Kit.owns(k: Item): boolean
    return k.ped ~= State.now.player.ped and Native.exists(k.ped) and Native.model(k.ped) == k.model
end

function Kit.new(ped: string, model: string, blade: boolean): Item
    return { ped = ped, model = model, weapon = if blade then KNIFE else PISTOL,
        requested = false, filled = blade, ready = false, dropping = false, gone = false, age = 0, next = 0 }
end

local function has(k: Item): boolean?
    local ok, held = Native.call("WEAPON::HAS_PED_GOT_WEAPON", "h,u32,i32,b->b", k.ped, k.weapon, 0, false)
    return if ok and type(held) == "boolean" then held else nil
end

local function held(k: Item): buffer?
    local guid = buffer.create(16)
    local ok, present = Native.call("WEAPON::_GET_CURRENT_PED_WEAPON_GUID", "h,buf->b", k.ped, guid)
    if not ok or present ~= true then return nil end
    local read, kind = Native.call("WEAPON::_GET_WEAPONTYPE_OF_PED_WEAPON_GUID", "h,buf->i32", k.ped, guid)
    return if read and type(kind) == "number" and kind % 4294967296 == k.weapon then guid else nil
end

function Kit.drawn(k: Item): boolean
    return k.ready and not k.gone and Kit.owns(k) and held(k) ~= nil
end

-- A finite magazine even if the game refuses a later task cancellation.
local function load_rounds(k: Item, guid: buffer): boolean
    local ok, kind = Native.call("WEAPON::GET_PED_AMMO_TYPE_FROM_WEAPON", "h,u32->u32", k.ped, k.weapon)
    if not ok or type(kind) ~= "number" or kind == 0 then
        ok, kind = Native.call("WEAPON::_GET_DEFAULT_AMMO_TYPE_FOR_WEAPON", "u32->u32", k.weapon)
    end
    if not ok or type(kind) ~= "number" or kind == 0 then return false end
    Native.call("WEAPON::SET_PED_AMMO_BY_TYPE", "h,u32,i32,u32->", k.ped, kind, 6, BOUGHT)
    local read, count = Native.call("WEAPON::GET_PED_AMMO_BY_TYPE", "h,u32->i32", k.ped, kind)
    if not read or type(count) ~= "number" or count < 1 or count > 6 then return false end
    local clip, loaded = Native.call("WEAPON::SET_AMMO_IN_CLIP", "h,buf,i32->b", k.ped, guid, count)
    return clip and loaded == true
end

-- Advance only after readback. Never refill a drawn weapon.
function Kit.equip(k: Item, dt: number): string?
    if not Kit.owns(k) or Native.is_dead(k.ped) or k.dropping then return "failed" end
    if k.ready then return "ready" end
    k.age += dt
    if k.age >= 5 then return "failed" end
    if k.age < k.next then return nil end
    k.next = k.age + 0.25
    local present = has(k)
    if present == nil then return nil end
    if not k.requested then
        if present then return "failed" end
        local ok, taken = Native.call("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32,i32->i32", k.ped, k.weapon, 1, 0)
        k.requested = ok and taken == 1
        return nil
    end
    if not present then return nil end
    local id = held(k)
    if id == nil then
        Native.call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", k.ped, k.weapon, true, 0, false, false, 4)
    else
        k.filled = k.filled or load_rounds(k, id)
        if k.filled then
            k.ready = true
            Log.info(string.format("armed: inventory confirmed in %.2f s", k.age))
            return "ready"
        end
    end
    return nil
end

local function remove(k: Item)
    local id = held(k)
    if id ~= nil then
        Native.call("WEAPON::_REMOVE_WEAPON_FROM_PED_BY_GUID", "h,buf,u32->i32", k.ped, id, 0)
    end
    if has(k) ~= false then
        local hash = if k.weapon < 0x80000000 then k.weapon else k.weapon - 4294967296
        Native.call("WEAPON::_REMOVE_PED_WEAPONS_OF_TYPE", "h,i32,u64->", k.ped, hash, 0)
    end
end

-- A successful call by itself does not mean they let go.
function Kit.drop(k: Item, dt: number): string?
    if not Kit.owns(k) then return "failed" end
    if k.gone then return "done" end
    if not k.dropping then
        k.dropping, k.age, k.next = true, 0, 0.6
        if held(k) ~= nil then
            Native.call("WEAPON::MAKE_PED_DROP_WEAPON", "h,b,i32,b,b->h", k.ped, true, 0, false, false)
        end
        return nil
    end
    k.age += dt
    if has(k) == false and held(k) == nil then
        k.gone = true
        Log.info(string.format("armed: disarmed in %.2f s", k.age))
        return "done"
    end
    if k.age >= 3 then return "failed" end
    if k.age >= k.next then
        k.next += 0.6
        remove(k)
    end
    return nil
end

function Kit.clear(k: Item?)
    if k ~= nil and k.requested and not k.gone and Kit.owns(k) then
        remove(k)
        if has(k) ~= false then Log.info("armed: could not verify removal at teardown") end
    end
end

return Kit
