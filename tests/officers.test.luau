--!nonstrict
-- Officers around the player on duty. The offline game has no memory to read, so the list of people is given here;
-- the module under test is this file's own copy.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Nearby = require("lfr/world/nearby")
local Officers = require("lfr/duty/officers")

local COP, PLAYER = 0xA49E591C, 0x6F0783F5
local ME, OFFICER = T.handle(1), T.handle(5)

local function last(native, signature)
    local calls = T.calls(native, signature)
    return calls[#calls]
end

local function go(on)
    State.now.duty.on = on
    Events.emit("duty.changed", { on = on })
end

T.test("nothing happens off duty", function()
    T.fake("ENTITY::DOES_ENTITY_EXIST", "b", true)
    Nearby.people = function() return { OFFICER } end
    State.now.player.ped = ME
    Officers.start()
    Officers.tick(1)
    T.assert_not_called("PED::SET_RELATIONSHIP_BETWEEN_GROUPS")
    T.assert_not_called("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS")
end)

T.test("on duty an officer respects you, cannot be hurt by you and does not react", function()
    T.fake("PED::GET_RELATIONSHIP_BETWEEN_PEDS", "u32", 4)
    -- the player first, then the officer, for each check
    T.fake_seq("PED::GET_PED_RELATIONSHIP_GROUP_HASH", "u32", { PLAYER, COP })
    go(true)
    Officers.tick(0.1)
    local set = T.calls("PED::SET_RELATIONSHIP_BETWEEN_GROUPS", "i32,u32,u32")
    T.equal(set[1], { 1, PLAYER, COP })
    T.equal(set[2], { 1, COP, PLAYER })
    T.equal(last("ENTITY::SET_ENTITY_CAN_BE_DAMAGED_BY_RELATIONSHIP_GROUP", "h,b,u32"), { 5, false, PLAYER })
    T.equal(last("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b"), { 5, true })
    T.assert_not_called("TASK::CLEAR_PED_TASKS_IMMEDIATELY")
end)

T.test("one who is fighting you stops, and stays in the car if they are in one", function()
    T.fake("PED::GET_PED_RELATIONSHIP_GROUP_HASH", "u32", COP)
    T.fake("PED::IS_PED_IN_COMBAT", "b", true)
    Officers.tick(1)
    T.equal(last("TASK::CLEAR_PED_TASKS_IMMEDIATELY", "h,b,b")[1], 5)
    T.fake("PED::GET_VEHICLE_PED_IS_USING", "h", 50)
    local before = T.call_count("TASK::CLEAR_PED_TASKS_IMMEDIATELY")
    Officers.tick(1)
    T.equal(T.call_count("TASK::CLEAR_PED_TASKS_IMMEDIATELY"), before)
    T.equal(last("TASK::CLEAR_PED_TASKS", "h,b,b")[1], 5)
    T.fake("PED::IS_PED_IN_COMBAT", "b", false)
end)

T.test("a reload hands over what must be undone", function()
    local kept = State.keep()
    T.equal(#kept.officers.groups, 1)
    T.truthy(kept.officers.marked[OFFICER])
end)

T.test("off duty everything is back as it was", function()
    go(false)
    local set = T.calls("PED::SET_RELATIONSHIP_BETWEEN_GROUPS", "i32,u32,u32")
    T.equal(set[#set - 1], { 4, PLAYER, COP })
    T.equal(set[#set], { 4, COP, PLAYER })
    T.equal(last("ENTITY::SET_ENTITY_CAN_BE_DAMAGED_BY_RELATIONSHIP_GROUP", "h,b,u32"), { 5, true, PLAYER })
    T.equal(last("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b"), { 5, false })
end)

T.test("a civilian is left alone", function()
    T.fake("PED::GET_PED_RELATIONSHIP_GROUP_HASH", "u32", 1234)
    local before = T.call_count("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS")
    go(true)
    Officers.tick(1)
    T.equal(T.call_count("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS"), before)
    go(false)
end)
