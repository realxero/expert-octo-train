--!strict
-- Original LFR handler logic. Uses the local stop's exact driver, vehicle and evidence.
-- No attack task, no stars and no changes to ambient dogs. Built-in motion names and
-- breed identifiers were checked against ragetools' vi-data and VISE. See NOTICE.md.
local Types = require("lfr/core/types")
local Events = require("lfr/core/events")
local State = require("lfr/core/state")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Clips = require("lfr/world/clips")
local Walking = require("lfr/world/walking")
local Ground = require("lfr/calls/ground")
local Driving = require("lfr/stop/driving")
local Checks = require("lfr/stop/checks")
local Icons = require("lfr/world/icons")

local K9 = { name = "k9", start = nil :: any, tick = nil :: any, stop = nil :: any }
local MODELS = {
    "0x9358E3A84ADD3C63", -- vise-validate: model-hash; Belgian Malinois
    "0x1CFE14F55D98CE23", -- vise-validate: model-hash; German shepherd
}
local PREFIX = "ambient@scenarios@creatures@land@mammal@dog@medium@"
local SNIFF = vise.joaat(PREFIX .. "sniffing_ground@base")
local SIT = vise.joaat(PREFIX .. "sitting@base")
local BARK = vise.joaat(PREFIX .. "barking_ground@base")
local SIT_IN, SIT_OUT = vise.joaat(PREFIX .. "sitting@stand_enter"), vise.joaat(PREFIX .. "sitting@stand_exit")
local BASE, ENTER, EXIT = vise.joaat("base"), vise.joaat("enter"), vise.joaat("exit")
local now = State.now
type Assignment = { taken: Driving.Taken, checks: Checks.Checks? }
type Point = { x: number, y: number, z: number }
type Pose = { dict: number, clip: number, seconds: number, from: number?, age: number,
    sent: number?, shown: boolean, tried_again: boolean, poll: number }
type Work = {
    job: Assignment, mode: string, phase: string, since: number, clock: number, next: number,
    breed: number, asked: boolean, known: { [string]: boolean }, spot: Point?, dog: string?,
    points: { { number } }, at: number, moving: number, hold: number, found: boolean,
    dicts: { [number]: boolean }, motion: Pose?, marker: number?, mark: number,
    wide: number, rear: number, front: number, response: number, watching: boolean,
}
local assignment: Assignment? = nil
local current: Work? = nil
local parked, toggle, cancel = false, false, false

local function tell(id: string)
    Events.emit("notice", { topic = "k9", id = id, slow = true })
    Log.info("services: " .. id)
end

local function set(w: Work, phase: string)
    w.phase, w.since, w.next = phase, 0, 0
end

function K9.busy(): boolean
    return current ~= nil
end

function K9.label(): string
    return if current ~= nil then "k9.recall" elseif now.stop.chase ~= nil then "k9.pursuit" else "k9.search"
end

local function dist(ped: string, x: number, y: number, z: number): number
    local px, py, pz = Native.position(ped)
    if px == nil or py == nil or pz == nil then return math.huge end
    return math.sqrt((x - px)^2 + (y - py)^2 + (z - pz)^2)
end

local function owned(w: Work, dog: string): boolean
    return Native.exists(dog) and Native.model(dog) == MODELS[w.breed]
end

local function end_pose(w: Work, dog: string)
    local p = w.motion
    w.motion = nil
    if p ~= nil and p.sent ~= nil then Clips.stop(dog, p.dict, p.clip) end
end

-- Some dictionaries take longer than the walk to the first tire.
-- Retry once on a silent drop within this exact pause. An animation
-- cannot prolong the search or substitute for reaching the car.
local function animate(w: Work, dog: string, dt: number)
    local p = w.motion
    if p == nil then return end
    p.age += dt
    if not Settings.get("service_animation") or p.age >= p.seconds then
        end_pose(w, dog)
        return
    end
    local sent = p.sent
    if sent == nil then
        if p.seconds - p.age < 0.35 or not Clips.here(p.dict) then return end
        if Clips.play(dog, p.dict, p.clip, p.seconds - p.age, p.from) then
            p.sent, p.poll = p.age, p.age + 0.14
        else
            Log.info("services: k9 clip refused at " .. tostring(w.at))
            end_pose(w, dog)
        end
    elseif p.age >= p.poll then
        p.poll = p.age + 0.2
        if Clips.plays(dog, p.dict, p.clip) then
            p.shown = true
        elseif p.shown or p.age - sent >= 0.4 then
            if not p.shown and not p.tried_again and p.age + 0.4 < p.seconds then
                Clips.stop(dog, p.dict, p.clip)
                p.sent, p.tried_again = nil, true
            else
                end_pose(w, dog)
            end
        end
    end
