--!nonstrict
-- Gates and bystanders, with stand-ins for the game.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Places = require("lfr/duty/places")
local Gates = require("lfr/duty/gates")
local Bystanders = require("lfr/duty/bystanders")
local Models = require("lfr/data/officer_models")

local ME, OFFICER_ME, WALKER, COP, STORY = T.handle(1), T.handle(2), T.handle(3), T.handle(4), T.handle(5)
local WIDE, NARROW = T.handle(6), T.handle(7)
local capri = nil
for _, p in Places.list do if p.id == "capri" then capri = p end end

local at = { [ME] = { capri.x, capri.y }, [WIDE] = { capri.x + 40, capri.y }, [NARROW] = { capri.x + 41, capri.y } }
local in_car, shooting, calls, flags = nil, false, {}, 0x010010C3
local cop_model = next(Models)
Native.exists = function() return true end
Native.is_dead = function() return false end
Native.vehicle = function() return in_car end
Native.position = function(h) local p = at[h] or at[ME] return p[1], p[2], 0 end
Native.model = function(h) return if h == COP then cop_model elseif h == NARROW then "0x2" else "0x1" end
Nearby.people = function() return { WALKER, COP, STORY } end
Native.call = function(name, _, ...)
    local a = { ... }
    table.insert(calls, { name, ... })
    if name == "MISC::GET_MODEL_DIMENSIONS" then
        buffer.writef32(a[3], 0, if a[1] == "0x1" then 6 else 1)
    elseif name == "OBJECT::_REQUEST_SET_DOOR_FLAGS" then
        flags -= 1
    elseif name == "PED::IS_PED_SHOOTING" then
        return true, shooting
    elseif name == "ENTITY::IS_ENTITY_A_MISSION_ENTITY" then
        return true, a[1] == STORY
    elseif name == "PED::_IS_PED_A_COP" then
        return true, a[1] == COP
    end
    return true, nil
end
local function made(name, of)
    local n, last = 0, nil
    for _, c in calls do
        if c[1] == name and (of == nil or c[2] == of) then n, last = n + 1, c end
    end
    return n, last
end

-- the plugin, as far as the script sees it
local ratio, asked = 0, 0
local function hex(h) return (string.gsub(h, ".", function(b) return string.format("%02x", string.byte(b)) end)) end
vise.events.on("lfr:doors", function()
    asked += 1
    vise.events.emit("lfr:doors.answer", string.format("00000000000000AA %08X %d %s;00000000000000BB 01000001 0 %s;", flags,
        ratio, hex(WIDE), hex(NARROW)))
end)
Gates.start()
Bystanders.start()
State.now.player.ped = ME

local OPEN, UNLOCK = "OBJECT::_SET_DOOR_OPEN_RATIO", "OBJECT::_REQUEST_SET_DOOR_FLAGS"

T.test("gates: nothing off duty", function()
    Gates.tick(1)
    T.equal(asked, 0)
    State.now.duty.on = true
end)

T.test("gates: not from far away", function()
    Gates.tick(1)
    T.equal(asked, 1)
    T.equal(made(OPEN), 0)
end)

T.test("gates: close to one it is unlocked and opened, the narrow door next to it is left alone", function()
    in_car = T.handle(9)
    at[ME] = { capri.x + 28, capri.y }
    Gates.tick(1)
    local _, unlock = made(UNLOCK)
    T.equal(unlock, { UNLOCK, "0x00000000000000AA", true, 1, 0, 0 })
    Gates.tick(1)
    T.equal(made(UNLOCK), 1) -- the lock is gone by now
    local n, last = made(OPEN)
    T.equal(n, 2)
    T.equal(last, { OPEN, "0x00000000000000AA", 1, false, 2 })
    ratio = 1000
    Gates.tick(1)
    T.equal(made(OPEN), 2) -- open, nothing more to do
end)

T.test("gates: it closes behind you", function()
    at[ME] = { capri.x + 5, capri.y }
    Gates.tick(1)
    local _, last = made(OPEN)
    T.equal(last, { OPEN, "0x00000000000000AA", 0, false, 2 })
end)

T.test("gates: not when they are switched off, and not anywhere else in the world", function()
    local before = asked
    Settings.set("gates", false)
    Gates.tick(1)
    Settings.set("gates", true)
    at[ME] = { capri.x + 4000, capri.y + 4000 }
    Gates.tick(1)
    T.equal(asked, before)
end)

local PULL, ATTRIBUTE, FLEE = "PED::_SET_PED_CAN_BE_PULLED_OUT_OF_VEHICLE", "PED::SET_PED_COMBAT_ATTRIBUTES",
    "PLAYER::SET_ALL_NEUTRAL_RANDOM_PEDS_FLEE_THIS_FRAME"

T.test("bystanders: nobody pulls you out, also after the change into an officer", function()
    Bystanders.tick(0.1)
    local _, last = made(PULL, ME)
    T.equal(last, { PULL, ME, false })
    State.now.player.ped = OFFICER_ME
    Bystanders.tick(0.1)
    local _, back = made(PULL, ME)
    T.equal(back, { PULL, ME, true })
    local _, now = made(PULL, OFFICER_ME)
    T.equal(now, { PULL, OFFICER_ME, false })
end)

T.test("bystanders: people on the street get timid, officers and story people stay as they are", function()
    T.equal(made(ATTRIBUTE, WALKER), 3)
    T.equal(made(ATTRIBUTE, COP), 0)
    T.equal(made(ATTRIBUTE, STORY), 0)
    Bystanders.tick(2)
    T.equal(made(ATTRIBUTE, WALKER), 3) -- once each
end)

T.test("bystanders: everybody runs after a shot, for a while", function()
    T.equal(made(FLEE), 0)
    shooting = true
    Bystanders.tick(0.1)
    shooting = false
    for _ = 1, 100 do Bystanders.tick(0.1) end
    local n = made(FLEE)
    T.truthy(n > 50 and n < 70)
end)

T.test("bystanders: off duty all of it is undone", function()
    State.now.duty.on = false
    Events.emit("duty.changed", { on = false })
    local _, last = made(PULL, OFFICER_ME)
    T.equal(last, { PULL, OFFICER_ME, true })
    local _, attribute = made(ATTRIBUTE, WALKER)
    T.equal(attribute, { ATTRIBUTE, WALKER, 8, false })
end)
