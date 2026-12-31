--!nonstrict
-- The radio in your hand while you talk to dispatch, with a stand-in for the game's clips and objects.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local Performance = require("lfr/calls/performance")
local Handheld = require("lfr/duty/handheld")

local ME, RADIO = T.handle(1), T.handle(50)
local MODEL = "0x811A343152CA7CAF"
local INTRO, BASE, OUTRO = 0xDA8F5F53, 0x44E21C90, 0x5D40B28D
local now = State.now
local g = {}
local function fresh()
    Handheld.stop("reload")
    g = { there = true, loaded = true, makes = true, radio = false, playing = nil, played = {}, gun = false, car = nil, push = 0, mps = 0,
        asked = 0, freed = 0, deleted = 0, joined = false }
    now.call.acting = nil
    now.player.ped, now.player.visible, now.duty.on, now.kit.changing, now.custody.on, now.stop.acting = ME, true, true, false, false, false
end
Native.exists = function(h) return h == ME or (h == RADIO and g.radio) end
Native.is_dead = function() return false end
Native.vehicle = function() return g.car end
Native.model = function(h) return if h == RADIO then (g.radio_model or MODEL) else "0xA" end
Native.delete = function(h) T.equal(h, RADIO); g.radio = false; g.deleted += 1 end
Native.call = function(name, _, ...)
    local a = { ... }
    if name == "STREAMING::DOES_ANIM_DICT_EXIST" then return not g.query_refused, g.there
    elseif name == "STREAMING::REQUEST_ANIM_DICT" then g.asked += 1
    elseif name == "STREAMING::REMOVE_ANIM_DICT" then g.freed += 1
    elseif name == "STREAMING::HAS_ANIM_DICT_LOADED" or name == "STREAMING::HAS_MODEL_LOADED" then return true, g.loaded
    elseif name == "WEAPON::IS_PED_ARMED" then return true, g.gun
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then return true, if g.boneless then -1 else 7
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then return true, 1, 2, 3
    elseif name == "VISE::_CREATE_OBJECT" then g.radio = g.makes and not g.late; return true, if g.makes then 1 else 0
    elseif name == "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" then return true, if g.radio then RADIO else nil
    elseif name == "ENTITY::ATTACH_ENTITY_TO_ENTITY" and g.refuse then return false
    elseif name == "ENTITY::ATTACH_ENTITY_TO_ENTITY" then g.joined = a[1] == RADIO and a[2] == ME
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" and g.refused == buffer.readu32(a[2], 0x0C) then return false
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then
        local clip = buffer.readu32(a[2], 0x0C)
        table.insert(g.played, clip)
        if clip ~= g.ignored then g.playing = clip end
    elseif name == "TASK::STOP_ANIM_TASK" then
        if g.playing == a[3] then g.playing = nil end
    elseif name == "ENTITY::IS_ENTITY_PLAYING_ANIM" then return true, g.playing == a[3]
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, g.mps
    elseif name == "PAD::GET_CONTROL_NORMAL" then return true, g.push end
    return true, nil
end
local function run(s) for _ = 1, math.ceil(s / 0.05) do Handheld.tick(0.05) end end
local function say(line) Events.emit("speech", { title = Text.t("call.radio"), body = line }) end
local function mine() say(Text.t("talk.you", { line = "Show me on scene." })) end
local function clean()
    T.equal(g.playing, nil); T.equal(g.radio, false); T.equal(g.asked, g.freed)
end

Handheld.start()

T.test("handheld: up while you talk and dispatch answers, then back on the belt, and nothing stays", function()
    fresh() mine() run(1)
    T.truthy(g.radio and g.joined); T.equal(g.played, { INTRO })
    run(1.5); T.equal(g.played, { INTRO, BASE })
    Events.emit("radio.wait", 4); run(3); T.equal(g.playing, BASE)
    say(Text.t("call.dispatch", { line = "Copy that." })); run(1); T.equal(g.playing, BASE)
    run(3); T.equal(g.playing, OUTRO)
    run(2.5); T.equal(g.played, { INTRO, BASE, OUTRO }); clean()
end)

T.test("handheld: it waits for the voices, which can take longer than the text", function()
    fresh()
    local voice = { over = false, spoken = true }
    Events.emit("speech", { title = Text.t("call.radio"), body = Text.t("talk.you", { line = "Hi." }), voices = { voice } })
    run(8); T.equal(g.playing, BASE)
    voice.over = true; run(0.2); T.equal(g.playing, OUTRO)
    run(2.5); clean()
    fresh(); voice.over = false -- one that never ends
    Events.emit("speech", { title = Text.t("call.radio"), body = Text.t("talk.you", { line = "Hi." }), voices = { voice } })
    run(30); clean()
end)

