--!strict
-- The police helicopter: comes from out of your sight, circles over whoever runs from you, or over you, and says when it sees
-- them. The order to fly, how high and how far behind, and when somebody counts as seen are from Florinida FR by ItsMK1
-- (GPL-3.0).
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Ground = require("lfr/calls/ground")
local Units = require("lfr/data/service_units")
local Maker = require("lfr/backup/maker")
local Driving = require("lfr/stop/driving")
local Native = require("lfr/world/native")

local Settings = require("lfr/core/settings")

local Air = {}

local FAR_M, UP_M, RECOVER_M = 145, 75, 105
local BEHIND_M, OVER_M = -22, 48
local AWAY_M, AWAY_UP_M = 700, 160
local ORDER_S, CHECK_S = 5, 0.5
local THERE_M, SEES_M, HIGHER_M = 85, 200, 8
local LOST_S = 2 -- a tree in between is not yet out of sight
local STALLED_S, LATE_S = 8, 22
local VERIFY_S = 1.5
local AWAY_S = 15

type Spot = { x: number, y: number, z: number, heading: number }

export type Air = {
    step: string, -- making, launch, en_route, over, leaving, gone
    time: number,
    check: number,
    maker: Maker.Maker?,
    taken: Driving.Taken?,
    after: string?,
    order: number,
    sees: boolean,
    blind: number,
    at: Spot?, positioned: boolean, miss: number, order_failures: number,
    best: number, stalled: number, recovered: boolean, moved: boolean,
}

function Air.new(): Air
    local spec = Units.helicopter
    local maker = Maker.new({ id = "helicopter", name = "helicopter", model = spec.model }, spec.crew[1],
        { plain = { preset = spec.preset, parts = spec.parts }, where = "air" })
    return { step = "making", time = 0, check = 0, maker = maker, taken = nil, after = nil, order = 0, sees = false, blind = 0,
        positioned = false, miss = 0, order_failures = 0, best = math.huge, stalled = 0, recovered = false, moved = false }
end

local function go(a: Air, step: string)
    Log.info(string.format("services: helicopter %s after %.0f s", step, a.time))
    a.step, a.time = step, 0
end

local function follow(t: Driving.Taken, who: string, behind: number, up: number): boolean
    return (Native.call("TASK::TASK_HELI_CHASE", "h,h,v3->", t.driver, who, 0, behind, up))
end

local function hidden(x: number, y: number, z: number): boolean
    local ok, seen = Native.call("CAMERA::IS_SPHERE_VISIBLE", "v3,f32->b", x, y, z, 12)
    return ok and seen == false
end

-- A placement request is asynchronous. Verify the pilot and position before
-- starting the rotors or reporting the aircraft to dispatch.
local function launch(a: Air, t: Driving.Taken, target: string, distance: number): boolean
    local x, y, z = Native.position(target)
    if x == nil or y == nil or z == nil then return false end
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", Native.vehicle(target) or target)
    local heading = if ok and type(fx) == "number" and type(fy) == "number" then math.atan2(-fx, fy) else 0
    for _, n in { 0, 1, -1, 2, -2, 3, -3, 4 } do
        local angle = heading + n * math.pi / 4
        local px, py, pz = x - math.sin(angle) * distance, y + math.cos(angle) * distance, z + UP_M
        if hidden(px, py, pz) and Ground.vacant(px, py, pz, 10, t.car) then
            a.at = { x = px, y = py, z = pz, heading = (angle + math.pi) % (2 * math.pi) }
            a.positioned = false
            -- Keep an existing flight task from carrying it past the readback point.
            Native.freeze(t.car, true)
            Native.place(t.car, px, py, pz)
            return true
        end
    end
    return false
end

local function powered(t: Driving.Taken)
    Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", t.car, true, true, false)
    Native.call("VEHICLE::SET_HELI_BLADES_FULL_SPEED", "h->", t.car)
    Native.freeze(t.car, false)
end

