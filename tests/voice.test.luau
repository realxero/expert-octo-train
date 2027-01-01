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
local Assigned = require("lfr/voice/assigned")
local Log = require("lfr/core/log")

local ME, HIM, HER, OTHER = T.handle(1), T.handle(2), T.handle(3), T.handle(4)
local at, dead, women = {}, {}, {}
local on, heard, moved, stopped, no_sound, dumb = {}, {}, {}, 0, false, false
Native.exists = function(h) return at[h] ~= nil end
Native.is_dead = function(h) return dead[h] == true end
Native.position = function(h) if at[h] == nil then return nil, nil, nil end return at[h], 0, 0 end
local context, requests, accepting, model = 0, {}, true, "dogwood"
local last_context, speech_busy, sex_checks = 0, false, 0
local response, reacting, disabled = "", nil, false
Native.model = function(h) return if at[h] then model else nil end
local face = { there = true, loaded = true, held = 0, moves = {} }
Native.call = function(name, _, h, clip)
    if name == "AUDIO::_GET_PLAYING_SPEECH_CONTEXT" then return true, context
    elseif name == "AUDIO::_GET_LAST_PLAYED_SPEECH_FOR_PED" then return true, last_context
    elseif name == "AUDIO::IS_ANY_SPEECH_PLAYING" then return true, speech_busy
    elseif name == "AUDIO::IS_AMBIENT_SPEECH_DISABLED" then return true, disabled
    elseif name == "PED::_GET_IS_PED_SAYING_HELLO_TO_PED" then return true, h == reacting and clip == ME and response == "greet"
    elseif name == "PED::_GET_IS_PED_INSULTING_PED" then return true, h == reacting and clip == ME and response == "provoke"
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
local first_mode = Settings.get("native_npc_only")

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
    Settings.set("assigned_replies", false)
    last_context, speech_busy, sex_checks = 0, false, 0
    response, reacting, disabled = "", nil, false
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
    State.now.call.stage, State.now.call.talking = nil, false
    off_duty() on_duty()
    table.clear(words)
end
local function has(list, id) for _, v in list do if v.id == id then return true end end return false end

T.test("voice: a new profile starts with the actual NPC's voice", function()
    T.equal(first_mode, true)
end)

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
    T.equal(words, {})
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
    say("Hi.")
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
    T.equal(words, { "cancel " .. asked[1].id })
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
    T.equal(words, {}) -- both recordings were already complete
end)

