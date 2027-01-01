--!strict
-- Optional observation of one ground response. Never changes a unit, a
-- reservation or a GPS slot. Only the observer owns a simulated route.
-- VISE 1.2.2 documents the argument layouts for build 1.0.2.1. Its names
-- for create/exists/delete are estimates. The value named ETA has uncertain
-- units. OberDriver and RydeME Partner treat it as length (MIT, NOTICE.md).
local Types = require("lfr/core/types")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local State = require("lfr/core/state")
local Driving = require("lfr/stop/driving")
local Roads = require("lfr/backup/roads")
local Native = require("lfr/world/native")

local Probe = { name = "route_probe", tick = nil :: any, stop = nil :: any }
local GROUND: { [string]: boolean } = { ems = true, fire = true, tow = true, coroner = true, transport = true }
local SAMPLE_S, PLAN_S, WAIT_BAY_S, OBSERVE_S = 0.25, 2, 4, 60

type Point = { x: number, y: number, z: number }
-- A view of fields already owned by Ride. No callback into Ride or Maker.
type Unit = {
    service: string, step: string, taken: Driving.Taken?, goal: Roads.Spot?, tries: number,
    search: Roads.Search?, relocated: Roads.Spot?,
}
type Origin = { point: Point, kind: string, raw: string }
type Sample = {
    unit: Unit, claim: Driving.Taken, service: string, origins: { Origin }, goal: Point?,
    elapsed: number, pending: number, travelled: number, last: Point?,
    index: number, handle: number?, started: number,
}

local active: Sample? = nil
local unavailable = false

-- Resolve the whole lifecycle before allocating anything, including cleanup.
function Probe.supported(): boolean
    return vise.native.available()
        and vise.native.resolve("PATH::_SIMULATED_ROUTE_CREATE") == "0x547C02B702A44CA5"
        and vise.native.resolve("PATH::_SIMULATED_ROUTE_EXISTS") == "0x7280A1F49A57E694"
        and vise.native.resolve("PATH::SIMULATED_ROUTE_IS_LOADED") == "0xC3486628DBF6EAFB"
        and vise.native.resolve("PATH::SIMULATED_ROUTE_GET_ETA") == "0x6111FBB121476EE9"
        and vise.native.resolve("PATH::_SIMULATED_ROUTE_DELETE") == "0x04D9119AB6F82F1B"
end

local function valid(p: Point): boolean
    return type(p.x) == "number" and type(p.y) == "number" and type(p.z) == "number"
        and math.abs(p.x) < 100000 and math.abs(p.y) < 100000 and math.abs(p.z) < 100000
end

local function distance(a: Point, b: Point): number
    return math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2 + (a.z - b.z)^2)
end

local function origin(start: Roads.Start): Origin
    local p = start.spot
    return { point = { x = p.x, y = p.y, z = p.z }, raw = "pending",
        kind = if start.near then "near" elseif start.traced then "street" else "ring" }
end

local function enabled(): boolean
    return Settings.get("route_probe") and State.now.duty.on and State.now.player.visible and State.now.stop.chase == nil
end

