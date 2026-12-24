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

local FREE_PLACE = 0 -- the "fit" of the give function that leaves the player's weapons alone
local UNARMED = vise.joaat("weapon_unarmed")
local ASK_S = 0.5 -- the game can be busy: ask again after this long...
local GIVE_S = 2 -- ...and give up after this long
local TAKE_S = 2

local duty, kit = State.now.duty, State.now.kit

-- Two handguns of your own leave no room for the taser. When one of them is the same pistol the shift would hand out,
-- it makes room and comes back afterwards.
local PISTOL, TASER = 0x5875B5DC, 0xF591E1D5

type Giving = { ped: string, list: { Types.Weapon }, n: number, waited: number, next_ask: number, missing: { string },
    own: boolean } -- own = giving back something of theirs
local giving: Giving? = nil
local taking: { ped: string, list: { number }, waited: number, before: number?, after: () -> () }? = nil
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

-- Takes their pistol for the length of the shift, then asks for the taser again.
local function make_room(g: Giving)
    Log.info("gear: your own pistol makes room for the taser")
    giving = nil
    taking = { ped = g.ped, list = { PISTOL }, waited = 0, before = nil, after = function()
        if not has(g.ped, PISTOL) then
            kit.swapped = PISTOL
            g.waited, g.next_ask = 0, 0
        else
            table.insert(g.missing, "taser")
            g.n, g.waited, g.next_ask = g.n + 1, 0, 0
        end
        giving = g
    end }
end

local function step_give(dt: number)
    local g = giving
    if g == nil then
        return
    end
    local w = g.list[g.n]
    if w == nil then
        giving = nil
        if g.own then
            return
        end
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
        local ok, taken = Native.call("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32,i32->i32", g.ped, w.hash, 1, FREE_PLACE)
        -- taken: it comes a few frames later, or not at all when there is no room
        g.next_ask = if not ok or taken ~= 1 then g.waited + ASK_S else math.huge
    end
    g.waited += dt
    if got and g.own then
        Log.info("gear: your own " .. w.name .. " is back")
    elseif got then
        table.insert(kit.given, w.hash)
        fill(g.ped, w)
        Log.info(string.format("gear: %s after %.1f s", w.name, g.waited))
    elseif g.waited > GIVE_S then
        if w.hash == TASER and kit.swapped == nil and has(g.ped, PISTOL) then
            make_room(g)
            return
        end
        if w.quiet then
            Log.info("gear: no room for the " .. w.name)
        else
            table.insert(g.missing, w.name)
        end
    else
        return
    end
    g.n, g.waited, g.next_ask = g.n + 1, 0, 0
end

-- The type of the weapon in the hand. Its id stays in `guid`.
local function in_hand(ped: string): number?
    buffer.fill(guid, 0, 0)
    local ok, holds = Native.call("WEAPON::_GET_CURRENT_PED_WEAPON_GUID", "h,buf->b", ped, guid)
    if not ok or holds ~= true then
        return nil
    end
    local ok_kind, kind = Native.call("WEAPON::_GET_WEAPONTYPE_OF_PED_WEAPON_GUID", "h,buf->i32", ped, guid)
    return if ok_kind and type(kind) == "number" then kind % 4294967296 else nil
end

local function put_in_hand(ped: string, weapon: number)
    Native.call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", ped, weapon, true, 0, false, false, 4)
end

local function signed(hash: number): number
    return if hash >= 2147483648 then hash - 4294967296 else hash
end

local EMPTY_S, HAND_S = 0.4, 0.6

-- Takes back one weapon at a time. By its type where the game knows it. Otherwise the hand is emptied, the weapon is
-- put in it, and what then appears in the hand is removed: only that one can have come out.
local function step_take(dt: number)
    local g = taking
    if g == nil then
        return
    end
    local weapon = g.list[1]
    if weapon == nil or not Native.exists(g.ped) then
        taking = nil
        table.clear(g.list)
        g.after()
        return
    end
    if not has(g.ped, weapon) then
        Log.info(string.format("gear: %08X is gone", weapon))
        table.remove(g.list, 1)
        g.waited, g.before = 0, nil
        return
    end
    local last = g.waited
    g.waited += dt
    if last == 0 then
        Native.call("WEAPON::_REMOVE_PED_WEAPONS_OF_TYPE", "h,i32,u64->", g.ped, signed(weapon), 0)
        for _, w in Loadout do
            if w.hash == weapon and w.kind ~= nil then
                Native.call("WEAPON::_REMOVE_PED_WEAPONS_OF_TYPE", "h,i32,u64->", g.ped, signed(vise.joaat(w.kind)), 0)
            end
        end
    elseif last < EMPTY_S then
        if g.waited >= EMPTY_S then
            put_in_hand(g.ped, UNARMED)
        end
    elseif last < EMPTY_S + HAND_S then
        if g.waited >= EMPTY_S + HAND_S then
            g.before = in_hand(g.ped)
            put_in_hand(g.ped, weapon)
        end
    elseif g.waited <= EMPTY_S + HAND_S + TAKE_S then
        local kind = in_hand(g.ped)
        if kind ~= nil and kind ~= 0 and kind ~= g.before then
            Native.call("WEAPON::_REMOVE_WEAPON_FROM_PED_BY_GUID", "h,buf,u32->i32", g.ped, guid, 0)
            Log.once("gear.kind." .. weapon, string.format("gear: %08X is type %08X (before %08X)", weapon, kind, g.before or 0))
        end
    else
        Log.info(string.format("gear: %08X could not be taken back, it stays with you (hand %08X, before %08X)", weapon,
            in_hand(g.ped) or 0, g.before or 0))
        table.remove(g.list, 1)
        g.waited, g.before = 0, nil
    end
end

local function take_back()
    giving, given_to = nil, nil
    local ped = kit.armed
    if ped ~= nil then
        if taking ~= nil and not has(ped, PISTOL) then
            kit.swapped = PISTOL -- the shift ended just as the pistol was put away
        end
        taking = { ped = ped, list = kit.given, waited = 0, before = nil, after = function()
            kit.armed = nil
            if kit.swapped ~= nil then
                giving = { ped = ped, list = { { hash = kit.swapped, name = "pistol" } }, n = 1, waited = 0, next_ask = 0,
                    missing = {}, own = true }
                kit.swapped = nil
            end
        end }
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
        giving = { ped = me, list = Loadout, n = 1, waited = 0, next_ask = 0, missing = {}, own = false }
    end
end

return Gear
