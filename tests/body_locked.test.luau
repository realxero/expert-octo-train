--!nonstrict
-- "Play as an officer" is locked in this version: a saved ON must not start it, from a shift or from the setting.
local T = require("vise_test")
vise.storage.set("settings", { officer_body = true, uniform = false }) -- before the modules load, as in a new game
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Store = require("lfr/core/store")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Body = require("lfr/duty/body")

local ME, OWN = T.handle(1), T.handle(4)
local player, made, moved = ME, 0, 0
local duty, kit = State.now.duty, State.now.kit
Native.exists = function() return true end
Native.delete = function() end
Native.player_ped = function() return player end
Native.vehicle = function() return nil end
Native.model = function() return "x" end
Native.position = function() return 0, 0, 0 end
Native.place = function() end
Native.freeze = function() end
Nearby.people = function() return {} end
Native.call = function(name, _, _, b)
    if name == "VISE::_CREATE_PED" then made += 1 return true, 1
    elseif name == "PLAYER::_CHANGE_PLAYER_TO_PED" then moved += 1 player = b return true, true
    elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, 0, 1, 0
    end
    return true, nil
end
local function run(s)
    for _ = 1, math.ceil(s / 0.05) do
        State.now.player.ped = player
        Body.tick(0.05)
    end
end
local function shift(on)
    duty.on, duty.agency = on, if on then "hpd" else nil
    Events.emit("duty.changed", { on = on })
    run(10)
end
State.now.player.ped, State.now.player.visible = ME, true
Body.start()

T.test("body locked: ON is saved, a shift starts, and nobody is made or changed", function()
    T.equal(Settings.get("officer_body"), true)
    T.equal(duty.on, false)
    for _ = 1, 2 do
        shift(true)
        T.equal({ made, moved, kit.changing, kit.body == nil, player == ME }, { 0, 0, false, true, true })
        shift(false)
    end
end)

T.test("body locked: switched off and on in the middle of a shift, still nothing", function()
    shift(true)
    Settings.set("officer_body", false)
    Settings.set("officer_body", true)
    run(10)
    T.equal({ made, moved, kit.changing }, { 0, 0, false })
    shift(false)
end)

T.test("body locked: what was saved stays saved when another setting changes", function()
    Settings.set("uniform", true)
    Store.flush()
    T.equal(vise.storage.get("settings").officer_body, true)
end)

T.test("body locked: who is in the officer's body already comes back at the end of the shift", function()
    local officer = T.handle(5)
    duty.on, duty.agency, player, moved = true, "hpd", officer, 0
    kit.body = { own = OWN, officer = officer }
    run(5)
    T.equal({ moved, player == officer }, { 0, true }) -- not thrown out in the middle of it
    shift(false)
    T.equal({ moved, player == OWN, kit.body == nil }, { 1, true, true })
    player = ME
end)

T.test("body locked: a setting nobody knows counts as locked", function()
    T.equal({ Settings.locked("officer_body"), Settings.locked("nonsense"), Settings.locked("uniform") }, { true, true, false })
end)

T.test("red control: without the lock the same shift does make an officer", function()
    local entry
    for _, s in require("lfr/data/settings") do if s.id == "officer_body" then entry = s end end
    entry.locked = false
    shift(true)
    entry.locked = true
    T.equal(made, 1)
    shift(false)
end)
