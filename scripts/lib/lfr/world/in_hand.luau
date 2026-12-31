--!strict
-- A small thing in somebody's right hand, or between two fingers of the left one, for a while. When the game does not make it, the hand stays empty.
-- That things sit right at this bone without an offset is from Florinida FR by ItsMK1.
local Types = require("lfr/core/types")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local InHand = {}

local WAIT_S = 3
local FOUND_M = 0.15
local LATE_S, POLL_S, MAX_REQUESTS = 1, 0.06, 12
local HANDLE, HAND = 0x81D2D8BE, vise.joaat("SKEL_R_Hand") -- PH_R_Hand, made for holding things
-- The ends of the thumb and the first finger, as the older games call them. Not known to be there in this one: without them
-- the thing goes into the left hand.
local TIPS = { vise.joaat("SKEL_L_Finger02"), vise.joaat("SKEL_L_Finger12") }
local LEFT_HANDLE, LEFT_HAND = vise.joaat("PH_L_Hand"), vise.joaat("SKEL_L_Hand")
local UP_M = 0.04 -- held below its middle
local UPRIGHT = -math.pi / 2 -- around y: things here are long on their x

-- made: this one is ours. seen: those of the same kind that were there before. spot: where it was made.
export type Thing = { model: string, ped: string, time: number, asked: boolean, spot: { x: number, y: number, z: number }?,
    mount: { car: string, x: number, y: number, z: number }?,
    grip: { number }, tips: { number }?, left: boolean, seen: { [string]: boolean }, made: string?, over: boolean,
    remaining: number? } -- readback deadline, replaced by a shorter one on cancellation

local function bone_of(ped: string, name: number): number?
    local ok, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", ped, name)
    return if ok and type(bone) == "number" and bone > 0 then bone else nil
end

-- grip: x, y, z and the turns around them, seen by the hand. nil: right at the bone.
-- fingers: upright between two fingers of the left hand instead.
function InHand.new(model: string, ped: string, grip: { number }?, fingers: boolean?): Thing
    local tips: { number }? = nil
    if fingers then
        local thumb, first = bone_of(ped, TIPS[1]), bone_of(ped, TIPS[2])
        if thumb ~= nil and first ~= nil then
            tips = { thumb, first }
        else
            Log.once("in_hand.tips", "stop: no fingertips found, the thing goes into the left hand")
        end
    end
    Native.call("STREAMING::REQUEST_MODEL", "u64->", model)
    return { model = model, ped = ped, time = 0, asked = false, spot = nil, grip = grip or { 0, 0, 0, 0, 0, 0 },
        tips = tips, left = fingers == true, seen = {}, made = nil, over = false }
end

local function forget(t: Thing)
    if not t.over then
        t.over = true
        Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", t.model)
    end
end

-- A creation request has no result handle. Keep its small search sphere
-- exclusive until we claim the object or its cancellation window closes.
local requests: { Thing } = {}
local live: { [string]: Thing } = {}
local poll = 0

local function reserved(t: Thing): boolean
    local a = t.spot
    if a == nil or #requests >= MAX_REQUESTS then return true end
    for _, r in requests do
        local b = r.spot
        if b ~= nil and r.model == t.model and (a.x - b.x)^2 + (a.y - b.y)^2 + (a.z - b.z)^2 <= (2 * FOUND_M)^2 then
            return true
        end
    end
    return false
end

local function unreserve(t: Thing)
    local i = table.find(requests, t)
    if i ~= nil then table.remove(requests, i) end
    t.asked, t.remaining = false, nil
end

local function closest(t: Thing): (string?, boolean)
    local s = t.spot
    if s == nil then return nil, false end
    local clear = true
    for _, mission in { true, false } do
        local ok, h = Native.call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", s.x, s.y, s.z, FOUND_M, t.model, 0, mission)
        if not ok then
            clear = false
        elseif type(h) == "string" and vise.native.handle_valid(h) then
            if Native.exists(h) and Native.model(h) == t.model then return h, true end
            -- Do not claim this handle if it changes identity later.
            t.seen[h], clear = true, false
        end
    end
    return nil, clear
end

local function owned(t: Thing): string?
    local h = t.made
    if h == nil or live[h] ~= t then return nil end
    if Native.exists(h) and Native.model(h) == t.model then
        local _, parent = Native.call("ENTITY::GET_ENTITY_ATTACHED_TO", "h->h", h)
        local owner = if t.mount ~= nil then t.mount.car else t.ped
        if type(parent) ~= "string" or not vise.native.handle_valid(parent) or parent == owner then return h end
    end
    live[h], t.made = nil, nil
    return nil
end

