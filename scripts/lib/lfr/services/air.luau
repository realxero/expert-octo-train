--!strict
-- The police helicopter: comes from out of your sight, circles over whoever runs from you, or over you, and says when it sees
-- them. The order to fly, how high and how far behind, and when somebody counts as seen are from Florinida FR by ItsMK1
-- (GPL-3.0).
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Units = require("lfr/data/service_units")
local Maker = require("lfr/backup/maker")
local Driving = require("lfr/stop/driving")
local Native = require("lfr/world/native")

local Settings = require("lfr/core/settings")

local Air = {}

local FAR_M, UP_M = 260, 75 -- where it starts
local BEHIND_M, OVER_M = -22, 48
local AWAY_M, AWAY_UP_M = 700, 160
local ORDER_S, CHECK_S = 8, 0.5
local THERE_M, SEES_M, HIGHER_M = 85, 200, 8
local LOST_S = 2 -- a tree in between is not yet out of sight
local LATE_S = 60
local AWAY_S = 15

export type Air = {
    step: string, -- making, en_route, over, leaving, gone
    time: number,
    check: number,
    maker: Maker.Maker?,
    taken: Driving.Taken?,
    after: string?,
    order: number,
    sees: boolean,
    blind: number,
}

function Air.new(): Air
    local spec = Units.helicopter
    local maker = Maker.new({ id = "helicopter", name = "helicopter", model = spec.model }, spec.crew[1],
        { plain = { preset = spec.preset, parts = spec.parts }, where = "air" })
    return { step = "making", time = 0, check = 0, maker = maker, taken = nil, after = nil, order = 0, sees = false, blind = 0 }
end

local function go(a: Air, step: string)
    Log.info(string.format("services: helicopter %s after %.0f s", step, a.time))
    a.step, a.time = step, 0
end

local function follow(t: Driving.Taken, who: string, behind: number, up: number): boolean
    return (Native.call("TASK::TASK_HELI_CHASE", "h,h,v3->", t.driver, who, 0, behind, up))
end

-- From above you to a place in the distance, the engine running.
local function launch(t: Driving.Taken, me: string): boolean
    local x, y, z = Native.position(me)
    if x == nil or y == nil or z == nil then
        return false
    end
    local best = 0
    for i = 0, 7 do
        local a = i / 8 * 2 * math.pi
        local ok, seen = Native.call("CAMERA::IS_SPHERE_VISIBLE", "v3,f32->b", x - math.sin(a) * FAR_M, y + math.cos(a) * FAR_M, z + UP_M, 12)
        if ok and seen == false then
            best = a
            break
        end
    end
    Native.place(t.car, x - math.sin(best) * FAR_M, y + math.cos(best) * FAR_M, z + UP_M)
    Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", t.car, (best + math.pi) % (2 * math.pi))
    Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", t.car, true, true, false)
    Native.call("VEHICLE::SET_HELI_BLADES_FULL_SPEED", "h->", t.car)
    Native.freeze(t.car, false)
    return follow(t, me, BEHIND_M, OVER_M)
end

function Air.car(a: Air): string?
    return if a.taken ~= nil then a.taken.car else nil
end

-- Both belong to the game again, which flies it on.
function Air.drop(a: Air)
    local m, t = a.maker, a.taken
    if t ~= nil then
        Driving.give_back(t)
    elseif m ~= nil then
        Maker.cancel(m)
    end
    a.maker, a.taken = nil, nil
    if a.step ~= "gone" then
        go(a, "gone")
    end
end

function Air.leave(a: Air, me: string?)
    if a.step == "gone" or a.step == "leaving" then
        return
    elseif a.taken == nil or me == nil then
        Air.drop(a)
        return
    end
    follow(a.taken, me, -AWAY_M, AWAY_UP_M)
    go(a, "leaving")
end

local function sees(t: Driving.Taken, who: string): boolean
    local x, y, z = Native.position(t.car)
    local u, v, w = Native.position(who)
    if x == nil or y == nil or z == nil or u == nil or v == nil or w == nil
        or (x - u) ^ 2 + (y - v) ^ 2 + (z - w) ^ 2 > SEES_M ^ 2 or z - w < HIGHER_M then
        return false
    end
    local ok, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", t.car, Native.vehicle(who) or who, true, false)
    return ok and clear == true
end

-- "spawned", "arrived", "sighting", "lost_visual", "blocked", "crew_lost" or "gone".
function Air.tick(a: Air, me: string, dt: number): string?
    a.time += dt
    local m, t = a.maker, a.taken
    if a.step == "gone" then
        return nil
    elseif t == nil then
        if m == nil then
            return nil
        end
        local taken = Maker.tick(m, me, dt)
        if taken ~= nil then
            a.taken, a.maker = taken, nil
            if not launch(taken, me) then
                Log.info("services: helicopter does not take the order")
                Native.delete(taken.driver)
                Native.delete(taken.car)
                a.taken = nil
                go(a, "gone")
                return "blocked"
            end
            go(a, "en_route")
            return "spawned"
        elseif m.step == "failed" then
            go(a, "gone")
            return "blocked"
        end
        return nil
    end
    if Driving.lost(t) ~= nil then
        local left = a.step == "leaving"
        Air.drop(a)
        return if left then "gone" else "crew_lost"
    end
    if a.step == "leaving" then
        if a.time >= AWAY_S then
            Air.drop(a)
            return "gone"
        end
        return nil
    end
    a.check += dt
    if a.check < CHECK_S then
        return nil
    end
    dt, a.check = a.check, 0
    local who = State.now.stop.driver
    if State.now.stop.chase == nil or who == nil or not Native.exists(who) then
        who = nil
    end
    local seen = who ~= nil and sees(t, who)
    a.blind = if seen then 0 else a.blind + dt
    -- it stays over the one it sees, else over you
    local after = if who ~= nil and (seen or (a.sees and a.blind < LOST_S)) then who else me
    a.order -= dt
    if after ~= a.after or a.order <= 0 then
        a.after, a.order = after, ORDER_S
        follow(t, after, BEHIND_M, OVER_M)
    end
    if a.step == "en_route" then
        local x, y = Native.position(t.car)
        local u, v = Native.position(after)
        if x ~= nil and y ~= nil and u ~= nil and v ~= nil and (x - u) ^ 2 + (y - v) ^ 2 <= THERE_M ^ 2 then
            go(a, "over")
            return "arrived"
        elseif a.time >= LATE_S then
            return "blocked"
        end
        return nil
    end
    if seen and not a.sees then
        a.sees = true
        -- A brief glance only. The pilot keeps the flight task and both hands free.
        if who ~= nil and Settings.get("service_animation") then
            local ok = Native.call("TASK::TASK_LOOK_AT_ENTITY", "h,h,i32,b,i32->", t.driver, who, 1400, false, 2)
            Log.info("services: pilot look request " .. tostring(ok))
        end
        return "sighting"
    elseif a.sees and a.blind >= LOST_S then
        a.sees = false
        return if who ~= nil then "lost_visual" else nil
    end
    return nil
end

return Air