end

local function motion(w: Work, dog: string, dict: number, name: number, seconds: number, from: number?)
    end_pose(w, dog)
    if not w.dicts[dict] or not Settings.get("service_animation") then return end
    w.motion = { dict = dict, clip = name, seconds = seconds, from = from, age = 0,
        shown = false, tried_again = false, poll = 0 }
    animate(w, dog, 0)
end

local function forget(w: Work)
    if w.asked then
        Native.call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", MODELS[w.breed])
        w.asked = false
    end
end

local function unmark(w: Work)
    Icons.remove(w.marker)
    w.marker = nil
end

local function close(w: Work)
    unmark(w)
    local dog = w.dog
    if dog ~= nil and owned(w, dog) then
        end_pose(w, dog)
        Native.delete(dog)
    end
    for dict in w.dicts do Clips.drop(dict) end
    forget(w)
    current = nil
end

-- An accepted creation request can arrive after recall. Keep watching the original
-- spot briefly so the late arrival cannot be adopted by another unit or abandoned.
local function recall(w: Work, why: string?)
    if w.phase == "late" or w.phase == "return" then return end
    unmark(w)
    if why ~= nil then tell(why) end
    if w.phase == "find" then
        set(w, "late")
    elseif w.dog ~= nil and owned(w, w.dog) and not Native.is_dead(w.dog) then
        end_pose(w, w.dog)
        local p = w.spot
        if p ~= nil then Walking.to(w.dog, p.x, p.y, p.z, 2, 6) end
        set(w, "return")
    else
        close(w)
    end
end

local function site(me: string): Point?
    local x, y, z = Native.position(me)
    if x == nil or y == nil or z == nil then return nil end
    for i = 1, 8 do
        local angle = i * math.pi / 4
        local sx, sy = Ground.standing(x + 9 * math.cos(angle), y + 9 * math.sin(angle), z)
        if sx == nil or sy == nil then continue end
        local sz = Ground.at(sx, sy, z)
        if sz ~= nil and not Ground.in_view(sx, sy, sz) and not Ground.on_road(sx, sy, sz)
            and not Ground.indoors(sx, sy, sz) and not Ground.taken(sx, sy, sz, 1.2, me) then
            return { x = sx, y = sy, z = sz }
        end
    end
    return nil
end

local function find(w: Work, me: string): string?
    local p = w.spot
    if p == nil then return nil end
    local found: string? = nil
    for _, h in Nearby.people(me) do
        if not w.known[h] and owned(w, h) and dist(h, p.x, p.y, p.z) <= 2.5 then
            if found ~= nil then return nil end -- ambiguous
            found = h
        end
    end
    return found
end

local function make(w: Work, me: string)
    if w.phase == "load" then
        local model = MODELS[w.breed]
        if not w.asked then w.asked = Native.call("STREAMING::REQUEST_MODEL", "u64->", model) end
        local ok, loaded = Native.call("STREAMING::HAS_MODEL_LOADED", "u64->b", model)
        if w.since > 5 then
            forget(w)
            if w.breed < #MODELS then
                w.breed += 1
                set(w, "load")
            else
                recall(w, "k9.failed")
            end
        elseif ok and loaded == true and w.asked and w.next <= 0 then
            w.next = 0.5
            local p = site(me)
            if p == nil then return end
            for _, h in Nearby.people(me) do w.known[h] = true end
            local asked, accepted = Native.call("VISE::_CREATE_PED", "u64,v3,f32->i32", model, p.x, p.y, p.z, 0)
            if asked and accepted == 1 then
                w.spot = p
                set(w, "find")
            end
        end
    elseif w.phase == "find" then
        local dog = find(w, me)
        if dog ~= nil then
            w.dog = dog
            forget(w)
            Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", dog, true, true)
            Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", dog, true)
            Native.call("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", dog, true)
            Native.call("PED::SET_PED_KEEP_TASK", "h,b->", dog, true)
            if Settings.get("service_animation") then
                local need: { number } = if w.mode == "track" then { BARK } else { SNIFF, SIT_IN, SIT, SIT_OUT }
                for _, dict in need do
                    if Clips.ask(dict) then w.dicts[dict] = true end
                end
            end
            tell(if w.mode == "search" then "k9.searching" else "k9.tracking")
            set(w, "work")
        elseif w.since > 5 then
            recall(w, "k9.failed")
        end
    end