local function start(a: Air, t: Driving.Taken, me: string): string?
    local spot = a.at
    if a.time >= 4 then
        Log.info("services: helicopter placement not confirmed")
        return "blocked"
    end
    if spot == nil then
        launch(a, t, me, FAR_M)
        return nil
    end
    if not a.positioned then
        local x, y, z = Native.position(t.car)
        if x == nil or y == nil or z == nil or (x-spot.x)^2 + (y-spot.y)^2 + (z-spot.z)^2 > 10^2 then return nil end
        Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", t.car, spot.heading)
        a.positioned = true
    end
    powered(t)
    if not follow(t, me, BEHIND_M, OVER_M) then
        a.order_failures += 1
        Log.info("services: helicopter launch order refused")
        return if a.order_failures >= 3 then "blocked" else nil
    end
    a.order, a.after, a.order_failures = ORDER_S, me, 0
    local retry = a.recovered
    go(a, "en_route")
    return if retry then nil else "spawned"
end

function Air.car(a: Air): string?
    return if a.taken ~= nil and a.step ~= "launch" then a.taken.car else nil
end

-- Both belong to the game again, which flies it on.
function Air.drop(a: Air)
    local m, t = a.maker, a.taken
    if t ~= nil then
        if a.step == "launch" and not a.recovered and not a.positioned and Driving.lost(t) == nil then
            -- Only the original staged pair, never a replacement or an active aircraft.
            Native.delete(t.driver)
            Native.delete(t.car)
        else
            if a.step == "launch" and not t.left and Native.model(t.car) == t.car_model then Native.freeze(t.car, false) end
            Driving.give_back(t)
        end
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
    elseif a.taken == nil or me == nil or a.step == "launch" or Driving.lost(a.taken) ~= nil then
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
            go(a, "launch")
            a.check = CHECK_S
        elseif m.step == "failed" then
            go(a, "gone")
            return "blocked"
        end
        return nil
    end
    local lost = Driving.lost(t)
    local seat = if lost == "gone" then "unknown" else Native.seat_state(t.car, t.driver, -1)
    if lost ~= nil or seat ~= "seated" then
        a.miss += dt
        if lost ~= "dead" and seat ~= "changed" and a.miss < VERIFY_S then return nil end
        local left = a.step == "leaving"
        Air.drop(a)
        return if left then "gone" else "crew_lost"
    end
    a.miss = 0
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
    if a.step == "launch" then return start(a, t, me) end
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
        if after ~= a.after then a.best = math.huge end
        if follow(t, after, BEHIND_M, OVER_M) then
            a.after, a.order, a.order_failures = after, ORDER_S, 0
        else
            a.order_failures += 1
            a.order = 0.75
            if a.order_failures == 1 then Log.info("services: helicopter follow order refused") end
        end
    end
    if a.step == "en_route" then
        local x, y, z = Native.position(t.car)
        local u, v, w = Native.position(after)
        if x ~= nil and y ~= nil and z ~= nil and u ~= nil and v ~= nil and w ~= nil then
            local gap = math.sqrt((x-u)^2 + (y-v)^2)
            local from = a.at
            if from ~= nil and (x-from.x)^2 + (y-from.y)^2 >= 5^2 then a.moved = true end
            if a.moved and gap <= THERE_M and z - w >= HIGHER_M and z - w <= UP_M + 40 then
                go(a, "over")
                return "arrived"
            end
            if gap < a.best - 3 then
                a.best, a.stalled = gap, 0
            else
                a.stalled += dt
            end
            if a.stalled >= STALLED_S and not a.recovered and hidden(x, y, z) and launch(a, t, after, RECOVER_M) then
                a.recovered, a.moved, a.stalled, a.best = true, false, 0, math.huge
                a.order_failures = 0
                Log.info(string.format("services: helicopter retry off camera at %.0fm after %.1fs", gap, a.time))
                go(a, "launch")
                return nil
            end
        end
        if a.time >= LATE_S or a.order_failures >= 3 then return "blocked" end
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
