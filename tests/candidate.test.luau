--!nonstrict
-- The whole mod as it ships (scripts/lfr.luau), not modules on their own: saved settings, the lock and the plugin's hello.
local T = require("vise_test")
local said = {}
vise.events.on("lfr:lamps", function(text) table.insert(said, text) end)

T.test("whole mod: ON is saved, Alt+P starts the shift, nobody is made or changed", function()
    T.fake("PLAYER::PLAYER_PED_ID", "h", 1)
    T.fake("CAMERA::IS_SCREEN_FADED_IN", "b", true)
    T.fake("ENTITY::DOES_ENTITY_EXIST", "b", true)
    T.fake("ENTITY::GET_ENTITY_COORDS", "v3", -1250, -1380, 5)
    T.fake("ENTITY::GET_ENTITY_FORWARD_VECTOR", "v3", 0, 1, 0)
    T.storage_seed("lfr", { settings = { officer_body = true, uniform = false, loadout = false, patrol_car = false, glow = false } })
    T.reload("lfr")
    T.wait(3000)
    T.hold("ALT") T.press("P") T.release("ALT")
    T.wait(12000)
    T.logged("duty: on, Vice City Police Department")
    T.logged("body: locked in this version")
    T.assert_not_called("VISE::_CREATE_PED")
    T.assert_not_called("PLAYER::_CHANGE_PLAYER_TO_PED")
    T.equal(T.storage_read("lfr").settings.officer_body, true)
end)

T.test("whole mod: the lamps speak version 2, and an old plugin's bare answer is not taken", function()
    T.truthy(#said >= 1)
    for _, text in said do T.truthy(string.match(text, "^hello2 %x+$") ~= nil and #text == 23) end
    vise.events.emit("lfr:lamps.answer", "ready")
    local n = #said
    T.wait(6000)
    T.truthy(#said > n) -- still asking
    T.equal(T.log_count(" error: "), 0)
    T.equal(T.log_count("is switched off"), 0)
end)
