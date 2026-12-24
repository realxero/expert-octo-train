--!strict
-- On duty the other officers are your colleagues, the way friendly story characters are:
--   they respect you, so the game treats you as friends
--   you cannot hurt them (suspects still can)
--   a drawn gun, a shot or a bump does not set them off, and one who is already fighting you stops
-- Off duty all of it is undone.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Models = require("lfr/data/officer_models")

local Officers: Types.Module = { name = "officers" }

local CHECK_S = 0.4
local RESPECT = 1 -- 0 none, 1 respect, 2 like, 3 ignore, 4 dislike, 5 hate
local COP = 0xA49E591C -- relationship group "COP"
local LAW = 0x11CA4541 -- relationship group "LAW"
local PLAYER = 0x6F0783F5 -- relationship group "PLAYER"

local duty = State.now.duty
local mine = State.now.officers
local next_check = 0.0

local function group_of(ped: string): number?
    local ok, group = Native.call("PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", ped)
    return if ok and type(group) == "number" and group ~= 0 then group else nil
end

local function is_officer(ped: string, group: number?): boolean
    if group == COP or group == LAW then
        return true
    end
    local ok, cop = Native.call("PED::_IS_PED_A_COP", "h->b", ped)
    if ok and cop == true then
        return true
    end
    local ok_model, model = Native.call("ENTITY::GET_ENTITY_MODEL", "h->u64", ped)
    return ok_model and type(model) == "string" and Models["0x" .. string.upper(string.sub(model, 3))] == true
end

local function relation(a: string, b: string): number
    local ok, value = Native.call("PED::GET_RELATIONSHIP_BETWEEN_PEDS", "h,h->u32", a, b)
    return if ok and type(value) == "number" and value <= 5 then value else 0
end

local function set_relation(value: number, a: number, b: number)
    Native.call("PED::SET_RELATIONSHIP_BETWEEN_GROUPS", "i32,u32,u32->", value, a, b)
end

-- Friends both ways between your group and theirs. What it was before is kept for later. Only for the police
-- groups: someone in uniform from another group must not befriend a whole crowd.
local function befriend(me: string, my_group: number, ped: string, group: number)
    if group == my_group then
        return -- already one of them
    end
    for _, g in mine.groups do
        if g.theirs == group and g.ours == my_group then
            return
        end
    end
    local entry = { ours = my_group, theirs = group, to_them = relation(me, ped), to_us = relation(ped, me) }
    table.insert(mine.groups, entry)
    set_relation(RESPECT, my_group, group)
    set_relation(RESPECT, group, my_group)
    Log.info(string.format("officers: group %08X respects you (was %d and %d)", group, entry.to_us, entry.to_them))
end

local function calm(me: string, ped: string)
    local ok, fighting = Native.call("PED::IS_PED_IN_COMBAT", "h,h->b", ped, me)
    if not ok or fighting ~= true then
        return
    end
    local ok_car, car = Native.call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    if ok_car and vise.native.handle_valid(car) then
        Native.call("TASK::CLEAR_PED_TASKS", "h,b,b->", ped, true, false) -- the other one throws them out of the car
    else
        Native.call("TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", ped, false, false)
    end
    Log.info("officers: one was fighting you, stopped")
end

local function check(me: string)
    local my_group = group_of(me)
    local fresh = 0
    for _, ped in Nearby.people(me) do
        local group = group_of(ped)
        if is_officer(ped, group) and not Native.is_dead(ped) then
            if my_group ~= nil and group ~= nil and (group == COP or group == LAW) then
                befriend(me, my_group, ped, group)
            end
            if mine.marked[ped] == nil then
                fresh += 1
                mine.marked[ped] = my_group or PLAYER
                Native.call("ENTITY::SET_ENTITY_CAN_BE_DAMAGED_BY_RELATIONSHIP_GROUP", "h,b,u32->", ped, false,
                    mine.marked[ped])
            end
            -- every time: the game's own scripts switch it back for officers they use
            Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", ped, true)
            calm(me, ped)
        end
    end
    local count = 0
    for ped in mine.marked do
        if Native.exists(ped) then
            count += 1
        else
            mine.marked[ped] = nil
        end
    end
    if fresh > 0 then
        Log.info(string.format("officers: %d new, %d protected", fresh, count))
    end
end

local function release()
    for ped, group in mine.marked do
        if Native.exists(ped) then
            Native.call("ENTITY::SET_ENTITY_CAN_BE_DAMAGED_BY_RELATIONSHIP_GROUP", "h,b,u32->", ped, true, group)
            Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", ped, false)
        end
    end
    table.clear(mine.marked)
    for _, g in mine.groups do
        set_relation(g.to_them, g.ours, g.theirs)
        set_relation(g.to_us, g.theirs, g.ours)
    end
    table.clear(mine.groups)
end

function Officers.start()
    Events.on("duty.changed", function(e: any)
        if e.on then
            next_check = 0
        else
            release()
        end
    end)
end

function Officers.tick(dt: number)
    if not duty.on then
        return
    end
    next_check -= dt
    local me = State.now.player.ped
    if next_check <= 0 and me ~= nil then
        next_check = CHECK_S
        check(me)
    end
end

function Officers.stop(reason: string)
    if reason == "removed" then
        release()
    end
end

return Officers
