--!nonstrict
-- Simulate dictionary streaming, delayed actor playback and prop contact.
local T = require("vise_test")
local Native = require("lfr/world/native")
local Settings = require("lfr/core/settings")
local Performance = require("lfr/calls/performance")
local actor, prop, other = T.handle(44), T.handle(45), T.handle(46)
local w

local function reset()
    T.wait(0)
    w = { model = "ped", male = true, on = true, speed = 0, loaded = true, showing = true,
        plays = 0, stops = 0, asks = 0, drops = 0, x = 0.1, attempts = 0, collision = true }
end

Settings.get = function(key) T.equal(key, "call_animation"); return w.on end
Native.exists = function(h) return h == actor or h == prop end
Native.model = function(h) return if h == actor then w.model else w.item_model or "prop" end
Native.position = function(h) return 2, 3, 0 end
Native.is_dead = function(h) return w.dead == true end
Native.vehicle = function() return w.car end
Native.call = function(name, _, h, a, ...)
    if name == "STREAMING::DOES_ANIM_DICT_EXIST" then return true, true
    elseif name == "STREAMING::HAS_ANIM_DICT_LOADED" then return true, w.loaded
    elseif name == "STREAMING::REQUEST_ANIM_DICT" then w.asks += 1
    elseif name == "STREAMING::REMOVE_ANIM_DICT" then w.drops += 1
    elseif name == "PED::IS_PED_MALE" then return true, w.male
    elseif name == "PED::IS_PED_RAGDOLL" then return true, w.fallen
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, w.speed
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then
        w.plays += 1
        w.ms = buffer.readi32(a, 0x28)
    elseif name == "TASK::STOP_ANIM_TASK" then w.stops += 1
    elseif name == "ENTITY::IS_ENTITY_PLAYING_ANIM" then return true, w.showing
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then return true, 13
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then
        T.equal(h, actor); T.equal(a, 13)
        if w.x == nil then return false end
        return true, 2 + w.x, 3, 0
    elseif name == "ENTITY::SET_ENTITY_COLLISION" then T.equal(h, prop); w.collision = a
    elseif name == "ENTITY::ATTACH_ENTITY_TO_ENTITY" then
        T.equal(h, prop); T.equal(a, actor)
        w.attempts += 1
        if not w.ignored and not w.refused then w.owner = actor end
        return not w.refused
    elseif name == "ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY" then return true, w.owner == a
    elseif name == "ENTITY::GET_ENTITY_ATTACHED_TO" then return true, w.owner
    elseif name == "ENTITY::DETACH_ENTITY" then w.detached = true; w.owner = nil
    elseif name == "ENTITY::SET_ENTITY_COORDS_NO_OFFSET" then w.returned = true
    end
    return true
end

local function run(c, n)
    for _ = 1, n do Performance.tick(c, 0.1) end
end

T.test("calls: kneel and inspection match the actor, even after a delayed load", function()
    for _, male in { true, false } do
        for _, role in { "kneel", "inspect" } do
            reset()
            w.male, w.loaded = male, false
            local c = Performance.start(actor, role, 2.5)
            local base = if role == "kneel" then "kneel@inspect@ground@" else "stand@inspect@"
            local sex = if male then "male" else "female"
            T.equal(c.dict, vise.joaat("ambient@scenarios@" .. base .. sex .. "_a@average@base"))
            run(c, 5)
            T.equal(w.plays, 0)
            w.loaded = true
            run(c, 5)
            T.truthy(c.checked)
            T.truthy(w.ms > 1800 and w.ms <= 1900)
            run(c, 20)
            T.equal(w.drops, 1); T.equal(c.loaded, false)
        end
    end
end)

T.test("calls: one retry for an unseen stationary cue, never restart interrupted playback", function()
    reset()
    w.showing = false
    local c = Performance.start(actor, "stress", nil)
    run(c, 8)
    T.equal(w.plays, 2)
    w.showing = true
    run(c, 5)
    T.truthy(c.checked)
    w.showing = false
    run(c, 14)
    T.equal(c.loaded, false)
    T.equal(w.plays, 2)
    T.equal(c.interrupted, true)
    T.equal(w.drops, 1)
    Performance.stop(c)
    T.equal(w.drops, 1)
end)

T.test("calls: a threat or moving actor never receives a second start", function()
    for _, role in { "aim", "watch" } do
        reset()
        w.showing, w.speed = false, if role == "aim" then 0 else 1.2
        local c = Performance.start(actor, role, nil)
        run(c, 22)
        T.equal(w.plays, 1); T.equal(w.drops, 1); T.equal(c.checked, false)
    end
end)