end

-- Approach a rear corner first, then walk around the outside of the whole car.
-- Confirm each stop in world space. Time alone can never turn into an alert.
local function route(w: Work, car: string, dog: string): boolean
    local lo, hi = buffer.create(16), buffer.create(16)
    if not Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", w.job.taken.car_model, lo, hi) then return false end
    local wide = math.max(math.abs(buffer.readf32(lo, 0)), buffer.readf32(hi, 0))
    local front, rear = buffer.readf32(hi, 4), buffer.readf32(lo, 4)
    if not (wide >= 0.5 and wide <= 1.7 and front >= 1 and front <= 5 and rear <= -1 and rear >= -5) then return false end
    local x, y, z = Native.position(dog)
    if x == nil or y == nil or z == nil then return false end
    local ok, side, along = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", car, x, y, z)
    if not ok or type(side) ~= "number" or type(along) ~= "number" then return false end
    local a = (wide + 0.85) * (if side > 0 then 1 else -1)
    local b, c = rear - 0.85, front + 0.85
    if along > 0 then b, c = c, b end
    w.wide, w.rear, w.front = wide, rear, front
    w.points = { { a, b }, { a, 0 }, { a, c }, { -a, c }, { -a, 0 }, { -a, b }, { 0, b } }
    return true
end

local function sweep(w: Work, dog: string, dt: number)
    local t, k = w.job.taken, w.job.checks
    if k == nil then recall(w, nil) return end
    if #w.points == 0 and not route(w, t.car, dog) then recall(w, "k9.failed") return end
    local p = w.points[w.at]
    local ok, x, y, z = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", t.car, p[1], p[2], 0)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then recall(w, "k9.failed") return end
    local dx, dy, dz = Native.position(dog)
    if dx == nil or dy == nil or dz == nil then recall(w, "k9.failed") return end
    local away = math.sqrt((dx - x)^2 + (dy - y)^2)
    local close = away <= (if w.moving < 3 then 0.62 else 0.95) and math.abs(dz - z) <= 1.6
    if close then
        -- A car centre can sit much higher than the dog. Verify in the
        -- vehicle's local plane, including that the dog is outside its skin.
        local read, side, along = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3",
            t.car, dx, dy, dz)
        close = read and type(side) == "number" and type(along) == "number"
            and (math.abs(side) > w.wide + 0.12 or along < w.rear - 0.12 or along > w.front + 0.12)
    end
    if not close then
        if w.hold > 0 then
            end_pose(w, dog)
            w.next = 0
        end
        w.hold = 0
        w.moving += dt
        if w.moving > 10 then
            Log.info(string.format("services: k9 stalled at %d %.1fm away", w.at, away))
            recall(w, "k9.failed")
        elseif w.next <= 0 then
            end_pose(w, dog)
            Walking.to_side(dog, t.car, p[1], p[2], 1.5, 5)
            w.next = 2.5
        end
        return
    end
    if w.hold == 0 then
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", dog, 1600)
        local face, fx, fy = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", t.car,
            math.clamp(p[1], -w.wide, w.wide), math.clamp(p[2], w.rear, w.front), 0)
        if face and type(fx) == "number" and type(fy) == "number" then Clips.face(dog, fx - dx, fy - dy) end
        -- Seven different parts of the 8.1-second ground sniff, always
        -- facing the nearest seam or wheel instead of straight ahead.
        motion(w, dog, SNIFF, BASE, 1.45, (w.at - 1) * 0.13)
    end
    w.hold += dt
    if w.hold < 1.35 then return end
    Log.info(string.format("services: k9 checked %d at %.1fm, sniff clip %s", w.at, away,
        tostring(w.motion ~= nil and w.motion.shown)))
    end_pose(w, dog)
    if w.at < #w.points then
        w.at += 1
        w.hold, w.next, w.moving = 0, 0, 0
        return
    end
    local indication = k.case.vehicle_scent()
    if indication == nil then recall(w, "k9.failed") return end
    k.indicated = indication
    if indication then
        if w.dicts[SIT_IN] then
            motion(w, dog, SIT_IN, ENTER, 3)
        else
            motion(w, dog, SIT, BASE, 3.2)
        end
    end
    tell(if indication then "k9.alert" else "k9.clear")
    set(w, "done")
