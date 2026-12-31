--!strict
-- A small thing in somebody's right hand, or between two fingers of the left one, for a while. When the game does not make it, the hand stays empty.
-- That things sit right at this bone without an offset is from Florinida FR by ItsMK1.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local InHand = {}

local WAIT_S = 3
local FOUND_M = 0.15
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
    grip: { number }, tips: { number }?, left: boolean, seen: { [string]: boolean }, made: string?, over: boolean }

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

local function closest(t: Thing): string?
    local s = t.spot
    if s == nil then
        return nil
    end
    for _, mission in { true, false } do
        local ok, h = Native.call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", s.x, s.y, s.z, FOUND_M, t.model, 0, mission)
        if ok and type(h) == "string" and vise.native.handle_valid(h) and Native.exists(h) and Native.model(h) == t.model then
            return h
        end
    end
    return nil
end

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
    t.made = h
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
    Native.delete(h)
    t.made = nil
end

-- Measure before changing an LFR scene object. A failed pose or an unreadable
-- hand must leave the exhibit where it was. The caller restores a lifted item.
function InHand.show(ped: string, h: string, reach: number): (boolean, number?)
    local bone = bone_of(ped, HANDLE) or bone_of(ped, HAND)
    if bone == nil then return false, nil end
    local a, b, c = Native.position(h)
    if a == nil or b == nil or c == nil then return false, nil end
    local ok, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", ped, bone)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return false, nil end
    local gap = math.sqrt((x - a)^2 + (y - b)^2 + (z - c)^2)
    if not (gap < math.huge) then return false, nil end
    if gap > reach then return false, gap end
    if not Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", h, false, false, false) then return false, gap end
    local attached = Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", h, ped, bone,
        0, 0, 0.02, 0, 0, 0, false, false, false, false, 2)
    if not attached then Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", h, true, true, false) end
    return attached, gap
end

-- A search exhibit moves from the seat or cargo floor to the officer's hand.
-- It is one inert object throughout. Never give the officer a weapon or a pickup.
function InHand.lift(t: Thing): boolean
    local h = t.made
    if t.mount == nil or h == nil or not Native.exists(h) or Native.model(h) ~= t.model then return false end
    if bone_of(t.ped, HANDLE) == nil and bone_of(t.ped, HAND) == nil then return false end
    t.mount = nil
    Native.call("ENTITY::DETACH_ENTITY", "h,b,b->", h, true, false)
    put(t, h)
    return t.made ~= nil
end

-- Every tick while it is wanted.
function InHand.tick(t: Thing, dt: number)
    if t.over then
        if t.made ~= nil and t.tips ~= nil and Native.exists(t.made) then
            pinch(t, t.made, t.tips)
        end
        return
    end
    t.time += dt
    if t.asked then
        local h = closest(t)
        if h ~= nil and not t.seen[h] then
            put(t, h)
            forget(t)
            return
        end
    else
        local ok, loaded = Native.call("STREAMING::HAS_MODEL_LOADED", "u64->b", t.model)
        local x, y, z = Native.position(t.ped)
        if ok and loaded == true and x ~= nil and y ~= nil and z ~= nil then
            t.spot = { x = x, y = y, z = z + 1.2 } -- over the head, for a tick
            local there = closest(t)
            if there ~= nil then
                -- Two actors may start at the same spot. A second object
                -- here could never be distinguished from the first one.
                t.seen[there] = true
                forget(t)
                return
            end
            local made, taken = Native.call("VISE::_CREATE_OBJECT", "u64,v3,b->i32", t.model, x, y, z + 1.2, false)
            t.asked = made and taken == 1
        end
    end
    if t.time >= WAIT_S then
        Log.info("stop: nothing in the hand, the game does not make " .. t.model)
        forget(t)
    end
end

-- Which way its own up points now: 1 is up, -1 is down. nil: not there yet.
function InHand.up(t: Thing): number?
    local h = t.made
    if h == nil or not Native.exists(h) then
        return nil
    end
    local ok, _, _, z = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", h, 0, 0, 1)
    local _, _, w = Native.position(h)
    return if ok and type(z) == "number" and w ~= nil then z - w else nil
end

-- The other way up in the right hand: the game took the turns in another order than thought.
function InHand.turn_over(t: Thing)
    local h, g = t.made, t.grip
    if h ~= nil and Native.exists(h) then
        t.grip = { g[1], g[2], g[3], -g[4], g[5], g[6] }
        put(t, h)
    end
end

-- More than once is fine. One the game makes after this is looked for once more here.
function InHand.stop(t: Thing)
    if t.asked and t.made == nil then
        local h = closest(t)
        if h ~= nil and not t.seen[h] then
            t.made = h
        end
    end
    forget(t)
    if t.made ~= nil then
        if Native.exists(t.made) and Native.model(t.made) == t.model then
            Native.delete(t.made)
        end
        t.made = nil
    end
end

return InHand
