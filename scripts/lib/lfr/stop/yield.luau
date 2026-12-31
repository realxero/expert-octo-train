--!strict
-- Traffic makes way for you. The game itself only stops the cars ahead of a siren, at once and in their lane (seen in game,
-- 2026-12-25). So with lights and siren on their drivers are asked sooner: slow down evenly, go to the right, stand there,
-- and drive on when you are past.
--
-- Each car taken here is a mission entity until it is handed back (see stop/driving), so there is one way out: `let`.
-- A traffic stop goes first: while one runs, nobody is taken here, and it may take over a car that makes way.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Siren = require("lfr/duty/siren")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Driving = require("lfr/stop/driving")
local Roadside = require("lfr/stop/roadside")
local Target = require("lfr/stop/target")

local Yield = { name = "yield" }

local CHECK_S = 0.25
local MAX_CARS, MAX_NEW = 6, 2 -- at once, and new ones in one check
local NEAR_M, FAR_M = 8, 70
local LEFT_M, LEFT_BEND = 2.5, 0.08 -- cars further left than this do not stand in your way; more far ahead, where the road may bend
local RIGHT_M = 9
local SAME_WAY = 0.7 -- cosine
local HEIGHT_M = 6
local MOVING_MPS, HALT_S = 3, 4 -- who stands at a scene has nobody make way
local FASTER_MPS = 3
local BRAKE = 4 -- m/s²: how hard they brake
local AHEAD_MIN_M, AHEAD_MAX_M = 12, 48
local SLOWEST_MPS, START_MPS = 3, 5
local ARRIVED_M, STILL_MPS = 3, 1
local PASSED_M = 8
local LOST_M, LONGEST_S = 90, 15
local AGAIN_S = 20 -- before the same driver is asked again
local MAX_LOGGED = 40
-- A WAV is not a traffic order. With no safe shoulder let a moving
-- driver ease up briefly on the ordinary road network, never halt.
local EASE_S, EASE_MIN_MPS = 3, 6
local TRAFFIC = 0x00104083 -- ordinary traffic, as in stop/driving

type Car = {
    taken: Driving.Taken,
    x: number, y: number, fx: number, fy: number, -- where it was and how it stood
    spot: Roadside.Spot?, -- nil only while easing in lane for our custom audio
    top: number, -- never faster than it was
    time: number,
    stands: boolean,
}

local duty, player, lights = State.now.duty, State.now.player, State.now.lights
local cars: { Car } = {}
local asked: { [string]: number } = {} -- driver -> next eligible time, on the mod's clock
local wait, halted, logged = 0.0, 0.0, 0
local paused, off, sound_failed = false, false, false
local paused_driver: string? = nil
local out = buffer.create(32)

local function log(line: string)
    if logged < MAX_LOGGED then
        Log.info("yield: " .. line)
    end
end

local function forward(car: string): (number?, number?)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", car)
    if ok and type(fx) == "number" and type(fy) == "number" then
        return fx, fy
    end
    return nil, nil
end

-- Does a car there stand in your way? dx, dy, dz: from you to it, fx, fy: where you look, along: how far it faces your way.
function Yield.in_way(dx: number, dy: number, dz: number, fx: number, fy: number, along: number): boolean
    local ahead = dx * fx + dy * fy
    local right = dx * fy - dy * fx
    return ahead >= NEAR_M and ahead <= FAR_M and along >= SAME_WAY and math.abs(dz) <= HEIGHT_M
        and right <= RIGHT_M and right >= -(LEFT_M + LEFT_BEND * ahead)
end

-- How fast it may be with so many metres to go.
function Yield.pace(left: number, top: number): number
    return math.clamp(math.sqrt(2 * BRAKE * math.max(left, 0)), SLOWEST_MPS, math.max(top, START_MPS))
end