end

-- The marker follows the dog. It never supplies a hidden suspect's live position to CAD.
local function track(w: Work, dog: string)
    local driver = w.job.taken.driver
    local x, y, z = Native.position(dog)
    if x == nil or y == nil or z == nil then recall(w, "k9.failed") return end
    local range = dist(driver, x, y, z)
    if range > 65 then
        recall(w, "k9.failed")
        return
    end
    if range <= 3 then
        local ok, clear = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", dog, driver, true, false)
        if ok and clear == true then
            if not w.watching or w.next <= 0 then
                local dx, dy = Native.position(driver)
                Native.call("TASK::TASK_STAND_STILL", "h,i32->", dog, 1500)
                if dx ~= nil and dy ~= nil then Clips.face(dog, dx - x, dy - y) end
                motion(w, dog, BARK, BASE, 2.733)
                w.next, w.watching = 4, true
            end
            if not w.found then
                w.found = true
                tell("k9.found")
            end
            return
        end
    end
    -- Being close on opposite sides of a wall is not a find. Keep
    -- approaching and end the bark as soon as line of sight is lost.
    if w.watching then
        end_pose(w, dog)
        w.next, w.watching = 0, false
    end
    if w.next <= 0 then
        Native.call("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", dog, driver, 3500, 2, 3)
        w.next = 1.25
    end
end

local function ready(job: Assignment, me: string, track_mode: boolean): boolean
    local t = job.taken
    if not now.duty.on or not now.player.visible or now.player.ped ~= me or now.stop.driver ~= t.driver
        or Native.vehicle(me) ~= nil or Native.is_dead(me)
        or not Native.exists(t.driver) or Native.model(t.driver) ~= t.driver_model or Native.is_dead(t.driver) then
        return false
    end
    local x, y, z = Native.position(me)
    if x == nil or y == nil or z == nil then return false end
    if track_mode then
        return now.stop.chase == "foot" and Native.vehicle(t.driver) == nil and dist(t.driver, x, y, z) <= 65
    end
    if job.checks == nil or not parked or now.stop.chase ~= nil or now.stop.acting or now.custody.on or job.checks.searched.search_vehicle
        or not Native.exists(t.car) or Native.model(t.car) ~= t.car_model or dist(t.car, x, y, z) > 20 then return false end
    local ok, speed = Native.call("ENTITY::GET_ENTITY_SPEED", "h->f32", t.car)
    return ok and type(speed) == "number" and speed >= 0 and speed < 0.45
end

-- Called once when the menu opens. The request repeats the live checks.
function K9.available(): boolean
    local job, me = assignment, now.player.ped
    if current ~= nil or job == nil or me == nil or not now.duty.on or not now.player.visible then return false end
    local k = job.checks
    if now.stop.chase == nil and (k == nil or k.indicated ~= nil or k.searched.search_vehicle) then return false end
    if now.stop.chase ~= nil and (now.stop.chase == "vehicle" or Native.vehicle(me) ~= nil) then return true end
    return ready(job, me, now.stop.chase ~= nil)
end

local function request(me: string?)
    local job = assignment
    if job == nil or me == nil or not now.duty.on or not now.player.visible then tell("k9.unavailable") return end
    local pursuit = now.stop.chase ~= nil
    if not pursuit and job.checks == nil then tell("k9.unavailable") return end
    if not pursuit and job.checks ~= nil and (job.checks.indicated ~= nil or job.checks.searched.search_vehicle) then tell("k9.done") return end
    local wait = pursuit and (now.stop.chase == "vehicle" or Native.vehicle(me) ~= nil)
    if not wait and not ready(job, me, pursuit) then tell("k9.unavailable") return end
    current = { job = job, mode = if pursuit then "track" else "search", phase = if wait then "wait" else "load",
        clock = 0, since = 0, next = 0, breed = 1, asked = false, known = {}, points = {}, at = 1, moving = 0,
        hold = 0, found = false, dicts = {}, mark = 0, wide = 0, rear = 0, front = 0, response = 0, watching = false }
    tell(if wait then "k9.waiting" else "k9.incoming")
