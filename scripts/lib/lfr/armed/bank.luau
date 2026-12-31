--!strict
-- Only an accepted bank detail, before the cast can fire. This is distinct
-- from protecting the player against police dispatch throughout a shift.
-- Names from the VISE v1.2.2 / Kerosene ped catalog (MIT, see NOTICE).
-- Per-ped LAW flags 22, 24 and 27 and handle ABI from VISE and ragetools' vi-natives.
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
local PERIOD, AFTER_SHOT = 0.25, 3.5
type Guard = {
    model: string, original: number?, assigned: number?, blocked: boolean, redirects: number,
    again: number, awaiting: boolean, logged: boolean,
}
export type Scene = {
    officer: string?, model: string?, protected: boolean, quiet: boolean, reactions: boolean,
    check: number, refresh: number, retry: number, recent: number, fired: boolean,
    subject: string?, subject_model: string?, guards: { [string]: Guard },
}
export type After = { scene: Scene, x: number, y: number }

function Bank.new(): Scene
    return { protected = false, quiet = false, reactions = false, check = 0, refresh = 0, retry = 0,
        recent = 0, fired = false, guards = {} }
end

local function group(ped: string): number?
    local ok, v = Native.call("PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", ped)
    return if ok and type(v) == "number" and v > 0 then v else nil
end

-- A refused existence query also reads as false. Confirm before dropping
-- ownership so the officer's group cannot become the next scan's baseline.
local function present(ped: string): boolean
    if Native.exists(ped) then return true end
    return Native.exists(ped)
end

-- Teardown has no later tick. A single empty model read need not strand
-- an assignment. A positive mismatch always belongs to somebody else.
local function original(ped: string, expected: string?): boolean
    if expected == nil or not present(ped) then return false end
    local model = Native.model(ped)
    if model == nil and Native.exists(ped) then model = Native.model(ped) end
    return model == expected
end

local function release(ped: string, g: Guard)
    if not original(ped, g.model) then return end
    local current = group(ped)
    if current == nil and g.assigned ~= nil then current = group(ped) end
    if g.assigned ~= nil and g.original ~= nil and current == g.assigned then
        Native.call("PED::SET_PED_RELATIONSHIP_GROUP_HASH", "h,u32->", ped, g.original)
    end
    if g.blocked then Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", ped, false) end
end

local function close(ped: string, x: number, y: number, z: number, radius: number): boolean
    local a, b, c = Native.position(ped)
    return a ~= nil and b ~= nil and c ~= nil and (a-x)^2 + (b-y)^2 <= radius^2 and math.abs(c-z) < 10
end

local function restore_subject(s: Scene)
    local h = s.subject
    if h ~= nil and original(h, s.subject_model) then
        Native.call("LAW::_SUPPRESS_WITNESS_REPORTS_FOR_PED", "h,b->", h, false)
    end
    s.subject, s.subject_model, s.retry = nil, nil, 0
end

-- Only the LFR suspect. Cover can put them outside the guard radius
-- while still inside the 38 m shot gate. Keep a hard scene boundary.
local function reports(s: Scene, ped: string?, expected: string?, x: number, y: number, a: number, b: number,
    z: number, refresh: boolean): string?
    if ped ~= s.subject or expected ~= s.subject_model then
        if s.subject ~= nil then restore_subject(s) end
    end
    if ped == nil or expected == nil or ped == s.officer or not Native.exists(ped) then
        if s.subject ~= nil then restore_subject(s) end
        return nil
    end
    local model = Native.model(ped)
    if model == nil then return nil end
    if model ~= expected or Native.is_dead(ped) or not (close(ped, x, y, z, 36)
        or (close(ped, x, y, z, 60) and close(ped, a, b, z, 42))) then
        if s.subject ~= nil then restore_subject(s) end
        return nil
    end
    if (s.subject ~= nil and not refresh) or s.retry > 0 then return ped end
    if Native.call("LAW::_SUPPRESS_WITNESS_REPORTS_FOR_PED", "h,b->", ped, true) then
        if s.subject == nil then Log.info("armed: bank suspect report suppression requested") end
        s.subject, s.subject_model = ped, expected
    else
        s.retry = PERIOD
        Log.once("bank.report", "armed: bank suspect report suppression refused")
    end
    return ped
end

