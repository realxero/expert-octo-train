--!strict
-- Playing the shift as one of the department's officers instead of as Jason or Lucia (setting officer_body). The game
-- gives some things, the taser first of all, only to officers.
--
-- An officer is made, the player moves over, and their own character waits out of sight close by: frozen, invisible and
-- moved along, because the game removes people far away. At the end of the shift the player moves back and the officer
-- goes. How the move is done comes from VISE's model changer.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Uniforms = require("lfr/data/uniforms")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")

local Body: Types.Module = { name = "body" }

local MAKE_S, SWAP_S = 8, 4
local DRESSED_S = 1 -- a new officer stands there without clothes for a moment
local LOOK_S = 0.2
local FOLLOW_S = 2
local BELOW_M = 25
local OTHER_S = 1.5 -- somebody else for this long: the game moved the player itself

local duty, kit = State.now.duty, State.now.kit

type Job = { step: string, model: string, known: { [string]: boolean }, own: string, officer: string?, waited: number,
    group: number? }
local job: Job? = nil
local next_follow, other = 0.0, 0.0
local group: number? = nil -- your own character's before the change

local function say(id: string)
    Events.emit("notice", { topic = "body", id = id })
end

local function move_to(ped: string): boolean
    local ok, moved = Native.call("PLAYER::_CHANGE_PLAYER_TO_PED", "i32,h,b,b,b->b", 0, ped, true, false, false)
    return ok and moved == true
end

local function hide(ped: string)
    Native.call("TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", ped, false, false)
    Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", ped, true)
    Native.call("ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", ped, true)
    Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", ped, false, false, false)
    Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", ped, false)
    Native.freeze(ped, true)
end

local function show(ped: string)
    Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", ped, false)
    Native.call("ENTITY::SET_ENTITY_INVINCIBLE", "h,b->", ped, false)
    Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", ped, true, true, false)
    Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", ped, true)
    Native.freeze(ped, false)
    Native.call("ENTITY::SET_ENTITY_DYNAMIC", "h,b->", ped, true)
    Native.call("ENTITY::SET_ENTITY_HAS_GRAVITY", "h,b->", ped, true)
end

local function same_place(ped: string, as: string)
    local x, y, z = Native.position(as)
    local ok, heading = Native.call("ENTITY::GET_ENTITY_HEADING", "h->f32", as)
    if x ~= nil and y ~= nil and z ~= nil then
        Native.place(ped, x, y, z)
    end
    if ok and type(heading) == "number" then
        Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", ped, heading)
    end
end

-- Whose side somebody is on. The game may give the character you left another group.
local function group_of(ped: string): number?
    local ok, hash = Native.call("PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", ped)
    return if ok and type(hash) == "number" and hash ~= 0 then hash else nil
end

local function give_up(why: string)
    Log.info("body: " .. why)
    local j = job
    job = nil
    kit.changing = false
    if j ~= nil and j.officer ~= nil and j.officer ~= Native.player_ped() then
        Native.delete(j.officer)
    end
    say("body.failed")
end

-- The only way into another body. Who is in one already (a hot reload in the middle of a shift) still comes back.
local function begin()
    if Settings.locked("officer_body") then
        Log.once("body.locked", "body: locked in this version, you keep your own body although the setting is on")
        return
    end
    local me, uniform = State.now.player.ped, Uniforms[duty.agency or ""]
    if me == nil or uniform == nil or job ~= nil or kit.body ~= nil then
        return
    elseif Native.vehicle(me) ~= nil then
        say("body.on_foot")
        return
    end
    local ok, male = Native.call("PED::IS_PED_MALE", "h->b", me)
    local model = if ok and male == false then uniform.f or uniform.m else uniform.m
    local j: Job = { step = "make", model = model, known = {}, own = me, officer = nil, waited = 0,
        group = group_of(me) }
    for _, ped in Nearby.people(me) do
        j.known[ped] = true
    end
    local x, y, z = Native.position(me)
    local ok_f, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", me)
    if x == nil or y == nil or z == nil or not ok_f or type(fx) ~= "number" then
        return
    end
    job, kit.changing = j, true
    local ok_c, taken = Native.call("VISE::_CREATE_PED", "u64,v3,f32->i32", model, x - fx * 3, y - fy * 3, z, 0)
    if not ok_c or taken ~= 1 then
        give_up("the game made no officer")
    end
