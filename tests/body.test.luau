--!nonstrict
-- Playing as an officer: there, along, and back, with stand-ins for the game.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Uniforms = require("lfr/data/uniforms")
local Body = require("lfr/duty/body")

-- Locked in this version, see body_locked.test. The way in and the way back are still tested here.
for _, s in require("lfr/data/settings") do
    if s.id == "officer_body" then s.locked = false end
end

local JASON, OFFICER, CAR = T.handle(1), T.handle(2), T.handle(3)
local player, near, gone, frozen, seen, at, driving = JASON, {}, {}, {}, {}, {}, {}
local groups = {} -- whose side somebody is on
local made, refuse, notices, warped = 0, false, {}, nil
local duty, kit = State.now.duty, State.now.kit
Events.on("notice", function(e) table.insert(notices, e.id) end)

Native.exists = function(h) return not gone[h] end
Native.delete = function(h) gone[h], near = true, {} end
Native.player_ped = function() return player end
Native.vehicle = function(h) return driving[h] end
Native.model = function(h) return if h == OFFICER then Uniforms.hpd.m else "x" end
Native.position = function(h) local p = at[h] or { 0, 0, 0 } return p[1], p[2], p[3] end
Native.place = function(h, x, y, z) at[h] = { x, y, z } end
Native.freeze = function(h, on) frozen[h] = on end
Nearby.people = function() return near end
Native.call = function(name, _, a, b)
    if name == "VISE::_CREATE_PED" then
        made += 1
        near, gone[OFFICER] = { OFFICER }, nil
        return true, 1
    elseif name == "PLAYER::_CHANGE_PLAYER_TO_PED" then
        if refuse then return true, false end
        player = b
        return true, true
    elseif name == "PED::IS_PED_MALE" then return true, true
    elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, 0, 1, 0
    elseif name == "ENTITY::SET_ENTITY_VISIBLE" then seen[a] = b
    elseif name == "PED::SET_PED_INTO_VEHICLE" then warped = a
    elseif name == "PED::GET_PED_RELATIONSHIP_GROUP_HASH" then return true, groups[a] or 0x6F0783F5
    elseif name == "PED::SET_PED_RELATIONSHIP_GROUP_HASH" then groups[a] = b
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
end
State.now.player.ped, State.now.player.visible = JASON, true
Body.start()

T.test("body: off by default", function()
    shift(true)
    run(3)
    T.equal(made, 0)
    T.equal(kit.changing, false)
    shift(false)
    Settings.set("officer_body", true)
end)

T.test("body: you become the officer where you stand, your own character waits unseen and comes along", function()
    at[JASON] = { 5, 6, 7 }
    shift(true)
    T.equal(kit.changing, true)
    run(3)
    T.equal(player, OFFICER)
    T.equal(kit.changing, false)
    T.equal(kit.body.own, JASON)
    T.equal(at[OFFICER], { 5, 6, 7 })
    T.equal(seen[JASON], false)
    T.equal(frozen[JASON], true)
    T.equal(frozen[OFFICER], false)
    T.equal(notices, { "body.on" })
    at[OFFICER] = { 900, 0, 7 }
    run(3)
    T.near(at[JASON][1], 900)
end)

T.test("body: at the end of the shift you are yourself again, in the car you sat in", function()
    driving[OFFICER] = CAR
    shift(false)
    run(1)
    T.equal(player, JASON)
    T.equal(kit.body, nil)
    T.equal(seen[JASON], true)
    T.equal(frozen[JASON], false)
    T.equal(warped, JASON)
    T.truthy(gone[OFFICER])
    driving = {}
end)

T.test("body: your own character is on the same side as before", function()
    shift(true)
    run(3)
    groups[JASON] = 0xA49E591C -- the game put them with the police meanwhile
    shift(false)
    run(1)
    T.equal(player, JASON)
    T.equal(groups[JASON], 0x6F0783F5)
end)

T.test("body: refused on the way back, it is tried again until it works", function()
    shift(true)
    run(3)
    refuse = true
    shift(false)
    run(2)
    T.equal(player, OFFICER)
    T.truthy(kit.body)
    refuse = false
    run(1)
    T.equal(player, JASON)
end)

T.test("body: refused on the way there you stay yourself, and the officer goes", function()
    table.clear(notices)
    refuse = true
    shift(true)
    run(3)
    refuse = false
    T.equal(player, JASON)
    T.equal(kit.changing, false)
    T.equal(notices, { "body.failed" })
    T.truthy(gone[OFFICER])
    shift(false)
    run(1)
end)

T.test("body: the game moves the player itself, after a death for example", function()
    shift(true)
    run(3)
    player = JASON
    run(2)
    T.equal(kit.body, nil)
    T.equal(seen[JASON], true)
    T.truthy(gone[OFFICER])
    shift(false)
    run(1)
end)

T.test("body: taking the mod out mid-shift gives you back at once", function()
    shift(true)
    run(3)
    T.equal(player, OFFICER)
    Body.stop("removed")
    T.equal(player, JASON)
end)
