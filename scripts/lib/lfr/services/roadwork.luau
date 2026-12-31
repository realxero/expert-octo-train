--!strict
-- The roadblock and the tire strip, for somebody who drives away from you.
--
--   making -> waiting for a measured road -> placing -> deploying -> checking -> ready -> over -> gone
--
-- Both are made over you, where the game lets us find them, kept there out of sight, and put on the road ahead of the one who
-- runs in one go when a place is right (services/route). Only their tires are looked at, so your car and everybody else's
-- drive over the strip unharmed. That the tires are burst by the script where they cross, and the model of the strip, are
-- from Florinida FR by ItsMK1 (GPL-3.0). Afterwards all of it stays until you do not see it.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Signal = require("lfr/backup/unit")
local Maker = require("lfr/backup/maker")
local Route = require("lfr/services/route")
local Work = require("lfr/services/work")
local Native = require("lfr/world/native")

local Roadwork = {}

local STRIP = "0x4CBAC5C3F119EDA8" -- vise-validate: model-hash
local STRIPS = 3
local OVER_M, FOUND_M = 22, 3
local LOAD_S, FIND_S, MAX_ASKED = 10, 3, 6
-- Prefer a long sight line. The next snapshots try shorter loaded
-- stretches if the first is beyond the streamed terrain or in a junction.
-- At 26 m/s the last probe puts a cruiser and both ends of its body
-- inside 66 m. Road.safe still requires more than 2.35 s to deploy.
local LOOK_S = { 6.4, 4.2, 2.85, 3.5, 5.1, 2.55, 2.42 }
local PASSED_M, STOPPED_M, STOPPED_S = 4, 45, 2
local AWAY_M, NEVER_S = 60, 22
local TYRE_M = 0.9 -- from the middle of a car to its tires
local BURST = 1000.0
local GONE_M, CLEAN_S = 60, 45

export type Roadwork = {
    kind: string,
    choice: Types.Choice,
    step: string,
    time: number,
    maker: Maker.Maker?,
    cars: { string },
    strips: { string },
    asked: number,
    at: { x: number, y: number, z: number },
    driver: string?,
    vehicle: string?,
    model: string?,
    called: boolean,
    probes: number,
    last_log: number,
    strip_loaded: boolean,
    busy: number,
    retry_at: number,
    verify: number,
    site: Route.Site?, -- the last good one, and the one it stands on once it is placed
    along: number?, -- how far the runner is past it, a tick ago
    across: number?,
    elevation: number?,
    burst_at: number?,
    still: number,
    closest: number,
    animated: boolean,
    cover: number, -- half the width of the strip
    spacing: number,
    turn: number, -- strip model's long axis
    up: number, -- model origin above the road
    block: Route.Block?,
}

-- The coordinator admits a single road request. Its equipment, target
-- and current search live together and are forgotten on every exit path.
local current: Roadwork? = nil

function Roadwork.new(kind: string, choice: Types.Choice): Roadwork
    if kind == "spike_strip" then
        Native.call("STREAMING::REQUEST_MODEL", "u64->", STRIP)
    else
        -- Native.model normalizes hashes. Match Maker's comparison for both
        -- catalogue presets and captured cars without changing the garage.
        choice = table.clone(choice)
        choice.model = "0x" .. string.upper(string.sub(choice.model, 3))
    end
    local who = State.now.stop.driver
    local car = if who ~= nil then Native.vehicle(who) else nil
    local r: Roadwork = { kind = kind, choice = choice, step = "making", time = 0, maker = nil, cars = {}, strips = {}, asked = 0, at = { x = 0, y = 0, z = 0 },
        driver = who, vehicle = car, model = if car ~= nil then Native.model(car) else nil,
        called = false, probes = 0, last_log = -10, strip_loaded = kind == "spike_strip",
        busy = 0, retry_at = 0, verify = 0, site = nil, still = 0, closest = math.huge, animated = false,
        cover = 0, spacing = 0, turn = 0, up = 0, block = nil }
    current = r
    return r
