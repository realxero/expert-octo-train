--!nonstrict
-- Player-initiated contacts only. The bystander stays free to leave throughout.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Models = require("lfr/data/people_models")
local Text = require("lfr/core/text")
local Settings = require("lfr/core/settings")
local Known = require("lfr/stop/known")
local Lookup = require("lfr/stop/lookup")
local Street = require("lfr/contacts/street")
local GameUI = require("game_ui")
local now, me, one, two = State.now, T.handle(1), T.handle(2), T.handle(3)
local actors, speech, notices, writes = {}, {}, {}, {}
local list, refuse, no_menu
local function person(name, x)
    return { model = name, x = x, dead = false, cop = false, mission = false, seen = true, shooting = false }
end
Native.exists = function(h) return actors[h] ~= nil end
Native.position = function(h) return -1250 + actors[h].x, -1380, 4 end
Native.model = function(h) return actors[h].model end
Native.call = function(name, _, h, arg)
    if name == refuse then return false end
    local p = actors[h]
    if name == "PED::IS_PED_MALE" then return true, false end
    if name == "PED::_IS_PED_A_COP" then return true, p.cop end
    if name == "ENTITY::IS_ENTITY_A_MISSION_ENTITY" then return true, p.mission end
    if name == "PED::GET_VEHICLE_PED_IS_USING" then return true, p.car or string.rep("\0", 16) end
    if name == "PED::IS_PED_DEAD_OR_DYING" then return true, p.dead end
    if name == "PED::IS_PED_SHOOTING" then return true, p.shooting end
    if name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return true, actors[arg].seen end
    table.insert(writes, name)
    return false
end
Nearby.people = function() return { me, one, two } end
GameUI.menu = function(rows, opts)
    if no_menu then return false end
    list = { rows = rows, opts = opts }
    return true
end
GameUI.close_menu = function() list = nil end
Events.on("notice", function(e) table.insert(notices, e.id) end)
Events.on("speech", function(e) table.insert(speech, { ped = now.call.with, body = e.body, reply = e.reply, fragment = e.fragment, binding = e.binding }) end)
for _, id in { "case.closed", "stop.booked", "stop.ended", "call.over" } do
    Events.on(id, function() table.insert(writes, id) end)
end
Street.start()

local function fresh()
    T.wait(0)
    Settings.set("native_npc_only", false)
    Events.emit("duty.changed", { on = false })
    Street.tick(10)
    table.clear(notices); table.clear(speech)
    now.player.ped, now.player.visible, now.duty.on = me, true, true
    now.stop.driver, now.call.stage, now.custody.on = nil, nil, false
    list, refuse, no_menu = nil, nil, false
    actors[me], actors[one], actors[two] = person("officer", 0), person(Models[1], 2), person(Models[2], 1)
    Street.random = function() return 0.5 end
end
local function request()
    Events.emit("contact.request")
    Street.tick(0.05)
    Street.tick(0.3)
end
local function choose(i)
    local current = list
    T.truthy(current.rows[i].enabled)
    list = nil
    current.opts.on_select(i)
    Street.tick(0.05)
    Street.tick(0.5)
