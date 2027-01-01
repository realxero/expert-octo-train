--!strict
-- Speaks what the HUD shows: dispatch over the radio, you, and whoever you talk to, from where they stand.
--
-- A helper program makes the sound while you play (plugins-source/lfr_voice). It is asked over the plugin and answers one file
-- for each sentence or two, so the first one is heard while the others are being made. Without the plugin, the helper or its
-- voices only the game's supported NPC replies can play. Captions stay available.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Store = require("lfr/core/store")
local Text = require("lfr/core/text")
local Ambient = require("lfr/voice/ambient")
local Assigned = require("lfr/voice/assigned")
local Cast = require("lfr/data/voices")
local Ears = require("lfr/world/ears")
local Faces = require("lfr/world/faces")
local Native = require("lfr/world/native")

local t = Text.t

local Voice = { name = "voice", start = nil :: any, tick = nil :: any, stop = nil :: any }

local ASK, ANSWER = "lfr:voice", "lfr:voice.answer"
local FOLDER = "lfr/voices/made/"
local START_S, MAX_STARTS = 3, 30 -- the helper is asked to start this often until it answers: its voices take a while to load
local GAP_S = 0.25 -- between two lines, and between two sentences
local MAX_WAITING = 6 -- as many lines as the HUD keeps
local VOLUME = "voice_volume"
local SAMPLE_GAP_S = 2.5 -- give a text-only sample time to be read too
local MAX_KNOWN = 40
local MAX_FAILS = 3 -- files that do not play, for example without a sound device
local LATE_S = 8 -- a line whose next sentence takes longer than this is given up
local LOST_S = 1 -- a sound that plays this much longer than it is long is given up
-- Full loudness within near metres, silent from far. Guesses, not tried in the game yet.
local PERSON = { volume = 1, near = 4, far = 30 }
local RADIO = { volume = 0.8, near = 8, far = 60 }

Voice.audio = vise.audio :: any -- the tests put a stand-in here
Voice.random = math.random -- and here

-- over: nobody says it any more, or never will. spoken: somebody was heard saying it.
export type Spoken = { over: boolean, spoken: boolean, finished: number? }
type Span = { from: number, to: number }
type Piece = { file: string, seconds: number, spans: { Span }? }
type Radio = { current: boolean, expires: number }
type Line = {
    binding: Assigned.Binding?, profile: string?, question: Spoken?,
    radio: Radio?,
    ambient: Ambient.Reply?, guard: Ambient.Reply?, fallback: string?, fragment: boolean?,
    id: string, role: string, ped: string?, model: string?, call_token: number?, street: boolean?, farewell: boolean?, introduction: boolean?,
    pending: boolean, pieces: { Piece }, count: number?, at: number, late: number, asked: number, made: number?, token: Spoken,
}

local waiting: { Line } = {}
local playing: number? = nil
local left = 0.0 -- of the piece that plays, then of the gap after it
local fails = 0 -- in a row

local wanted, ready, given_up = false, false, false
local starts, next_start = 0, 0.0
local dispatcher: Cast.Voice = Cast.dispatcher[1]
local clock = 0.0
local session = ""
local count = 0
local volume = 100
local sample: Spoken? = nil
local next_sample = 0.0

type Choice = { ped: string, model: string, record: string?, voice: Cast.Voice }
local chosen: { Choice } = {} -- local voices, most recently heard last

local function sex_of(ped: string): string?
    local ok, male = Native.call("PED::IS_PED_MALE", "h->b", ped)
    if not ok or type(male) ~= "boolean" then return nil end
    return if male then "man" else "woman"
end

-- A handle can be reused. Recognize a live speaker by handle and model, or
-- a returning driver by their LFR record. No identifier goes to the helper.
local function voice_of(ped: string, model: string, record: string?): Cast.Voice?
    local sex = sex_of(ped)
    local list = if sex then Cast.person[sex] else nil
    for i = #chosen, 1, -1 do
        local c = chosen[i]
        local same = c.ped == ped and c.model == model and (record == nil or c.record == nil or record == c.record)
        local returning = record ~= nil and record == c.record
        if (same or returning) and (if list then table.find(list, c.voice) ~= nil else same) then
            c.ped, c.model, c.record = ped, model, record or c.record
            table.remove(chosen, i)
            table.insert(chosen, c)
            return c.voice
        end
    end
    if list == nil or sex == nil then
        Log.once("voice.sex", "voice: civilian voice unknown, keeping the caption")
        return nil
    end
    local best, best_at = list[1], math.huge
    for _, v in list do
        local at = 0
        for i, c in chosen do
            if c.voice == v then
                at = i
            end
        end
        if at < best_at then
            best, best_at = v, at
        end
    end
    table.insert(chosen, { ped = ped, model = model, record = record, voice = best })
    if #chosen > MAX_KNOWN then
        table.remove(chosen, 1)
    end
    Log.info("voice: a " .. sex .. " speaks as " .. best.id)
    return best