-- Diagnostic only. A witness can be active for another reason, and
-- neither a successful setter nor this probe proves what was heard.
local function witnesses(me: string, when: string)
    local ok, value = Native.call("LAW::ARE_WITNESSES_ACTIVE", "h->b", me)
    Log.info("armed: bank witnesses " .. when .. " " .. (if ok and type(value) == "boolean" then tostring(value) else "unread"))
end

local function shooting(ped: string): boolean
    local ok, shot = Native.call("PED::IS_PED_SHOOTING", "h->b", ped)
    return ok and shot == true
end

function Bank.stop(s: Scene)
    local me = s.officer
    restore_subject(s)
    if me ~= nil and original(me, s.model) then
        if s.fired then witnesses(me, "ending") end
        if s.protected then Native.call("LAW::_SET_ALL_PEDS_IGNORE_PED_CRIMES", "h,b->", me, false) end
        if s.quiet then Native.call("LAW::_SUPPRESS_WITNESS_REPORTS_FOR_PED", "h,b->", me, false) end
        if s.reactions then Native.call("LAW::_SUPPRESS_LAW_REACTIONS_TO_PED", "h,b->", me, false) end
    end
    for ped, g in s.guards do release(ped, g) end
    table.clear(s.guards)
    if me ~= nil then Log.info("armed: bank perimeter cleared") end
    s.officer, s.model, s.protected, s.quiet, s.reactions = nil, nil, false, false, false
    s.check, s.refresh, s.retry, s.recent, s.fired = 0, 0, 0, 0, false
end

-- The game can undo blocking. Reapply only while still on the original
-- assignment. Never replace a new job, edit a whole group or create cops.
local function protect(me: string, ped: string, g: Guard, current: number?)
    if g.original == nil then g.original = current end
    local ours = group(me)
    if current ~= nil and current == g.original and ours ~= nil and current ~= ours
        and current ~= COP and current ~= LAW and ours ~= COP and ours ~= LAW then
        if Native.call("PED::SET_PED_RELATIONSHIP_GROUP_HASH", "h,u32->", ped, ours) then g.assigned = ours end
    end
    local ok, blocked = Native.call("PED::_GET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h->b", ped)
    if ok and blocked == false then
        if Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", ped, true) then g.blocked = true end
    end
    if not g.logged then
        g.logged = true
        Log.info(string.format("armed: bank security %s group=%s assigned=%s blocked=%s", g.model, tostring(g.original),
            tostring(g.assigned ~= nil and group(ped) == g.assigned), tostring(g.blocked)))
    end
end

local function attacking(me: string, ped: string): boolean?
    local ok, target = Native.call("PED::GET_CURRENT_TARGET_FOR_PED", "h->h", ped)
    if ok and type(target) == "string" and vise.native.handle_valid(target) then return target == me end
    local aimed, at_me = Native.call("PED::_IS_PED_TARGETTING_ENTITY", "h,h,b->b", ped, me, false)
    if aimed and at_me == true then return true end
    local known, hostile = Native.call("PED::IS_PED_IN_COMBAT", "h,h->b", ped, me)
    if known and hostile == true then return true end
    return if known and hostile == false and aimed and at_me == false then false else nil
end

local function cover(me: string, ped: string, g: Guard, dt: number)
    g.again -= dt
    local threat = attacking(me, ped)
    if threat == nil then return end
    if not threat then
        if g.awaiting and g.redirects == 1 then Log.info("armed: bank guard no longer targets officer") end
        g.again, g.awaiting = 0, false
        return
    end
    if g.again > 0 then return end
    local sent = Native.call("TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b->", ped, false, false)
    if g.awaiting and sent then
        -- Only after a second hostile readback. Never redirect gunfire.
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, 900)
    end
    g.redirects += 1
    g.again, g.awaiting = 0.12, true
    if g.redirects <= 2 or g.redirects % 25 == 0 then
        Log.info(string.format("armed: bank guard targeting officer, clear=%s count=%d", tostring(sent), g.redirects))
    end
end

