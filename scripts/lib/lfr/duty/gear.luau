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

-- The "fit" of the give function. Both leave the player's weapons alone: into a free place, or put away without wearing it.
local FREE_PLACE, STORED = 0, 3
local UNARMED = vise.joaat("weapon_unarmed")
local ASK_S = 0.5 -- the game can be busy: ask again after this long...
local GIVE_S = 2.5 -- ...and give up after this long
local TAKE_S = 2

local duty, kit = State.now.duty, State.now.kit

-- The game gives the taser to officers. Jason and Lucia are refused nearly always, whatever is free (many tries in game,
-- 2026-12-23 and 24), so they get one quiet try; with the officer's body of duty/body it works.
local TASER = 0xF591E1D5
local told_taser = false

type Giving = { ped: string, list: { Types.Weapon }, n: number, waited: number, next_ask: number, missing: { string } }
local giving: Giving? = nil
local taking: { ped: string, list: { number }, waited: number, before: number? }? = nil
local given_to: string? = nil -- handed out once per shift and person
local guid = buffer.create(16)

local function has(ped: string, weapon: number): boolean
    local ok, got = Native.call("WEAPON::HAS_PED_GOT_WEAPON", "h,u32,i32,b->b", ped, weapon, 0, false)
    return ok and got == true
end

-- The rounds and a full magazine, as VISE's trainer does it. The kind of ammunition is asked of that one weapon, by its
-- id: asked by its type alone, the game knows none for the taser and it stays empty (seen in game, 2026-12-24).
local BOUGHT = 0xE5191663 -- the game's reason "acquired"
local ANY_PLACE = 0xA1212100
local FILL_S = 4
type Filling = { ped: string, w: Types.Weapon, waited: number, kind: number, rounds: number }
local filling: { Filling } = {}

local function fill(ped: string, w: Types.Weapon)
    if w.ammo ~= nil then
        table.insert(filling, { ped = ped, w = w, waited = 0, kind = 0, rounds = 0 })
    end
end

local function id_of(ped: string, weapon: number): (buffer?, number)
    local id = buffer.create(16)
    local _, bag = Native.call("INVENTORY::_INVENTORY_GET_INVENTORY_ID_FROM_PED", "h->i32", ped)
    if type(bag) ~= "number" or bag == -1 then
        return nil, -1
    end
    local _, found = Native.call("INVENTORY::INVENTORY_GET_GUID_FROM_ITEMID", "i32,u64,u32,u32,buf->b", bag, 0, weapon, ANY_PLACE, id)
    return if found == true then id else nil, bag
end

local function number_of(ok: boolean, n: any, ...: any): number
    return if ok and type(n) == "number" then n else 0
end

local function kind_of(f: Filling, id: buffer?): number
    local kind = if id ~= nil
        then number_of(Native.call("WEAPON::_GET_CURRENT_AMMO_TYPE_FROM_GUID", "h,buf->u32", f.ped, id)) else 0
    if kind == 0 then
        kind = number_of(Native.call("WEAPON::GET_PED_AMMO_TYPE_FROM_WEAPON", "h,u32->u32", f.ped, f.w.hash))
    end
    if kind == 0 then
        kind = number_of(Native.call("WEAPON::_GET_DEFAULT_AMMO_TYPE_FOR_WEAPON", "u32->u32", f.w.hash))
    end
    return kind
end

local function most_of(ped: string, kind: number): number
    local out = buffer.create(8)
    local ok, known = Native.call("WEAPON::GET_MAX_AMMO_BY_TYPE", "h,buf,u32->b", ped, out, kind)
    return if ok and known == true then buffer.readi32(out, 0) else 0
end

