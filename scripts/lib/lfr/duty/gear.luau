--!strict
-- The weapons of the shift. Your own ones are never replaced or taken: a duty weapon only goes into a free place, and
-- off duty only what was handed out is taken back.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Loadout = require("lfr/data/loadout")
local Native = require("lfr/world/native")

local Gear: Types.Module = { name = "gear" }

local FREE_PLACE_ONLY = 0 -- the "fit" of the give function
local ASK_S = 0.5 -- the game can be busy: ask again after this long...
local GIVE_S = 4 -- ...and give up after this long
local TAKE_S = 2

local duty, kit = State.now.duty, State.now.kit

local giving: { ped: string, n: number, waited: number, next_ask: number, missing: { string } }? = nil
local taking: { ped: string, waited: number }? = nil
local given_to: string? = nil -- handed out once per shift and person
local guid = buffer.create(16)

local function has(ped: string, weapon: number): boolean
    local ok, got = Native.call("WEAPON::HAS_PED_GOT_WEAPON", "h,u32,i32,b->b", ped, weapon, 0, false)
    return ok and got == true
end

local function fill(ped: string, w: Types.Weapon)
    if w.ammo == nil then
        return
    end
    local ok, kind = Native.call("WEAPON::GET_PED_AMMO_TYPE_FROM_WEAPON", "h,u32->u32", ped, w.hash)
    if ok and type(kind) == "number" and kind ~= 0 then
        Native.call("WEAPON::SET_PED_AMMO_BY_TYPE", "h,u32,i32,u32->", ped, kind, w.ammo, 0)
    end
end

local function step_give(dt: number)
    local g = giving
    if g == nil then
        return
    end
    local w = Loadout[g.n]
    if w == nil then
        giving = nil
        Log.info(string.format("gear: %d handed out, no room for: %s", #kit.given,
            if #g.missing > 0 then table.concat(g.missing, ", ") else "nothing"))
        if #g.missing > 0 then
            Events.emit("notice", { topic = "gear", id = "gear.no_room", values = { names = table.concat(g.missing, ", ") } })
        end
        return
    end
    local got = has(g.ped, w.hash)
    if got and g.waited == 0 then
        g.n += 1 -- their own one: leave it alone
        return
    end
    if not got and g.waited >= g.next_ask then
        local ok, taken = Native.call("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32,i32->i32", g.ped, w.hash, 1, FREE_PLACE_ONLY)
        g.next_ask = if ok and taken == 1 then math.huge else g.waited + ASK_S -- taken: it comes a few frames later
    end
    g.waited += dt
    if got then
        table.insert(kit.given, w.hash)
        fill(g.ped, w)
    elseif g.waited > GIVE_S then
        table.insert(g.missing, w.name)
    else
        return
    end
    g.n, g.waited, g.next_ask = g.n + 1, 0, 0
end

-- Takes back one weapon at a time: it is put in the hand first, and only removed when the hand holds that one.
local function step_take(dt: number)
    local g = taking
    if g == nil then
        return
    end
    local weapon = kit.given[1]
    if weapon == nil or not Native.exists(g.ped) then
        taking, kit.armed = nil, nil
        table.clear(kit.given)
        return
    end
    if not has(g.ped, weapon) then
        table.remove(kit.given, 1) -- thrown away, or gone
        g.waited = 0
        return
    end
    if g.waited == 0 then
        Native.call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", g.ped, weapon, true, 0, false, false, 4)
    end
    g.waited += dt
    buffer.fill(guid, 0, 0)
    local ok, holds = Native.call("WEAPON::_GET_CURRENT_PED_WEAPON_GUID", "h,buf->b", g.ped, guid)
    if ok and holds == true then
        local ok_type, kind = Native.call("WEAPON::_GET_WEAPONTYPE_OF_PED_WEAPON_GUID", "h,buf->i32", g.ped, guid)
        if ok_type and type(kind) == "number" and kind % 4294967296 == weapon then
            Native.call("WEAPON::_REMOVE_WEAPON_FROM_PED_BY_GUID", "h,buf,u32->i32", g.ped, guid, 0)
            Log.info(string.format("gear: %08X taken back", weapon))
            table.remove(kit.given, 1)
            g.waited = 0
            return
        end
    end
    if g.waited > TAKE_S then
        Log.info(string.format("gear: %08X could not be taken back, it stays with you", weapon))
        table.remove(kit.given, 1)
        g.waited = 0
    end
end

local function take_back()
    giving, given_to = nil, nil
    local ped = kit.armed
    if ped ~= nil then
        taking = { ped = ped, waited = 0 }
    end
end

function Gear.start()
    Events.on("duty.changed", function(e: any)
        if not e.on then
            take_back()
        end
    end)
    Events.on("setting.changed", function(e: any)
        if e.id == "loadout" and not e.value then
            take_back()
        end
    end)
    given_to = kit.armed -- after a reload it was handed out already
end

function Gear.tick(dt: number)
    local me = State.now.player.ped
    if me == nil or not State.now.player.visible then
        return
    end
    if taking ~= nil then
        step_take(dt)
    elseif giving ~= nil then
        if giving.ped == me then
            step_give(dt)
        else
            giving = nil
        end
    elseif duty.on and Settings.get("loadout") and given_to == nil and not Native.is_dead(me) then
        given_to, kit.armed = me, me
        giving = { ped = me, n = 1, waited = 0, next_ask = 0, missing = {} }
    end
end

return Gear
