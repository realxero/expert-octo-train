--!strict
-- LFR's own animation clips (data/own_clips, made in Blender): where somebody has to stand when one begins, and whether it looks
-- in the game as it was made. For that it measures where hands, head and hips are at a few calm moments, and writes it to the
-- log. When they are far from where Blender has them, the clip does not work here, and the caller does something else.
--
-- While a clip plays nobody may put that person anywhere: in the game on 2026-12-31 each clip broke off at that moment. Where
-- somebody walks is in the clip itself, seen from where they began.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Own = require("lfr/data/own_clips")

local OwnClip = {}

local FAR_M = 0.3 -- people of other sizes are off by less than 0.1
local LATE_S = 0.3 -- a moment that is over is not measured any more
local AGAIN_S = 0.1
local JOINTS = {
    { name = "right hand", bone = vise.joaat("SKEL_R_Hand") }, { name = "left hand", bone = vise.joaat("SKEL_L_Hand") },
    { name = "head", bone = vise.joaat("SKEL_Head") }, { name = "hips", bone = vise.joaat("SKEL_Pelvis") },
}

-- Where somebody began: their place and the way they looked.
export type Run = { name: string, ped: string, own: Own.Own, x: number, y: number, z: number, fx: number, fy: number, look: number, again: number?,
    dict: number, clip: number, sampled: number, observed: number?, adjust: number, played: number }

-- For data/scenes.
function OwnClip.clip(name: string): { dict: number, clip: number, from: number?, own: string? }
    return { dict = vise.joaat("lfr_" .. name), clip = vise.joaat(name), own = name }
end

-- As they begin to play it. nil: the game does not say where they are.
function OwnClip.begin(name: string, ped: string): Run?
    local x, y, z = Native.position(ped)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", ped)
    if x == nil or y == nil or z == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number" or fx * fx + fy * fy < 0.01 then
        return nil
    end
    local long = math.sqrt(fx * fx + fy * fy)
    local keys = OwnClip.clip(name)
    return { dict = keys.dict, clip = keys.clip, sampled = -1, adjust = 0, played = 0,
        name = name, ped = ped, own = Own[name], x = x, y = y, z = z, fx = fx / long, fy = fy / long, look = 1, again = nil }
end

-- A clip may begin to blend before a script can see it. The native returns
-- a float. Use it as a fraction only after seeing it advance at this clip's
-- expected rate. A refused, frozen or implausible sample cannot stall a scene.
function OwnClip.clock(r: Run, elapsed: number): number
    local since = elapsed - r.sampled
    if since >= 0.08 then
        local ok, value = Native.call("ENTITY::GET_ENTITY_ANIM_CURRENT_TIME", "h,u32,u32->f32", r.ped, r.dict, r.clip)
        local previous = r.observed
        r.sampled = elapsed
        if ok and type(value) == "number" and value >= 0 and value <= 1 then
            local current = value * r.own.seconds
            r.observed = current
            local rate = if previous ~= nil then (current - previous) / since else 0
            if rate > 0.45 and rate < 1.55 and math.abs(current - elapsed) <= 0.55 then
                r.adjust += math.clamp(current - elapsed - r.adjust, -0.06, 0.06)
            elseif rate == 0 then
                r.adjust *= 0.5
            end
        else
            r.observed = nil
            r.adjust = 0
        end
    end
    r.played = math.max(r.played, math.min(elapsed + r.adjust, r.own.seconds))
    return r.played
end

-- How far the worst joint is from its place, in metres. nil: nothing to measure. The log gets all of them.
local function measure(r: Run, look: { number }): number?
    local worst: number? = nil
    local told: { string } = {}
    for i, joint in JOINTS do
        local ok, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", r.ped, joint.bone)
        if ok and type(bone) == "number" and bone > 0 then
            local there, u, v, w = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", r.ped, bone)
            if there and type(u) == "number" and type(v) == "number" and type(w) == "number" then
                local dx, dy = u - r.x, v - r.y
                local off = vector.create(dx * r.fy - dy * r.fx - look[3 * i - 1], dx * r.fx + dy * r.fy - look[3 * i], w - r.z - look[3 * i + 1])
                worst = math.max(worst or 0, vector.magnitude(off))
                table.insert(told, string.format("%s %.0f %.0f %.0f", joint.name, off.x * 100, off.y * 100, off.z * 100))
            end
        end
    end
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", r.ped)
    local turned = if ok and type(fx) == "number" and type(fy) == "number" then math.deg(math.atan2(r.fx * fy - r.fy * fx, r.fx * fx + r.fy * fy)) else 0
    Log.info(string.format("stop: clip %s, second %.1f, turned %.0f, cm off to the right, ahead, up: %s", r.name, look[1], turned,
        if #told > 0 then table.concat(told, ", ") else "no joints found"))
    return worst
end

-- Every tick while it plays, time: since it began. False when somebody does not move as the clip should have them.
function OwnClip.tick(r: Run, time: number): boolean
    local look = r.own.looks[r.look]
    if look == nil or time < (r.again or look[1]) then
        return true
    end
    if time <= look[1] + LATE_S then
        local worst = measure(r, look)
        if worst ~= nil and worst > FAR_M then
            if r.again ~= nil then
                return false
            end
            r.again = time + AGAIN_S -- once more, before that is believed
            return true
        end
    end
    r.look, r.again = r.look + 1, nil
    return true
end

return OwnClip
