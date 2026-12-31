--!nonstrict
local T = require("vise_test")
local Events = require("lfr/core/events")
local State = require("lfr/core/state")
local Nearby = require("lfr/world/nearby")
local Native = require("lfr/world/native")
local Walking = require("lfr/world/walking")
local Clips = require("lfr/world/clips")
local Ground = require("lfr/calls/ground")
local GameUI = require("game_ui")
local K9 = require("lfr/services/k9")

local me, car, driver, dog, pet = T.handle(1), T.handle(2), T.handle(3), T.handle(4), T.handle(5)
local world, k, said, sniff, steps, recalls, spot, made, mark
local now = State.now
Native.exists = function(h) return world[h] ~= nil end
Native.model = function(h) return world[h] and world[h].model end
Native.is_dead = function(h) return world[h].dead end
Native.vehicle = function(h) return world[h].seat end
Native.position = function(h) return world[h].x, world[h].y, 0 end
Native.delete = function(h)
    T.equal(h, dog)
    recalls += 1
    world[h] = nil
end
Nearby.people = function() return if world[dog] then { pet, dog } else { pet } end
Ground.standing = function() return 4, -8 end
Ground.at = function() return 0 end
Ground.in_view = function() return false end
Ground.on_road = function() return false end
Ground.indoors = function() return false end
Ground.taken = function() return false end
Clips.ask = function() return true end
Clips.here = function() return true end
Clips.play = function(h) T.equal(h, dog); sniff += 1; return true end
Clips.plays = function() return true end
Clips.stop = function() end
Clips.drop = function() end
local image
GameUI.map = { sprite = function(_, opts) image = opts.image; return 4 end, style = function() return 8 end }
GameUI.blip = function(opts) mark = opts.style == 8; return 7 end
GameUI.remove_blip = function() mark = false end
Walking.to = function() return true end
Walking.to_side = function(h, c, right, ahead)
    T.equal(h, dog); T.equal(c, car)
    T.truthy(math.abs(right) >= 1.7 or math.abs(ahead) >= 2.7)
    steps += 1
    if not world.stuck then world[h].x, world[h].y = right, ahead end
    return true
end
Native.call = function(n, _, ...)
    local a = { ... }
    if n == "STREAMING::HAS_MODEL_LOADED" then return true, true end
    if n == "VISE::_CREATE_PED" then
        made += 1
        spot = { model = a[1], x = a[2], y = a[3] }
        if not world.late then world[dog] = spot end
        return true, 1
    elseif n == "ENTITY::GET_ENTITY_SPEED" then return true, world.speed
    elseif n == "MISC::GET_MODEL_DIMENSIONS" then
        buffer.writef32(a[2], 4, -2); buffer.writef32(a[3], 4, 2); buffer.writef32(a[3], 0, 1)
    elseif n == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" or n == "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS" then
        return true, a[2], a[3], 0
    elseif n == "TASK::TASK_GO_TO_ENTITY" then
        T.equal(a[1], dog); T.equal(a[2], driver)
        world[dog].x, world[dog].y = world[driver].x - 1, world[driver].y
    elseif n == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return true, true
    elseif a[1] == pet then error("ambient dog was touched") end
    return true
end
Events.on("notice", function(e) said[e.id] = true end)
K9.start()

local function fresh(odour)
    if world then K9.stop("reload") end
    world = { speed = 0, [me] = { x = 4, y = -1 }, [car] = { model = "sedan", x = 0, y = 0 },
        [driver] = { model = "person", x = 0, y = 0, seat = car },
        [pet] = { model = "0x9358E3A84ADD3C63", x = 4, y = -8 } }
    said, sniff, steps, recalls, made, mark = {}, 0, 0, 0, 0, false
    k = { searched = {}, case = { vehicle_scent = function() return odour end } }
    now.player.ped, now.player.visible, now.duty.on = me, true, true
    now.stop.driver, now.stop.chase, now.stop.acting, now.custody.on = driver, nil, false, false
    Events.emit("k9.bind", { taken = { driver = driver, car = car, car_model = "sedan", driver_model = "person" }, checks = k })
    Events.emit("stop.stage", "parked")
end
local function run(n)
    for i = 1, n do
        if i % 30 == 0 then T.wait(0) end
        K9.tick(0.2)
    end
end
local function send()
    Events.emit("k9.request"); run(1)
end

T.test("K-9: checks every side first, indicates only once and recalls without touching the ambient pet", function()
    for _, result in { true, false } do
        fresh(result); send(); run(22)
        T.truthy(steps > 0); T.equal(k.indicated, nil)
        run(100)
        T.equal(k.indicated, result); T.equal(steps, 7)
        T.truthy(said[if result then "k9.alert" else "k9.clear"])
        T.truthy(sniff >= 7); T.equal(recalls, 1); T.truthy(world[pet])
        send(); T.truthy(said["k9.done"]); T.equal(made, 1)
    end
end)

T.test("K-9: incomplete passes and a changed vehicle can never indicate", function()
    for _, why in { "moving", "removed", "stuck", "different", "duty", "dismiss", "search" } do
        fresh(true); send(); run(6)
        if why == "moving" then world.speed = 4
        elseif why == "removed" then world[dog] = nil
        elseif why == "stuck" then world.stuck = true
        elseif why == "different" then world[car].model = "new"
        elseif why == "duty" then now.duty.on = false
        elseif why == "search" then now.stop.acting = true
        else Events.emit("services.dismiss") end
        run(100); T.equal(k.indicated, nil, why); T.equal(K9.busy(), false, why); T.truthy(world[pet])
    end
end)

T.test("K-9: recall between request and readback retires a late dog but not a replacement", function()
    fresh(true); world.late = true; send(); run(2); send()
    world[dog] = spot; run(3)
    T.equal(recalls, 1); T.equal(k.indicated, nil)
    fresh(true); send(); run(4); world[dog].model = "replacement"
    run(3); T.equal(recalls, 0); T.equal(k.indicated, nil); T.truthy(world[dog])
end)

T.test("K-9: waits during the car chase and tracks on foot only until the driver gets back in", function()
    fresh(false)
    now.stop.chase = "vehicle"; world[me].seat = car; Events.emit("stop.stage", "chase")
    send(); run(60); T.equal(made, 0); T.truthy(said["k9.waiting"])
    now.stop.chase, world[driver].seat, world[me].seat = "foot", nil, nil
    run(12); T.equal(image, "lfr/icons/k9.png"); T.truthy(said["k9.found"]); T.truthy(mark); T.equal(k.indicated, nil)
    now.stop.chase, world[driver].seat = "vehicle", car
    run(35); T.equal(K9.busy(), false); T.equal(mark, false); T.equal(recalls, 1)
end)