-- A delayed result must still be a loose object inside the original sphere.
-- Re-read its identity at pickup. Never cache a candidate across probes.
-- VISE 1.2.2 entity and streaming notes (MIT), build 1.0.2.1.
local function retire(t: Thing): boolean
    local s = t.spot
    if s == nil then return true end
    local h = closest(t)
    if h == nil or t.seen[h] then return false end
    if live[h] ~= nil then
        t.seen[h] = true
        return false
    end
    local ok, object = Native.call("ENTITY::IS_ENTITY_AN_OBJECT", "h->b", h)
    local read, attached = Native.call("ENTITY::IS_ENTITY_ATTACHED", "h->b", h)
    if not ok or object ~= true or not read or attached ~= false then
        if object == false or attached == true then t.seen[h] = true end
        return false
    end
    local x, y, z = Native.position(h)
    if x == nil or y == nil or z == nil then return false end
    if not ((x - s.x)^2 + (y - s.y)^2 + (z - s.z)^2 <= FOUND_M^2) then
        t.seen[h] = true
        return false
    end
    if not Native.exists(h) or Native.model(h) ~= t.model then
        t.seen[h] = true
        return false
    end
    Native.delete(h)
    return true
end

-- A timeout can outlive the caller, e.g. a search switching to a fallback
-- exhibit. Repeated cancellation never extends the original deadline.
local function cancel(t: Thing)
    if t.asked then
        t.asked = false
        if retire(t) then unreserve(t) else t.remaining = LATE_S end
    end
    forget(t)
end

local function collect(dt: number)
    if #requests == 0 then return end
    poll -= dt
    local due = poll <= 0
    if due then poll = POLL_S end
    for i = #requests, 1, -1 do
        local t = requests[i]
        local left = t.remaining
        if left == nil then continue end
        t.remaining = left - dt
        if t.asked then
            -- An owner that failed before its next tick cannot reserve a
            -- creation point forever. Normal owners handle their own timeout.
            if left <= dt then cancel(t) end
        elseif left <= dt or (due and retire(t)) then
            t.remaining = nil
            table.remove(requests, i)
        end
    end
end

-- Registered before the prop owners, so their cleanup runs first. There
-- are no callbacks after unload. Never pass handles to the next script.
local function unload(reason: string)
    for _, t in requests do
        t.asked, t.remaining = false, nil
        if reason ~= "shutdown" then
            retire(t)
            forget(t)
        else
            t.over = true
        end
    end
    table.clear(requests)
    table.clear(live)
    poll = 0
end

InHand.cleanup = { name = "hand_props", tick = collect, stop = unload } :: Types.Module

local function attach(t: Thing, h: string, bone: number, x: number, y: number, z: number, a: number, b: number, c: number)
    Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", h, t.ped, bone, x, y, z, a, b, c,
        false, false, false, false, 2)
end

-- Between the fingertips, wherever they are now. It hangs on the body, so it stays upright while the hand turns.
local function pinch(t: Thing, h: string, tips: { number })
    local at: { number } = {}
    for _, bone in tips do
        local ok, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", t.ped, bone)
        if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
            return
        end
        local tip: { number } = { x, y, z }
        for i, v in tip do
            at[i] = (at[i] or 0) + v / #tips
        end
    end
    local ok, x, y, z = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", t.ped, at[1], at[2], at[3])
    if ok and type(x) == "number" and type(y) == "number" and type(z) == "number" then
        attach(t, h, -1, x, y, z + UP_M, 0, UPRIGHT, 0)
    end
end

local function put(t: Thing, h: string)
    t.made, live[h] = h, t
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", h, true, true)
    Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", h, false, false, false)
    local where = t.mount
    if where ~= nil then
        Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->",
            h, where.car, -1, where.x, where.y, where.z, 0, 0, 0, false, false, false, false, 2)
        return
    end
    if t.tips ~= nil then
        pinch(t, h, t.tips)
        return
    end
    -- the bones made for holding have the thing along their z
    local g = if t.left then { 0, 0, UP_M, 0, UPRIGHT, 0 } else t.grip
    local names: { number } = if t.left then { LEFT_HANDLE, LEFT_HAND } else { HANDLE, HAND }
    for _, name in names do
        local bone = bone_of(t.ped, name)
        if bone ~= nil then
            attach(t, h, bone, g[1], g[2], g[3], g[4], g[5], g[6])
            return
        end
    end
    Log.once("in_hand.bone", "stop: no hand to put a thing in")
    live[h], t.made = nil, nil
    Native.delete(h)
end

-- A missing bone or unreadable position cannot count as hand contact.
local function hand_near(ped: string, h: string, left: boolean): (number?, number?)
    local bone = if left then bone_of(ped, LEFT_HANDLE) or bone_of(ped, LEFT_HAND)
        else bone_of(ped, HANDLE) or bone_of(ped, HAND)
    if bone == nil then return nil, nil end
    local a, b, c = Native.position(h)
    if a == nil or b == nil or c == nil then return nil, nil end
    local ok, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", ped, bone)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return nil, nil end
    local gap = math.sqrt((x - a)^2 + (y - b)^2 + (z - c)^2)
    if not (gap < math.huge) then return nil, nil end
    return bone, gap
end

