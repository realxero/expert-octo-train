--!nonstrict
-- The page Test: people and cars for the services, in a stand-in for the game.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Parts = require("lfr/world/car_parts")
local Scan = require("lfr/services/scan")
local Chase = require("lfr/stop/chase")
local Rows = require("lfr/ui/panel_rows")
local GameUI = require("game_ui")
local Stage = require("lfr/test/stage")

local ME = T.handle(1)
local now = State.now
local world, things, told, marks = nil, {}, {}, 0
local made = 0

local function reset()
    if world ~= nil then Events.emit("test.clear"); Stage.stop("reload") end
    world = { taken = false, fireproof = false, never = false, forward = true }
    things = { [ME] = { kind = 2, x = 0, y = 0, z = 4, health = 200 } }
    table.clear(told); table.clear(Scan.held)
    now.player.ped, now.player.visible, now.duty.on = ME, true, true
end
Native.exists = function(h) return things[h] ~= nil end
Native.delete = function(h) things[h] = nil end
Native.is_dead = function(h) return things[h] ~= nil and things[h].health <= 0 end
Native.model = function(h) return things[h] and things[h].model end
Native.vehicle = function(h) return things[h] and things[h].car end
Native.position = function(h) local o = things[h]; if o == nil then return nil, nil, nil end return o.x, o.y, o.z end
Native.place = function(h, x, y, z) local o = things[h]; o.x, o.y, o.z = x, y, z end
Native.freeze = function(h, on) things[h].frozen = on end
Native.let_go = function(h) things[h].given_back = true end
local function near(kind) return function()
    local out = {}
    for h, o in things do if o.kind == kind and h ~= ME then table.insert(out, h) end end
    return out
end end
Nearby.people, Nearby.vehicles = near(2), near(1)
Parts.livery = function() return nil end
Native.call = function(name, _, ...)
    local a = { ... }
    local o = things[a[1]]
    if name == "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD" then buffer.writef32(a[4], 0, 3); return true, true
    elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return world.forward, 0, 1, 0
    elseif name == "MISC::GET_HEADING_FROM_VECTOR_2D" then return true, 0.25
    elseif name == "PATH::IS_POINT_ON_ROAD" or name == "GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD" or name == "PATH::GET_SAFE_COORD_FOR_PED" then return true, false
    elseif name == "INTERIOR::GET_INTERIOR_AT_COORDS" then return true, 0
    elseif name == "MISC::IS_POSITION_OCCUPIED" then return true, world.taken
    elseif name == "STREAMING::HAS_MODEL_LOADED" then return true, not world.never
    elseif name == "VISE::_CREATE_PED" or name == "VISE::_CREATE_VEHICLE" then
        made += 1
        things[T.handle(100 + made)] = { kind = if name == "VISE::_CREATE_PED" then 2 else 1, x = a[2], y = a[3], z = a[4], model = a[1], health = 200 }
        return true, 1
    elseif name == "ENTITY::GET_ENTITY_HEALTH" then return true, o.health
    elseif name == "ENTITY::GET_ENTITY_MAX_HEALTH" then return true, 200
    elseif name == "ENTITY::SET_ENTITY_HEALTH" then o.health = a[2]
    elseif name == "ENTITY::IS_ENTITY_DEAD" then return true, o.health <= 0
    elseif name == "ENTITY::SET_ENTITY_HEADING" then o.h = a[2]
    elseif name == "FIRE::START_ENTITY_FIRE" then o.burns = not world.fireproof
    elseif name == "FIRE::IS_ENTITY_ON_FIRE" then return true, o ~= nil and o.burns == true
    elseif name == "PED::IS_PED_FATALLY_INJURED" or name == "PED::IS_PED_RAGDOLL" then return true, false end
    return true, nil
end
GameUI.blip = function() marks += 1; return marks end
local gone = 0
GameUI.remove_blip = function() gone += 1; return true end
Events.on("notice", function(e) table.insert(told, e.id) end)

