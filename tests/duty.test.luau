--!nonstrict
local T = require("vise_test")

local function last(native: string, signature: string): any
    local calls = T.calls(native, signature)
    return calls[#calls]
end

local function press_duty()
    T.press("F3")
    T.wait(200)
end

T.test("the mod loads, says so, and touches nothing before you go on duty", function()
    T.fake("PLAYER::PLAYER_PED_ID", "h", 1)
    T.fake("CAMERA::IS_SCREEN_FADED_IN", "b", true)
    T.fake("PLAYER::GET_MAX_WANTED_LEVEL", "i32", 4)
    T.fake("ENTITY::GET_ENTITY_COORDS", "v3", -1250, -1380, 5) -- in Vice City
    T.wait(1000)
    T.logged("lfr: version")
    T.logged("Leonida First Responder is ready. Go on duty: F3")
    T.assert_not_called("PLAYER::SET_MAX_WANTED_LEVEL")
    T.assert_not_called("PLAYER::SET_POLICE_IGNORE_PLAYER")
    T.assert_not_called("MISC::SET_MISSION_FLAG")
    T.assert_not_called("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED")
end)

T.test("F3 with Alt, or P with it, does nothing", function()
    T.hold("ALT")
    T.press("F3")
    T.press("P")
    T.release("ALT")
    T.wait(200)
    T.equal(T.log_count("duty: on"), 0)
end)

T.test("F3 goes on duty: nearest agency, no wanted level, police calm, story paused", function()
    press_duty()
    T.logged("duty: on, Vice City Police Department")
    T.equal(last("PLAYER::SET_MAX_WANTED_LEVEL", "i32")[1], 0)
    T.equal(last("PLAYER::SET_POLICE_IGNORE_PLAYER", "h,b")[2], true)
    T.equal(last("MISC::SET_MISSION_FLAG", "b")[1], true)
    T.assert_called("PLAYER::CLEAR_PLAYER_WANTED_LEVEL")
    T.wait(800)
    T.equal(last("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b")[2], true)
    T.wait(2000)
    T.logged("choose Available for offers or Busy to skip.") -- a new player gets the first steps instead of the plain notice
end)

T.test("stars from before the shift are cleared first, and only then the wanted system goes off", function()
    press_duty() -- off
    T.fake("PLAYER::GET_PLAYER_WANTED_LEVEL", "i32", 2)
    press_duty() -- on, with two stars
    T.wait(1000)
    T.equal(last("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b")[2], false) -- still on: it can clear them
    T.assert_called("LAW::_END_LAW_RESPONSE_FOR_PED")
    T.equal(last("PLAYER::SET_PLAYER_WANTED_LEVEL", "h,i32")[2], 0)
    T.fake("PLAYER::GET_PLAYER_WANTED_LEVEL", "i32", 0)
    T.wait(300)
    T.equal(last("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b")[2], true)
end)

T.test("the protection is set again and again, the game resets it", function()
    local before = T.call_count("PLAYER::SET_MAX_WANTED_LEVEL")
    T.wait(2000)
    local more = T.call_count("PLAYER::SET_MAX_WANTED_LEVEL") - before
    T.truthy(more >= 4 and more <= 8)
end)

T.test("a star that comes up anyway is cleared at once, not at the next turn", function()
    T.fake("PLAYER::GET_PLAYER_WANTED_LEVEL", "i32", 1)
    local before = T.call_count("PLAYER::CLEAR_PLAYER_WANTED_LEVEL")
    T.wait(300)
    T.truthy(T.call_count("PLAYER::CLEAR_PLAYER_WANTED_LEVEL") - before >= 5)
    T.fake("PLAYER::GET_PLAYER_WANTED_LEVEL", "i32", 0)
    T.logged("star(s) came up on duty")
    T.wait(1000)
    T.equal(last("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b")[2], true)
end)

T.test("after a character switch the wanted system watches the old ped again", function()
    T.fake("ENTITY::DOES_ENTITY_EXIST", "b", true)
    T.fake("PLAYER::PLAYER_PED_ID", "h", 2)
    T.wait(1000)
    local freed = false
    for _, c in T.calls("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b") do
        if c[1] == 1 and c[2] == false then freed = true end
    end
    T.truthy(freed)
    T.equal(last("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b"), { 2, true })
end)

T.test("a reload of the script stays on duty without going through it again", function()
    local ons = T.log_count("duty: on,")
    T.reload("lfr.luau")
    T.wait(1500)
    T.logged("duty: still on after the reload")
    T.equal(T.log_count("duty: on,"), ons)
    T.equal(last("PLAYER::SET_MAX_WANTED_LEVEL", "i32")[1], 0)
end)

T.test("F3 again ends the shift and gives back what the game had", function()
    press_duty()
    T.logged("duty: off")
    T.equal(last("PLAYER::SET_MAX_WANTED_LEVEL", "i32")[1], 4) -- the limit from before, also across the reload
    T.equal(last("PLAYER::SET_POLICE_IGNORE_PLAYER", "h,b")[2], false)
    T.equal(last("MISC::SET_MISSION_FLAG", "b")[1], false)
    T.equal(last("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b")[2], false)
    local before = T.call_count("PLAYER::SET_MAX_WANTED_LEVEL")
    T.wait(1000)
    T.equal(T.call_count("PLAYER::SET_MAX_WANTED_LEVEL"), before)
end)

T.test("not on a loading screen, and not dead", function()
    T.fake("CAMERA::IS_SCREEN_FADED_IN", "b", false)
    T.wait(500)
    press_duty()
    T.logged("duty: refused, duty.refused.not_ready")
    T.fake("CAMERA::IS_SCREEN_FADED_IN", "b", true)
    T.fake("PED::IS_PED_DEAD_OR_DYING", "b", true)
    T.wait(500)
    press_duty()
    T.logged("duty: refused, duty.refused.dead")
    T.fake("PED::IS_PED_DEAD_OR_DYING", "b", false)
end)

T.test("not next to the old mod: both would fight over the same keys", function()
    vise.exports.provide("leonida_responder.register_callouts", function() end)
    press_duty()
    T.logged("duty: refused, duty.refused.old_mod")
    vise.exports.revoke("leonida_responder.register_callouts")
end)

T.test("controller: LB + D-pad down toggles duty once", function()
    local ons = T.log_count("duty: on,")
    T.pad_hold("LB")
    T.wait(60)
    T.pad_hold("DPAD_DOWN")
    T.wait(1500)
    T.pad_release("DPAD_DOWN")
    T.pad_release("LB")
    T.wait(200)
    T.equal(T.log_count("duty: on,"), ons + 1)
end)

T.test("controller: D-pad alone or with RB does not touch duty", function()
    local offs = T.log_count("duty: off")
    T.pad_hold("DPAD_DOWN")
    T.wait(800)
    T.pad_release("DPAD_DOWN")
    T.pad_hold("DPAD_RIGHT") -- the game's own Jason & Lucia menu
    T.wait(800)
    T.pad_release("DPAD_RIGHT")
    T.pad_hold("RB")
    T.wait(60)
    T.pad_press("DPAD_DOWN")
    T.wait(200)
    T.pad_release("RB")
    T.wait(200)
    T.equal(T.log_count("duty: off"), offs)
end)

T.test("quick on-off-on shows only the newest message", function()
    T.wait(3000)
    local function count() return T.log_count("notice: ON DUTY") + T.log_count("notice: OFF DUTY") end
    local before = count()
    for _ = 1, 6 do
        T.press("F3")
        T.wait(60)
    end
    T.wait(6000)
    T.truthy(count() - before <= 2)
end)