-- For the game siren keep the existing single probe. It already slows traffic.
local function place(car: string, x: number, y: number, z: number, fx: number, fy: number, v: number): Roadside.Spot?
    local ahead = math.clamp(v + v * v / (2 * BRAKE), AHEAD_MIN_M, AHEAD_MAX_M)
    local mx, my = Driving.spot(x, y, fx, fy, ahead, 0)
    buffer.fill(out, 0, 0)
    local ok, found = Native.call("PATH::GET_POSITION_BY_SIDE_OF_ROAD", "v3,i32,buf->b", mx, my, z, 0, out)
    if ok and found == true then
        local sx, sy, sz = buffer.readf32(out, 0), buffer.readf32(out, 4), buffer.readf32(out, 8)
        local right = Driving.right_of(sx, sy, x, y, fx, fy)
        local along = (sx - x) * fx + (sy - y) * fy
        if right >= 1.6 and right <= 7 and math.abs(along - ahead) <= 10 and math.abs(sz - z) <= 5
            and Roadside.shallow(x, y, fx, fy, sx, sy) and not Roadside.crossing(sx, sy, sz) then
            local bay = { x = sx, y = sy, z = sz, fx = fx, fy = fy, ahead = along }
            if Roadside.clear(car, x, y, z, bay) then return bay end
        end
    end
    return nil
end

local function let(i: number, why: string, at_once: boolean?)
    local c = table.remove(cars, i) :: Car
    local t = c.taken
    asked[t.driver] = State.now.clock + AGAIN_S
    if Driving.lost(t) == nil then
        local x, y = Native.position(t.car)
        if x ~= nil and y ~= nil then
            log(string.format("%s after %.1f s, %.1f m to the right%s", why, c.time,
                Driving.right_of(x, y, c.x, c.y, c.fx, c.fy), if c.stands then ", stood" else ""))
        end
        if not t.steered then
            -- No order was accepted. Leave the original task alone.
            Native.call("PED::SET_PED_KEEP_TASK", "h,b->", t.driver, false)
            Driving.give_back(t)
            return
        elseif c.spot == nil then
            -- Restore only this driver's pace. A refusal falls back to normal release.
            if Native.call("TASK::SET_DRIVE_TASK_CRUISE_SPEED", "h,f32->", t.driver, c.top) then
                Driving.give_back(t)
                return
            end
            at_once = true
        end
    end
    Driving.release(t, at_once)
end

local function let_all(why: string, at_once: boolean?)
    for i = #cars, 1, -1 do
        let(i, why, at_once)
    end
end

local function end_easing()
    for i = #cars, 1, -1 do
        if cars[i].spot == nil then let(i, "custom siren ended") end
    end
end

-- Is this one of the cars that make way, or just did?
function Yield.has(car: string): boolean
    for _, c in cars do
        if c.taken.car == car then
            return Driving.lost(c.taken) == nil
        end
    end
    return Driving.leaves_yield(car)
end

-- Transfer the original mission entities and the original bay together.
-- A car already sent back into traffic has no live bay to inherit.
function Yield.adopt(car: string, driver: string): Driving.Taken?
    for i, c in cars do
        if c.taken.car == car and c.taken.driver == driver then
            local s = c.spot
            local t = if s == nil then Driving.approach(c.taken)
                else Driving.from_yield(c.taken, c.x, c.y, c.fx, c.fy, s, c.stands)
            if t ~= nil then table.remove(cars, i) end
            return t
        end
    end
    return nil
end

-- A traffic stop took this car: it is no longer ours, and the others drive on.
function Yield.pause(car: string)
    paused = true
    paused_driver = Native.driver(car)
    for i = #cars, 1, -1 do
        if cars[i].taken.car == car then
            table.remove(cars, i)
        end
    end
    Driving.forget(car)
    let_all("a traffic stop begins")
end

function Yield.resume()
    -- A released stop must clear the patrol car before it can be asked to
    -- yield again. This covers both a short handoff and a lengthy stop.
    if paused_driver ~= nil then asked[paused_driver] = State.now.clock + AGAIN_S end
    paused_driver, paused = nil, false
end

local function fits(car: string, driver: string): boolean
    local model = Native.model(car)
    if model == nil then
        return false
    end
    local ok_c, is_car = Native.call("VEHICLE::IS_THIS_MODEL_A_CAR", "u64->b", model)
    local ok_b, is_bike = Native.call("VEHICLE::IS_THIS_MODEL_A_BIKE", "u64->b", model)
    if not ((ok_c and is_car == true) or (ok_b and is_bike == true)) then
        return false -- a train, a boat
    end
    -- at a red light the only way is into the crossing
    local ok_l, red = Native.call("VEHICLE::IS_VEHICLE_STOPPED_AT_TRAFFIC_LIGHTS", "h->b", car)
    return ok_l and red == false and Target.allowed(car, driver)
end

local function held(entity: string): boolean
    local ok, yes = Native.call("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", entity)
    return ok and yes == true
end