end

local function find(j: Job)
    for _, ped in Nearby.people(j.own) do
        if not j.known[ped] and Native.model(ped) == j.model then
            Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", ped, true, true)
            Native.freeze(ped, true)
            Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", ped, false, false, false)
            j.officer, j.step, j.waited = ped, "dressed", 0
            return
        end
    end
end

local function step(j: Job, me: string, dt: number)
    local before = j.waited
    j.waited += dt
    local officer = j.officer
    if j.step == "make" then
        if j.waited > MAKE_S then
            give_up("the officer did not come")
        elseif math.floor(before / LOOK_S) ~= math.floor(j.waited / LOOK_S) then
            find(j)
        end
    elseif officer == nil or not Native.exists(officer) then
        give_up("the officer is gone")
    elseif j.step == "dressed" then
        if j.waited < DRESSED_S then
            return
        elseif Native.vehicle(me) ~= nil or not duty.on then
            give_up("not now")
            return
        end
        Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", j.own, true, true)
        if move_to(officer) then
            j.step, j.waited = "settle", 0
        else
            give_up("the game refused the change")
        end
    elseif me == officer then
        same_place(officer, j.own)
        group = j.group
        hide(j.own)
        show(officer)
        kit.body = { own = j.own, officer = officer }
        job, kit.changing = nil, false
        next_follow, other = FOLLOW_S, 0
        Log.info("body: playing as " .. j.model)
        say("body.on")
    elseif j.waited > SWAP_S then
        give_up("the change did not settle")
    end
end

-- Back to their own character, at once: also used when the mod goes away and no further tick comes.
local function back()
    local body = kit.body
    if body == nil then
        return
    end
    local own, officer = body.own, body.officer
    if not Native.exists(own) then
        Log.info("body: the own character is gone")
        kit.body = nil
        say("body.lost")
        return
    end
    local car = Native.vehicle(officer)
    show(own)
    same_place(own, officer)
    if not move_to(own) then
        Log.info("body: the game refused to change back, trying again")
        return
    end
    kit.body = nil
    Native.delete(officer) -- before anything else: the seat must be free
    if car ~= nil then
        Native.call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", own, car, -1)
    end
    local now = group_of(own)
    if group ~= nil and now ~= group then
        Native.call("PED::SET_PED_RELATIONSHIP_GROUP_HASH", "h,u32->", own, group)
        Log.info(string.format("body: group %08X back to %08X", now or 0, group))
    end
    group = nil
    Log.info("body: own character again")
end

local function wanted(): boolean
    return duty.on and Settings.get("officer_body")
end

function Body.start()
    Events.on("duty.changed", function(e: any)
        next_follow = 0 -- off duty: back at the next tick
        if e.on and Settings.get("officer_body") then
            begin()
        end
    end)
    Events.on("setting.changed", function(e: any)
        if e.id == "officer_body" and e.value and duty.on then
            begin()
        end
    end)
end

function Body.tick(dt: number)
    local me = State.now.player.ped
    if me == nil then
        return
    end
    local j, body = job, kit.body
    if j ~= nil then
        step(j, me, dt)
        return
    elseif body == nil then
        return
    elseif me ~= body.officer then
        -- a mission, a death or a character switch: the game has put the player somewhere else
        other += dt
        if other > OTHER_S then
            Log.info("body: the game changed the character itself")
            if Native.exists(body.own) then
                show(body.own)
            end
            Native.delete(body.officer)
            kit.body = nil
        end
        return
    end
    other = 0
    next_follow -= dt
    if not wanted() then
        if next_follow <= 0 then
            next_follow = 0.5 -- the next try, if this one is refused
            back()
        end
    elseif next_follow <= 0 then
        next_follow = FOLLOW_S
        local x, y, z = Native.position(me)
        if x ~= nil and y ~= nil and z ~= nil then
            Native.place(body.own, x, y, z - BELOW_M)
        end
    end
end

function Body.stop(reason: string)
    if reason == "removed" then
        back()
    end
end

return Body
