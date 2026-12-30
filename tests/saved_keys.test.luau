--!nonstrict
-- The player's own key, read from the save file at the start.
local T = require("vise_test")

T.test("a saved key replaces the default one", function()
    T.fake("PLAYER::PLAYER_PED_ID", "h", 1)
    T.fake("CAMERA::IS_SCREEN_FADED_IN", "b", true)
    T.storage_seed("lfr", { keybinds = { duty = { key = "F9" } } })
    T.reload("lfr.luau")
    T.wait(1000)
    T.press("F3")
    T.wait(200)
    T.equal(T.log_count("duty: on"), 0)
    T.press("F9")
    T.wait(200)
    T.logged("duty: on")
    T.wait(2000) -- the shift is written, so that nothing is left to write over the next file
end)

T.test("saved keys that collide are not used", function()
    T.storage_seed("lfr", { keybinds = { duty = { key = "F6" } } })
    T.reload("lfr.luau")
    T.wait(1000)
    T.logged("keybinds: saved keys not used, duty and radio both use key F6")
end)