local function step_fill(dt: number)
    local f = filling[1]
    if f == nil then
        return
    end
    f.waited += dt
    local id, bag = id_of(f.ped, f.w.hash)
    if f.kind == 0 then
        f.kind = kind_of(f, id)
        if f.kind ~= 0 then
            local most = most_of(f.ped, f.kind)
            f.rounds = if most > 0 then math.min(most, f.w.ammo or most) else f.w.ammo or 0
            Native.call("WEAPON::SET_PED_AMMO_BY_TYPE", "h,u32,i32,u32->", f.ped, f.kind, f.rounds, BOUGHT)
        end
    end
    local owned = if f.kind ~= 0
        then number_of(Native.call("WEAPON::GET_PED_AMMO_BY_TYPE", "h,u32->i32", f.ped, f.kind)) else 0
    local loaded = false
    if owned > 0 and id ~= nil then
        local size = number_of(Native.call("WEAPON::_GET_MAX_AMMO_IN_CLIP_BY_GUID", "i32,buf->i32", bag, id))
        if size <= 0 then
            size = number_of(Native.call("WEAPON::GET_MAX_AMMO_IN_CLIP", "h,u32->i32", f.ped, f.w.hash))
        end
        if size > 0 then
            local _, done = Native.call("WEAPON::SET_AMMO_IN_CLIP", "h,buf,i32->b", f.ped, id, math.min(size, owned))
            loaded = done == true
        end
    end
    if loaded or f.waited >= FILL_S then
        Log.info(string.format("gear: %s: ammunition %08X, %d rounds of %d, magazine full %s, id %s", f.w.name, f.kind, owned,
            f.rounds, tostring(loaded), tostring(id ~= nil)))
        table.remove(filling, 1)
    end
end

local function handguns(ped: string): number
    local n = 0
    for _, gun in Loadout.handguns do
        n += if has(ped, gun) then 1 else 0
    end
    return n
end

local function ask_for(ped: string, w: Types.Weapon, fit: number): boolean
    if w.hash == TASER then
        for _, kind in { TASER, vise.joaat("weapon_special_stungun") } do
            Native.call("WEAPON::_SET_ALLOW_WEAPON_FOR_PED", "h,u32,b->", ped, kind, true)
        end
    end
    local ok, taken = Native.call("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32,i32->i32", ped, w.hash, 1, fit)
    return ok and taken == 1
end

local function say(id: string, values: any?)
    Events.emit("notice", { topic = "gear", id = id, values = values })
end

local function finish(g: Giving)
    giving = nil
    Log.info(string.format("gear: %d handed out, missing: %s", #kit.given,
        if #g.missing > 0 then table.concat(g.missing, ", ") else "nothing"))
    local taser = table.find(g.missing, "taser")
    if taser ~= nil then
        table.remove(g.missing, taser)
        if not told_taser and kit.body == nil then
            told_taser = true
            say("gear.taser_officer")
        end
    end
    if #g.missing > 0 then
        say("gear.no_room", { names = table.concat(g.missing, ", ") })
    end
end

local function step_give(dt: number)
    local g = giving
    if g == nil then
        return
    end
    local w = g.list[g.n]
    if w == nil then
        finish(g)
        return
    end
    local got = has(g.ped, w.hash)
    if g.waited == 0 and (got or (w.spare and handguns(g.ped) > 0)) then
        g.n += 1 -- they have their own: leave it alone
        return
    end
    if not got and g.waited >= g.next_ask then
        -- taken: it comes a few frames later, or not at all
        local fit = if w.hash == TASER and g.waited > 1 then STORED else FREE_PLACE
        g.next_ask = if ask_for(g.ped, w, fit) then g.waited + 1.1 else g.waited + ASK_S
    end
    g.waited += dt
    if got then
        table.insert(kit.given, w.hash)
        fill(g.ped, w)
        Log.info(string.format("gear: %s after %.1f s", w.name, g.waited))
    elseif g.waited > GIVE_S then
        table.insert(g.missing, w.name)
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
        kit.armed = nil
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
        for _, w in Loadout.list do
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
    table.clear(filling)
    local ped = kit.armed
    if ped ~= nil then
        taking = { ped = ped, list = kit.given, waited = 0, before = nil }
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
    if filling[1] ~= nil and filling[1].ped ~= me then
        table.clear(filling)
    end
    step_fill(dt)
    if taking ~= nil then
        step_take(dt)
    elseif giving ~= nil then
        if giving.ped == me then
            step_give(dt)
        else
            giving = nil
        end
    elseif duty.on and not kit.changing and Settings.get("loadout") and given_to ~= me and not Native.is_dead(me) then
        given_to, kit.armed = me, me
        giving = { ped = me, list = Loadout.list, n = 1, waited = 0, next_ask = 0, missing = {} }
    end
end

return Gear
