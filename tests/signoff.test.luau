--!nonstrict
-- A voluntary end of shift has one confirmation across the key, either menu and the station prompt.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local Duty = require("lfr/duty/duty")

local now = State.now
local me, driver = T.handle(1), T.handle(2)
local dead, ended, restored = false, 0, 0
local notices = {}
Native.player_ped = function() return me end
Native.exists = function() return true end
Native.is_dead = function() return dead end
Native.call = function(name, _, value)
    if name == "PLAYER::SET_MAX_WANTED_LEVEL" and value == 4 then restored += 1 end
    return true, 0
end
Events.on("notice", function(e)
    if e.id == "duty.confirm" then table.insert(notices, e.values.effect) end
end)
Events.on("duty.changed", function(e) if not e.on then ended += 1 end end)
Duty.start()

local function fresh()
    T.wait(0)
    Duty.stop("reload")
    now.player.ped, now.player.visible = me, true
    now.duty.on, now.duty.saved_wanted_cap = true, 4
    now.stop.driver, now.stop.chase, now.custody.on = nil, nil, false
    now.call.stage, now.call.token = nil, nil
    dead, ended, restored = false, 0, 0
    table.clear(notices)
end

T.test("sign-off: free patrol and an offer alone need no confirmation", function()
    for _, offered in { false, true } do
        fresh()
        if offered then now.call.stage = "offered" end
        Events.emit("key.duty")
        T.equal(notices, {}); T.equal(now.duty.on, false); T.equal(ended, 1); T.equal(restored, 1)
    end
end)

T.test("sign-off: the key, menu and station explain the consequence before changing duty", function()
    for _, event in { "key.duty", "duty.toggle", "duty.at_station" } do
        fresh()
        now.stop.driver = driver
        Events.emit(event, { agency = "vcpd" })
        T.equal(notices, { Text.t("duty.confirm.stop") })
        T.equal(now.duty.on, true); T.equal(ended, 0); T.equal(restored, 0)
        Events.emit(event, { agency = "vcpd" }) -- duplicate in the same tick
        T.equal(now.duty.on, true); T.equal(#notices, 1)
        Duty.tick(0.2)
        Events.emit(event, { agency = "vcpd" })
        T.equal(now.duty.on, false); T.equal(ended, 1); T.equal(restored, 1)
    end
end)

T.test("sign-off: a prisoner, a chase and a new stop cannot inherit an earlier confirmation", function()
    fresh()
    now.stop.driver = driver
    Events.emit("key.duty"); Duty.tick(0.5)
    now.stop.chase = "vehicle"
    Events.emit("duty.toggle"); Duty.tick(0.5)
    T.equal(notices[2], Text.t("duty.confirm.chase"))
    now.stop.chase, now.custody.on = nil, true
    Events.emit("key.duty"); Duty.tick(0.5)
    T.equal(notices[3], Text.t("duty.confirm.prisoner"))
    now.stop.driver = T.handle(3)
    Events.emit("key.duty"); Duty.tick(0.5)
    T.equal(#notices, 4)
    Events.emit("stop.stage", nil)
    Events.emit("stop.stage", "pulling_over")
    Events.emit("key.duty"); Duty.tick(0.5)
    T.equal(#notices, 5); T.equal(ended, 0)
    Events.emit("duty.toggle")
    T.equal(ended, 1)
end)

T.test("sign-off: accepted calls are identified by token and an unanswered prompt expires", function()
    fresh()
    now.call.stage, now.call.token = "en_route", 4
    Events.emit("duty.at_station", { agency = "vcpd" })
    T.equal(notices, { Text.t("duty.confirm.call") })
    Duty.tick(0.2); now.call.token = 5
    Events.emit("key.duty"); T.equal(#notices, 2)
    Duty.tick(6)
    Events.emit("key.duty"); T.equal(#notices, 3); T.equal(ended, 0)
    now.call.stage = "on_scene"
    Duty.tick(0.2)
    Events.emit("duty.toggle"); T.equal(ended, 1)
end)

T.test("sign-off: cleanup on death and removal still runs immediately", function()
    fresh()
    now.stop.driver, now.custody.on, dead = driver, true, true
    Events.emit("key.duty")
    T.equal(notices, {}); T.equal(ended, 1); T.equal(restored, 1)
    fresh()
    now.stop.driver, now.custody.on = driver, true
    now.call.stage, now.call.token = "on_scene", 10
    Events.emit("key.duty")
    T.equal(notices, { Text.t("duty.confirm.prisoner") .. " " .. Text.t("duty.confirm.call") })
    Duty.stop("removed")
    T.equal(now.duty.on, false); T.equal(restored, 1)
end)
