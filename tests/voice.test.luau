--!nonstrict
-- Who is heard, saying what, from where. The helper, the sound and the game are stand-ins.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Store = require("lfr/core/store")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local Cast = require("lfr/data/voices")
local Voice = require("lfr/voice/voice")
local Log = require("lfr/core/log")

local ME, HIM, HER, OTHER = T.handle(1), T.handle(2), T.handle(3), T.handle(4)
local at, dead, women = {}, {}, {}
local on, heard, moved, stopped, no_sound, dumb = {}, {}, {}, 0, false, false
Native.exists = function(h) return at[h] ~= nil end
Native.is_dead = function(h) return dead[h] == true end
Native.position = function(h) if at[h] == nil then return nil, nil, nil end return at[h], 0, 0 end
local context, requests, accepting, model = 0, {}, true, "dogwood"
local last_context, speech_busy, sex_checks = 0, false, 0
Native.model = function(h) return if at[h] then model else nil end
local face = { there = true, loaded = true, held = 0, moves = {} }
Native.call = function(name, _, h, clip)
    if name == "AUDIO::_GET_PLAYING_SPEECH_CONTEXT" then return true, context
    elseif name == "AUDIO::_GET_LAST_PLAYED_SPEECH_FOR_PED" then return true, last_context
    elseif name == "AUDIO::IS_ANY_SPEECH_PLAYING" then return true, speech_busy
    elseif name == "AUDIO::PLAY_PED_AMBIENT_SPEECH_NATIVE" then
        table.insert(requests, { ped = h, data = clip })
        return true, accepting
    elseif name == "PED::IS_PED_MALE" then sex_checks += 1; if dumb then return false, nil end return true, not women[h]
    elseif string.find(name, "CAMERA::") then return true, 100, 200, 3
    elseif name == "STREAMING::DOES_ANIM_DICT_EXIST" then return true, face.there
    elseif name == "STREAMING::REQUEST_ANIM_DICT" then face.held += 1
    elseif name == "STREAMING::REMOVE_ANIM_DICT" then face.held -= 1
    elseif name == "STREAMING::HAS_ANIM_DICT_LOADED" then return true, face.loaded
    elseif name == "PED::PLAY_FACIAL_ANIM" then table.insert(face.moves, { ped = h, clip = clip }) end
    return true, nil