T.test("voice: expiring a queued radio update leaves both surrounding voices intact", function()
    fresh()
    local officer = say("You: Did you see what happened?")[1]
    local stale = radio("Dispatch: Stand by. A crew may be available.", { current = true, expires = State.now.clock + 1 })
    local driver = say("Driver: I saw it.")[1]
    made(1); made(2, 1, 2); run(0.1)
    State.now.clock += 1.1
    run(0.1)
    T.truthy(officer.spoken and not officer.over and stale.over and not driver.over)
    T.equal(words, { "cancel " .. asked[2].id })
    made(2, 2, 2); made(3); on[1] = nil; run(0.5)
    T.equal({ stopped, #heard, heard[2].file, driver.spoken }, { 0, 2, file(3), true })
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
    T.equal(words, { "cancel " .. asked[1].id })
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
    T.equal(words, { "cancel " .. asked[2].id }) -- timed out, unlike the explicit failure
end)

T.test("voice: cancel only unfinished sentences when the speaker disappears, yields or times out", function()
    for _, why in { "gone", "game", "late", "failed" } do
        fresh()
        local v = say("Driver: One. Two.\nDispatch: Copy.")
        made(1, 1, 2); run(0.1)
        if why == "gone" then at[HIM] = nil
        elseif why == "game" then speech_busy = true
        else
            if why == "failed" then answer(asked[1].id .. " failed") end
            on[1] = nil
        end
        run(if why == "late" then 8.2 else 0.2)
        T.truthy(v[1].over and not v[2].over)
        made(1, 2, 2); made(2); run(0.6) -- an older helper can still finish the abandoned request
        T.equal({ #heard, heard[2].file }, { 2, file(2) }, why)
        T.equal(words, if why == "failed" then {} else { "cancel " .. asked[1].id }, why)
    end
end)

T.test("voice: a global drop or helper exit never sends per-line cancellations", function()
    for _, why in { "mute", "shutdown", "off", "disable" } do
        fresh()
        local v = say("Driver: Hello.\nDispatch: Copy.")
        if why == "off" then answer("off helper closed")
        elseif why == "mute" then Voice.set_volume(0)
        elseif why == "shutdown" then Voice.stop("shutdown")
        else Settings.set("voices", false); run(0.1) end
        T.truthy(v[1].over and v[2].over)
        T.equal(words, if why == "off" then {} elseif why == "mute" then { "drop" } else { "drop", "stop" }, why)
    end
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


T.test("voice: Driver means the stopped driver, even with a different witness still on a call", function()
    for _, native in { false, true } do
        fresh()
        Settings.set("native_npc_only", native)
        State.now.call.token, State.now.call.with = 13, HER
        local v = courtesy("hello")
        if not native then
            T.truthy(has(Cast.person.man, asked[1].voice))
            made(1)
        end
        run(0.1)
        if native then
            T.equal({ requests[1].ped, #asked }, { HIM, 0 })
            context = 0x9C023ECA; run(0.1)
        else
            T.equal({ heard[1].x, face.moves[1].ped }, { at[HIM], HIM })
        end
        T.truthy(v[1].spoken)
        State.now.stop.driver = nil
        local gone = courtesy("hello")
        T.equal(gone[1], nil)
        T.equal(#asked + #requests, 1)
        -- With no witness bound, a missing statement cannot use the driver either.
        State.now.stop.driver, State.now.call.with = HIM, nil
        T.equal(courtesy("thanks", "Thank you.")[1], nil)
    end
end)

T.test("voice: only a nearby owner can finish a farewell after a call clears", function()
    for _, change in { "clear", "walk", "new_model", "dead", "new_call", "new_stop", "talking", "off", "late", "not_final" } do
        fresh()
        Settings.set("native_npc_only", true)
        State.now.stop.driver = nil
        State.now.call.token, State.now.call.with = 74, HER
        local e = { body = "Thanks for bringing it back.", reply = "thanks", fragment = true, farewell = change ~= "not_final" }
        Events.emit("speech", e)
        State.now.call.token, State.now.call.with = nil, nil
        if change == "walk" then at[HER] = 10
        elseif change == "new_model" then model = "replacement"
        elseif change == "dead" then dead[HER] = true
        elseif change == "new_call" then State.now.call.token = 75
        elseif change == "new_stop" then State.now.stop.driver = HIM
        elseif change == "talking" then State.now.call.talking = true
        elseif change == "off" then State.now.duty.on = false
        elseif change == "late" then Voice.tick(5.1) end
        run(0.1)
        T.equal(#requests, if change == "clear" then 1 else 0, change)
        if change == "clear" then
            T.equal(requests[1].ped, HER)
            context = 0x697B520F; run(0.1); context = 0; run(0.1)
        end
        T.equal({ #asked, e.voices[1].over, e.voices[1].spoken }, { 0, true, false })
    end
end)

T.test("voice: no helper lets the NPC voice a greeting within a longer answer in mixed mode", function()
    fresh()
    Settings.set("native_replies", true)
    answer("off voices missing")
    local e = { body = "You: Hi.\nDriver: Hello. What's wrong?", reply = "hello", fragment = true }
    Events.emit("speech", e)
    run(0.05); context = 0x9C023ECA; run(0.1); context = 0; run(0.1)
    T.equal({ #requests, #asked }, { 1, 0 })
    T.equal({ e.voices[2].over, e.voices[2].spoken }, { true, false })
end)

T.test("voice: a short late game reply during synthesis still wins with a repeated context", function()
    fresh()
    Settings.set("native_replies", true)
    last_context = 0x697B520F
    local v = courtesy("thanks")
    run(1.1)
    T.equal(#asked, 1)
    context = last_context; run(0.05)
    T.equal(words, { "cancel " .. asked[1].id }) -- free the helper as soon as the game takes over
    made(1); run(0.25)
    T.truthy(v[1].spoken and not v[1].over)
    context = 0; run(0.5)
    T.equal(words, { "cancel " .. asked[1].id })
    T.equal({ #heard, #face.moves, v[1].spoken, v[1].over }, { 0, 0, true, true })
end)

T.test("voice: a late in-game reply takes over the face and stops the competing local line", function()
    fresh()
    Settings.set("native_replies", true)
    local v = courtesy("hello")
    run(1.1); lasts(1, 5200); run(0.05)
    T.equal({ #heard, #face.moves }, { 1, 0 })
    context = 0x9C023ECA; run(0.1)
    T.equal({ stopped, #face.moves, v[1].over }, { 1, 0, false })
    context = 0; run(0.3)
    T.equal({ v[1].over, #heard, #face.moves }, { true, 1, 0 })
end)

T.test("voice: let the focused NPC finish their stock Greet or Provoke without a second voice", function()
    for _, which in { "greet", "provoke", "other", "disabled" } do
        fresh()
        Settings.set("native_replies", true)
        response, reacting = if which == "provoke" then "provoke" else "greet", if which == "other" then OTHER else HIM
        disabled = which == "disabled"
        if disabled then response = "" end
        local v = courtesy("hello")
        run(0.1)
        if which == "other" then
            T.equal({ #requests, requests[1].ped }, { 1, HIM })
        elseif disabled then
            T.equal({ #requests, #asked }, { 0, 1 })
        else
            context = if which == "greet" then 0x9123729A else 0xA2BF3AD2
            run(0.5)
            context, response = 0, ""
            run(1.5)
            T.equal({ #requests, #asked, #face.moves, v[1].over }, { 0, 0, 0, true })
        end
    end
end)

T.test("voice: every first stop can use this driver's own reply without inventing answers", function()
    fresh()
    Settings.set("native_npc_only", true)
    local Lines = require("lfr/stop/lines")
    local Ambient = require("lfr/voice/ambient")
    local count, marked, openings = 0, 0, {}
    for _, l in require("lfr/data/stop_lines") do
        if l.speaker ~= "driver" then
            T.equal(l.reply, nil)
            continue
        end
        if l.stage == "approach" then
            T.truthy(l.reply, l.id)
            openings[l.personality] = (openings[l.personality] or 0) + 1
        end
        if l.reply ~= nil then
            T.truthy(l.stage == "approach" or l.stage == "repeat_encounter" or l.stage == "warning"
                or l.stage == "citation" or l.stage == "release", l.id)
            local text, kind, fragment = Lines.pick("driver", l.stage, { personality = l.personality, again = l.again },
                function() return 0 end, { l })
            T.equal({ text, kind, fragment }, { l.text, l.reply, l.fragment == true })
            T.truthy(Ambient.offer(HIM, kind), l.id)
            marked += 1
        end
        count += 1
        if count % 30 == 0 then T.wait(0) end
    end
    for _, p in require("lfr/data/personalities") do
        T.truthy((openings[p.id] or 0) >= 3, p.id)
    end
    T.truthy(marked >= 78 and count >= 312)
end)

T.test("voice: optional variants use exactly the reviewed context and only simplify on a refusal", function()
    for _, row in {
        { "greet_back", 0x891C6839, 0x9C023ECA }, { "whats_up", 0x0E4F9AFF },
        { "disappointed", 0xD8A99553 }, { "farewell", 0x18628258, 0x9AE2B3FC },
        { "warm_thanks", 0x6BAB3DDF, 0x697B520F },
    } do
        for _, mode in { "match", "decline", "silent", "unknown" } do
            fresh()
            Settings.set("native_npc_only", true)
            accepting = if mode == "unknown" then nil else mode ~= "decline"
            local e = { body = "Driver: A longer reply.", fragment = true, reply = row[1] }
            Events.emit("speech", e)
            run(0.05)
            T.equal({ requests[1].ped, buffer.readu32(requests[1].data, 0x10) }, { HIM, row[2] })
            if mode == "match" then context = row[2]; run(0.2); context = 0 end
            run(1.1)
            if mode == "decline" and row[3] then
                T.equal(#requests, 2)
                T.equal({ requests[2].ped, buffer.readu32(requests[2].data, 0x10) }, { HIM, row[3] })
            else
                T.equal(#requests, 1)
            end
            T.equal({ #asked, #face.moves, e.voices[1].spoken, e.voices[1].over }, { 0, 0, false, true })
        end
    end
end)

T.test("voice: when the queue is almost full keep the NPC's answer and leave live radio alone", function()
    for _, role in { "driver", "contact", "radio" } do
        fresh()
        Settings.set("native_npc_only", true)
        if role == "contact" then State.now.stop.driver, State.now.call.with = nil, HER end
        for i = 1, 5 do say("Dispatch: Traffic.") end
        local v = if role == "radio" then say("You: Dispatch?\nDispatch: Copy.")
            else courtesy("hello", if role == "driver" then "You: Hi.\nDriver: Hello." else "You: Hi.\nHello.")
        if role == "radio" then
            T.truthy(v[1] and v[2] == nil)
            T.equal(asked[6].text, "Dispatch?")
        else
            T.truthy(v[1] == nil and v[2])
            T.equal(#asked, 5)
            for i = 1, 5 do answer(asked[i].id .. " failed") end
            run(0.4)
            T.equal({ #requests, requests[1].ped }, { 1, if role == "driver" then HIM else HER })
        end
    end
end)

local function choose_person(slots, ped)
    local binding = Assigned.new()
    Settings.set("native_npc_only", false)
    Settings.set("assigned_replies", true)
    answer("assigned " .. slots)
    local label, apply = Assigned.option(binding, ped)
    T.truthy(label and apply)
    apply()
    return binding
end

local function detail(binding, text)
    local e = { body = text or "Driver: My wallet is right here.", binding = binding }
    Events.emit("speech", e)
    return if e.voices then e.voices[1] else nil
end

T.test("voice: retiring a pending civilian leaves the radio request alive", function()
    for _, why in { "changed slot", "game only", "off duty", "new actor" } do
        fresh()
        local b = choose_person("59", HIM)
        local civilian = detail(b)
        local dispatch = say("Dispatch: Copy.")[1]
        if why == "changed slot" then
            local _, change = Assigned.option(b, HIM)
            change()
        elseif why == "game only" then Settings.set("native_npc_only", true)
        elseif why == "off duty" then off_duty()
        else State.now.stop.driver = OTHER end
        run(0.1)
        T.truthy(civilian.over and not dispatch.over)
        made(1); made(2); run(0.2)
        T.equal({ #heard, heard[1].file, dispatch.spoken }, { 1, file(2), true }, why)
        T.equal(words, { "cancel " .. asked[1].id }, why)
    end
end)

local function enable_assignments()
    Settings.set("assigned_replies", true)
    answer("assigned 15")
    local ui = require("game_ui")
    local pop, close = ui.menu, ui.close_menu
    local box = {}
    ui.menu = function(rows, opts)
        box.rows, box.pick = rows, opts.on_select
        return true
    end
    ui.close_menu = function() box.rows, box.pick = nil, nil end
    box.restore = function() ui.menu, ui.close_menu = pop, close end
    return box
end

local function assignment(box, slot)
    local label = Text.t("voice.assign", { slot = slot or Text.t("voice.unassigned") })
    for i, row in box.rows do if row.text == label and row.enabled then return i end end
    error("No menu entry for " .. label)
end

T.test("voice: choosing a driver in the talk menu routes the next full answer to the selected profile", function()
    fresh()
    local Person = require("lfr/stop/person")
    local Talk = require("lfr/stop/talk")
    local c = Talk.new_case(Person.make(function() return 0.5 end), {})
    Talk.meet(c)
    local box = enable_assignments()
    T.truthy(Talk.start(c, function() end))
    box.pick(assignment(box))
    Talk.tick(0.5)
    T.truthy(assignment(box, "p5"))
    box.pick(2)
    T.equal(#asked, 2)
    T.equal(asked[2].voice, "p5")
    made(2); made(1); run(0.15)
    on[1] = nil; run(0.5)
    T.equal({ heard[2].x, face.moves[1].ped }, { at[HIM], HIM })
    Talk.close()
    box.restore()
end)

T.test("voice: assigning the first witness never casts the second witness in the same interview", function()
    fresh()
    local Interview = require("lfr/calls/interview")
    local Scenes = require("lfr/data/callout_scenes")
    local Calls = require("lfr/data/callouts")
    local row = nil
    for _, call in Calls do if call.id == Scenes[1].id then row = call end end
    T.truthy(row)
    local c = Interview.new_case(row, Scenes[1], function() return 0.5 end)
    local shared = State.now.call
    shared.token, shared.stage, shared.with, State.now.stop.driver = 33, "on_scene", HER, nil
    local box = enable_assignments()
    local first, second = row.people_involved[1].id, row.people_involved[2].id
    local function here() return true end
    T.truthy(Interview.start(c, first, function() end, here, HER))
    Interview.greet(c, first, HER)
    run(0.15)
    T.equal(requests[1].ped, HER)
    context = buffer.readu32(requests[1].data, 0x10)
    run(0.1); context = 0; run(0.4)
    box.pick(assignment(box)); Interview.tick(0.5)
    T.truthy(assignment(box, "p1"))
    box.pick(1)
    T.equal({ #asked, asked[2].voice }, { 2, "p1" })
    made(1); made(2); run(0.2)
    on[1] = nil; run(0.5)
    T.equal({ heard[2].x, face.moves[1].ped }, { at[HER], HER })
    on[2] = nil; run(0.4)
    Interview.close()
    shared.with = HIM
    T.truthy(Interview.start(c, second, function() end, here, HIM))
    T.truthy(assignment(box))
    box.pick(1)
    T.equal(#asked, 3)
    T.truthy(string.sub(asked[3].voice, 1, 1) ~= "p")
    Interview.close()
    shared.with = HER
    T.truthy(Interview.start(c, first, function() end, here, HER))
    T.truthy(assignment(box, "p1"))
    Interview.close()
    box.restore()
end)

T.test("voice: the assigned driver can answer during a pursuit only while still within earshot", function()
    local Chase = require("lfr/stop/chase")
    local ch = { case = { line = function(role)
        return if role == "driver" then { text_en = "I'm stopping. I give up." } else nil
    end } }
    for _, where in { "near", "far", "different" } do
        fresh()
        local binding = choose_person("5", HIM)
        Chase.say(ch, "giving_up", "Driver", true, binding, "case-token")
        T.equal({ #asked, asked[1].voice, asked[1].text }, { 1, "p5", "I'm stopping. I give up." })
        if where == "far" then at[HIM] = 40 end
        if where == "different" then State.now.stop.driver = OTHER end
        made(1); run(0.4)
        T.equal(#heard, if where == "near" then 1 else 0, where)
    end
end)

T.test("voice: a local performance yields when the same person starts speaking in the game", function()
    for _, during in { false, true } do
        fresh()
        local token = detail(choose_person("5", HIM))
        made(1)
        if during then run(0.1) end
        speech_busy = true
        local count_moves = #face.moves
        run(0.5)
        T.equal({ #heard, stopped, #face.moves, token.over, token.spoken },
            { if during then 1 else 0, if during then 1 else 0, count_moves, true, false })
    end
end)

T.test("voice: final property and fireworks statements can finish nearby after the incident clears", function()
    local Cues = require("lfr/armed/cues")
    local File = require("lfr/armed/casework")
    for _, scene in { "bank_robbery", "atm_robbery", "store_robbery", "fireworks" } do
        fresh()
        State.now.stop.driver, State.now.call.token = nil, 84
        local f = File.new(scene, Cues.new(scene), HER, HIM, { made = { { entity = OTHER, model = model } } }, scene == "fireworks")
        f.phase, f.statement, f.checked, f.unconfirmed = "other", true, true, scene ~= "fireworks"
        local original = Cues.ask
        Cues.ask = function() return true end
        local result = File.tick(f, ME, 0.05)
        Cues.ask = original
        T.equal(result, "cleared")
        State.now.call.token = nil
        T.equal({ #asked, #requests }, { 1, 0 })
        run(1); lasts(1, 9000); run(5.5)
        T.equal({ #heard, stopped, heard[1] and heard[1].x }, { 1, 0, at[HER] }, scene)
        if scene == "bank_robbery" then at[HER] = 10
        elseif scene == "store_robbery" then State.now.call.token = 85
        elseif scene == "atm_robbery" then State.now.stop.driver = HIM
        else dead[HER] = true end
        run(0.1)
        T.equal(stopped, 1, scene)
    end
end)

T.test("voice: final statements expire before playback and never turn into an invented game reaction", function()
    local Cues = require("lfr/armed/cues")
    for _, change in { "late", "ordinary", "contact", "native" } do
        fresh()
        Settings.set("native_npc_only", change == "native")
        State.now.stop.driver, State.now.call.token = nil, 55
        Cues.speak(Cues.new("Incident"), HER, Text.t("incident.box"), nil, change ~= "ordinary")
        State.now.call.token = nil
        if change == "late" then run(5.1) elseif change == "contact" then State.now.call.with = HIM end
        T.equal(#asked, if change == "native" then 0 else 1)
        if #asked > 0 then made(1) end
        run(0.3)
        T.equal({ #heard, #requests }, { 0, 0 }, change)
    end
end)

T.test("voice: a long spoken question gives its own answer time to start", function()
    fresh()
    Settings.set("native_npc_only", true)
    local v = courtesy("greet_back", "You: Good evening. I wanted to ask you a few questions.\nDriver: Hello.")
    answer(asked[1].id .. " 1 1 0000000000000001.wav 10500")
    run(9.5)
    T.equal(#requests, 0)
    on[1] = nil; run(0.5)
    T.equal({ #requests, requests[1] and requests[1].ped, v[2].over }, { 1, HIM, false })
end)

T.test("voice: assigned mode uses one approved voice for the chosen driver, never a generic substitute", function()
    fresh()
    local Rows = require("lfr/ui/panel_rows")
    T.wait(0)
    local page = Rows.pages(function() end).settings_page
    Rows.act("voice.npc", 4)
    T.equal(Rows.values(page, { vehicle = false, lights = false })["voice.npc"], 4)
    T.equal(detail(nil), nil)
    local binding = choose_person("0159", HIM)
    local token = detail(binding)
    T.equal({ #asked, asked[1].voice, asked[1].text, asked[1].pace }, { 1, "p5", "My wallet is right here.", 100 })
    T.truthy(string.match(asked[1].id, "^face%-%x+%-%d+$"))
    made(1); run(0.1)
    T.equal({ heard[1].x, face.moves[1].ped, token.spoken }, { at[HIM], HIM, true })
    on[1] = nil; run(0.5)
    State.now.stop.driver = OTHER
    T.equal(detail(binding), nil)
    State.now.stop.driver = HER
    T.equal(detail(binding), nil)
    State.now.stop.driver = HIM
    T.equal(detail(Assigned.new()), nil)
    dumb = true
    T.equal(detail(binding), nil)
    T.equal(#asked, 1)
    dumb = false
    local label, apply = Assigned.option(binding, HIM)
    T.truthy(string.find(label, "p5", 1, true))
    apply()
    local v = detail(binding)
    T.equal(asked[2].voice, "p9")
    answer(asked[2].id .. " failed")
    run(0.4)
    T.equal({ #asked, #heard, v.over, v.spoken }, { 2, 1, true, false })
    local _, clear = Assigned.option(binding, HIM)
    clear()
    T.equal(detail(binding), nil)
    T.equal(#asked, 2)
end)

T.test("voice: assigned witnesses never share the wrong reference or get a generic voice after helper loss", function()
    fresh()
    State.now.stop.driver, State.now.call.with, State.now.call.token = nil, HER, 63
    local binding = choose_person("159", HER)
    local v = detail(binding, "The entrance is around the back.")
    T.equal(asked[1].voice, "p1")
    State.now.call.with = HIM
    T.equal(detail(binding, "This is a different witness."), nil)
    State.now.call.with = HER
    answer("off helper closed")
    made(1); run(0.4)
    T.equal({ #heard, v.over, Assigned.available() }, { 0, true, false })
    off_duty(); on_duty()
    answer("assigned 159")
    T.equal(detail(binding, "New shift."), nil)
    T.equal(#asked, 1)
end)

T.test("voice: consent refresh, changes and switching to game only veto an assigned line even during playback", function()
    for _, change in { "refresh", "unassign", "change", "mode", "new_model", "new_actor", "gone", "unavailable" } do
        fresh()
        local b = choose_person(if change == "unassign" then "5" else "59", HIM)
        local v = detail(b)
        lasts(1, 5200); run(0.05)
        T.equal(#heard, 1)
        if change == "refresh" then answer("assigned 9")
        elseif change == "mode" then Settings.set("native_npc_only", true)
        elseif change == "new_model" then model = "different"
        elseif change == "new_actor" then State.now.stop.driver = OTHER
        elseif change == "gone" then at[HIM] = nil
        elseif change == "unavailable" then dumb = true
        else
            local _, action = Assigned.option(b, HIM)
            action()
        end
        run(0.2)
        T.equal({ #asked, #heard, stopped, #face.moves, v.over }, { 1, 1, 1, 0, true }, change)
    end
end)

T.test("voice: malformed or stale assigned slots cannot expose an officer sample, invented slot or late callback", function()
    fresh()
    Settings.set("assigned_replies", true)
    for _, invalid in { "", "2", "8", "0158", "10", "55", "151", "9p", "9 0", "013456799", "../s5" } do
        answer("assigned " .. invalid)
        T.equal(Assigned.available(), false, invalid)
        T.equal(Assigned.option(Assigned.new(), HIM), nil)
    end
    answer("assigned 01")
    T.equal(Assigned.option(Assigned.new(), HIM), nil)
    T.equal(Assigned.option(Assigned.new(), ME), nil)
    local b = Assigned.new()
    local _, action = Assigned.option(b, HER)
    T.truthy(action)
    answer("assigned 19")
    action()
    T.equal(b.slot, nil)
    T.equal(#asked, 0)
end)

T.test("voice: native courtesy first, assigned voice only for a missing reply, captions if unassigned", function()
    for _, mode in { "normal", "missing", "changed", "none" } do
        fresh()
        local b = choose_person("59", HIM)
        local e = { body = "Driver: Thanks.", reply = "thanks", binding = if mode == "none" then nil else b }
        accepting = mode == "normal"
        Events.emit("speech", e)
        if mode == "changed" then
            local _, action = Assigned.option(b, HIM)
            action()
        end
        run(0.1)
        T.equal(#requests, 1)
        if mode == "normal" then
            context = 0x697B520F; run(0.3); context = 0
        elseif mode == "missing" then
            T.equal(asked[1].voice, "p5")
            made(1)
        end
        run(0.3)
        local n = if mode == "missing" then 1 else 0
        T.equal({ #asked, #heard, #face.moves }, { n, n, n }, mode)
    end
end)

T.test("voice: a call greeting expires when that interview closes or another contact takes over", function()
    for _, change in { "ok", "leave", "other", "close", "late", "stop", "new_call" } do
        fresh()
        Settings.set("native_npc_only", true)
        State.now.stop.driver = nil
        local call = State.now.call
        call.token, call.with, call.talking, call.stage = 85, HER, true, "on_scene"
        Events.emit("speech", { body = "Hello.", reply = "hello", introduction = true })
        if change == "leave" then at[HER] = 9
        elseif change == "other" then call.with = OTHER
        elseif change == "close" then call.talking = false
        elseif change == "late" then Voice.tick(4)
        elseif change == "stop" then State.now.stop.driver = HIM
        elseif change == "new_call" then call.token = 86 end
        run(0.1)
        T.equal(#requests, if change == "ok" then 1 else 0, change)
        T.equal(#asked, 0)
    end
end)

T.test("voice: a game reply belongs to the same nearby contact, even after an officer delay", function()
    for _, change in { "driver", "walk", "missing", "off", "street", "dismissed", "new_contact", "new_stop", "timeout" } do
        fresh()
        Settings.set("native_npc_only", true)
        local street = change == "street" or change == "dismissed" or change == "new_stop"
        if street then State.now.stop.driver, State.now.call.with = nil, HIM end
        local v = courtesy("hello", if street then "You: Hi.\nHello." else "You: Hi.\nDriver: Hello.")
        if change == "driver" then State.now.stop.driver = OTHER
        elseif change == "walk" then at[HIM] = 13
        elseif change == "missing" then at[ME] = nil
        elseif change == "off" then State.now.duty.on = false
        elseif change == "street" then State.now.call.with = HER
        elseif change == "dismissed" then State.now.call.with = nil
        elseif change == "new_contact" then State.now.stop.driver, State.now.call.with = nil, HER
        elseif change == "new_stop" then State.now.stop.driver, State.now.call.with = OTHER, nil
        elseif change == "timeout" then run(8.2) end
        made(1); run(0.2); on[1] = nil; run(1.5)
        T.equal({ #requests, #asked, v[2].spoken, v[2].over }, { 0, 1, false, true }, change)
    end
end)

T.test("voice: a goodbye may outlive the menu briefly, never a replacement, distance or a new shift", function()
    for _, change in { "release", "farewell", "left", "replaced", "late", "off" } do
        fresh()
        Settings.set("native_npc_only", true)
        if change == "farewell" then State.now.stop.driver, State.now.call.with = nil, HIM end
        local e = { body = if change == "farewell" then "Goodbye." else "Driver: Goodbye.", reply = "bye", farewell = true }
        Events.emit("speech", e)
        State.now.call.with, State.now.stop.driver = nil, nil
        if change == "left" then at[HIM] = 45
        elseif change == "replaced" then State.now.stop.driver = OTHER
        elseif change == "off" then State.now.duty.on = false
        elseif change == "late" then Voice.tick(6) end
        run(0.1)
        T.equal(#requests, if change == "release" or change == "farewell" then 1 else 0, change)
        T.equal(#asked, 0)
    end
end)

T.test("voice: only a matching courtesy after a completed clean search can be spoken in game", function()
    local Checks = require("lfr/stop/checks")
    for i = 1, 3 do
        fresh()
        Settings.set("native_npc_only", true)
        local k = { searched = {}, case = {
            permission = function() return { allowed = true } end,
            search = function() return { items = {} } end,
            line = function(key) return { text_en = "Sample", id = "lfr.evidence.line." .. key .. ".0" .. i } end,
        }}
        local stage = { say = function() end, play = function(_, done) done(true) end }
        Checks.search_prisoner(k, "Search", stage, function() end)
        T.equal(#asked, 1)
        made(1); run(0.1); on[1] = nil; run(0.5)
        if i == 2 then T.equal(#requests, 0) else
            T.equal(#requests, 1)
            T.equal(buffer.readu32(requests[1].data, 0x10), 0x697B520F)
        end
    end
end)

T.test("voice: an armed call can use a fleeing taunt without replacing the full caption", function()
    fresh()
    Settings.set("native_npc_only", true)
    State.now.call.token, State.now.call.with = 22, HER
    State.now.stop.driver = nil
    local e = { body = "You'll have to catch me!", reply = "taunt", fragment = true }
    Events.emit("speech", e)
    State.now.call.with = nil
    run(0.05)
    T.equal(#requests, 1)
    T.equal({ requests[1].ped, buffer.readu32(requests[1].data, 0x10), #asked }, { HER, 0x7544FF0B, 0 })
    context = 0x7544FF0B; run(0.1); context = 0; run(0.1)
    T.equal({ e.voices[1].spoken, e.voices[1].over }, { false, true })
end)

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
    T.equal(words, {}) -- this fallback was never sent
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
        local row
        for _, candidate in require("lfr/data/stop_lines") do
            if candidate.id == "lfr.dialogue.driver." .. suffix then row = candidate end
        end
        -- Consent has no matching traffic-stop dialogue row.
        if stage == "consent" then row = { id = "consent", speaker = "driver", stage = stage, text = "Yes." } end
        T.truthy(row, suffix)
        local body, reply, fragment = Lines.pick("driver", stage, { personality = row.personality }, function() return 0 end, { row })
        T.equal(body, row.text)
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
    for _, suffix in { "friendly.citation.any.02", "reserved.citation.any.03", "charming.warning.any.03" } do
        local stage = string.split(suffix, ".")[2]
        local thank = marked(stage, suffix)
        T.equal({ thank.reply, thank.fragment }, { "thanks", true })
    end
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
    State.now.stop.driver, State.now.call.with = nil, HER
    local v = courtesy("thanks", "Thanks.")
    run(0.05); context = 0x697B520F; run(0.1)
    T.equal({ #requests, requests[1].ped, v[1].spoken }, { 1, HER, true })
    context = 0; run(0.5)
    T.truthy(v[1].over)
    context = 42; v = courtesy("bye", "Bye."); run(0.5)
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