end

function K9.start()
    Events.on("k9.bind", function(job: any)
        assignment = if job.checks ~= nil or job.track_only == true then job else nil
        if job.checks ~= nil then job.checks.indicated = nil end
        parked = false
    end)
    Events.on("stop.stage", function(stage: any)
        parked = stage == "parked"
        if stage == nil then assignment, toggle = nil, false end
    end)
    Events.on("k9.request", function() toggle = true end)
    Events.on("services.dismiss", function() cancel = true end)
    Events.on("module.failed", function(name: any)
        if name == K9.name or name == "stop" then K9.stop("failed") end
    end)
end

-- Let a positive indication settle, then let the dog stand up before
-- walking away. Dismissal, a search or a moving car always takes priority.
local function indication(w: Work, me: string)
    local dog, k = w.dog, w.job.checks
    if dog == nil or not owned(w, dog) or Native.is_dead(dog) or not ready(w.job, me, false) then
        recall(w, nil)
    elseif k == nil or not k.indicated or not Settings.get("service_animation") or not w.dicts[SIT_IN] then
        if w.since >= 3 then recall(w, nil) end
    elseif w.since >= 6.3 then
        recall(w, nil)
    elseif w.since >= 4.5 and w.response < 2 then
        w.response = 2
        motion(w, dog, SIT_OUT, EXIT, 1.833)
    elseif w.since >= 3 and w.response == 0 then
        w.response = 1
        motion(w, dog, SIT, BASE, 1.5)
    end
end

function K9.tick(dt: number)
    local w, me = current, now.player.ped
    local asked, dismissed = toggle, cancel
    toggle, cancel = false, false
    if w == nil then
        if asked and not dismissed then request(me) end
        return
    end
    w.since += dt
    w.clock += dt
    w.next -= dt
    local actor = w.dog
    if not asked and not dismissed and w.job == assignment and w.motion ~= nil and actor ~= nil
        and owned(w, actor) and not Native.is_dead(actor) then
        animate(w, actor, dt)
    end
    if w.phase == "late" then
        if me ~= nil and now.player.visible then w.dog = find(w, me) end
        if w.dog ~= nil or w.since > 5 then close(w) end
    elseif w.phase == "return" then
        local dog = w.dog
        if dog == nil or not owned(w, dog) or w.since > 6 or not now.duty.on then close(w) end
    elseif asked or dismissed or w.job ~= assignment or me == nil or not now.duty.on or not now.player.visible then
        recall(w, if asked or dismissed then "k9.cancel" else nil)
    elseif w.phase == "wait" then
        if now.stop.chase == nil then
            recall(w, "k9.cancel")
        elseif now.stop.chase == "foot" and ready(w.job, me, true) then
            set(w, "load")
            w.clock = 0
            tell("k9.incoming")
        end
    elseif w.phase == "done" then
        indication(w, me)
    elseif not ready(w.job, me, w.mode == "track") then
        recall(w, "k9.cancel")
    elseif w.phase == "load" or w.phase == "find" then
        make(w, me)
    else
        local dog = w.dog
        if dog == nil or not owned(w, dog) or Native.is_dead(dog) then
            close(w)
            tell("k9.failed")
        else
            w.mark -= dt
            if w.mark <= 0 then
                local x, y, z = Native.position(dog)
                if x ~= nil and y ~= nil and z ~= nil then
                    w.marker = Icons.follow(w.marker, "k9", 1, x, y, z, Text.t("k9.title"))
                else
                    unmark(w)
                end
                w.mark = 0.5
            end
            if w.mode == "track" then track(w, dog)
            elseif w.clock > 65 then recall(w, "k9.failed")
            else sweep(w, dog, dt) end
        end
    end
end

function K9.stop(reason: string)
    local w = current
    if w ~= nil and reason ~= "shutdown" then
        local me = now.player.ped
        if w.dog == nil and me ~= nil and (w.phase == "find" or w.phase == "late") then w.dog = find(w, me) end
        close(w)
    end
    current, assignment, toggle, cancel, parked = nil, nil, false, false, false
end

return K9 :: typeof(K9) & Types.Module