-- Retry a dropped service prop only while the same hand is still next to
-- it. No new object, no remote retrieval and no taking it from a new owner.
-- The caller waits for attachment readback before resuming any effects.
function InHand.regrip(t: Thing): boolean
    local h = t.made
    if h == nil or not t.over or live[h] ~= t or t.mount ~= nil or t.left or t.tips ~= nil
        or not Native.exists(h) or Native.model(h) ~= t.model or not Native.exists(t.ped) or Native.is_dead(t.ped) then
        return false
    end
    local read, busy = Native.call("ENTITY::IS_ENTITY_ATTACHED", "h->b", h)
    if not read or busy ~= false then return false end
    local bone, gap = hand_near(t.ped, h, false)
    if bone == nil or gap == nil or gap > 0.35 then return false end
    local g = t.grip
    return (Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->",
        h, t.ped, bone, g[1], g[2], g[3], g[4], g[5], g[6], false, false, false, false, 2))
end

-- Only lift an LFR scene object on contact. Its caller restores its place.
function InHand.show(ped: string, h: string, reach: number): (boolean, number?)
    local bone, gap = hand_near(ped, h, false)
    if bone == nil or gap == nil or gap > reach then return false, gap end
    if not Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", h, false, false, false) then return false, gap end
    local attached = Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", h, ped, bone,
        0, 0, 0.02, 0, 0, 0, false, false, false, false, 2)
    if not attached then Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", h, true, true, false) end
    return attached, gap
end

-- A search exhibit moves from the seat or cargo floor to the officer's hand.
-- It is one inert object throughout. Never give the officer a weapon or a pickup.
function InHand.lift(t: Thing, left: boolean, reach: number): (boolean, number?)
    local h, mount = owned(t), t.mount
    if mount == nil or h == nil then return false, nil end
    local bone, gap = hand_near(t.ped, h, left)
    if bone == nil or gap == nil or gap > reach then return false, gap end
    local ok, on = Native.call("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", h, mount.car)
    if not ok or on ~= true or not Native.call("ENTITY::DETACH_ENTITY", "h,b,b->", h, true, false) then
        return false, gap
    end
    if not Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", h, t.ped, bone,
        0, 0, 0.02, 0, 0, 0, false, false, false, false, 2) then
        put(t, h) -- still ours, restore the vehicle mount
        return false, gap
    end
    t.mount, t.left = nil, left
    return true, gap
end

-- Every tick while it is wanted.
function InHand.tick(t: Thing, dt: number)
    if t.over then
        if t.tips ~= nil then
            local h = owned(t)
            if h ~= nil then pinch(t, h, t.tips) end
        end
        return
    end
    t.time += dt
    if t.asked then
        local h = closest(t)
        if h ~= nil and not t.seen[h] then
            local _, attached = Native.call("ENTITY::IS_ENTITY_ATTACHED", "h->b", h)
            if live[h] ~= nil or attached == true then
                t.seen[h] = true
            else
                unreserve(t)
                put(t, h)
                forget(t)
                return
            end
        end
    else
        local ok, loaded = Native.call("STREAMING::HAS_MODEL_LOADED", "u64->b", t.model)
        local x, y, z = Native.position(t.ped)
        if ok and loaded == true and x ~= nil and y ~= nil and z ~= nil then
            t.spot = { x = x, y = y, z = z + 1.2 } -- over the head, for a tick
            if not reserved(t) then
                local there, clear = closest(t)
                if there ~= nil then
                    if live[there] == nil then
                        t.seen[there] = true
                        forget(t)
                        return
                    end
                elseif clear then
                    local made, taken = Native.call("VISE::_CREATE_OBJECT", "u64,v3,b->i32", t.model, x, y, z + 1.2, false)
                    if made and taken == 1 then
                        t.asked, t.remaining = true, WAIT_S
                        table.insert(requests, t)
                    end
                end
            end
        end
    end
    if t.time >= WAIT_S then
        Log.info("stop: nothing in the hand, the game does not make " .. t.model)
        cancel(t)
    end
end

-- Which way its own up points now: 1 is up, -1 is down. nil: not there yet.
function InHand.up(t: Thing): number?
    local h = owned(t)
    if h == nil then
        return nil
    end
    local ok, _, _, z = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", h, 0, 0, 1)
    local _, _, w = Native.position(h)
    return if ok and type(z) == "number" and w ~= nil then z - w else nil
end

-- The other way up in the right hand: the game took the turns in another order than thought.
function InHand.turn_over(t: Thing)
    local h, g = owned(t), t.grip
    if h ~= nil then
        t.grip = { g[1], g[2], g[3], -g[4], g[5], g[6] }
        put(t, h)
    end
end

-- A second stop cannot adopt the next prop made at the same spot.
function InHand.stop(t: Thing)
    cancel(t)
    local h = owned(t)
    if h ~= nil then
        live[h], t.made = nil, nil
        Native.delete(h)
    end
end

return InHand