local function take(car: string, driver: string, v: number, custom: boolean, may_ease: boolean)
    local x, y, z = Native.position(car)
    local fx, fy = forward(car)
    if x == nil or y == nil or z == nil or fx == nil or fy == nil then
        return
    end
    local spot: Roadside.Spot? = nil
    local source = "side"
    if custom then
        -- Try a directed marker, the old marker and measured pavement.
        -- Do not compress stopping distance just to fit the search range.
        local room = math.max(AHEAD_MIN_M, v * 2, v + v * v / (2 * BRAKE))
        if room <= AHEAD_MAX_M then
            spot, source = Roadside.look(car, x, y, z, fx, fy, room)
            if spot ~= nil and Driving.right_of(spot.x, spot.y, x, y, fx, fy) < 1.6 then
                spot, source = nil, "no useful shift"
            end
        else
            source = "too fast for a bay"
        end
        if spot == nil and (not may_ease or v < EASE_MIN_MPS or Roadside.crossing(x, y, z)) then return end
    else
        spot = place(car, x, y, z, fx, fy, v)
        if spot == nil then return end
    end
    local taken = Driving.claim(car, driver, "yield")
    if taken == nil then
        return
    end
    local c: Car = { taken = taken, x = x, y = y, fx = fx, fy = fy, spot = spot, top = v, time = 0, stands = false }
    table.insert(cars, c)
    logged += 1
    if custom and not (held(car) and held(driver)) then
        let(#cars, "claim not confirmed")
        return
    end
    if spot == nil then
        local lower = math.max(4, v - math.min(4, v * 0.3))
        taken.steered = Native.call("TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", driver, car, lower, TRAFFIC, false)
        log(string.format("custom, %s, ease %.1f to %.1f m/s: %s", source, v, lower, tostring(taken.steered)))
        if not taken.steered then let(#cars, "no easing order") end
        return
    end
    local tx, ty, tz = spot.x, spot.y, spot.z
    local left = (tx - x) * fx + (ty - y) * fy
    local ok = Driving.go(taken, tx, ty, tz, Yield.pace(left, v))
    taken.steered = ok
    log(string.format("%s %s at %.1f m/s, to %.0f m ahead and %.1f m right: %s", if custom then "custom" else "game", source, v, left,
        Driving.right_of(tx, ty, x, y, fx, fy), tostring(ok)))
    if not ok then
        let(#cars, "no order")
    end
end

type Me = { x: number, y: number, z: number, fx: number, fy: number, v: number }

local function look(me: string, mine: string, at: Me, custom: boolean)
    local list: { { car: string, driver: string, ahead: number, side: number, v: number } } = {}
    for _, listed in Nearby.vehicles(me) do
        local driver = if listed ~= mine then Native.driver(listed) else nil
        if driver == nil or driver == me then
            continue
        end
        local next_time = asked[driver]
        if next_time ~= nil and State.now.clock < next_time then
            continue
        end
        local car = Native.vehicle(driver) or listed -- the list may hold handles that do not last
        if car == mine or driver == State.now.stop.driver or car == State.now.call.vehicle or Yield.has(car) then
            continue
        end
        local x, y, z = Native.position(car)
        local fx, fy = forward(car)
        if x == nil or y == nil or z == nil or fx == nil or fy == nil then
            continue
        end
        local dx, dy = x - at.x, y - at.y
        if Yield.in_way(dx, dy, z - at.z, at.fx, at.fy, fx * at.fx + fy * at.fy) then
            local v = Driving.measured(car)
            if v ~= nil and v <= at.v + FASTER_MPS then
                table.insert(list, { car = car, driver = driver, ahead = dx * at.fx + dy * at.fy,
                    side = math.abs(dx * at.fy - dy * at.fx), v = v })
            end
        end
    end
    table.sort(list, function(a, b)
        return a.ahead < b.ahead
    end)
    -- One full traffic and pavement search at most per quarter second.
    local new, limit = 0, if custom then 1 else MAX_NEW
    for _, l in list do
        if new >= limit or #cars >= MAX_CARS then
            break
        end
        if fits(l.car, l.driver) then
            new += 1
            if custom then asked[l.driver] = State.now.clock + 0.75 end -- a blocked car must not starve the next
            local margin = math.max(12, NEAR_M + 1.5 * (at.v - l.v))
            take(l.car, l.driver, l.v, custom, at.v >= MOVING_MPS and l.side <= LEFT_M and l.ahead >= margin)
        end
    end
end

-- One car, every check. The reason when it may go.
local function follow(c: Car, at: Me): string?
    local x, y, z = Native.position(c.taken.car)
    if x == nil or y == nil or z == nil then
        return "gone"
    end
    local dx, dy = x - at.x, y - at.y
    if dx * at.fx + dy * at.fy < -PASSED_M then
        return "passed"
    elseif dx * dx + dy * dy > LOST_M * LOST_M then
        return "far away"
    elseif c.time >= LONGEST_S then
        return "waited long enough"
    end
    if c.stands then
        return nil
    end
    local s = c.spot
    if s == nil then
        local fx, fy = forward(c.taken.car)
        if c.time >= EASE_S or at.v < MOVING_MPS or fx == nil or fy == nil
            or fx * at.fx + fy * at.fy < SAME_WAY or math.abs(dx * at.fy - dy * at.fx) > LEFT_M
            or dx * at.fx + dy * at.fy <= 0 or Roadside.at_red(c.taken.car) then
            return "finished easing"
        end
        return nil
    end
    local left = (s.x - x) * c.fx + (s.y - y) * c.fy
    local miss = math.abs(Driving.right_of(s.x, s.y, x, y, c.fx, c.fy))
    local fx, fy = forward(c.taken.car)
    if left < -ARRIVED_M or miss > math.max(1.1, left * 0.48) or fx == nil or fy == nil
        or fx * c.fx + fy * c.fy < 0.86 or not Roadside.clear(c.taken.car, x, y, z, s) then
        return "approach no longer clear"
    end
    local v = Driving.measured(c.taken.car)
    if v == nil then return "speed unknown" end
    if left <= ARRIVED_M and v < STILL_MPS then
        c.stands = true
        Driving.handbrake(c.taken.car, true) -- or it creeps back
    else
        Native.call("TASK::SET_DRIVE_TASK_CRUISE_SPEED", "h,f32->", c.taken.driver, Yield.pace(left, c.top))
    end
    return nil
end

-- Your car with lights and siren on, and you at the wheel.
local function my_car(me: string?): string?
    if me == nil or off or paused or not duty.on or not Settings.get("yield") or not lights.siren or not lights.flashing then
        return nil
    end
    local mine = Native.vehicle(me)
    return if mine ~= nil and mine == lights.car and Native.driver(mine) == me and not Native.is_dead(me) then mine else nil
end

function Yield.start()
    Events.on("duty.changed", function(e: any)
        if not e.on then
            let_all("off duty")
            table.clear(asked)
            paused_driver = nil
            logged = 0
        end
    end)
    Events.on("siren.changed", function()
        if not Siren.custom() then end_easing() end
    end)
    Events.on("module.failed", function(name: any)
        if name == Siren.name then
            sound_failed = true
            end_easing()
        end
        if name == Yield.name or name == "stop" then -- the stop watches the cars that leave
            off = true
            let_all("switched off", true)
        end
    end)
end

function Yield.tick(dt: number)
    for i = #cars, 1, -1 do -- every tick: nothing below may ask about a car that is gone
        cars[i].time += dt
        if Driving.lost(cars[i].taken) ~= nil then
            let(i, "lost")
        end
    end
    wait -= dt
    if wait > 0 then
        return
    end
    wait = CHECK_S
    local me = player.ped
    local mine = my_car(me)
    if me == nil or mine == nil then
        let_all("lights and siren off")
        halted = 0
        return
    end
    local x, y, z = Native.position(mine)
    local fx, fy = forward(mine)
    local v = Driving.measured(mine)
    if x == nil or y == nil or z == nil or fx == nil or fy == nil or v == nil then
        let_all("patrol position or speed unknown")
        return
    end
    local custom = not sound_failed and Siren.playing_for(mine)
    if not custom then end_easing() end
    local at: Me = { x = x, y = y, z = z, fx = fx, fy = fy, v = v }
    halted = if at.v < MOVING_MPS then halted + CHECK_S else 0
    if halted >= HALT_S then
        let_all("you stand")
        return
    end
    for i = #cars, 1, -1 do
        local why = follow(cars[i], at)
        if why ~= nil then
            let(i, why)
        end
    end
    for driver, next_time in asked do
        if State.now.clock >= next_time then
            asked[driver] = nil
        end
    end
    if #cars < MAX_CARS then
        look(me, mine, at, custom)
    end
end

function Yield.stop(reason: string)
    if reason ~= "shutdown" then
        let_all("the mod stops", true)
    end
end

local _: Types.Module = Yield
return Yield