local function guards(s: Scene, me: string, x: number, y: number, z: number, dt: number, subject: string?, witness: string?, scan: boolean)
    s.check -= dt
    local refresh = s.check <= 0
    if refresh then s.check = PERIOD end
    if refresh and scan then
        for _, ped in Nearby.people(me) do
            if ped == me or ped == subject or ped == witness or s.guards[ped] ~= nil then continue end
            local id = Native.model(ped)
            if id ~= nil and models[id] and close(ped, x, y, z, 36) and not Native.is_dead(ped) and Native.vehicle(ped) == nil then
                s.guards[ped] = { model = id, blocked = false, redirects = 0, again = 0, awaiting = false, logged = false }
            end
        end
    end
    for ped, g in s.guards do
        if not present(ped) then
            s.guards[ped] = nil
            continue
        end
        local model = Native.model(ped)
        if model == nil then continue end -- retain the original group through a missed read
        if model ~= g.model then
            s.guards[ped] = nil
        elseif ped == subject or ped == witness or Native.is_dead(ped) or not close(ped, x, y, z, 36) or Native.vehicle(ped) ~= nil then
            release(ped, g)
            s.guards[ped] = nil
        else
            -- Do not clear tasks or reassign someone another job took over.
            -- Retain the record so a rescan cannot adopt that job as ours.
            local current = group(ped)
            if g.original ~= nil and current ~= g.original and current ~= g.assigned then continue end
            if refresh or not g.logged then protect(me, ped, g, current) end
            cover(me, ped, g, dt)
        end
    end
end

function Bank.tick(s: Scene, me: string, x: number, y: number, subject: string?, witness: string?, dt: number, expected: string?)
    if not Native.exists(me) or Native.is_dead(me) then
        Bank.stop(s)
        return
    end
    local model = Native.model(me)
    if model == nil then return end
    if s.officer ~= nil and (me ~= s.officer or model ~= s.model) then Bank.stop(s) end
    local a, b, z = Native.position(me)
    if a == nil or b == nil or z == nil or (a-x)^2 + (b-y)^2 > (if s.officer == nil then 52^2 else 60^2) then
        if s.officer ~= nil then Bank.stop(s) end
        return
    end
    s.refresh -= dt
    s.retry -= dt
    local refresh = s.refresh <= 0
    if refresh then
        local ok = Native.call("LAW::_SET_ALL_PEDS_IGNORE_PED_CRIMES", "h,b->", me, true)
        local reactions = Native.call("LAW::_SUPPRESS_LAW_REACTIONS_TO_PED", "h,b->", me, true)
        local quiet = Native.call("LAW::_SUPPRESS_WITNESS_REPORTS_FOR_PED", "h,b->", me, true)
        if s.officer == nil then
            Log.info(string.format("armed: bank perimeter, officer ignore=%s reactions=%s reports=%s",
                tostring(ok), tostring(reactions), tostring(quiet)))
        end
        s.officer, s.model, s.protected, s.quiet, s.refresh = me, model, s.protected or ok, s.quiet or quiet, 1
        s.reactions = s.reactions or reactions
    end
    if subject == witness then subject = nil end
    local robber = reports(s, subject, expected, x, y, a, b, z, refresh)
    s.recent = math.max(0, s.recent - dt)
    if shooting(me) or (robber ~= nil and shooting(robber)) then
        if not s.fired then witnesses(me, "first_shot") end
        -- A guard can stream in on the tick that also ends the call.
        -- Refresh the nearby list once at the start of a burst.
        if s.recent <= 0 then s.check = 0 end
        s.recent, s.fired = AFTER_SHOT, true
    end
    guards(s, me, x, y, z, dt, subject, witness, true)
end

-- A lethal hit can close the call on the very tick that fired it.
-- Release the cast immediately. Only an observed shot can leave the
-- responding officer and existing guards under protection for a few ticks.
function Bank.handoff(s: Scene, x: number, y: number, outcome: string): After?
    if (outcome ~= "medical" and outcome ~= "lost") or s.officer == nil or s.recent <= 0 then return nil end
    restore_subject(s)
    return { scene = s, x = x, y = y }
end

function Bank.finish(a: After, me: string?, dt: number): boolean
    local s = a.scene
    s.recent -= dt
    if me ~= nil and me == s.officer and s.recent > 0 and original(me, s.model) and not Native.is_dead(me) then
        local x, y, z = Native.position(me)
        if x ~= nil and y ~= nil and z ~= nil and (x-a.x)^2 + (y-a.y)^2 <= 60^2 then
            guards(s, me, a.x, a.y, z, dt, nil, nil, false)
            return true
        end
    end
    Bank.stop(s)
    return false
end

return Bank