end

-- Do not let the block cancel itself as its cars come into the runner's
-- traffic count. A patrol car of the same model is still ordinary traffic.
function Roadwork.is_blocker(car: string): boolean
    local r = current
    return r ~= nil and r.kind == "roadblock" and table.find(r.cars, car) ~= nil
        and Native.exists(car) and Native.model(car) == r.choice.model
end

local function go(r: Roadwork, step: string)
    Log.info(string.format("services: %s %s after %.0f s", r.kind, step, r.time))
    r.step, r.time = step, 0
end

local function hide(thing: string, on: boolean): boolean
    Native.freeze(thing, true)
    return (Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", thing, not on))
end

-- The two police cars, one after the other.
local function make_cars(r: Roadwork, me: string, dt: number): string?
    local m = r.maker
    if m == nil then
        r.maker = Maker.new(r.choice, nil)
        return nil
    end
    Maker.tick(m, me, dt)
    if m.step == "failed" then
        return "blocked"
    elseif m.step == "ready" and m.car ~= nil then
        local car = m.car
        table.insert(r.cars, car)
        r.maker = nil
        if not hide(car, true) then return "blocked" end
        if #r.cars == 2 then
            go(r, "waiting")
            return "spawned"
        end
    end
    return nil
end

local function strip_at(p: { x: number, y: number, z: number }, known: { string }): string?
    for _, mission in { true, false } do
        local ok, h = Native.call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", p.x, p.y, p.z, FOUND_M, STRIP, 0, mission)
        if ok and type(h) == "string" and vise.native.handle_valid(h) and Native.exists(h) and Native.model(h) == STRIP
            and table.find(known, h) == nil then
            return h
        end
    end
    return nil
end

local function make_strips(r: Roadwork, me: string): string?
    if r.asked > 0 then
        local h = strip_at(r.at, r.strips)
        if h ~= nil then
            Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", h, true, true)
            if not Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", h, false, false, false) then
                Native.delete(h)
                return "blocked"
            end
            table.insert(r.strips, h)
            if not hide(h, true) then return "blocked" end
            r.asked, r.time, r.retry_at, r.busy = 0, 0, 0, 0
            if #r.strips == STRIPS then
                Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", STRIP)
                r.strip_loaded = false
                go(r, "waiting")
                return "spawned"
            end
        elseif r.time > FIND_S * r.asked then
            if r.asked >= MAX_ASKED then
                Log.info("services: the tire strip was asked for and did not come")
                return "blocked"
            end
        else
            return nil
        end
    end
    if r.time < r.retry_at then return nil end
    local ok, loaded = Native.call("STREAMING::HAS_MODEL_LOADED", "u64->b", STRIP)
    if not ok or loaded ~= true then
        return if r.time > LOAD_S then "blocked" else nil
    end
    local x, y, z = Native.position(me)
    if x == nil or y == nil or z == nil then
        return nil
    end
    r.at = { x = x, y = y + (#r.strips - 1) * 5, z = z + OVER_M }
    local made, taken = Native.call("VISE::_CREATE_OBJECT", "u64,v3,b->i32", STRIP, r.at.x, r.at.y, r.at.z, false)
    if made and taken == 1 then
        r.asked += 1
        r.busy = 0
    elseif made and taken == 0 and r.busy < 15 then
        -- As for a patrol car, zero means the spawn queue is busy.
        r.busy += 1
        r.retry_at = r.time + 0.2
    else
        Log.info("services: spike_strip spawn refused after " .. r.busy .. " busy replies")
        return "blocked"
    end
    return nil
end

-- A new driver, a passenger, a replacement vehicle, or a pursuit on foot
-- invalidates this request even between successive service snapshots.
local function runner(r: Roadwork): string?
    local who, car = r.driver, r.vehicle
    if State.now.stop.chase ~= "vehicle" or who == nil or who ~= State.now.stop.driver or car == nil
        or not Native.exists(who) or not Native.exists(car) or Native.vehicle(who) ~= car
        or Native.driver(car) ~= who or r.model == nil or Native.model(car) ~= r.model then
        return nil
    end
    return car
end

local function speed(car: string): number
    local ok, v = Native.call("ENTITY::GET_ENTITY_SPEED", "h->f32", car)
    return if ok and type(v) == "number" and v >= 0 then v else math.huge
end

-- The scan and the decision to place run together, once per service
-- snapshot. No cache of places from a different road or previous chase.
function Roadwork.place(me: string, car: string, pace: number, x: number, y: number, z: number,
    fx: number, fy: number): Route.Site?
    local r = current
    if r == nil or not r.called or runner(r) ~= car then return nil end
    if r.step ~= "waiting" then return r.site end
    r.site = nil
    if pace < 1.5 or pace >= math.huge then return nil end
    local block: Route.Block? = nil
    if r.kind == "roadblock" then
        local a, b = Work.size(r.choice.model)
        if a == nil or b == nil then return nil end
        -- The model origin can be offset. Protect both ends of the bounding box.
        block = { width = 2 * math.max(math.abs(a.x), math.abs(b.x)), length = 2 * math.max(math.abs(a.y), math.abs(b.y)) }
    end
    local k = r.probes % #LOOK_S + 1
    local far = math.clamp(pace * LOOK_S[k], 35 + (k % 3) * 7, 190)
    r.probes += 1
    local s, why = Route.ahead(x, y, z, fx, fy, far, me, block)
    if s == nil and r.time - r.last_log >= 4 then
        Log.info(string.format("services: %s check %d at %.0f m, %.1f m/s, %.1f s: %s", r.kind, r.probes, far, pace, r.time, why))
        r.last_log = r.time
    end
    r.site, r.block = s, block
    return s
end

local function put(thing: string, s: Route.Site, along: number, across: number, up: number, heading: number): boolean
    Native.place(thing, s.x + s.fx * along + s.fy * across, s.y + s.fy * along - s.fx * across, s.z + up)
    return Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", thing, heading % (2 * math.pi))
        and hide(thing, false)
end

local function lowest(model: string): number
    local a = Work.size(model)
    return if a ~= nil and a.z > -2 and a.z < 0 then -a.z else 0.6
end

-- Work.size rejects very thin models, which a tire strip can be.
local low, high = buffer.create(32), buffer.create(32)
local function strip_size(): (number, number, number)
    buffer.fill(low, 0, 0)
    buffer.fill(high, 0, 0)
    if Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", STRIP, low, high) then
        local x = buffer.readf32(high, 0) - buffer.readf32(low, 0)
        local y = buffer.readf32(high, 4) - buffer.readf32(low, 4)
        local up = -buffer.readf32(low, 8)
        if x > 0 and y > 0 and up >= -0.1 and up < 1 then
            return math.max(x, y), if y > x then math.pi / 2 else 0, math.max(0.02, up)
        end
    end
    return 0, 0, 0
end

local function put_all(r: Roadwork, s: Route.Site): boolean
    local heading = math.atan2(-s.fx, s.fy)
    if r.kind == "roadblock" then
        if s.back == 0 then
            local unused = table.remove(r.cars)
            if unused ~= nil and Native.exists(unused) and Native.model(unused) == r.choice.model then Native.delete(unused) end
        end
        r.up = lowest(r.choice.model)
        for i, car in r.cars do
            if not Native.exists(car) or Native.model(car) ~= r.choice.model then return false end
            local sign = if i == 1 then 1 else -1
            local up = r.up + (if i == 1 then 0 else s.back_z - s.z)
            if not put(car, s, if i == 1 then 0 else s.back, s.across * sign, up, heading + s.angle * sign) then return false end
            Native.call("VEHICLE::SET_VEHICLE_HANDBRAKE", "h,b->", car, true)
            -- On a narrow street the one car gets its own light cue after
            -- reveal. With two cars the first is already lit as they appear.
            Signal.signal(car, not r.animated or (i == 1 and s.back > 0), false)
        end
    else
        local wide, turn, up = strip_size()
        if wide < 0.5 or wide > s.width then
            Log.info(string.format("services: cannot fit %.2f m tire strip on %.2f m road", wide, s.width))
            return false
        end
        -- The sections overlap on narrower streets instead of extending over
        -- the pavement. Only their actual measured footprint can hit tires.
        r.cover = math.min(wide * STRIPS / 2, s.width / 2)
        r.spacing, r.turn, r.up = r.cover - wide / 2, turn, up
        for i, strip in r.strips do
            if not Native.exists(strip) or Native.model(strip) ~= STRIP then return false end
            local across = (if r.animated then -1 else i - 2) * r.spacing
            if not put(strip, s, 0, across, up, heading + turn) then return false end
        end
    end
    return true
end

-- Unfold from the shoulder with a brief ease in and out. Arm the tires
-- only after readback. Solid cars stay fixed and bring lights up in turn.
local function deploy(r: Roadwork, s: Route.Site): boolean
    local duration = if r.kind == "roadblock" and s.back == 0 then 0.20 else 0.55
    local p = if r.animated and Settings.get("service_animation") then math.min(1, r.time / duration) else 1
    if r.kind == "roadblock" then
        if p == 1 and r.animated then
            local car = r.cars[if s.back > 0 then 2 else 1]
            if car ~= nil and Roadwork.is_blocker(car) then Signal.signal(car, true, false) end
        end
    elseif r.animated then
        local unfold = 2 * p * p * (3 - 2 * p)
        for i = 2, STRIPS do
            local strip = r.strips[i]
            if Native.exists(strip) and Native.model(strip) == STRIP then
                local across = (math.min(i - 1, unfold) - 1) * r.spacing
                -- A delayed position read can still be at the overhead staging
                -- point. Animate at measured ground height and verify after.
                Native.place(strip, s.x + s.fy * across, s.y - s.fx * across, s.z + r.up)
            end
        end
    end
    return p == 1
end

-- A successful setter says nothing about where the game left the model.
-- Recheck what is visible, including each car's projected footprint and
-- the gap between their inside edges. The planner leaves just 15 cm outside.
local function placed(r: Roadwork, s: Route.Site): (boolean, string)
    local block = r.kind == "roadblock"
    local list = if block then r.cars else r.strips
    local count = if not block then STRIPS elseif s.back > 0 then 2 else 1
    local left, right = -s.width / 2, s.width / 2
    for i = 1, count do
        local h = list[i]
        if h == nil or not Native.exists(h) or Native.model(h) ~= (if block then r.choice.model else STRIP) then
            return false, "missing model"
        end
        local ok, visible = Native.call("ENTITY::IS_ENTITY_VISIBLE", "h->b", h)
        if not ok or visible ~= true then return false, "hidden" end
        local x, y, z = Native.position(h)
        local ground = if block and i == 2 then s.back_z else s.z
        if x == nil or y == nil or z == nil or not (math.abs(z - ground - r.up) <= 0.15) then return false, "height" end
        local sign = if i == 1 then 1 else -1
        local across = (x - s.x) * s.fy - (y - s.y) * s.fx
        local along = (x - s.x) * s.fx + (y - s.y) * s.fy
        local side = if block then s.across * sign else (i - 2) * r.spacing
        local ahead = if block and i == 2 then s.back else 0
        if not (math.abs(across - side) <= (if block then 0.10 else 0.02) and math.abs(along - ahead) <= 0.10) then
            return false, "offset"
        end
        local read, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", h)
        if not read or type(fx) ~= "number" or type(fy) ~= "number" then return false, "no heading" end
        local norm = math.sqrt(fx * fx + fy * fy)
        if not (norm > 0.9 and norm <= 1.01) then return false, "tilted" end
        local forward, lateral = (fx * s.fx + fy * s.fy) / norm, (fx * s.fy - fy * s.fx) / norm
        local turn = if block then s.angle * sign else r.turn
        if not (forward * math.cos(turn) - lateral * math.sin(turn) >= math.cos(0.02)) then return false, "heading" end
        if block then
            local car = r.block
            if car == nil then return false, "unknown size" end
            local half = (car.width * math.abs(forward) + car.length * math.abs(lateral)) / 2
            if math.abs(across) + half > s.width / 2 then return false, "off road" end
            if i == 1 then right = across - half else left = across + half end
        end
    end
    if block and right - left < Route.GAP_M then return false, "gap narrowed" end
    return true, ""
end

function Roadwork.set_up(r: Roadwork)
    if r.step == "waiting" then
        go(r, "placing")
    end
end

local litter: { { thing: string, model: string, time: number } } = {}

local function throw_away(r: Roadwork)
    for _, list in { r.cars, r.strips } do
        for _, thing in list do
            local model = if list == r.cars then r.choice.model else STRIP
            if Native.exists(thing) and Native.model(thing) == model then
                Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", thing, false, false, false)
                table.insert(litter, { thing = thing, model = model, time = 0 })
            end
        end
        table.clear(list)
    end
end

-- Off the road, as soon as you do not see it. More than once is no harm. What never stood anywhere goes at once.
function Roadwork.clear(r: Roadwork)
    if current == r then current = nil end
    if r.strip_loaded then
        Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", STRIP)
        r.strip_loaded = false
    end
    if r.maker ~= nil then
        Maker.cancel(r.maker)
        r.maker = nil
    end
    if r.step == "ready" or r.step == "over" then
        for _, car in r.cars do
            if Native.exists(car) and Native.model(car) == r.choice.model then
                Signal.signal(car, false, false)
            end
        end
        throw_away(r)
    end
    for _, list in { r.cars, r.strips } do
        for _, thing in list do
            local model = if list == r.cars then r.choice.model else STRIP
            if Native.exists(thing) and Native.model(thing) == model then Native.delete(thing) end
        end
        table.clear(list)
    end
    if r.step ~= "gone" then
        go(r, "gone")
    end
end

function Roadwork.clean(me: string?, dt: number)
    for i = #litter, 1, -1 do
        local l = litter[i]
        l.time += dt
        if not Native.exists(l.thing) or Native.model(l.thing) ~= l.model then
            table.remove(litter, i)
            continue
        end
        local x, y, z = Native.position(l.thing)
        local u, v = nil :: number?, nil :: number?
        if me ~= nil then
            u, v = Native.position(me)
        end
        local far = if x ~= nil and y ~= nil and u ~= nil and v ~= nil then math.sqrt((x - u) ^ 2 + (y - v) ^ 2) else math.huge
        local ok, seen = Native.call("CAMERA::IS_SPHERE_VISIBLE", "v3,f32->b", x or 0, y or 0, z or 0, 4)
        if far > GONE_M * 3 or (ok and seen == false and far > GONE_M / 2) or (l.time > CLEAN_S and far > GONE_M / 2) then
            table.remove(litter, i)
            Native.delete(l.thing)
        end
    end
end

-- The mod goes away: no more ticks.
function Roadwork.clean_all()
    for _, l in litter do
        if Native.exists(l.thing) and Native.model(l.thing) == l.model then Native.delete(l.thing) end
    end
    table.clear(litter)
    current = nil
end

local function burst(car: string)
    for wheel = 0, 1 do
        Native.call("VEHICLE::SET_VEHICLE_TYRE_BURST", "h,i32,b,f32->", car, wheel, true, BURST)
    end
end

local function read_back(r: Roadwork, car: string): string?
    local began = r.burst_at
    if began == nil then return nil end
    for wheel = 0, 1 do
        local ok, flat = Native.call("VEHICLE::IS_VEHICLE_TYRE_BURST", "h,i32,b->b", car, wheel, false)
        if ok and flat == true then
            Log.info("services: over the strip, tire burst: true")
            return "hit"
        end
    end
    if r.time - began >= 0.5 then
        Log.info("services: over the strip, no tire burst confirmed")
        return "avoided"
    end
    return nil
end

local function watch(r: Roadwork, s: Route.Site, car: string, dt: number): string?
    if r.burst_at ~= nil then return read_back(r, car) end
    local x, y, z = Native.position(car)
    if x == nil or y == nil or z == nil then return nil end
    local dx, dy = x - s.x, y - s.y
    local along, across = dx * s.fx + dy * s.fy, dx * s.fy - dy * s.fx
    local far = math.sqrt(dx * dx + dy * dy)
    local before, side, up = r.along, r.across, r.elevation
    r.along, r.across, r.elevation, r.closest = along, across, z, math.min(r.closest, far)
    if r.kind == "spike_strip" and before ~= nil and side ~= nil and up ~= nil and before < 0 and along >= 0 then
        -- Interpolate the actual crossing between ticks. A different deck
        -- directly above the strip cannot trigger it.
        local t = -before / (along - before)
        if math.abs(side + (across - side) * t) <= r.cover + TYRE_M and math.abs(up + (z - up) * t - s.z) <= 2
            and placed(r, s) then
            burst(car)
            r.burst_at = r.time
            return read_back(r, car)
        end
    end
    if along > PASSED_M then return "avoided" end
    r.still = if speed(car) < 1 and far <= STOPPED_M then r.still + dt else 0
    if r.still >= STOPPED_S then
        return "stopped"
    elseif far > r.closest + AWAY_M then
        return "turned_around"
    elseif r.time >= NEVER_S then
        return "never_came"
    end
    return nil
end

-- No model is made until a request. Only the coordinator consumes a
-- certified site and starts placement. No arrival is announced on a guess.
function Roadwork.tick(r: Roadwork, me: string, dt: number): string?
    if r.step == "gone" or r.step == "over" then return nil end
    r.time += dt
    local car = runner(r)
    if car == nil then return "target_gone" end
    if r.step == "making" then
        return if r.kind == "roadblock" then make_cars(r, me, dt) else make_strips(r, me)
    elseif r.step == "placing" then
        local s = r.site
        if s == nil then return "crew_lost" end
        r.animated = Settings.get("service_animation")
        if not put_all(r, s) then
            Log.info("services: " .. r.kind .. " placement refused")
            return "crew_lost"
        end
        go(r, "deploying")
    elseif r.step == "deploying" then
        local s = r.site
        if s ~= nil and deploy(r, s) then go(r, "checking") end
    elseif r.step == "checking" then
        local s = r.site
        if s == nil then return "crew_lost" end
        local confirmed, why = placed(r, s)
        if confirmed then
            local x, y = Native.position(car)
            if x == nil or y == nil then return "crew_lost" end
            local remaining = math.sqrt((x - s.x)^2 + (y - s.y)^2)
            if remaining <= speed(car) or (x - s.x) * s.fx + (y - s.y) * s.fy >= 0 then
                Log.info("services: " .. r.kind .. " lost its lead before setup finished")
                return "crew_lost"
            end
            go(r, "ready")
            Log.info(string.format("services: %s in place after %d probes, %.0f m ahead, road %.2f m wide, %d cars",
                r.kind, r.probes, remaining, s.width, #r.cars))
            return "ready"
        elseif r.time >= 0.45 then
            Log.info("services: " .. r.kind .. " placement not confirmed: " .. why)
            return "crew_lost"
        end
    elseif r.step == "ready" then
        local s = r.site
        if s == nil then return "crew_lost" end
        r.verify -= dt
        if r.verify <= 0 then
            r.verify = 0.5
            local confirmed, why = placed(r, s)
            if not confirmed then
                Log.info("services: " .. r.kind .. " placement not confirmed after deployment: " .. why)
                return "crew_lost"
            end
        end
        local what = watch(r, s, car, dt)
        if what ~= nil then go(r, "over") end
        return what
    end
    return nil
end

return Roadwork
