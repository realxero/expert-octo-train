--!strict
-- The roadblock and the tire strip, for somebody who drives away from you.
--
--   making -> waiting -> placing -> deploying -> ready -> over -> gone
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
local CAR_ACROSS_M, GAP_M = 4.4, 3.2 -- a police car standing slantwise, and what stays free next to it
local ANGLE, BACK_M = 1.0, 8 -- and the second one that much further on
Roadwork.MIN_WIDTH_M = CAR_ACROSS_M + GAP_M
local LEAD_S, LEAD_MIN_M, LEAD_MAX_M = 7, 120, 210
local LOOK_S, FRESH_S = 0.5, 25 -- bends and crossings come and go: so long a road counts as good for one
local PLACE_FRESH_S, NOW_S = 0.7, 0.2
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
    called: boolean, -- it is to go on the road at the next good place
    site: Route.Site?, -- the last good one, and the one it stands on once it is placed
    along: number?, -- how far the runner is past it, a tick ago
    still: number,
    closest: number,
    animated: boolean,
    cover: number, -- half the width of the strip
}

function Roadwork.new(kind: string, choice: Types.Choice): Roadwork
    if kind == "spike_strip" then
        Native.call("STREAMING::REQUEST_MODEL", "u64->", STRIP)
    end
    return { kind = kind, choice = choice, step = "making", time = 0, maker = nil, cars = {}, strips = {}, asked = 0, at = { x = 0, y = 0, z = 0 },
        called = false, site = nil, along = nil, still = 0, closest = math.huge, animated = false, cover = 0 }
end

local function go(r: Roadwork, step: string)
    Log.info(string.format("services: %s %s after %.0f s", r.kind, step, r.time))
    r.step, r.time = step, 0
end

local function hide(thing: string, on: boolean)
    Native.freeze(thing, true)
    Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", thing, not on)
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
        hide(m.car, true)
        table.insert(r.cars, m.car)
        r.maker = nil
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
            Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", h, false, false, false) -- nobody drives against it
            hide(h, true)
            table.insert(r.strips, h)
            r.asked, r.time = 0, 0
            if #r.strips == STRIPS then
                Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", STRIP)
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
    elseif not made then
        return "blocked"
    end
    return nil
end

-- The one who drives from you, and their car.
local function runner(): (string?, string?)
    local who = State.now.stop.driver
    if State.now.stop.chase ~= "vehicle" or who == nil or not Native.exists(who) then
        return nil, nil
    end
    local car = Native.vehicle(who)
    return who, if car ~= nil and Native.exists(car) then car else nil
end

local function speed(car: string): number
    local ok, v = Native.call("ENTITY::GET_ENTITY_SPEED", "h->f32", car)
    return if ok and type(v) == "number" then v else 0
end

local seeker: { site: Route.Site?, age: number, look: number, why: string } = { site = nil, age = math.huge, look = 0, why = "" }

-- Every tick of a chase by car, also before one is asked for: is there a place ahead?
function Roadwork.seek(me: string, dt: number)
    seeker.age += dt
    seeker.look -= dt
    if seeker.look > 0 then
        return
    end
    seeker.look = LOOK_S
    local _, car = runner()
    if car == nil then
        seeker.site = nil
        return
    end
    local x, y, z = Native.position(car)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", car)
    if x == nil or y == nil or z == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number" then
        return
    end
    local far = math.clamp(speed(car) * LEAD_S, LEAD_MIN_M, LEAD_MAX_M)
    local site, why = Route.ahead(x, y, z, fx, fy, far, me)
    if site ~= nil and site.width >= Roadwork.MIN_WIDTH_M then
        seeker.site, seeker.age = site, 0
    elseif why ~= seeker.why then
        Log.info("services: no place for a roadblock ahead: " .. (if site ~= nil then "too narrow" else why))
    end
    seeker.why = why
end

-- No chase, or another one: what was found for the last one is no use.
function Roadwork.forget()
    seeker.site, seeker.age, seeker.look = nil, math.huge, 0
end

-- The place there is right now. nil when there was none for a while.
function Roadwork.place(): Route.Site?
    return if seeker.age <= FRESH_S then seeker.site else nil
