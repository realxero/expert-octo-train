--!nonstrict
-- Local simulated lock-on selection. No callbacks from the UI own game state.
local T = require("vise_test")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local State = require("lfr/core/state")
local Settings = require("lfr/core/settings")
local Street = require("lfr/contacts/street")
local Focus = require("lfr/contacts/focus")
local GameUI = require("game_ui")
local Lookup = require("lfr/stop/lookup")
local Known = require("lfr/stop/known")
local Text = require("lfr/core/text")
local now = State.now
local me, near, far = T.handle(1), T.handle(2), T.handle(3)
local x, focus, down, blocked, hidden, refused, speech, notice, generation, shown, picked, removed, masks, nextId
local changed, old, forbidden, pressed
local model = "0xF100"
Native.exists = function(h) return x[h] ~= nil end
Native.model = function(h) return if h == far then model else "0xF200" end
Native.position = function(h) return x[h], 0, 4 end
Nearby.people = function() return { near, far } end
GameUI.is_menu_open = function() return hidden end
GameUI.menu = function() error("a focus selection must not open a second menu") end
Native.call = function(name, sig, h, arg, a, b)
    if name == refused then return false end
    if name == "PLAYER::GET_PLAYER_INTERACTION_TARGET_ENTITY" then
        T.equal(sig, "i32,buf,b,b->b")
        T.equal(h, 0); T.equal(a, false); T.equal(b, false)
        if focus then buffer.writestring(arg, 0, focus) end
        return true, focus ~= nil
    end
    if name == "PAD::IS_CONTROL_PRESSED" then return true, down == arg end
    if name == "PAD::DISABLE_CONTROL_ACTION" then
        T.truthy(arg == 0xF63A17F9 or arg == 0x26A18F47 or arg == 0x09A92B8B)
        masks += 1
        return true
    end
    if name == "ENTITY::IS_ENTITY_A_PED" or name == "PED::IS_PED_HUMAN" then return true, name ~= forbidden end
    if name == "PED::IS_PED_A_PLAYER" or name == "PED::_IS_PED_A_COP" or name == "ENTITY::IS_ENTITY_A_MISSION_ENTITY"
        or name == "PED::IS_PED_DEAD_OR_DYING" or name == "PED::IS_PED_SHOOTING" then return true, name == forbidden end
    if name == "PED::GET_VEHICLE_PED_IS_USING" then return true, string.rep("\0", 16) end
    if name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return true, name ~= forbidden end
    return false
