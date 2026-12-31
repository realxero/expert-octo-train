--!strict
-- TEST BUILD ONLY: sets up what a test needs next to you, so that nobody has to drive around and wait for it. The page Test in
-- the LFR menu asks for it. Before a release `Stage.shown` goes to false, and the page and all of this are off.
--
--   a call: calls/calls starts it close by. a chase: stop/chase lets the next driver drive off. A person who is hurt or dead, an
--   empty car or a burning one are made here, one at a time, and are the services' business from then on.
--
-- What came of it is in the log, in lines with "test:".
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Callouts = require("lfr/data/callouts")
local Incidents = require("lfr/data/incidents")
local Scenes = require("lfr/data/callout_scenes")
local Maker = require("lfr/backup/maker")
local Ground = require("lfr/calls/ground")
local People = require("lfr/calls/people")
local Scan = require("lfr/services/scan")
local Work = require("lfr/services/work")
local Chase = require("lfr/stop/chase")
local Native = require("lfr/world/native")
local GameUI = require("game_ui")

local t = Text.t

local Stage = { name = "test", shown = true, start = nil :: any, tick = nil :: any, stop = nil :: any }

local PERSON_M, CAR_M, FIRE_M = 18, 9, 20 -- ahead of you
local FREE_M = 2.5 -- around the middle of the car
local FEET_M = 0.8
local HURT = 0.3 -- of their health, services/scan calls less than half of it hurt
local CHECK_S = 2 -- until it is looked at whether it worked
local SOLID_S = 5
local WAYPOINT, COLOR = 0x85C4987B, 0x333FC632 -- as calls/calls
local NOBODY = string.rep("\0", 16)
local SEDAN = "0x3E06C57806FDECD2" -- vise-validate: model-hash; Asterope

type Point = { x: number, y: number, z: number, heading: number }
type Thing = { kind: string, step: string, time: number, at: Point, group: People.Group?, maker: Maker.Maker?, entity: string?, marker: number?, unwanted: boolean }

local NAMES: { [string]: string } = { hurt = "test.hurt.name", dead = "test.dead.name", car = "test.car.name", fire = "test.fire.name" }
local job: Thing? = nil
local made: { Thing } = {}
local marks = 0

-- The calls that can be played, for the page.
Stage.calls = {} :: { { id: string, title: string } }
for _, c in Callouts do
    if Incidents[c.id] ~= nil then
        table.insert(Stage.calls, { id = c.id, title = c.title })
        continue
    end
    for _, s in Scenes do
        if s.id == c.id then
            table.insert(Stage.calls, { id = c.id, title = c.title })
        end
    end
end
Stage.chosen = 1

local function tell(id: string, values: { [string]: any }?)
    Events.emit("notice", { topic = "test", id = id, values = values })
end

local function ahead(me: string, m: number): Point?
    local x, y, z = Native.position(me)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", Native.vehicle(me) or me)
    if x == nil or y == nil or z == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number" then
        return nil
    end
    local long = math.sqrt(fx * fx + fy * fy)
    if long < 0.1 then
        return nil
    end
    fx, fy = fx / long, fy / long
    local ok_h, heading = Native.call("MISC::GET_HEADING_FROM_VECTOR_2D", "f32,f32->f32", fx, fy) -- in the game's own unit
    return { x = x + fx * m, y = y + fy * m, z = z - 1, heading = if ok_h and type(heading) == "number" then heading else 0 }
end

local function unmark(thing: Thing)
    if thing.marker ~= nil then
        pcall(GameUI.remove_blip, thing.marker)
        thing.marker = nil
    end
end

local function mark(thing: Thing, entity: string)
    local x, y, z = Native.position(entity)
    if x ~= nil and y ~= nil and z ~= nil then
        thing.marker = GameUI.blip({ coords = { x = x, y = y, z = z }, style = WAYPOINT, color = COLOR })
    end
end

-- Gives up a job, or gives back what is there. remove: it goes away, unless a crew works on it.
local function drop(thing: Thing, remove: boolean)
    unmark(thing)
    local m = thing.maker
    if m ~= nil then
        Maker.cancel(m) -- does nothing once it is complete, and then the car is ours
        thing.entity = thing.entity or (if m.step == "ready" then m.car else nil)
        thing.maker = nil
    end
    local entity = thing.entity
    if entity == nil and thing.group ~= nil then
        People.release(thing.group, nil)
    elseif entity ~= nil and Native.exists(entity) and Scan.held[entity] == nil then
        if remove and Native.vehicle(State.now.player.ped or "") ~= entity then
            Native.delete(entity)
        else
            Native.let_go(entity)
        end
    end
    thing.group, thing.entity = nil, nil
end

local function failed(thing: Thing, why: string)
    Log.info(string.format("test: %s: not made, %s", thing.kind, why))
    drop(thing, true)
    job = nil
    if not thing.unwanted then
        tell("test.failed")
    end
end

local function ready(thing: Thing, entity: string)
    thing.step, thing.time = "check", 0
    mark(thing, entity)
end

local function person(thing: Thing, me: string, dt: number)
    local g = thing.group :: People.Group
    local step = People.tick(g, me, dt)
    if step == "failed" then
        thing.group = nil
        failed(thing, "no room for a person")
        return
    end
    local ped = if step == "ready" then People.of(g, "test") else nil
    if ped == nil then
        return
    end
    thing.entity = ped
    local _, most = Work.health(ped)
    local left = if thing.kind == "dead" then 0 else math.floor((most or 200) * HURT)
    Native.call("ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->", ped, left, NOBODY, false, false)
    ready(thing, ped)
end

