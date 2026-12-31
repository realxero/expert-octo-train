--!strict
-- Steers your right arm while a clip plays, so that what the hand holds gets to somebody's mouth, however tall they are and
-- however far apart you really stand. In the game on 2026-12-30 PED::SET_IK_TARGET moved the hand within half a second, but to
-- 14 cm next to the place it was given. So the place is corrected by how far the thing still is from the mouth, and then the
-- arm gets time to follow: corrected every tick it was still 0.21 m off after four seconds, most likely because it swung.
local Native = require("lfr/world/native")

local Steer = {}

local RIGHT_ARM, BLEND_MS = 4, 200
local HEAD, HAND = vise.joaat("SKEL_Head"), vise.joaat("SKEL_R_Hand")
local WAIT_S, SHARE = 0.7, 0.8 -- between two corrections, and how much of the distance each one takes
local CLOSE_M = 0.012 -- good enough
local BESIDE, AHEAD, ABOVE = -0.07, 0.04, 0.12 -- where the hand came out, seen by them from the place it was given
local MOST_M = 0.35 -- farther than this from where the clip has the hand, the arm would look torn out

-- tip: the end that goes to the mouth, seen by the thing. mouth: ahead of the middle of the head and below it.
export type Aim = { tip: { number }, ahead: number, down: number }
export type Arm = { from: { number }?, by: { number }, off: number?, wait: number, offs: { string } }

type Place = { x: number, y: number, z: number }

function Steer.new(): Arm
    return { from = nil, by = { 0, 0, 0 }, off = nil, wait = 0, offs = {} }
end

local function place(ok: boolean, x: any, y: any, z: any): Place?
    return if ok and type(x) == "number" and type(y) == "number" and type(z) == "number" then { x = x, y = y, z = z } else nil
end

local function bone_at(ped: string, name: number): Place?
    local ok, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", ped, name)
    if not ok or type(bone) ~= "number" or bone <= 0 then
        return nil
    end
    return place(Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", ped, bone))
end

-- Every tick while the hand should be there. Without the thing or the bones nothing happens and the clip goes on as it is.
function Steer.tick(arm: Arm, me: string, thing: string?, them: string, aim: Aim, dt: number)
    if thing == nil or not Native.exists(thing) then
        return
    end
    local head, hand = bone_at(them, HEAD), bone_at(me, HAND)
    local tip = place(Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", thing, aim.tip[1], aim.tip[2], aim.tip[3]))
    local facing = place(Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", them))
    if head == nil or hand == nil or tip == nil or facing == nil then
        return
    end
    local left = { head.x + facing.x * aim.ahead - tip.x, head.y + facing.y * aim.ahead - tip.y, head.z - aim.down - tip.z }
    local far = math.sqrt(left[1] ^ 2 + left[2] ^ 2 + left[3] ^ 2)
    arm.off = far
    local begins, by = arm.from == nil, arm.by
    local from: { number } = arm.from or { hand.x, hand.y, hand.z }
    arm.from = from
    arm.wait -= dt
    if begins then
        by[1] = left[1] - facing.y * BESIDE - facing.x * AHEAD
        by[2] = left[2] + facing.x * BESIDE - facing.y * AHEAD
        by[3] = left[3] - ABOVE
        arm.wait = WAIT_S
        table.insert(arm.offs, string.format("%.2f", far))
    elseif arm.wait <= 0 then
        arm.wait = WAIT_S
        table.insert(arm.offs, string.format("%.2f", far))
        if far > CLOSE_M then
            for i, v in left do
                by[i] += v * SHARE
            end
        end
    end
    local long = math.sqrt(by[1] ^ 2 + by[2] ^ 2 + by[3] ^ 2)
    if long > MOST_M then
        for i in by do
            by[i] *= MOST_M / long
        end
    end
    -- seen by them, as it was tried in the game
    local to = place(Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", them,
        from[1] + by[1], from[2] + by[2], from[3] + by[3]))
    if to ~= nil then
        Native.call("PED::SET_IK_TARGET", "h,i32,h,i32,v3,i32,i32,i32->", me, RIGHT_ARM, them, -1, to.x, to.y, to.z, 0, BLEND_MS, BLEND_MS)
    end
end

return Steer