-- At handoff only. The bounded snapshot costs no native calls. Ignore earlier
-- failed landings, visible starts, adjacent duplicates and other road decks.
function Probe.offer(unit: Unit, search: Roads.Search?, landing: number)
    if active ~= nil or not enabled() or not GROUND[unit.service] or unit.step ~= "en_route" then return end
    local claim = unit.taken
    if claim == nil or claim.left or search == nil or not search.routed then return end
    local first = search.found[landing]
    if first == nil or not valid(first.spot) then return end
    local origins = { origin(first) }
    for i = landing + 1, math.min(landing + 32, #search.found) do
        local other = search.found[i]
        local spot = other.spot
        if other.seen or not valid(spot) or math.abs(spot.z - first.spot.z) > 5 then continue end
        local separation = distance(first.spot, spot)
        if separation >= 15 and separation <= 200 then
            table.insert(origins, origin(other))
            break
        end
    end
    active = { unit = unit, claim = claim, service = unit.service, origins = origins, elapsed = 0,
        pending = 0, travelled = 0, index = 1, started = 0 }
end

local function release(s: Sample)
    local id = s.handle
    if id == nil then return end
    s.handle = nil -- never retry a delete or inspect a possibly recycled ID
    if not Native.call("PATH::_SIMULATED_ROUTE_DELETE", "i32->", id) then
        unavailable = true
        Log.once("routes.cleanup", "services: route probe release failed, planner disabled until reload")
    end
end

local function describe(o: Origin?, goal: Point?): string
    if o == nil or goal == nil then return "none" end
    return string.format("%s direct=%.1fm raw=%s", o.kind, distance(o.point, goal), o.raw)
end

local function finish(s: Sample, outcome: string)
    active = nil
    release(s)
    local gap = if s.last and s.goal then string.format("%.1fm", distance(s.last, s.goal)) else "unknown"
    Log.info(string.format("services: route probe %s %s t=%.2fs sampled=%.1fm gap=%s chosen=%s other=%s",
        s.service, outcome, s.elapsed, s.travelled, gap,
        describe(s.origins[1], s.goal), describe(s.origins[2], s.goal)))
end

-- One private route at a time. A failed probe has no retry and no bearing on
-- the service. Keep sampling the vehicle even if planning is unavailable.
local function read_plan(s: Sample, goal: Point)
    local o = s.origins[s.index]
    if o == nil then return end
    local id = s.handle
    if id == nil then
        if #s.origins ~= 2 or unavailable then
            o.raw = if unavailable then "disabled" else "no_pair"
            s.index += 1
            return
        end
        local ok, verified = pcall(Probe.supported)
        if not ok or not verified then
            o.raw, unavailable = "profile", true
            s.index += 1
            return
        end
        local p = o.point
        local made, handle = Native.call("PATH::_SIMULATED_ROUTE_CREATE", "v3,v3->i32", p.x, p.y, p.z, goal.x, goal.y, goal.z)
        if not made or type(handle) ~= "number" or handle < 0 or handle > 2147483647 or handle % 1 ~= 0 then
            o.raw = if made and handle == -1 then "refused" else "invalid"
            if o.raw == "invalid" then unavailable = true end
            if s.index == 1 then s.origins[2].raw = "skipped" end
            s.index = 3 -- no pressure on a full pool
            return
        end
        s.handle, s.started = handle, s.elapsed
        return
    end
    local ok, exists = Native.call("PATH::_SIMULATED_ROUTE_EXISTS", "i32->b", id)
    if not ok or exists ~= true then
        if ok and exists == false then s.handle = nil end -- the handle is already gone
        o.raw, unavailable = "lost", true
    else
        local checked, loaded = Native.call("PATH::SIMULATED_ROUTE_IS_LOADED", "i32->b", id)
        if not checked or type(loaded) ~= "boolean" then
            o.raw, unavailable = "unreadable", true
        elseif loaded then
            local read, value = Native.call("PATH::SIMULATED_ROUTE_GET_ETA", "i32->f32", id)
            if read and type(value) == "number" and value > 0 and value < 1000000 then
                o.raw = string.format("%.2f", value)
            elseif read and value == 0 then
                if s.elapsed - s.started < PLAN_S then return end
                o.raw = "empty"
            else
                o.raw = "invalid"
            end
        elseif s.elapsed - s.started < PLAN_S then
            return
        else
            o.raw = "timeout"
        end
    end
    release(s)
    s.index += 1
end

function Probe.tick(dt: number)
    local s = active
    if s == nil then return end
    local r = s.unit
    s.elapsed += dt
    if not enabled() then finish(s, "cancelled"); return end
    if r.taken ~= s.claim or s.claim.left or (r.step ~= "en_route" and r.step ~= "stopping" and r.step ~= "there") then
        finish(s, "ended")
        return
    end
    if r.tries > 0 or r.search ~= nil or r.relocated ~= nil then finish(s, "recovery"); return end
    local bay, goal = r.goal, s.goal
    if goal and (bay == nil or not valid(bay) or distance(bay, goal) > 1) then finish(s, "retarget"); return end
    if s.elapsed > OBSERVE_S then finish(s, "limit"); return end
    s.pending -= dt
    if s.pending > 0 and r.step ~= "there" then return end
    if not Native.same_model(s.claim.car, s.claim.car_model) then finish(s, "unconfirmed"); return end
    local x, y, z = Native.position(s.claim.car)
    if x == nil or y == nil or z == nil then finish(s, "unreadable"); return end
    local here = { x = x, y = y, z = z }
    if not valid(here) then finish(s, "unreadable"); return end
    local last = s.last
    if last == nil then
        if distance(here, s.origins[1].point) > 9 then finish(s, "landing_changed"); return end
        s.origins[1].point = here -- first position read back after handoff
    else
        local moved = distance(last, here)
        if moved > 8 + 55 * (SAMPLE_S - s.pending) then finish(s, "jump"); return end
        s.travelled += moved
    end
    s.last, s.pending = here, SAMPLE_S
    local destination: Point
    if goal == nil then
        if bay == nil then
            if s.elapsed >= WAIT_BAY_S then finish(s, "no_bay") end
            return
        end
        if not valid(bay) or distance(bay, here) > 350 then finish(s, "invalid_bay"); return end
        destination = { x = bay.x, y = bay.y, z = bay.z }
        s.goal = destination
    else
        destination = goal
    end
    if r.step == "there" then finish(s, "arrived"); return end
    read_plan(s, destination)
end

function Probe.stop(reason: string)
    local s = active
    active = nil
    if s ~= nil and reason ~= "shutdown" then release(s) end
    unavailable = false
end

return Probe :: typeof(Probe) & Types.Module