-- The maker holds it in the air over you. It is put down once the ground there is loaded.
local function car(thing: Thing, me: string, dt: number)
    local m = thing.maker :: Maker.Maker
    if m.step ~= "ready" then
        Maker.tick(m, me, dt)
        if m.step == "failed" then
            thing.maker = nil
            failed(thing, m.why or "the game did not make the car")
        end
        thing.time = 0
        return
    end
    local body = m.car
    if body == nil or not Native.exists(body) then
        thing.maker = nil
        failed(thing, "the car is gone again")
        return
    end
    thing.entity = body
    if thing.unwanted then
        job = nil
        drop(thing, true)
        return
    end
    local p = thing.at
    local z = Ground.at(p.x, p.y, p.z)
    if z == nil or Ground.indoors(p.x, p.y, z + 1) or Ground.taken(p.x, p.y, z + 1, FREE_M, me) then
        if thing.time > SOLID_S then
            failed(thing, "no room for a car there")
        end
        return
    end
    thing.maker = nil
    Native.place(body, p.x, p.y, z + FEET_M)
    Native.call("ENTITY::SET_ENTITY_HEADING", "h,f32->", body, p.heading)
    Native.freeze(body, false)
    Native.call("VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", body, false, 0, false)
    if thing.kind == "fire" then
        -- VISE's notes give the kinds of the three numbers, not what they mean. The check below says whether it burns.
        Native.call("FIRE::START_ENTITY_FIRE", "h,f32,i32,i32->", body, 1, 0, 0)
    end
    ready(thing, body)
end

local function check(thing: Thing)
    local entity = thing.entity
    if entity == nil or not Native.exists(entity) then
        failed(thing, "it is gone again")
        return
    end
    local good = true
    if thing.kind == "fire" then
        good = Work.burns(entity)
    elseif thing.kind == "dead" then
        good = Work.dead(entity)
    elseif thing.kind == "hurt" then
        good = not Work.dead(entity)
    end
    local now, most = Work.health(entity)
    local x, y = Native.position(entity)
    Log.info(string.format("test: %s at %.0f, %.0f, as wanted: %s, health %s of %s, down %s, burns %s", thing.kind, x or 0, y or 0,
        tostring(good), tostring(now), tostring(most), tostring(thing.kind ~= "car" and thing.kind ~= "fire" and Work.down(entity)), tostring(Work.burns(entity))))
    job = nil
    table.insert(made, thing)
    tell(if good then "test.ready" else "test.odd", { what = t(NAMES[thing.kind]) })
end

local AWAY: { [string]: number } = { hurt = PERSON_M, dead = PERSON_M, car = CAR_M, fire = FIRE_M }

local function make(kind: any)
    local me = State.now.player.ped
    local far = AWAY[kind]
    if far == nil or me == nil or not State.now.duty.on then
        return
    elseif job ~= nil then
        tell("test.busy")
        return
    end
    local at = ahead(me, far)
    if at == nil then
        tell("test.failed")
        return
    end
    local thing: Thing = { kind = kind, step = "make", time = 0, at = at, group = nil, maker = nil, entity = nil, marker = nil, unwanted = false }
    if kind == "hurt" or kind == "dead" then
        thing.group = People.new(at.x, at.y, { "test" }, math.random)
    else
        thing.maker = Maker.new({ id = "test", name = "test", model = SEDAN }, nil, { plain = { parts = {} } })
    end
    job = thing
    Log.info("test: " .. kind .. " asked for")
    tell("test.wait")
end

-- at_once: there will be no more ticks. Otherwise a car that is still being made is finished first and then removed: one the
-- game was asked for and that was not found yet would fall down next to you.
local function clear(remove: boolean, at_once: boolean?)
    local j = job
    if j ~= nil and j.maker ~= nil and not at_once then
        j.unwanted = true
    elseif j ~= nil then
        job = nil
        drop(j, remove)
    end
    for _, thing in made do
        drop(thing, remove)
    end
    table.clear(made)
    Chase.sure = false
end

-- For whoever reads the log afterwards: here something happened.
local function note()
    marks += 1
    local now = State.now
    local x, y, z = Native.position(now.player.ped or "")
    Log.info(string.format("test: MARK %d at %.0f, %.0f, %.0f, stop %s, chase %s, call %s, custody %s, backup %d", marks, x or 0, y or 0, z or 0,
        tostring(now.stop.driver ~= nil), tostring(now.stop.chase), tostring(now.call.stage), tostring(now.custody.on), now.backup.units))
    tell("test.marked", { n = marks })
end

function Stage.busy(): boolean
    return job ~= nil or #made > 0
end

function Stage.start()
    if not Stage.shown then
        return
    end
    Events.on("test.make", make)
    Events.on("test.clear", function()
        clear(true)
        tell("test.cleared")
    end)
    Events.on("test.mark", note)
    Events.on("test.call", function()
        local call = Stage.calls[Stage.chosen]
        if call ~= nil then
            Log.info("test: call " .. call.id)
            Events.emit("call.test", call.id)
        end
    end)
    Events.on("duty.changed", function(e: any)
        if not e.on then
            clear(false)
        end
    end)
end

function Stage.tick(dt: number)
    for i = #made, 1, -1 do -- a crew took it along, or it is far behind you
        local entity = made[i].entity
        if entity == nil or not Native.exists(entity) then
            unmark(made[i])
            table.remove(made, i)
        end
    end
    local thing, me = job, State.now.player.ped
    if thing == nil then
        return
    elseif me == nil or Native.is_dead(me) then
        failed(thing, "you are dead")
        return
    end
    thing.time += dt
    if thing.step == "check" then
        if thing.time >= CHECK_S then
            check(thing)
        end
    elseif thing.group ~= nil then
        person(thing, me, dt)
    else
        car(thing, me, dt)
    end
end

function Stage.stop(reason: string)
    if reason ~= "shutdown" then
        clear(true, true)
    end
end

return Stage