end

local function put(thing: string, s: Route.Site, along: number, across: number, up: number, heading: number)
    Native.place(thing, s.x + s.fx * along + s.fy * across, s.y + s.fy * along - s.fx * across, s.z + up)
    Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", thing, heading % (2 * math.pi))
    hide(thing, false)
end

local function lowest(model: string): number
    local a = Work.size(model)
    return if a ~= nil and a.z > -2 and a.z < 0 then -a.z else 0.6
end

local function put_all(r: Roadwork, s: Route.Site)
    local heading = math.atan2(-s.fx, s.fy)
    if r.kind == "roadblock" then
        local both = s.width >= CAR_ACROSS_M * 2 + GAP_M
        for i, car in r.cars do
            if Native.exists(car) and (i == 1 or both) then
                local across = (s.width / 2 - CAR_ACROSS_M / 2) * (if i == 1 then 1 else -1)
                put(car, s, if i == 1 then 0 else BACK_M, across, lowest(r.choice.model), heading + (if i == 1 then ANGLE else -ANGLE))
                Native.call("VEHICLE::SET_VEHICLE_HANDBRAKE", "h,b->", car, true)
                if i == 1 or not r.animated then Signal.signal(car, true, false) end
            end
        end
    else
        local a, b = Work.size(STRIP)
        local wide, turn = 3.0, 0.0
        if a ~= nil and b ~= nil then
            local lx, ly = b.x - a.x, b.y - a.y
            wide = math.max(lx, ly)
            turn = if ly > lx then math.pi / 2 else 0
        end
        for i, strip in r.strips do
            if Native.exists(strip) then
                put(strip, s, 0, (if r.animated then -1 else i - (STRIPS + 1) / 2) * wide, if a ~= nil then -a.z else 0.02, heading + turn)
            end
        end
        r.cover = wide * STRIPS / 2
    end
end

-- Unfold the three non-colliding sections from the shoulder. The tire
-- check stays off until the whole strip reaches its final position.
-- Solid cars stay fixed. Bring up their warning lights in sequence.
local function deploy(r: Roadwork, s: Route.Site): boolean
    local p = if r.animated and Settings.get("service_animation") then math.min(1, r.time / 0.55) else 1
    if r.kind == "roadblock" then
        if p == 1 and r.animated and s.width >= CAR_ACROSS_M * 2 + GAP_M then
            local other = r.cars[2]
            if other ~= nil and Native.exists(other) then Signal.signal(other, true, false) end
        end
    elseif r.animated then
        local wide = r.cover * 2 / STRIPS
        for i = 2, STRIPS do
            local strip = r.strips[i]
            if Native.exists(strip) then
                local across = (math.min(i - 1, 2 * p) - 1) * wide
                local _, _, z = Native.position(strip)
                if z ~= nil then Native.place(strip, s.x + s.fy * across, s.y - s.fx * across, z) end
            end
        end
    end
    return p == 1
end

local function placed(r: Roadwork, s: Route.Site): boolean
    local block = r.kind == "roadblock"
    local list = if block then r.cars else r.strips
    local count = if not block then STRIPS elseif s.width >= CAR_ACROSS_M * 2 + GAP_M then 2 else 1
    for i = 1, count do
        local h = list[i]
        if h == nil or not Native.exists(h) then return false end
        local x, y, z = Native.position(h)
        if x == nil or y == nil or z == nil or math.abs(z - s.z) > 3 then return false end
        local across = if block then (s.width - CAR_ACROSS_M) / 2 * (if i == 1 then 1 else -1)
            else (i - 2) * r.cover * 2 / STRIPS
        local along = if block and i == 2 then BACK_M else 0
        if (x - s.x - s.fx * along - s.fy * across) ^ 2 + (y - s.y - s.fy * along + s.fx * across) ^ 2 > 1 then return false end
    end
    return true
end

function Roadwork.set_up(r: Roadwork)
    if r.step == "waiting" then
        go(r, "placing")
    end
end

local litter: { { thing: string, time: number } } = {}

local function throw_away(r: Roadwork)
    for _, list in { r.cars, r.strips } do
        for _, thing in list do
            table.insert(litter, { thing = thing, time = 0 })
        end
        table.clear(list)
    end