end
Voice.audio = {
    play_at = function(file, x, _, _, options)
        if no_sound then return nil end
        table.insert(heard, { file = file, x = x, options = options })
        on[#heard] = true
        return #heard
    end,
    playing = function(id) return on[id] == true end,
    stop = function(id) if on[id] then stopped += 1 end on[id] = nil end,
    move = function(id, x) moved[id] = x return true end,
    listener = function() end,
}
Voice.random = function(_, n) return n end

local asked, words = {}, {} -- say: { id, voice, pace, text }, and everything else the plugin was told
vise.events.on("lfr:voice", function(line)
    local id, voice, pace, text = string.match(line, "^say (%S+) (%S+) (%d+) (.+)$")
    if id then table.insert(asked, { id = id, voice = voice, pace = tonumber(pace), text = text }) else table.insert(words, line) end
end)
local function answer(line) vise.events.emit("lfr:voice.answer", line) end
local function made(i, n, of) answer(string.format("%s %d %d %016x.wav 1000", asked[i].id, n or 1, of or 1, i * 16 + (n or 1))) end
Store.set("voice_volume", 70)
Voice.start()
local restored = Voice.volume()

local function run(s) for _ = 1, math.ceil(s / 0.05) do Voice.tick(0.05) end end
local function say(body) local e = { title = "", body = body }; Events.emit("speech", e); return e.voices end
local function file(i, n) return string.format("lfr/voices/made/%016x.wav", i * 16 + (n or 1)) end
local function count(word) local n = 0 for _, w in words do if w == word then n += 1 end end return n end
local function off_duty() State.now.duty.on = false run(0.1) end
local function on_duty() State.now.duty.on = true run(0.1) answer("ready") end
local function fresh()
    vise.wait(0)
    State.now.player.ped, State.now.player.visible = ME, true
    Settings.set("voices", true)
    Settings.set("native_replies", false)
    Settings.set("native_npc_only", false)
    last_context, speech_busy, sex_checks = 0, false, 0
    context, requests, accepting, model = 0, {}, true, "dogwood"
    Voice.stop("test")
    Voice.set_volume(100)
    for _, list in { heard, on, moved, dead, women, asked, words } do table.clear(list) end
    at = { [ME] = 1, [HIM] = 2, [HER] = 3, [OTHER] = 4 }
    women[HER] = true
    stopped, no_sound, dumb = 0, false, false
    face.there, face.loaded = true, true
    table.clear(face.moves)
    State.now.stop.driver, State.now.call.with, State.now.call.token = HIM, nil, nil
    off_duty() on_duty()
    table.clear(words)
end
local function has(list, id) for _, v in list do if v.id == id then return true end end return false end

T.test("voice: the volume setting is restored and scales the next sentence without changing its reach", function()
    fresh()
    T.equal(restored, 70)
    local Rows = require("lfr/ui/panel_rows")
    T.wait(0)
    local page = Rows.pages(function() end).settings_page
    local facts = { vehicle = false, lights = false }
    Rows.act("voice.volume", 6)
    T.equal(Rows.values(page, facts)["voice.volume"], 6)
    T.equal(Store.get("voice_volume"), 50)
    for _, bad in { -1, 105, 3, 0 / 0, "bad" } do Voice.set_volume(bad) end
    T.equal(Voice.volume(), 50)
    local voices = say("Dispatch: Copy.\nDriver: Okay.")
    made(1) made(2) run(0.1)
    T.equal(heard[1].options, { volume = 0.4, near = 8, far = 60 })
    Voice.set_volume(80)
    on[1] = nil run(0.5)
    T.equal(heard[2].options, { volume = 0.8, near = 4, far = 30 })
    T.equal(heard[1].options.volume, 0.4)
    T.truthy(voices[2].spoken and not voices[2].over)
    Voice.set_volume(0)
    T.truthy(voices[1].spoken and voices[1].over)
    T.truthy(not voices[2].spoken and voices[2].over) -- the HUD keeps this caption readable
    T.equal(stopped, 1)
    T.equal(say("Driver: Caption only."), nil)
    T.equal(#asked, 2)
    off_duty()
    T.equal(Rows.values(page, facts)["voice.sample.enabled"], false)
    Rows.act("voice.sample")
    T.equal(#asked, 2)
end)

T.test("voice: test dispatch once, make room for a real line and ignore a late sample", function()
    fresh()
    local Rows = require("lfr/ui/panel_rows")
    Rows.pages(function() end)
    T.equal(Voice.sample_label(), Text.t("voice.play"))
    Rows.act("voice.sample"); Rows.act("voice.sample")
    T.equal(Voice.sample_label(), Text.t("voice.busy"))
    T.equal(#asked, 1); T.equal(asked[1].text, Text.t("lookup.say.sample"))
    T.equal(asked[1].voice, "k1")
    say("Dispatch: Live traffic.")
    T.equal(count("drop"), 1)
    made(1) made(2) run(0.1)
    T.equal(#heard, 1); T.equal(heard[1].file, file(2))
    run(2.5)
    Voice.sample()
    T.equal(#asked, 3)
    made(3) run(0.4)
    T.equal(heard[2].file, file(3))
    T.equal(heard[2].options.volume, 0.8)
end)

T.test("voice: late helper readiness, missing models and mute keep the sample readable without retries", function()
    fresh()
    local captions = {}
    Events.on("speech", function(e)
        if e.title == Text.t("voice.sample") then table.insert(captions, e.body) end
    end)
    off_duty(); answer("ready")
    State.now.duty.on = true; run(0.1)
    T.equal(Voice.sample_label(), Text.t("voice.loading"))
    answer("off voices missing")
    T.equal(Voice.sample_label(), Text.t("voice.text_only"))
    for _ = 1, 10 do Voice.sample() end
    T.equal(captions, { Text.t("call.dispatch", { line = Text.t("lookup.say.sample") }) })
    run(5); answer("ready"); Voice.sample()
    T.equal(#asked, 0); T.equal(count("start"), 1)
    off_duty(); on_duty(); Voice.set_volume(0); run(3)
    Voice.sample()
    T.equal(#captions, 3); T.equal(#asked, 0)
end)

T.test("voice: you and the driver speak one after the other, each from where they are", function()
    fresh()
    local voices = say("You: May I search the vehicle?\nDriver: Okay, go ahead.")
    T.equal(#asked, 2)
    T.equal(asked[1].text, "May I search the vehicle?") T.equal(asked[1].voice, Cast.officer.man[1].id)
    T.equal(asked[2].text, "Okay, go ahead.") T.truthy(has(Cast.person.man, asked[2].voice))
    made(2) run(0.2)
    T.equal(#heard, 0) -- yours comes first
    made(1) run(0.1)
    T.equal(heard[1].file, file(1)) T.equal(heard[1].x, 1)
    T.truthy(voices[1].spoken and not voices[1].over and not voices[2].spoken)
    on[1] = nil run(0.1)
    T.equal(#heard, 1) -- a breath between them
    T.truthy(voices[1].over)
    run(0.4)
    T.equal(heard[2].file, file(2)) T.equal(heard[2].x, 2)
    at[HIM] = 9 run(0.1)
    T.equal(moved[2], 9)
    on[2] = nil run(5)
    T.truthy(voices[2].over) T.equal(#heard, 2)
end)

T.test("voice: the first sentence is heard while the next one is being made", function()
    fresh()
    local voices = say("Driver: One. Two.")
    made(1, 1, 2) run(0.1)
    T.equal(heard[1].file, file(1, 1))
    on[1] = nil run(1)
    T.equal(#heard, 1) T.equal(voices[1].over, false)
    made(1, 2, 2) run(0.1)
    T.equal(heard[2].file, file(1, 2))
    on[2] = nil run(0.1)
    T.truthy(voices[1].over)
end)

T.test("voice: a woman has a woman's voice, also when it is you, and everybody keeps theirs", function()
    fresh()
    women[ME] = true
    State.now.call.with = HER -- at a call it is not the driver who answers
    say("You: What happened here?\nThere was a gator.")
    T.equal(asked[1].voice, Cast.officer.woman[1].id) T.truthy(has(Cast.person.woman, asked[2].voice))
    State.now.call.with = nil
    say("Driver: Hi.")
    State.now.call.with = HER
    say("Me again.")
    T.equal(asked[4].voice, asked[2].voice)
    T.truthy(has(Cast.person.man, asked[3].voice))
end)

T.test("voice: two people of one kind do not sound the same, nor like you", function()
    fresh()
    say("Driver: Hi.")
    State.now.call.with = OTHER
    say("Driver: Hi.")
    T.truthy(asked[1].voice ~= asked[2].voice)
    for _, sex in { "man", "woman" } do
        T.truthy(#Cast.person[sex] >= 2)
        T.equal(has(Cast.person[sex], Cast.officer[sex][1].id), false)
    end
end)

T.test("voice: an unknown civilian voice stays in captions until the game can identify it", function()
    fresh()
    dumb = true
    State.now.call.with = HER
    say("Hello.")
    T.equal(#asked, 0)
    dumb = false
    say("Hi again.")
    T.truthy(has(Cast.person.woman, asked[1].voice))
    dumb = true
    say("Still me.")
    T.equal(asked[2].voice, asked[1].voice)
    model = "different"
    say("New person.")
    T.equal(#asked, 2)
end)

T.test("voice: dispatch is in your ear, with one voice for the shift and the other on the next", function()
    fresh()
    say("Dispatch: Copy, VCPD 12. That call is yours.")
    T.equal(asked[1].voice, "k1") T.equal(asked[1].text, "Copy, VCPD 12. That call is yours.")
    made(1) run(0.1)
    T.equal(heard[1].x, 100)
    on[1] = nil run(0.5)
    Voice.random = function() return 1 end
    say("Dispatch: Still me.") T.equal(asked[2].voice, "k1")
    made(2) run(0.1) on[2] = nil run(0.5)
    off_duty() on_duty()
    say("Dispatch: Hello.") T.equal(asked[3].voice, "k0")
    Voice.random = function(_, n) return n end
end)

T.test("voice: the helper runs on duty, after the last words, and only with the setting on", function()
    fresh()
    say("Dispatch: You're off duty.")
    off_duty()
    T.equal(count("stop"), 0)
    made(1) run(0.1) on[1] = nil run(0.5)
    T.equal(#heard, 1) T.equal(count("stop"), 1)
    T.equal(say("Driver: Hi."), nil)
    State.now.duty.on = true run(7)
    T.equal(count("start"), 3) -- until it answers
    T.equal(say("Driver: Hi."), nil)
    answer("ready") run(7)
    T.equal(count("start"), 3)
    T.truthy(say("Driver: Hi.")) made(2) run(0.1)
    Settings.set("voices", false) run(0.1)
    T.equal(stopped, 1) T.equal(count("stop"), 2)
    T.equal(say("Driver: Hi."), nil)
end)

T.test("voice: without the plugin or the voices everything is only read", function()
    fresh()
    off_duty() table.clear(words)
    State.now.duty.on = true run(200)
    T.equal(count("start"), 30)
    T.equal(say("Driver: Hi."), nil)
    off_duty() table.clear(words)
    State.now.duty.on = true run(0.1)
    answer("off the voices are not downloaded, start get-voices.cmd") run(20)
    T.equal(count("start"), 1)
    T.equal(say("Driver: Hi."), nil)
end)

local function radio(body, marker)
    local e = { title = "Radio", body = body, radio = { marker } }
    Events.emit("speech", e)
    return e.voices[1]
end

T.test("voice: obsolete service updates make room without discarding an unrelated witness", function()
    fresh()
    local tag = { current = true, expires = State.now.clock + 5 }
    local old = radio("Dispatch: A unit is on the way.", tag)
    local witness = say("Driver: I saw it.")[1]
    tag.current = false
    local newest = radio("Dispatch: The unit has arrived.", {current = true, expires = State.now.clock + 6})
    made(1); made(2); made(3)
    run(0.2)
    T.truthy(old.over and not old.spoken and witness.spoken)
    T.equal(heard[1].file, file(2))
    on[1] = nil
    run(0.5)
    T.truthy(newest.spoken)
    T.equal(heard[2].file, file(3))
end)

T.test("voice: stale radio drops on the clock, a playing sentence can finish", function()
    fresh()
    local tag = { current = true, expires = State.now.clock + 1 }
    local live = radio("Dispatch: Responding.", tag)
    local old = radio("Dispatch: Stand by.", tag)
    made(1); made(2); run(0.2)
    State.now.clock += 1.5
    run(0.1)
    T.truthy(live.spoken and not live.over and old.over and not old.spoken)
    on[1] = nil
    run(0.5)
    T.truthy(live.over and #heard == 1)
end)

T.test("voice: a missing radio recording cannot hold up a ready reply for eight seconds", function()
    fresh()
    local late = radio("Dispatch: Stand by.", {current = true, expires = State.now.clock + 6})
    local person = say("Driver: Hello.")[1]
    made(2)
    run(3.1)
    T.truthy(person.spoken and late.over and not late.spoken)
    made(1); run(0.1)
    T.equal(#heard, 1)
end)

T.test("voice: a line that cannot be made, or takes too long, lets the next one through", function()
    fresh()
    local voices = say("You: One.\nDriver: Two.\nYou: Three.")
    answer(asked[1].id .. " failed") made(3) run(0.5)
    T.truthy(voices[1].over and not voices[1].spoken)
    T.equal(#heard, 0)
    run(9) -- the second one never comes
    T.truthy(voices[2].over and not voices[2].spoken)
    T.equal(heard[1].file, file(3))
    answer("somebody-else 1 1 0000000000000001.wav 1000") answer("nonsense") answer(5) -- none of ours
    run(0.1)
    T.equal(#heard, 1)
end)

T.test("voice: the log tells how long a line took, and why one was not heard", function()
    fresh()
    local info, lines = Log.info, {}
    Log.info = function(m) table.insert(lines, m) end
    local function logged(part) for _, l in lines do if string.find(l, part, 1, true) then return true end end return false end
    say("You: One.\nDriver: Two.\nYou: Three.")
    run(1) made(1) run(0.5)
    local timed = logged("officer heard after 1.0 s, made in 1.0 s") or logged("officer heard after 1.1 s, made in 1.0 s")
    answer(asked[2].id .. " failed")
    local cut = logged("person cut short, the helper made 0 of its pieces")
    for _ = 1, 6 do say("You: More.") end
    local full = logged("officer only read, too many lines wait")
    State.now.player.visible = false run(0.1)
    local dropped = logged("waiting or playing dropped")
    State.now.player.visible, State.now.stop.driver = true, nil
    say("Driver: Hi.")
    local nobody = logged("person only read, nobody there to say it")
    Log.info = info
    T.truthy(timed) T.truthy(cut) T.truthy(full) T.truthy(dropped) T.truthy(nobody)
end)

T.test("voice: who dies or goes away falls silent, and a loading screen ends it all", function()
    fresh()
    say("Driver: Hi.") made(1) run(0.1)
    dead[HIM] = true run(0.1)
    T.equal(stopped, 1)
    fresh()
    say("Driver: Hi.") made(1) run(0.1)
    at[HIM] = nil run(0.1)
    T.equal(stopped, 1)
    T.equal(say("Driver: Hi.")[1], nil)
    fresh()
    local voices = say("You: What happened here?\nDriver: Hi.") made(1) made(2) run(0.1)
    State.now.player.visible = false run(0.1)
    State.now.player.visible = true run(1)
    T.equal(#heard, 1) T.equal(stopped, 1) T.equal(count("drop"), 1)
    T.truthy(voices[2].over)
end)

T.test("voice: a sound that never ends is given up, and one that never plays stops it for the shift", function()
    fresh()
    say("Driver: Hi.") made(1) run(5)
    T.equal(stopped, 1)
    fresh()
    no_sound = true
    for i = 1, 3 do say("Driver: Hi.") made(i) run(1) end
    no_sound = false
    T.equal(say("Driver: Hi."), nil)
    off_duty() on_duty()
    T.truthy(say("Driver: Hi."))
end)

local LONG, SHORT = vise.joaat("gm_talking_01_m"), vise.joaat("gm_talking_03_m")
local function lasts(i, ms) answer(string.format("%s 1 1 %016x.wav %d", asked[i].id, i * 16 + 1, ms)) end

T.test("voice: the mouth moves while somebody is heard, as long as the voice, and only theirs", function()
    fresh()
    say("You: Hello.\nDriver: A long story.")
    run(1)
    T.equal(#face.moves, 0) -- not heard yet
    lasts(1, 2000) run(1)
    T.equal(#face.moves, 0) -- that is you
    on[1] = nil lasts(2, 5400) run(0.6)
    T.equal(#face.moves, 1) T.equal(face.moves[1].ped, HIM) T.equal(face.moves[1].clip, LONG)
    run(3)
    T.equal(#face.moves, 1) -- the first clip still plays
    run(1)
    T.equal(#face.moves, 2) T.equal(face.moves[2].clip, SHORT) -- what is left is short
    on[2] = nil run(5)
    T.equal(#face.moves, 2)
end)

T.test("voice: without the clips the voice is heard all the same, and what was loaded is given back", function()
    fresh()
    face.there = false
    say("Driver: Hi.") made(1) run(0.5)
    T.equal(#heard, 1) T.equal(#face.moves, 0) T.equal(face.held, 0)
    fresh()
    face.loaded = false
    say("Driver: Hi.") made(1) run(0.2)
    T.equal(#face.moves, 0) T.equal(face.held, 1)
    face.loaded = true run(0.1)
    T.equal(#face.moves, 1) -- as soon as they are there
    on[1] = nil run(1)
    off_duty()
    T.equal(face.held, 0)
end)

local function courtesy(kind, line)
    local e = { title = "", body = line or "Driver: Hello.", reply = kind }
    Events.emit("speech", e)
    return e.voices
end

T.test("voice: one NPC choice remembers the old switches and leaves other roles audible", function()
    fresh()
    local Rows = require("lfr/ui/panel_rows")
    T.wait(0)
    local page = Rows.pages(function() end).settings_page
    local function mode() return Rows.values(page, { vehicle = false, lights = false })["voice.npc"] end
    T.equal(mode(), 1)
    Settings.set("native_replies", true)
    T.equal(mode(), 2)
    Rows.act("voice.npc", 3)
    Rows.act("voice.npc", "invalid")
    T.equal(mode(), 3)
    T.truthy(Store.get("settings").native_npc_only)
    local lines = say("You: Can I see your ID?\nDriver: My wallet is in the glove box.\nDispatch: Copy.\nCrew: Responding.")
    T.equal(lines[2], nil)
    T.equal({ #asked, asked[1].voice, asked[2].voice, asked[3].voice }, { 3, Cast.officer.man[1].id, "k1", "k0" })
    T.equal({ #requests, face.held }, { 0, 0 })
    Rows.act("voice.npc", 2)
    T.equal(mode(), 2)
    Rows.act("voice.npc", 1)
    T.equal(mode(), 1)
    T.equal(Settings.get("native_replies"), false)
end)

T.test("voice: game only never asks for a synthesized civilian or guesses their identity", function()
    for _, accepts in { false, true } do
        fresh()
        Settings.set("native_npc_only", true)
        dumb, accepting = true, accepts
        local v = courtesy("hello")
        run(1.3)
        T.equal({ #requests, #asked, sex_checks, v[1].spoken, v[1].over }, { 1, 0, 0, false, true })
        T.equal(buffer.readstring(requests[1].data, 0x2C, 16), ME)
        courtesy("consent", "Driver: Yes, you may search.")
        say("Driver: My name is Maria.")
        run(0.1)
        T.equal({ #requests, #asked, #face.moves }, { 1, 0, 0 })
    end
end)

T.test("voice: a missing helper leaves the game's own reply alone", function()
    fresh()
    Settings.set("native_npc_only", true)
    local v = courtesy("friendly")
    answer("off voices missing")
    run(0.05)
    T.equal(buffer.readu32(requests[1].data, 0x10), 0x9123729A)
    context = 0x9123729A
    run(0.2)
    context = 0
    run(0.2)
    T.equal({ v[1].spoken, v[1].over, #asked, #face.moves }, { true, true, 0, 0 })
end)

T.test("voice: game only stops a local civilian and skips any waiting local replies without silencing dispatch", function()
    fresh()
    local v = say("Driver: First.\nDriver: Second.\nDispatch: Copy.")
    made(1); made(2); made(3); run(0.1)
    Settings.set("native_npc_only", true)
    run(0.4)
    T.equal({ #heard, heard[2].file, stopped }, { 2, file(3), 1 })
    T.truthy(v[1].over and not v[1].spoken and v[2].over and not v[2].spoken and v[3].spoken)
end)

T.test("voice: switching from mixed to game only never sends a pending fallback", function()
    fresh()
    Settings.set("native_replies", true)
    local v = courtesy("hello")
    run(0.2)
    Settings.set("native_npc_only", true)
    run(1.2)
    T.equal({ #requests, #asked, v[1].spoken, v[1].over }, { 1, 0, false, true })
end)

T.test("voice: returning driver keeps a local voice on another handle without leaking their ID", function()
    fresh()
    local function driver(ped, key)
        State.now.stop.driver = ped
        Events.emit("speech", { body = "Driver: Hi.", voice_record = key })
        T.equal(asked[#asked].text, "Hi.")
        T.equal(string.find(asked[#asked].id, key, 1, true), nil)
        return asked[#asked].voice
    end
    local first = driver(HIM, "record-A")
    T.truthy(driver(OTHER, "record-B") ~= first)
    T.equal(driver(OTHER, "record-A"), first)
    T.truthy(has(Cast.person.woman, driver(HER, "record-A")))
    model = "replacement"
    T.truthy(driver(HIM, "record-C") ~= first)
end)

T.test("voice: a courtesy fragment keeps the driver's full answer in captions and never voices facts", function()
    local Lines = require("lfr/stop/lines")
    local function marked(stage, suffix)
        local body = "Hello. What's the reason for the stop?"
        Lines.pick("driver", stage, {}, function() return 0 end, {
            { id = "lfr.dialogue.driver." .. suffix, speaker = "driver", stage = stage, text = body },
        })
        local reply, fragment = Lines.reply(stage)
        local e = { body = "Driver: " .. body, reply = reply, fragment = fragment }
        Events.emit("speech", e)
        return e
    end
    fresh()
    Settings.set("native_npc_only", true)
    local e = marked("approach", "by_the_book.approach.any.01")
    T.equal({ e.reply, e.fragment }, { "hello", true })
    run(0.1); context = 0x9C023ECA; run(0.1); context = 0; run(0.1)
    T.equal({ #requests, #asked, e.voices[1].spoken, e.voices[1].over }, { 1, 0, false, true })
    for _, stage in { "questioning", "id_request", "citation", "arrest", "consent" } do
        local none = marked(stage, "by_the_book." .. stage .. ".any.01")
        T.equal(none.reply, nil)
        run(0.1)
    end
    T.equal({ #requests, #asked }, { 1, 0 })
    fresh()
    Settings.set("native_replies", true)
    local full = marked("approach", "by_the_book.approach.any.01")
    run(0.1)
    T.equal({ #requests, asked[1].text }, { 0, string.sub(full.body, 9) })
end)

T.test("voice: a fresh last context catches a short reply between ticks, an old match never counts", function()
    for _, old in { false, true } do
        fresh()
        Settings.set("native_replies", true)
        last_context = if old then 0x697B520F else 0
        local v = courtesy("thanks")
        run(0.05)
        last_context = 0x697B520F
        run(1.0)
        T.equal({ #requests, #asked, v[1].spoken, v[1].over }, { 1, if old then 1 else 0, not old, not old })
    end
end)

T.test("voice: a late game response cancels fallback even while the helper is making it", function()
    fresh()
    Settings.set("native_replies", true)
    local v = courtesy("bye")
    run(1.2)
    T.equal(#asked, 1)
    context = 0x9AE2B3FC
    made(1); run(0.3)
    context = 0; run(0.4)
    T.equal({ #heard, #face.moves, v[1].spoken, v[1].over }, { 0, 0, true, true })
    fresh()
    Settings.set("native_replies", true)
    speech_busy = true
    courtesy("hello"); run(1)
    T.equal({ #requests, #asked }, { 0, 0 })
end)

T.test("voice: a native reply follows the officer, confirms the context and lets the game animate it", function()
    fresh()
    Settings.set("native_replies", true)
    local voices = courtesy("hello", "You: Hello.\nDriver: Hello.")
    T.equal(#asked, 1)
    made(1); run(0.3)
    T.equal(#requests, 0)
    on[1] = nil; run(0.5)
    T.equal(#requests, 1)
    local b = requests[1].data
    T.equal({ requests[1].ped, buffer.len(b), buffer.readu32(b, 0x10), buffer.readu32(b, 0x14),
        buffer.readi32(b, 0x18), buffer.readu32(b, 0x44) }, { HIM, 72, 0x9C023ECA, 0, -1, 0x10101 })
    T.equal(voices[2].spoken, false)
    context = 0x9C023ECA; run(1.2)
    T.equal({ #face.moves, #asked, voices[2].spoken, voices[2].over }, { 0, 1, true, false })
    context = 0; run(0.1)
    T.truthy(voices[2].over)
end)

T.test("voice: no helper is required for native speech, and an occupied NPC is left alone", function()
    fresh()
    Voice.stop("test"); run(0.2)
    Settings.set("native_replies", true)
    State.now.call.with = HER
    local v = courtesy("thanks")
    run(0.05); context = 0x697B520F; run(0.1)
    T.equal({ #requests, requests[1].ped, v[1].spoken }, { 1, HER, true })
    context = 0; run(0.5)
    T.truthy(v[1].over)
    context = 42; v = courtesy("bye"); run(0.5)
    T.equal({ #requests, #asked, v[1].spoken, v[1].over }, { 1, 0, false, true })
end)

T.test("voice: silence or a refused request uses one synthesized fallback with facial motion", function()
    for _, accepts in { false, true } do
        fresh()
        Settings.set("native_replies", true)
        accepting = accepts
        local v = courtesy("bye", "Driver: Goodbye.")
        run(1.2)
        T.equal({ #requests, #asked, asked[1].text, v[1].spoken }, { 1, 1, "Goodbye.", false })
        made(1); run(0.3)
        T.equal({ #heard, #face.moves, v[1].spoken }, { 1, 1, true })
    end
end)

T.test("voice: no ambient play for an unmarked statement, disabled option, different model or new conversation", function()
    fresh(); courtesy("hello"); run(0.05)
    T.equal({ #requests, #asked }, { 0, 1 })
    fresh(); Settings.set("native_replies", true)
    courtesy("confession", "Driver: I was there."); run(0.05)
    T.equal({ #requests, #asked }, { 0, 1 })
    fresh(); Settings.set("native_replies", true)
    local v = courtesy("hello")
    model = "new"; run(0.05)
    T.equal({ #requests, #asked, v[1].over }, { 0, 0, true })
    fresh(); Settings.set("native_replies", true)
    v = courtesy("hello")
    run(0.05); context = 42; run(1)
    T.equal({ #requests, #asked, v[1].spoken }, { 1, 0, false })
end)

T.test("voice: fresh and cached lines can carry speech spans, with no new facial task during silence", function()
    fresh()
    say("Driver: I'm thinking. Give me a minute.")
    T.truthy(string.find(asked[1].id, "^face%-"))
    answer(asked[1].id .. " 1 1 0102.wav 5000 0-1350,3200-5000")
    run(0.3)
    T.equal({ #face.moves, face.moves[1].clip }, { 1, SHORT })
    run(2.7)
    T.equal(#face.moves, 1)
    run(0.5)
    T.equal(#face.moves, 2)
    fresh(); say("Driver: Hello.")
    answer(asked[1].id .. " 1 1 0102.wav 5000 2000-500,800-6000")
    run(0.3)
    T.equal({ #heard, face.moves[1].clip }, { 1, LONG })
end)

T.test("voice: a delayed statement stays with the first witness until that call ends", function()
    fresh()
    State.now.call.token, State.now.call.with = 27, HER
    local v = say("I saw the car turn.")
    State.now.call.with = HIM
    lasts(1, 6000)
    run(0.3)
    T.equal({ heard[1].x, face.moves[1].ped }, { at[HER], HER })
    State.now.call.token, State.now.call.with = nil, nil
    run(0.1)
    T.truthy(v[1].spoken and v[1].over)
    T.equal(stopped, 1)
    run(4)
    T.equal(#face.moves, 1)
end)

T.test("voice: a witness from an earlier scene cannot answer on the next call", function()
    fresh()
    State.now.call.token, State.now.call.with = 31, HER
    local v = say("You: What happened?\nI heard the crash.")
    State.now.call.with, State.now.call.token = nil, 32
    made(1)
    made(2)
    run(0.15)
    T.equal({ #heard, heard[1].x }, { 1, at[ME] })
    on[1] = nil
    run(0.8)
    T.truthy(v[1].spoken and v[1].over and v[2].over and not v[2].spoken)
    T.equal({ #heard, #face.moves }, { 1, 0 })
end)

T.test("voice: synthetic speech drops a changed model before or during playback", function()
    for _, active in { false, true } do
        fresh()
        local v = say("Driver: It wasn't mine.")
        lasts(1, 6000)
        if active then run(0.25) end
        model = "replacement"
        run(4.5)
        local n = if active then 1 else 0
        T.equal({ #heard, stopped, #face.moves }, { n, n, n })
        T.truthy(v[1].over)
        T.equal(v[1].spoken, active)
    end
end)

T.test("voice: dispatch and a traffic stop need no witness token", function()
    fresh()
    State.now.call.token = 41
    local v = say("Dispatch: Copy.\nDriver: Yes.")
    State.now.call.token = nil
    made(1)
    made(2)
    run(0.2)
    on[1] = nil
    run(0.5)
    T.truthy(v[1].spoken and v[2].spoken)
    T.equal({ #heard, heard[1].x, face.moves[1].ped }, { 2, 100, HIM })
end)

T.test("voice: a short measured burst cannot start a mouth cycle across a pause", function()
    fresh()
    say("Driver: Oh. Give me a minute. Okay.")
    answer(asked[1].id .. " 1 1 0102.wav 5200 0-750,1700-3200,4000-4800")
    run(1.5)
    T.equal({ #heard, #face.moves }, { 1, 0 })
    run(0.5)
    T.equal({ #face.moves, face.moves[1].clip }, { 1, SHORT })
    run(3)
    T.equal(#face.moves, 1)
end)

T.test("voice: no extra cycle on a short tail, but legacy one-second replies still move", function()
    fresh()
    say("Driver: I'll look for it.")
    lasts(1, 4500)
    run(4.4)
    T.equal({ #face.moves, face.moves[1].clip }, { 1, LONG })
    fresh()
    say("Driver: Sure.")
    made(1)
    run(0.2)
    T.equal({ #face.moves, face.moves[1].clip }, { 1, SHORT })
end)