local function run(s) for _ = 1, math.ceil(s / 0.05) do now.clock += 0.05; Stage.tick(0.05) end end
local function has(id) return table.find(told, id) ~= nil end
local function one(kind) for h, o in things do if h ~= ME and o.kind == kind then return h, o end end return nil, nil end
Stage.start()

T.test("test page: somebody hurt and somebody dead lie close by, and go again", function()
    for kind, health in { hurt = 60, dead = 0 } do
        reset(); Events.emit("test.make", kind); run(8)
        local _, o = one(2)
        T.truthy(o); T.equal(o.health, health); T.truthy(has("test.ready"))
        T.truthy(math.sqrt(o.x ^ 2 + o.y ^ 2) >= 9)
        T.truthy(Stage.busy()); Events.emit("test.clear"); T.equal(one(2), nil); T.equal(Stage.busy(), false); T.equal(gone, marks)
    end
end)

T.test("test page: a car stands ahead of you, and a burning one further away", function()
    for kind, m in { car = 9, fire = 20 } do
        reset(); Events.emit("test.make", kind); Events.emit("test.make", kind); T.truthy(has("test.busy")); run(12)
        local _, o = one(1)
        T.truthy(o); T.equal(o.y, m); T.equal(o.h, 0.25); T.equal(o.frozen, false); T.equal(o.burns == true, kind == "fire"); T.truthy(has("test.ready"))
    end
    reset(); world.fireproof = true; Events.emit("test.make", "fire"); run(12)
    T.truthy(has("test.odd")); T.equal(has("test.ready"), false)
end)

T.test("test page: where it does not work nothing is left behind", function()
    reset(); world.taken = true; Events.emit("test.make", "car"); run(20)
    T.truthy(has("test.failed")); T.equal(one(1), nil); T.equal(Stage.busy(), false)
    reset(); world.never = true; Events.emit("test.make", "car"); run(15); T.truthy(has("test.failed")); T.equal(Stage.busy(), false)
    reset(); world.forward = false; Events.emit("test.make", "hurt"); T.truthy(has("test.failed")); T.equal(Stage.busy(), false)
    reset(); now.duty.on = false; Events.emit("test.make", "car"); T.equal(Stage.busy(), false)
    for ticks = 1, 40 do -- cleared at any moment while it is made
        reset(); Events.emit("test.make", "car"); run(ticks * 0.1); Events.emit("test.clear"); run(12); T.equal(one(1), nil); T.equal(Stage.busy(), false)
    end
end)

T.test("test page: a crew keeps what it works on, and the end of the shift gives the rest to the game", function()
    reset(); Events.emit("test.make", "car"); run(12)
    local h, o = one(1)
    Scan.held[h] = "tow"; Events.emit("test.clear"); T.truthy(things[h]); T.equal(o.given_back, nil)
    reset(); Events.emit("test.make", "car"); run(12); Chase.sure = true
    local _, again = one(1)
    Events.emit("duty.changed", { on = false }); T.equal(again.given_back, true); T.equal(Chase.sure, false); T.equal(Stage.busy(), false)
end)

T.test("test page: its rows ask for what they say", function()
    reset()
    local pages = Rows.pages(function() end)
    T.truthy(pages.test_page)
    local facts = { vehicle = false, lights = false, stage = nil }
    local asked = nil
    Events.on("call.test", function(id) asked = id end)
    Rows.act("test_which", 3); Rows.act("test_call")
    T.equal(asked, Stage.calls[3].id); T.equal(#pages.test_page.rows[1].options, #Stage.calls)
    Rows.act("test_chase", true); T.equal(Rows.values(pages.test_page, facts).test_chase, true); Rows.act("test_chase", false)
    Rows.act("test_mark"); T.truthy(has("test.marked"))
    now.duty.on = false
    local v = Rows.values(pages.test_page, facts)
    T.equal(v["test_call.enabled"], false); T.equal(v["test_car.enabled"], false)
end)