end
local provider = {
    generation = function() return generation end,
    group = function(title, labels)
        T.equal(title, Text.t("focus.police"))
        T.truthy(shown == nil and #labels >= 1 and #labels <= 3)
        if refused == "group" then return false end
        nextId += 1
        shown = { id = nextId, labels = labels }
        return nextId
    end,
    group_poll = function(id)
        T.equal(id, shown.id)
        if refused == "poll" then return false end
        if not picked then return 0 end
        local row = picked
        picked, shown = nil, nil
        if changed then focus = near end
        return row
    end,
    group_close = function(id)
        T.truthy(shown and id == shown.id and id ~= old)
        removed += 1
        shown = nil
        return true
    end,
}
Focus.provider = function() return provider end
Focus.busy = function() return blocked end
Events.on("speech", function(s) table.insert(speech, { who = now.call.with, text = s.body, reply = s.reply }) end)
Events.on("notice", function(e) notice = e.id end)
Street.start()

local function run(n)
    for _ = 1, n do now.clock += 0.1; Street.tick(0.1) end
end
local function fresh()
    T.wait(0)
    Settings.set("native_npc_only", false)
    Events.emit("duty.changed", {})
    Settings.set("focus_contact", false)
    Street.tick(10)
    x, focus, down = { [me] = 0, [near] = 1, [far] = 2.6 }, far, 0xF8982F00
    blocked, hidden, changed, refused, forbidden, old = false, false, false, nil, nil, nil
    speech, notice, generation, shown, picked, removed, masks, nextId = {}, nil, 1, nil, nil, 0, 0, 0
    now.player.ped, now.player.visible, now.duty.on = me, true, true
    now.stop.driver, now.stop.chase, now.stop.acting, now.call.stage, now.custody.on = nil, nil, false, nil, false
    model = "0xF100"
    Street.random = function() return 0.5 end
    Settings.set("focus_contact", true)
end

T.test("focus: hold on a specific civilian, ask their name and see their voluntary ID", function()
    fresh()
    local p = Known.of(far, model, nil).person
    p.license = "license.valid"
    run(1)
    T.equal(shown, nil)
    run(3)
    T.equal(shown.labels[1], Text.t("focus.name"))
    T.equal(now.call.with, nil)
    picked = 1
    run(1)
    T.equal(speech[1].who, far)
    T.equal(now.call.with, far)
    run(12)
    T.equal(shown.labels[1], Text.t("focus.id"))
    picked = 1
    run(1)
    T.equal(Lookup.holds(), p)
    T.equal(speech[2].who, far)
    run(12)
    T.equal(shown.labels[3], Text.t("focus.leave"))
    down = nil
    run(1)
    T.equal(shown, nil); T.equal(now.call.with, nil); T.equal(now.call.talking, false)
    T.truthy(masks > 0)
    local count = masks
    run(2); T.equal(masks, count)
end)

T.test("focus: no routing to a nearer pedestrian when aim changes during selection", function()
    fresh()
    down = 0xF84FA74F
    run(4)
    T.truthy(shown)
    changed, picked = true, 2
    run(1)
    T.equal(#speech, 0); T.equal(now.call.with, nil)
    run(1)
    T.equal(shown, nil)
    run(3); T.truthy(shown)
    picked, changed = 2, false
    run(1)
    T.equal(speech[1].who, near)
    focus = far
    run(1); T.equal(now.call.with, nil)
    T.equal(#speech, 1)
end)

T.test("focus: game-only voices greet the selected person once and leave their ID statement intact", function()
    fresh()
    Settings.set("native_npc_only", true)
    run(4)
    picked = 1
    run(1)
    T.equal({ #speech, speech[1].who, speech[1].reply }, { 2, far, "hello" })
    T.truthy(string.find(speech[2].text, "Sure, I'm ", 1, true))
    T.equal(speech[2].reply, nil)
    run(12)
    picked = 1
    run(1)
    T.equal(#speech, 3)
    run(12)
    picked = 3
    run(1)
    T.equal({ #speech, speech[4].who, speech[4].reply }, { 4, far, "bye" })
    T.equal(now.call.with, nil)
    Settings.set("native_npc_only", false)
end)

T.test("focus: declines and dropping the hold before selection do not claim a guest", function()
    fresh()
    run(4)
    down = nil
    run(1)
    T.equal(shown, nil); T.equal(removed, 1)
    down = 0xF8982F00
    run(4)
    Street.random = function() return 0 end
    picked = 1
    run(1)
    T.equal(#speech, 1); T.equal(now.call.with, nil)
    T.truthy(string.find(speech[1].text, Text.t("street.decline"), 1, true))
    run(5); T.equal(shown, nil)
end)

T.test("focus: locked or unsafe candidates never acquire a prompt", function()
    for _, query in { "ENTITY::IS_ENTITY_A_PED", "PED::IS_PED_HUMAN", "PED::IS_PED_A_PLAYER",
        "PED::_IS_PED_A_COP", "ENTITY::IS_ENTITY_A_MISSION_ENTITY", "PED::IS_PED_DEAD_OR_DYING",
        "PED::IS_PED_SHOOTING", "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" } do
        fresh()
        forbidden = query
        run(5)
        T.equal(shown, nil, query); T.equal(masks, 0)
        forbidden, refused = nil, query
        run(5)
        T.equal(shown, nil, query)
    end
end)

T.test("focus: lost eligibility closes only the current group and releases controls", function()
    for _, why in { "menu", "off", "call", "missing", "far", "model", "setting", "blocked", "poll", "stop", "car", "read" } do
        fresh()
        run(4)
        T.truthy(shown)
        local n = masks
        if why == "menu" then hidden = true
        elseif why == "blocked" then blocked = true
        elseif why == "off" then now.duty.on = false
        elseif why == "call" then now.call.stage = "offered"
        elseif why == "missing" then x[far] = nil
        elseif why == "far" then x[far] = 4
        elseif why == "model" then model = "0xAB"
        elseif why == "setting" then Settings.set("focus_contact", false)
        elseif why == "poll" then refused = "poll"
        elseif why == "stop" then now.stop.driver = near
        elseif why == "car" then refused = "PED::GET_VEHICLE_PED_IS_USING"
        else refused = "PLAYER::GET_PLAYER_INTERACTION_TARGET_ENTITY" end
        run(1)
        T.equal(shown, nil, why); T.equal(#speech, 0); T.equal(masks, n, why)
    end
end)

T.test("focus: generation change, unavailable provider and unload do not retain old prompts", function()
    fresh()
    run(4)
    old, shown, generation = shown.id, nil, 2
    run(1)
    T.equal(removed, 0)
    run(3)
    T.truthy(shown and shown.id ~= old)
    fresh()
    refused = "group"
    run(8)
    T.equal(shown, nil); T.equal(masks, 0)
    fresh()
    run(4)
    Street.stop("reload")
    T.equal(shown, nil)
    T.equal(removed, 1)
end)