end

-- Off the road, as soon as you do not see it. More than once is no harm. What never stood anywhere goes at once.
function Roadwork.clear(r: Roadwork)
    if r.maker ~= nil then
        Maker.cancel(r.maker)
        r.maker = nil
    end
    if r.step == "ready" or r.step == "over" or r.step == "deploying" or r.step == "checking" then
        for _, car in r.cars do
            if Native.exists(car) then
                Signal.signal(car, false, false)
            end
        end
        throw_away(r)
    end
    for _, list in { r.cars, r.strips } do
        for _, thing in list do
            Native.delete(thing)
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
        if not Native.exists(l.thing) then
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
        Native.delete(l.thing)
    end
    table.clear(litter)
    Roadwork.forget()
end

local function burst(car: string)
    for wheel = 0, 1 do
        Native.call("VEHICLE::SET_VEHICLE_TYRE_BURST", "h,i32,b,f32->", car, wheel, true, BURST)
    end
    local ok, flat = Native.call("VEHICLE::IS_VEHICLE_TYRE_BURST", "h,i32,b->b", car, 0, false)
    Log.info("services: over the strip, tire burst: " .. tostring(ok and flat))
end

-- What became of it, seen from where the runner is.
local function watch(r: Roadwork, s: Route.Site, dt: number): string?
    local who, car = runner()
    if who == nil then
        return nil -- the chase ended some other way, which is not about the road
    end
    local body = car or who
    local x, y = Native.position(body)
    if x == nil or y == nil then
        return nil
    end
    local dx, dy = x - s.x, y - s.y
    local along, across = dx * s.fx + dy * s.fy, dx * s.fy - dy * s.fx
    local far = math.sqrt(dx * dx + dy * dy)
    local before = r.along
    r.along, r.closest = along, math.min(r.closest, far)
    if before ~= nil and before < 0 and along >= 0 then
        local wide = if r.kind == "spike_strip" then r.cover + TYRE_M else s.width
        if r.kind == "spike_strip" and car ~= nil and math.abs(across) <= wide then
            burst(car)
            return "hit"
        end
    end
    if along > PASSED_M then
        return "avoided"
    end
    r.still = if speed(body) < 1 and far <= STOPPED_M then r.still + dt else 0
    if r.still >= STOPPED_S then
        return "stopped"
    elseif far > r.closest + AWAY_M then
        return "turned_around"
    elseif r.time >= NEVER_S then
        return "never_came"
    end
    return nil
end

-- "spawned", "blocked", "arrived", "ready", and how it ended: "hit", "avoided", "stopped", "turned_around", "never_came".
function Roadwork.tick(r: Roadwork, me: string, dt: number): string?
    r.time += dt
    if r.step == "making" then
        return if r.kind == "roadblock" then make_cars(r, me, dt) else make_strips(r, me)
    elseif r.step == "waiting" then
        if r.called and seeker.site ~= nil and seeker.age <= NOW_S then
            r.called = false
            return "arrived"
        end
    elseif r.step == "placing" then
        local s = seeker.site
        if s ~= nil and seeker.age <= PLACE_FRESH_S then
            r.site = s
            r.animated = Settings.get("service_animation")
            put_all(r, s)
            go(r, "deploying")
        end
    elseif r.step == "deploying" then
        local s = r.site
        if s ~= nil and deploy(r, s) then go(r, "checking") end
    elseif r.step == "checking" then
        local s = r.site
        if s ~= nil and placed(r, s) then
            go(r, "ready")
            Log.info(string.format("services: %s at %.0f, %.0f, %.0f m ahead, road %.0f m wide", r.kind, s.x, s.y, s.lead, s.width))
            return "ready"
        elseif r.time >= 0.45 then
            Log.info("services: " .. r.kind .. " placement not confirmed")
            return "crew_lost"
        end
    elseif r.step == "ready" then
        local s = r.site
        local what = if s ~= nil then watch(r, s, dt) else nil
        if what ~= nil then
            go(r, "over")
        end
        return what
    end
    return nil
end

return Roadwork
