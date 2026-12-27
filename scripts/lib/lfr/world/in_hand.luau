--!strict
-- A small thing in somebody's right hand, for a while. When the game does not make it, the hand stays empty.
-- That things sit right at this bone without an offset is from Florinida FR by ItsMK1.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local InHand = {}

local WAIT_S = 3
local FOUND_M = 0.15
local HANDLE, HAND = 0x81D2D8BE, vise.joaat("SKEL_R_Hand") -- PH_R_Hand, made for holding things

-- made: this one is ours. seen: those of the same kind that were there before. spot: where it was made.
export type Thing = { model: string, ped: string, time: number, asked: boolean, spot: { x: number, y: number, z: number }?,
    grip: { number }, seen: { [string]: boolean }, made: string?, over: boolean }

-- grip: x, y, z and the turns around them, seen by the hand. nil: right at the bone.
function InHand.new(model: string, ped: string, grip: { number }?): Thing
    Native.call("STREAMING::REQUEST_MODEL", "u64->", model)
    return { model = model, ped = ped, time = 0, asked = false, spot = nil, grip = grip or { 0, 0, 0, 0, 0, 0 }, seen = {}, made = nil, over = false }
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

local function put(t: Thing, h: string)
    t.made = h
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", h, true, true)
    Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", h, false, false, false)
    local g = t.grip
    for _, name in { HANDLE, HAND } do
        local ok, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", t.ped, name)
        if ok and type(bone) == "number" and bone > 0 then
            Native.call("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", h, t.ped, bone, g[1], g[2], g[3], g[4], g[5], g[6],
                false, false, false, false, 2)
            return
        end
    end
    Log.once("in_hand.bone", "stop: no hand to put a thing in")
    Native.delete(h)
end

-- Every tick while it is wanted.
function InHand.tick(t: Thing, dt: number)
    if t.over then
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
                t.seen[there] = true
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
        Native.delete(t.made)
        t.made = nil
    end
end

return InHand