T.test("handheld: not for dispatch alone, other talk, in a car, with a gun, during an arrest or a search, or when it is switched off", function()
    fresh() say(Text.t("call.dispatch", { line = "Any unit?" })) T.equal(g.asked, 0)
    Events.emit("speech", { title = "Ana", body = Text.t("talk.you", { line = "Hello." }) }) T.equal(g.asked, 0)
    g.car = T.handle(2) mine() T.equal(g.asked, 0)
    fresh() g.gun = true mine() T.equal(g.asked, 0)
    fresh() now.custody.on = true mine() T.equal(g.asked, 0)
    fresh() now.stop.acting = true mine() T.equal(g.asked, 0)
    fresh() Settings.set("radio_animation", false) mine() T.equal(g.asked, 0)
    Settings.set("radio_animation", true)
end)

T.test("handheld: whatever comes between, it is put away", function()
    for _, what in { function() g.gun = true end, function() g.car = T.handle(2) end, function() now.player.visible = false end,
        function() g.playing = nil end, function() Events.emit("module.failed", "handheld") end, function() Handheld.stop("reload") end,
        function() g.push = 1 end, function() now.stop.acting = true end } do
        fresh() mine() run(1)
        T.truthy(g.radio)
        what() run(1)
        clean()
    end
    fresh() mine() run(1) g.push, g.mps = 1, 1.5 run(1) -- you walk, and it lets you
    T.truthy(g.radio)
    Handheld.stop("reload")
end)

T.test("handheld: holster through an officer gesture, then resume for the next radio line", function()
    fresh()
    mine()
    run(0.2)
    T.truthy(g.joined)
    local c = Performance.start(ME, "small", 2.35)
    T.equal(now.call.acting, ME)
    run(0.1)
    T.equal(g.radio, false); T.equal(g.playing, nil)
    mine()
    T.equal(g.asked, 2)
    Performance.stop(c)
    T.equal(now.call.acting, nil)
    mine()
    T.equal(g.asked, 3)
    run(10)
    clean()
end)

T.test("handheld: the radio can materialize after an interrupted draw", function()
    fresh()
    g.late = true
    mine(); run(0.1)
    now.stop.acting = true
    run(0.1)
    now.stop.acting = false
    mine()
    T.equal(g.asked, 1)
    g.radio = true
    run(0.15)
    T.equal(g.deleted, 1)
    T.equal(#g.played, 0)
    clean()
end)

T.test("handheld: loss of the hand, a refused attachment or rejected clip frees the prop", function()
    for _, fail in { "hand", "attach", INTRO, BASE, OUTRO } do
        fresh()
        mine()
        run(0.05)
        g.boneless = fail == "hand"
        g.refuse, g.refused = fail == "attach", fail
        run(9)
        T.equal(g.deleted, 1)
        if fail == "hand" or fail == "attach" then T.equal(#g.played, 0) end
        clean()
        T.wait(0)
    end
end)

T.test("handheld: a changed prop handle is not deleted, and the radio setting takes effect mid-line", function()
    fresh()
    mine(); run(0.2)
    g.radio_model = "other"
    run(0.1)
    T.equal(g.deleted, 0); T.equal(g.playing, nil)
    fresh()
    mine(); run(0.2)
    Settings.set("radio_animation", false)
    run(0.1)
    clean()
    Settings.set("radio_animation", true)
end)

T.test("handheld: an accepted but missing holster clip cannot leave the radio loop playing", function()
    fresh()
    g.ignored = OUTRO
    mine()
    run(9)
    T.equal(g.played, { INTRO, BASE, OUTRO })
    T.equal(g.deleted, 1)
    clean()
end)

T.test("handheld: one refused dictionary query does not disable the next radio call", function()
    fresh()
    g.query_refused = true
    mine(); run(1)
    T.equal(g.asked, 0)
    g.query_refused = false
    mine(); run(9)
    T.equal(g.played, { INTRO, BASE, OUTRO })
    clean()
end)

T.test("handheld: no clips, no radio, or clips that do not load: nothing happens and nothing stays", function()
    fresh() g.loaded = false mine() run(3) clean(); T.equal(g.played, {})
    fresh() g.makes = false mine() run(3) clean(); T.equal(g.played, {})
    fresh() g.there = false mine() run(1) T.equal(g.asked, 0) -- the last one: it is not asked for again
    g.there = true mine() T.equal(g.asked, 0)
end)