end

local function starts_with(part: string, id: string): string?
    local before = t(id, { line = "" })
    return if string.sub(part, 1, #before) == before then string.sub(part, #before + 1) else nil
end

-- Who says it, what, and who in the game that is.
local function speaker(part: string): (string, string, string?, boolean)
    local mine, radio = starts_with(part, "talk.you"), starts_with(part, "call.dispatch")
    if mine ~= nil then
        return "officer", mine, State.now.player.ped, false
    elseif radio ~= nil then
        return "dispatcher", radio, nil, false
    end
    local crew = starts_with(part, "call.crew")
    if crew ~= nil then
        return "crew", crew, nil, false
    end
    -- A nonpriority call can coexist with a stop. Its last witness can
    -- still be in call.with, even while the driver is showing their ID.
    local driver = starts_with(part, "talk.driver")
    if driver ~= nil then return "person", driver, State.now.stop.driver, true end
    return "person", part, State.now.call.with, false
end

local function voice_for(role: string, ped: string?, model: string?, record: string?): Cast.Voice?
    if role == "dispatcher" then
        return dispatcher
    elseif role == "crew" then -- over the radio too, so it is the one who has no shift
        return if dispatcher == Cast.dispatcher[1] then Cast.dispatcher[2] else Cast.dispatcher[1]
    elseif ped == nil or not Native.exists(ped) then
        return nil
    end
    if role == "officer" then return Cast.officer[sex_of(ped) or "man"][1] end
    return if model then voice_of(ped, model, record) else nil
end

-- Only a sent request can be cancelled. A possible fallback for an in-game
-- reply waits here until the game has had its turn.
local function synthesize(line: Line, request: string)
    line.pending = true
    vise.events.emit(ASK, request)
end

local function say(part: string, reply: string?, radio: Radio?, record: string?, fragment: boolean, farewell: boolean,
    introduction: boolean, binding: Assigned.Binding?, question: Spoken?): Spoken?
    if radio ~= nil and (not radio.current or State.now.clock >= radio.expires) then return nil end
    local role, text, ped, driver = speaker(part)
    if text == "" then
        return nil
    end
    local game_only = role == "person" and Settings.get("native_npc_only")
    local synth = not game_only and ready and fails < MAX_FAILS
    if #waiting >= MAX_WAITING then
        Log.info("voice: " .. role .. " only read, too many lines wait")
        return nil
    end
    local personal = role == "person" and Assigned.enabled()
    -- No generic civilian casting in either of the two restricted modes.
    if personal and binding == nil then synth = false end
    if not synth and (reply == nil or role ~= "person") then return nil end
    -- A delayed voice belongs to the actor who gave the statement. Cues
    -- restores call.with as soon as the speech event returns, and another
    -- witness may be selected while the first sentence is still being made.
    local model: string? = nil
    local call_token: number? = nil
    if role == "person" and ped ~= nil then
        if not Native.exists(ped) then return nil end
        model = Native.model(ped)
        if model == nil then return nil end
        if not driver then call_token = State.now.call.token end
    end
    local profile = if synth and personal and ped and model then Assigned.voice(binding, ped, model) else nil
    if personal and profile == nil then synth = false end
    local ambient: Ambient.Reply? = nil
    if role == "person" and reply ~= nil and ped ~= nil and Ambient.enabled() and (not fragment or not synth) then
        ambient = Ambient.offer(ped, reply)
        if ambient ~= nil and model ~= ambient.model then return nil end
    end
    if not synth and ambient == nil then return nil end
    local voice: Cast.Voice? = nil
    if profile then
        voice = { id = profile, pace = 100 }
    elseif synth then
        voice = voice_for(role, ped, model, record)
    end
    if voice == nil and ambient == nil then
        Log.info("voice: " .. role .. " only read, nobody there to say it")
        return nil
    end
    if role == "person" and ambient == nil then Faces.prepare() end
    count += 1
    local id = (if role == "person" then "face-" else "") .. session .. "-" .. count
    local token: Spoken = { over = false, spoken = false }
    local request = if voice then string.format("say %s %s %d %s", id, voice.id, voice.pace, text) else nil
    local line: Line = { id = id, role = role, ped = ped, model = model, call_token = call_token, radio = radio,
        street = role == "person" and not driver and call_token == nil, farewell = farewell, introduction = introduction,
        pending = false, pieces = {}, count = nil, at = 1, late = 0,
        asked = clock, made = nil, token = token, ambient = ambient, fragment = fragment, question = question,
        binding = if profile then binding else nil, profile = profile,
        fallback = if ambient then request else nil }
    table.insert(waiting, line)
    if request and ambient == nil then synthesize(line, request) end
    return token
end

-- Older helpers can still send the recording. Never wait for an acknowledgement.
local function cancel(line: Line)
    if not line.pending then return end
    line.pending = false
    if ready then vise.events.emit(ASK, "cancel " .. line.id) end
end

local function drop_line(index: number?)
    local line = table.remove(waiting, index or 1)
    if line ~= nil then
        line.token.over = true
        cancel(line)
    end
end

-- Losing the helper must not cancel an in-game reply. Switching to game
-- voices only also retires old civilian audio without interrupting the radio.
local function remove_local(civilians_only: boolean)
    for i = #waiting, 1, -1 do
        local line = waiting[i]
        if civilians_only and (line.role ~= "person" or (line.profile ~= nil and Assigned.enabled())) then continue end
        line.fallback = nil
        if line.ambient ~= nil then continue end
        if i == 1 and playing ~= nil then
            Voice.audio.stop(playing)
            playing, left = nil, 0
        end
        line.token.spoken = false
        drop_line(i)
    end
end

local function hush()
    if playing ~= nil then
        Voice.audio.stop(playing)
        playing = nil
    end
    left = 0
    if #waiting > 0 then
        vise.events.emit(ASK, "drop")
        Log.info("voice: " .. #waiting .. " waiting or playing dropped")
    end
    for _, line in waiting do line.token.over = true end
    table.clear(waiting)
end

local function valid_volume(n: any): boolean
    return type(n) == "number" and n >= 0 and n <= 100 and n % 10 == 0
end

function Voice.volume(): number
    return volume
end

function Voice.set_volume(percent: number)
    if not valid_volume(percent) or volume == percent then
        return
    end
    volume = percent
    Store.set(VOLUME, percent)
    if percent == 0 then
        -- An interrupted line still needs its reading time, just like a line without audio.
        local active = waiting[1]
        if active ~= nil then
            active.token.spoken = false
        end
        hush()
    end
end

function Voice.sample_label(): string
    if #waiting > 0 or clock < next_sample then
        return t("voice.busy")
    elseif not Settings.get("voices") or volume == 0 or given_up or fails >= MAX_FAILS then
        return t("voice.text_only")
    end
    return t(if ready then "voice.play" else "voice.loading")
end

-- Use the same caption and audio path as a dispatch return. Never start a helper or queue behind live traffic for a test.
function Voice.sample()
    if not State.now.duty.on or #waiting > 0 or clock < next_sample then
        return
    end
    next_sample = clock + SAMPLE_GAP_S
    local e: any = { preview = true, title = t("voice.sample"), body = t("call.dispatch", { line = t("lookup.say.sample") }) }
    Events.emit("speech", e)
    sample = if e.voices ~= nil then e.voices[1] else nil
end

-- The optional last field contains speech ranges in milliseconds. Reject the
-- entire list on malformed timing and keep the usual whole-piece animation.
local function decode(marks: string?, ms: number): { Span }?
    if marks == nil or marks == "" or #marks > 110 then return nil end
    local spans: { Span } = {}
    local last = -1
    for _, pair in string.split(marks, ",") do
        local a, b = string.match(pair, "^(%d+)%-(%d+)$")
        local x, y = tonumber(a), tonumber(b)
        if #spans >= 7 or x == nil or y == nil or x < last or y <= x or y > ms then return nil end
        table.insert(spans, { from = x / 1000, to = y / 1000 })
        last = y
    end
    return spans
end

local function voiced(piece: Piece, remaining: number): number
    local spans = piece.spans
    if spans == nil then return remaining end
    local at = piece.seconds - remaining
    for _, span in spans do
        if at < span.from then return 0 end
        if at < span.to then return span.to - at end
    end
    return 0
end

local function answered(word: any)
    if not wanted or given_up or type(word) ~= "string" then
        return
    elseif word == "ready" then
        if not ready then
            Log.info("voice: ready")
        end
        ready = true
        return
    elseif string.sub(word, 1, 9) == "assigned " then
        if ready then Assigned.receive(string.sub(word, 10)) end
        return
    elseif string.sub(word, 1, 4) == "off " then
        Assigned.reset()
        Log.info("voice: " .. word)
        ready, given_up = false, true
        remove_local(false)
        return
    end
    local id, rest = string.match(word, "^(%S+) (.+)$")
    for i, line in waiting do
        if line.id == id and line.pending then
            local n, of, file, ms, marks = string.match(rest :: string, "^(%d+) (%d+) (%x+%.wav) (%d+) ?([%d,%-]*)$")
            if tonumber(n) == #line.pieces + 1 then
                line.count, line.late, line.made = tonumber(of), 0, line.made or clock
                local duration = tonumber(ms) :: number
                table.insert(line.pieces, { file = FOLDER .. file :: string, seconds = duration / 1000, spans = decode(marks, duration) })
                line.pending = #line.pieces ~= line.count
            else
                line.pending = false
                if line.profile then Log.info("voice: assigned generation failed") end
                Log.info("voice: " .. line.role .. " cut short, the helper made " .. #line.pieces .. " of its pieces")
                if i == 1 then
                    line.count = #line.pieces -- what was made is still said
                else
                    drop_line(i)
                end
            end
            return
        end
    end
end

-- A returned wallet or a final statement can end the call in the same tick.
-- Allow five seconds to start. Already playing local statements can finish
-- while this person is still close, provided no new encounter has begun.
local function final_in_time(line: Line): boolean
    return clock - line.asked <= 5 or (line.call_token ~= nil and line.token.spoken
        and line.ambient == nil and line.guard == nil)
end

local function released(line: Line): boolean
    local now = State.now
    return line.farewell == true and now.duty.on and final_in_time(line)
        and now.call.token == nil and now.call.stage == nil and not now.call.talking
        and now.call.with == nil and now.stop.driver == nil and not now.custody.on
end

-- Check again at playback. An officer or radio line can have held the
-- queue while the person walked away or another encounter began. The
-- street and release menus close as soon as a goodbye is requested.
local function nearby(line: Line, ped: string, x: number?, y: number?, z: number?): boolean
    local now = State.now
    if not now.duty.on or x == nil or y == nil or z == nil then return false end
    local me = now.player.ped
    if me == nil or me == ped or not Native.exists(me) then return false end
    local age = clock - line.asked
    if line.farewell and not final_in_time(line) then return false end
    if line.introduction and (line.call_token == nil or now.call.with ~= ped or not now.call.talking
        or now.stop.driver ~= nil or now.call.stage ~= "on_scene" or age > 3) then return false end
    -- Time spent listening to this very question is not a late reply.
    -- An unrelated radio line or a missing officer recording earns no extension.
    local since = if line.question and line.question.finished then line.question.finished else line.asked
    if line.ambient ~= nil and not line.ambient.asked and clock - since > LATE_S then return false end
    if line.call_token == nil then
        local current = if line.street then now.call.with else now.stop.driver
        if line.street and (now.call.token ~= nil or now.stop.driver ~= nil) then return false end
        if current ~= ped and not released(line) then return false end
    end
    local a, b, c = Native.position(me)
    if a == nil or b == nil or c == nil then return false end
    local limit = if line.street or line.introduction or (line.farewell and line.call_token ~= nil) then 5
        elseif line.call_token ~= nil then PERSON.far else 8
    return (x - a)^2 + (y - b)^2 + (z - c)^2 <= limit^2
end

-- Where a line is heard from. nil: whoever says it is gone.
local function place(line: Line): (number?, number?, number?)
    if line.role == "dispatcher" or line.role == "crew" then -- the radio is in your ear
        return Ears.listen(Voice.audio)
    end
    if line.ambient == nil then Ears.listen(Voice.audio) end
    local ped = line.ped
    if line.call_token ~= nil and line.call_token ~= State.now.call.token and not released(line) then return nil, nil, nil end
    if ped == nil or not Native.exists(ped) then return nil, nil, nil end
    if line.model ~= nil and Native.model(ped) ~= line.model then return nil, nil, nil end
    if Native.is_dead(ped) then return nil, nil, nil end
    if line.profile ~= nil and (line.model == nil or Assigned.voice(line.binding, ped, line.model) ~= line.profile) then
        if line.ambient == nil then return nil, nil, nil end
        line.profile, line.binding, line.fallback = nil, nil, nil
    end
    local px, py, pz = Native.position(ped)
    if line.role == "person" and (not line.token.spoken or line.profile ~= nil or line.farewell)
        and not nearby(line, ped, px, py, pz) then
        if line.ambient ~= nil or line.guard ~= nil then Log.info("voice: ambient reply expired") end
        return nil, nil, nil
    end
    return px, py, pz
end

-- The helper runs on duty only: its voices take memory.
local function look_after_helper(dt: number)
    local want = State.now.duty.on and Settings.get("voices") == true
    if want and not wanted then
        Assigned.reset()
        wanted, given_up, starts, next_start, fails = true, false, 0, 0, 0
        dispatcher = Cast.dispatcher[Voice.random(1, #Cast.dispatcher)]
    elseif not want and wanted and (#waiting == 0 or not Settings.get("voices")) then -- after dispatch said goodbye
        hush()
        wanted, ready = false, false
        Assigned.reset()
        Faces.drop()
        vise.events.emit(ASK, "stop")
    end
    if not wanted or ready or given_up then
        return
    end
    next_start -= dt
    if next_start > 0 then
        return
    end
    next_start = START_S
    starts += 1
    if starts > MAX_STARTS then
        given_up = true
        Log.info("voice: no answer from lfr_voice.asi, local speech unavailable")
        return
    end
    vise.events.emit(ASK, "start")
end

-- Once a line is playing let the speaker finish. Never let an old service
-- status keep a fresh update or a face-to-face answer out of the queue.
local function prune_radio()
    for i = #waiting, 1, -1 do
        local line = waiting[i]
        local tag = line.radio
        if line.role == "person" and not State.now.duty.on and not (i == 1 and playing ~= nil) then
            drop_line(i)
        elseif tag ~= nil and not line.token.spoken and (not tag.current or State.now.clock >= tag.expires) then
            drop_line(i)
            Log.info("voice: skipped radio " .. (if tag.current then "expired" else "superseded"))
        end
    end
end

function Voice.start()
    local saved = Store.get(VOLUME)
    volume = if valid_volume(saved) then saved else 100
    session = string.format("%x", math.random(1, 0xFFFFFF)) -- answers to an earlier run of this script are not ours
    vise.events.on(ANSWER, answered)
    -- before ui/panel, which reads who is still speaking
    Events.on("speech", function(e: any)
        if volume == 0 or not Settings.get("voices") then return end
        if (not ready or fails >= MAX_FAILS) and (type(e.reply) ~= "string" or not Ambient.enabled()) then
            return
        end
        if sample ~= nil and not sample.over then
            hush() -- an incoming line takes priority over the sample
        end
        prune_radio()
        e.voices = {}
        local parts = string.split(e.body, "\n")
        -- When only one slot remains, preserve the answer. The HUD makes
        -- the same choice for a pair of captions.
        local exchange = e.radio == nil and Text.exchange(parts)
        local answer_only = #waiting == MAX_WAITING - 1 and exchange
        for i, part in parts do
            if answer_only and i == 1 then continue end
            e.voices[i] = say(part, if i == #parts and type(e.reply) == "string" then e.reply else nil,
                if type(e.radio) == "table" then e.radio[i] else nil,
                if type(e.voice_record) == "string" then e.voice_record else nil, e.fragment == true, e.farewell == true, e.introduction == true,
                if i == #parts and type(e.binding) == "table" then e.binding else nil,
                if i == 2 and exchange then e.voices[1] else nil)
        end
    end)
end

local function speak(dt: number)
    prune_radio()
    if #waiting > 0 and (Settings.get("native_npc_only") or Assigned.enabled()) then remove_local(true) end
    left -= dt
    local line = waiting[1]
    if line == nil then
        return
    elseif not State.now.player.visible then -- a loading screen
        hush()
        return
    end
    local x, y, z = place(line)
    -- A short reply can start and finish completely while synthesis is
    -- pending. Keep polling even after local playback begins so the game's
    -- mouth animation and voice take priority if its answer arrives late.
    local guard = line.guard
    if x ~= nil and guard ~= nil then
        local result = Ambient.tick(guard, dt, State.now.player.ped)
        if result ~= "fallback" then
            cancel(line) -- the game may keep speaking for several more seconds
            if playing ~= nil then
                Voice.audio.stop(playing)
                playing, left = nil, 0
            end
            line.token.spoken = guard.heard and not line.fragment
            if result == "wait" then return end
            drop_line()
            left = GAP_S
            return
        end
    end
    -- A named answer or an interview can have no matching game context.
    -- Give spontaneous speech precedence even on these local-only lines.
    if x ~= nil and line.role == "person" and line.ambient == nil and guard == nil and line.ped ~= nil
        and (playing ~= nil or (line.pieces[line.at] ~= nil and left <= 0)) and Ambient.speaking(line.ped) then
        if playing ~= nil then Voice.audio.stop(playing); playing = nil end
        line.token.spoken = false
        Log.info("voice: local reply yielded to game speech")
        drop_line()
        left = GAP_S
        return
    end
    if playing ~= nil then
        if Voice.audio.playing(playing) and left > -LOST_S and x ~= nil then
            Voice.audio.move(playing, x, y, z)
            if line.role == "person" and line.ped ~= nil then
                local piece = line.pieces[line.at]
                Faces.talk(line.ped, voiced(piece, left), dt, if piece.spans == nil then piece.seconds else nil)
            end
            return
        end
        Voice.audio.stop(playing)
        playing = nil
        left = if #waiting >= 3 then 0.12 else GAP_S
        line.at += 1
    end
    if x == nil and not line.token.spoken then
        Log.info("voice: " .. line.role .. " not heard, gone before the line began")
    end
    if x == nil or (line.count ~= nil and line.at > line.count :: number) then
        if x == nil and line.farewell and line.role == "person" then line.token.spoken = false end
        if x ~= nil and line.role == "officer" and line.token.spoken then line.token.finished = clock end
        drop_line()
        return
    end
    local reply = line.ambient
    if reply ~= nil then
        if left > 0 then return end
        local result = if reply.asked or Ambient.enabled() then Ambient.tick(reply, dt, State.now.player.ped) else "fallback"
        -- A courtesy at the start of a longer answer does not replace the
        -- remaining caption. Leave the HUD its full reading time.
        line.token.spoken = reply.heard and not line.fragment
        if result == "wait" then return end
        if result == "done" or not ready or fails >= MAX_FAILS or line.fallback == nil then
            drop_line()
            left = GAP_S
            return
        end
        Faces.prepare()
        Log.info("voice: ambient reply local fallback")
        synthesize(line, line.fallback)
        if reply.asked then line.guard = reply end
        line.ambient, line.fallback = nil, nil
        return
    end
    local piece = line.pieces[line.at]
    if piece == nil then
        line.late += dt
        local next_line = waiting[2]
        if line.radio ~= nil and not line.token.spoken and line.late >= 2.5 and next_line ~= nil
            and (next_line.pieces[1] ~= nil or next_line.ambient ~= nil) then
            Log.info("voice: skipped radio synthesis delay")
            line.radio.current = false
            drop_line()
        elseif line.late > LATE_S then
            Log.info("voice: a line took too long to make")
            drop_line()
        end
        return
    elseif left > 0 then
        return
    end
    local sound = if line.role == "dispatcher" or line.role == "crew" then RADIO else PERSON
    local options = { volume = sound.volume * volume / 100, near = sound.near, far = sound.far }
    local ok, id = pcall(Voice.audio.play_at, piece.file, x, y, z, options)
    if not ok or type(id) ~= "number" then
        fails += 1
        Log.info("voice: could not play " .. piece.file
            .. (if fails >= MAX_FAILS then ", nobody speaks until your next shift" else ""))
        drop_line()
        return
    end
    playing, left, fails = id, piece.seconds, 0
    Faces.begin()
    if not line.token.spoken then
        line.token.spoken = true
        local role = if line.profile then "assigned" else line.role
        Log.info(string.format("voice: %s heard after %.1f s, made in %.1f s", role, clock - line.asked,
            (line.made or clock) - line.asked))
    end
end

function Voice.tick(dt: number)
    clock += dt
    look_after_helper(dt)
    speak(dt)
end

function Voice.stop(reason: string)
    hush()
    table.clear(chosen)
    Assigned.reset()
    sample, next_sample = nil, 0
    if reason ~= "shutdown" then
        Faces.drop()
    end
    if wanted then
        vise.events.emit(ASK, "stop")
    end
    wanted, ready = false, false
end

return Voice :: typeof(Voice) & Types.Module