end
local function idle()
    T.equal(list, nil); T.equal(now.call.with, nil); T.equal(now.call.talking, false)
    T.equal(#writes, 0)
end

T.test("street: on request, the nearest eligible passer-by can answer three questions without a record", function()
    fresh()
    Street.tick(6)
    idle()
    request()
    T.equal(now.call.with, two)
    T.equal(#list.rows, 5)
    T.equal(list.rows[4].enabled, false)
    local old = list.opts
    choose(1)
    T.equal(speech[1].ped, two)
    T.equal(list.rows[1].enabled, false)
    T.equal(list.opts.highlight, 2)
    old.on_select(2); old.on_cancel(); Street.tick(0.1)
    T.equal(#speech, 1)
    choose(2)
    T.truthy(string.find(speech[2].body, "Sure, I'm ", 1, true))
    choose(3)
    T.truthy(string.find(speech[3].body, Text.t("street.thanks"), 1, true))
    T.truthy(string.find(speech[3].body, "less than a hundred yards", 1, true))
    T.equal(list.opts.highlight, 4)
    choose(5)
    idle()
    request()
    T.equal(notices[#notices], "street.wait")
end)

T.test("street: give distance and compass directions to the nearest station", function()
    fresh()
    actors[me].x, actors[one].x, actors[two].x = 300, 302, 301
    request()
    choose(3)
    T.truthy(string.find(speech[1].body, "0.2 miles " .. Text.t("way.w"), 1, true))
    choose(5)
    idle()
end)

T.test("street: game-only courtesies are aimed at the guest and never substitute for ID", function()
    fresh()
    Settings.set("native_npc_only", true)
    request()
    T.equal({ speech[1].ped, speech[1].reply }, { two, "hello" })
    Street.random = function() return 0 end
    choose(1)
    T.equal({ speech[2].reply, speech[2].fragment }, { "thanks", true })
    T.truthy(string.find(speech[2].body, Text.t("street.fine"), 1, true))
    choose(2)
    T.equal(speech[3].reply, nil)
    choose(3); choose(5)
    T.equal({ speech[4].reply, speech[5].ped, speech[5].reply }, { "thanks", two, "bye" })
    idle()
    fresh()
    Street.random = function() return 0 end
    request()
    T.equal({ #speech, speech[1].reply, speech[1].fragment }, { 1, "bye", true })
    Settings.set("native_npc_only", false)
    idle()
end)

T.test("street: the voice menu belongs to just one encounter, including a voluntary name", function()
    fresh()
    local Assigned = require("lfr/voice/assigned")
    Settings.set("assigned_replies", true)
    Assigned.receive("15")
    request()
    T.equal(list.rows[6].text, Text.t("voice.assign", { slot = Text.t("voice.unassigned") }))
    choose(6)
    T.equal(list.rows[6].text, Text.t("voice.assign", { slot = "p1" }))
    choose(2)
    T.equal(Assigned.voice(speech[#speech].binding, two, actors[two].model), "p1")
    choose(5)
    idle()
    fresh()
    request()
    T.equal(list.rows[6].text, Text.t("voice.assign", { slot = Text.t("voice.unassigned") }))
    choose(5)
    Assigned.reset()
    Settings.set("assigned_replies", false)
    idle()
end)

T.test("street: declining a conversation or declining to give a name carries no penalty", function()
    fresh()
    Street.random = function() return 0 end
    request()
    T.truthy(string.find(speech[1].body, Text.t("street.decline"), 1, true))
    idle()
    fresh()
    request()
    Street.random = function() return 0 end
    choose(2)
    T.truthy(string.find(speech[1].body, Text.t("street.private"), 1, true))
    T.equal(list.rows[2].enabled, false)
    T.equal(list.rows[4].enabled, false)
    choose(5)
    idle()
end)

T.test("street: missing answers, an officer, a mission, a vehicle or a wall cannot be treated as consent", function()
    for _, field in { "cop", "mission", "car", "dead", "seen", "shooting", "model" } do
        fresh()
        actors[two][field] = if field == "seen" then false elseif field == "model" then "animal" else true
        request()
        T.equal(now.call.with, one, field)
        choose(5)
        idle()
    end
    for _, native in { "PED::_IS_PED_A_COP", "ENTITY::IS_ENTITY_A_MISSION_ENTITY", "PED::GET_VEHICLE_PED_IS_USING",
        "PED::IS_PED_DEAD_OR_DYING", "PED::IS_PED_SHOOTING", "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" } do
        fresh()
        refuse = native
        request()
        idle()
    end
end)

T.test("street: recheck after a selection, close on interference and ignore an old callback", function()
    for _, why in { "walk", "gone", "model", "mission", "officer", "car", "prisoner", "call", "stop", "off" } do
        fresh()
        request()
        local old = list.opts
        if why == "walk" then actors[two].x = 6
        elseif why == "gone" then actors[two] = nil
        elseif why == "model" then actors[two].model = Models[3]
        elseif why == "mission" then actors[two].mission = true
        elseif why == "officer" then now.player.ped = one
        elseif why == "car" then actors[me].car = T.handle(4)
        elseif why == "prisoner" then now.custody.on = true
        elseif why == "call" then now.call.stage = "offered"
        elseif why == "stop" then Events.emit("stop.stage", "pulling_over")
        else Events.emit("duty.changed", { on = false }) end
        if list then choose(2) end
        old.on_select(2)
        Street.tick(0.5)
        T.equal(#speech, 0, why)
        idle()
    end
end)

T.test("street: voluntary ID is the same identity at the window, no file or charge on refusal", function()
    fresh()
    request()
    local p = Known.of(two, actors[two].model, nil).person
    p.license = "license.valid"
    choose(2); choose(4)
    T.equal(Lookup.holds(), p)
    T.equal(Known.of(two, actors[two].model, "car").person, p)
    choose(5); idle()
    fresh(); request(); choose(2)
    Street.random = function() return 0 end
    choose(4); T.equal(Lookup.holds(), nil)
    choose(5); idle()
end)

T.test("street: timeout, failed menu, reload and requests after unload leave no actor or buttons", function()
    fresh()
    no_menu = true; request()
    T.equal(notices[#notices], "street.unavailable")
    idle()
    fresh(); request()
    for _ = 1, 41 do Street.tick(0.5) end
    idle()
    fresh(); request()
    local old = list.opts
    Street.stop("reload")
    old.on_select(1)
    request()
    T.equal(#speech, 0)
    idle()
end)