T.test("calls: a dropped dictionary, seat, fall, toggle or replacement releases the cue", function()
    for _, reason in { "stream", "car", "fall", "off", "reuse" } do
        reset()
        local c = Performance.start(actor, "fold", nil)
        w.loaded = reason ~= "stream"
        run(c, 5)
        if reason == "car" then w.car = other elseif reason == "fall" then w.fallen = true
        elseif reason == "off" then w.on = false elseif reason == "reuse" then w.model = "changed" end
        run(c, 15)
        T.equal(c.loaded, false); T.equal(w.drops, 1)
        T.equal(w.stops, if reason == "reuse" or reason == "stream" then 0 else 1)
    end
end)

T.test("calls: a small item, handled bag and duffle have distinct clips and contact radii", function()
    local seen = {}
    for _, role in { "small", "bag", "duffle" } do
        reset()
        local c = Performance.start(actor, role, 2.4)
        T.truthy(not seen[c.dict]); seen[c.dict] = true
        T.equal(c.name, vise.joaat(if role == "duffle" then "base" else "rf_base"))
        run(c, 1)
        T.equal(Performance.lift(c, actor, prop), false)
        run(c, 4)
        T.equal(Performance.lift(c, other, prop), false)
        for _, gap in { math.huge, 0 / 0, 2 } do
            w.x = gap
            T.equal(Performance.lift(c, actor, prop), false)
            T.truthy(w.collision)
            run(c, 1)
        end
        w.x = 0.35
        T.equal(Performance.lift(c, actor, prop), role ~= "small")
        run(c, 1)
        w.x = 0.12
        T.equal(Performance.lift(c, actor, prop), role == "small")
        T.equal(w.attempts, 1)
        T.equal(Performance.lift(c, actor, prop), false)
        T.equal(w.attempts, 1)
        Performance.stop(c)
    end
end)

T.test("calls: a missed bone or lost playback leaves the prop alone, refusal restores collision", function()
    reset()
    local c = Performance.start(actor, "small", 2.35)
    run(c, 5)
    w.x = nil
    T.equal(Performance.lift(c, actor, prop), false)
    run(c, 1)
    w.showing, w.x = false, 0.1
    T.equal(Performance.lift(c, actor, prop), false)
    T.equal(w.attempts, 0)
    run(c, 1)
    w.showing, w.refused = true, true
    T.equal(Performance.lift(c, actor, prop), false)
    T.truthy(w.collision)
    run(c, 2)
    T.equal(Performance.lift(c, actor, prop), false)
    T.equal(w.attempts, 1)
    Performance.stop(c)
end)

T.test("calls: pickup distinguishes a delayed transfer from an ignored attachment", function()
    for _, delay in { true, false } do
        reset()
        w.ignored = true
        local c = Performance.start(actor, "bag", 2.4)
        run(c, 4)
        T.equal(Performance.lift(c, actor, prop), false)
        T.equal(c.lifted, false)
        run(c, 2)
        if delay then w.owner = actor end
        T.equal(Performance.lift(c, actor, prop), delay)
        T.equal(c.lifted, delay)
        run(c, 2)
        T.equal(Performance.lift(c, actor, prop), false)
        T.equal(w.attempts, 1)
        if not delay then T.truthy(w.collision and w.returned) end
        Performance.stop(c)
        T.truthy(w.collision and w.detached and w.returned)
        T.equal(w.owner, nil)
    end
end)

T.test("calls: a borrowed or replaced prop stays with its new owner through interruption", function()
    for _, reason in { "parent", "model" } do
        reset()
        local c = Performance.start(actor, "small", 2.4)
        run(c, 4)
        T.truthy(Performance.lift(c, actor, prop))
        if reason == "parent" then w.owner = other else w.item_model = "replacement" end
        Performance.stop(c)
        T.equal(w.detached, nil)
        T.equal(w.returned, nil)
    end
end)

T.test("calls: a dropped gesture restores the item and marks the action interrupted", function()
    reset()
    local c = Performance.start(actor, "duffle", 2.4)
    run(c, 4)
    T.truthy(Performance.lift(c, actor, prop))
    w.showing = false
    run(c, 11)
    T.equal(c.interrupted, true)
    T.equal(w.owner, nil)
    T.truthy(w.collision)
    T.equal(w.plays, 1)
    T.equal(w.drops, 1)
end)
