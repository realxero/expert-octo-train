--!strict
-- Only an accepted bank detail, before the cast can fire. This is distinct
-- from protecting the player against police dispatch throughout a shift.
-- Names from the VISE v1.2.2 / Kerosene ped catalog (MIT, see NOTICE).
-- LAW flag 27 and handle ABI from VISE and ragetools' vi-natives.
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Log = require("lfr/core/log")

local Bank = {}
local models: { [string]: boolean } = {
    ["0x19C1DCF503E4D576"] = true, -- vise-validate: model-hash
    ["0x7A0560E1931C1ECE"] = true, -- vise-validate: model-hash
    ["0x15F5FCD02A72293B"] = true, -- vise-validate: model-hash
    ["0x0F020235CF8C75C3"] = true, -- vise-validate: model-hash
}
local COP, LAW = 0xA49E591C, 0x11CA4541
type Guard = { model: string, original: number?, assigned: number?, blocked: boolean, redirects: number }
export type Scene = {
    officer: string?, protected: boolean, check: number, refresh: number,
    guards: { [string]: Guard },
}

function Bank.new(): Scene
    return { protected = false, check = 0, refresh = 0, guards = {} }
end

local function group(ped: string): number?
    local ok, v = Native.call("PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", ped)
    return if ok and type(v) == "number" and v > 0 then v else nil
end

local function release(ped: string, g: Guard)
    if not Native.exists(ped) or Native.model(ped) ~= g.model then return end
    -- Never overwrite a new assignment by the game or change group relations globally.
    if g.assigned ~= nil and g.original ~= nil and group(ped) == g.assigned then
        Native.call("PED::SET_PED_RELATIONSHIP_GROUP_HASH", "h,u32->", ped, g.original)
    end
    if g.blocked then Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", ped, false) end
end

function Bank.stop(s: Scene)
    local me = s.officer
    if me ~= nil and s.protected and Native.exists(me) then
        Native.call("LAW::_SET_ALL_PEDS_IGNORE_PED_CRIMES", "h,b->", me, false)
    end
    for ped, g in s.guards do release(ped, g) end
    table.clear(s.guards)
    if me ~= nil then Log.info("armed: bank perimeter cleared") end
    s.officer, s.protected, s.check, s.refresh = nil, false, 0, 0
end

local function accept(me: string, ped: string, model: string): Guard
    local ours, old = group(me), group(ped)
    local g: Guard = { model = model, original = old, blocked = false, redirects = 0 }
    -- Don't turn security into police. The duty officer module owns police
    -- groups. Only assign one identified guard, never the whole population.
    if ours ~= nil and old ~= nil and old ~= ours and old ~= COP and old ~= LAW and ours ~= COP and ours ~= LAW then
        if Native.call("PED::SET_PED_RELATIONSHIP_GROUP_HASH", "h,u32->", ped, ours) then g.assigned = ours end
    end
    local ok, blocked = Native.call("PED::_GET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h->b", ped)
    if ok and blocked == false then
        g.blocked = Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", ped, true)
    end
    Log.info(string.format("armed: bank security %s group=%s assigned=%s blocked=%s", model, tostring(old),
        tostring(g.assigned ~= nil and group(ped) == g.assigned), tostring(g.blocked)))
    return g
end

local function cover(me: string, ped: string, g: Guard)
    local aimed, at_me = Native.call("PED::_IS_PED_TARGETTING_ENTITY", "h,h,b->b", ped, me, false)
    local ok, target = Native.call("PED::GET_CURRENT_TARGET_FOR_PED", "h->h", ped)
    if not (aimed and at_me == true) and target ~= me then
        if ok and type(target) == "string" and vise.native.handle_valid(target) then return end
        local known, hostile = Native.call("PED::IS_PED_IN_COMBAT", "h,h->b", ped, me)
        if not known or hostile ~= true then return end
    end
    local sent = Native.call("TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", ped, false, false)
    g.redirects += 1
    if g.redirects == 1 or g.redirects % 50 == 0 then
        Log.info(string.format("armed: bank guard targeting officer, clear=%s count=%d", tostring(sent), g.redirects))
    end
end

local function close(ped: string, x: number, y: number, z: number): boolean
    local a, b, c = Native.position(ped)
    return a ~= nil and b ~= nil and c ~= nil and (a-x)^2 + (b-y)^2 <= 36^2 and math.abs(c-z) < 10
end

function Bank.tick(s: Scene, me: string, x: number, y: number, subject: string?, witness: string?, dt: number)
    if me ~= s.officer and s.officer ~= nil then Bank.stop(s) end
    local a, b, z = Native.position(me)
    if a == nil or b == nil or z == nil or (a-x)^2 + (b-y)^2 > (if s.officer == nil then 52^2 else 60^2) then
        if s.officer ~= nil then Bank.stop(s) end
        return
    end
    s.refresh -= dt
    if s.refresh <= 0 then
        local ok = Native.call("LAW::_SET_ALL_PEDS_IGNORE_PED_CRIMES", "h,b->", me, true)
        if s.officer == nil then Log.info("armed: bank perimeter, ignore officer reports=" .. tostring(ok)) end
        s.officer, s.protected, s.refresh = me, s.protected or ok, 1
    end
    s.check -= dt
    if s.check <= 0 then
        s.check = 0.25
        for _, ped in Nearby.people(me) do
            if ped == me or ped == subject or ped == witness or s.guards[ped] ~= nil then continue end
            local model = Native.model(ped)
            if model ~= nil and models[model] and close(ped, x, y, z) and not Native.is_dead(ped) and Native.vehicle(ped) == nil then
                s.guards[ped] = accept(me, ped, model)
            end
        end
    end
    for ped, g in s.guards do
        if not Native.exists(ped) or Native.model(ped) ~= g.model then
            s.guards[ped] = nil
        elseif ped == subject or ped == witness or Native.is_dead(ped) or not close(ped, x, y, z) or Native.vehicle(ped) ~= nil then
            release(ped, g)
            s.guards[ped] = nil
        else
            cover(me, ped, g)
        end
    end
end

return Bank
