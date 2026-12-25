--!nonstrict
-- The game's own siren wanted, the bar lit, but no sound: what duty/lights does about it, and what it must not do.
--
-- The car here is a stand-in, not the game. It keeps two things apart, as VISE's notes on 1.0.2.1 and Lightbar describe
-- them: the light state (0 to 5) and a mute flag. "Lit" reads the first, "loud" needs both.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")
local Lights = require("lfr/duty/lights")
local Siren = require("lfr/duty/siren")
local List = require("lfr/data/sirens")

local BAR, SWITCH, MUTE = "VEHICLE::_SET_EMERGENCY_VEHICLE_SIREN_STATE", "VEHICLE::_SET_VEHICLE_SPECIAL_LIGHTS", "VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS"
local LIT, LOUD = "VEHICLE::IS_VEHICLE_SIREN_ON", "VEHICLE::IS_VEHICLE_SIREN_AUDIO_ON"

local ME, A, B = T.handle(1), T.handle(2), T.handle(3)
local cars, driving, gone = {}, A, {}
local writes, reads = {}, 0 -- what was asked of the game since the last watch()
local lost = 0 -- so many unmutes the game does not take
local fails = {} -- natives that fail

local function loud(c) return cars[c].state > 0 and not cars[c].muted end

Native.exists = function(c) return not gone[c] end
Native.vehicle = function() return driving end
Native.position = function() return 0, 0, 0 end
Native.model = function() return nil end
Parts.is_emergency = function() return true end
Native.call = function(name, _, c, a)
    local car = cars[c]
    if name == BAR or name == SWITCH or name == MUTE then
        T.truthy(not gone[c]) -- never a word to a car that is gone
        table.insert(writes, { name = name, car = c, value = a })
    elseif name == LOUD then
        reads += 1
    end
    if fails[name] then return false, nil end
    if name == BAR then car.state = a
    elseif name == SWITCH then car.state = if a then 1 else 0
    elseif name == MUTE then
        if a == false and lost > 0 then lost -= 1 else car.muted = a end
    elseif name == LIT then return true, car.state > 0
    elseif name == LOUD then return true, loud(c)
    elseif name == "VEHICLE::_HAS_NAMED_VEHICLE_CONTROL_INPUT" then return true, true
    elseif name == "VEHICLE::GET_IS_VEHICLE_ENGINE_RUNNING" then return true, true
    end
    return true, nil
end

local custom = false
local real_custom = Siren.custom
local function stand_in() return custom end
Siren.custom = stand_in

local function run(s, also)
    for _ = 1, math.ceil(s / 0.05) do
        Lights.tick(0.05)
        if also ~= nil then also() end
    end
end
local function watch() table.clear(writes); reads = 0 end
local function count(name, value, c)
    local n = 0
    for _, w in writes do
        if w.name == name and (value == nil or w.value == value) and (c == nil or w.car == c) then n += 1 end
    end
    return n
end
-- The light bar was left alone: no pattern, no switch.
local function bar_untouched() T.equal(count(BAR) + count(SWITCH), 0) end

-- Off, both cars as new, and every check of before run out.
local function clean()
    vise.wait(0) -- a test has only so many steps in one go
    custom, lost, driving, Siren.custom = false, 0, A, stand_in
    table.clear(fails)
    table.clear(gone)
    for _, c in { A, B } do cars[c] = cars[c] or { state = 0, muted = false } end
    Lights.stop("test")
    run(5)
    for _, c in { A, B } do cars[c].state, cars[c].muted = 0, false end
    watch()
end

-- Lights and siren on, the steps done, the first look at the car still to come.
local function siren_on()
    clean()
    Events.emit("key.code3")
    run(1.2)
    T.truthy(cars[A].state > 0 and loud(A))
    T.equal(reads, 0)
    watch()
end

State.now.player.ped, State.now.player.visible, State.now.duty.on = ME, true, true
Lights.start()

T.test("silent siren: the flag is taken back once, and the lit bar is not touched", function()
    siren_on()
    cars[A].muted = true
    local pattern = cars[A].state
    run(6)
    T.equal(loud(A), true)
    T.equal(count(MUTE, false), 1)
    T.equal(count(MUTE, true), 0)
    T.equal(cars[A].state, pattern)
    bar_untouched()
end)

T.test("silent siren: when the first try is lost there is a second", function()
    siren_on()
    cars[A].muted, lost = true, 1
    run(6)
    T.equal(loud(A), true)
    T.equal(count(MUTE, false), 2)
    bar_untouched()
end)

T.test("silent siren: two tries, one last look, then it leaves the car alone", function()
    siren_on()
    cars[A].muted, lost = true, math.huge
    run(8)
    T.equal(loud(A), false)
    T.equal(count(MUTE), 2)
    T.equal(reads, 3)
    bar_untouched()
end)

T.test("silent siren: somebody mutes it again and again, no fight over it", function()
    siren_on()
    cars[A].muted = true
    run(8, function() cars[A].muted = true end)
    T.equal(count(MUTE, false), 2)
    T.equal(count(MUTE, true), 0)
    bar_untouched()
end)

T.test("silent siren: the native fails, two tries and no error", function()
    siren_on()
    cars[A].muted, fails[MUTE] = true, true
    run(8)
    T.equal(count(MUTE, false), 2)
    bar_untouched()
end)

T.test("silent siren: a dark bar is lit first, then the sound comes back", function()
    siren_on()
    cars[A].state, cars[A].muted = 0, true
    run(6)
    T.truthy(cars[A].state > 0)
    T.equal(loud(A), true)
    T.equal(count(BAR), 1)
    T.equal(count(SWITCH), 0)
    T.equal(count(MUTE, false), 1)
    T.equal(writes[1].name, BAR)
end)

T.test("nothing to do: lit and loud, not one word to the car", function()
    siren_on()
    run(8)
    T.equal(loud(A), true)
    T.equal(#writes, 0)
    T.equal(reads, 1)
end)

T.test("nothing to do: lights without the siren are never made loud", function()
    clean()
    Events.emit("key.lights")
    run(8)
    T.truthy(cars[A].state > 0)
    T.equal(loud(A), false)
    T.equal(count(MUTE, false), 0)
end)

T.test("no answer about the sound is no reason to unmute", function()
    siren_on()
    cars[A].muted, fails[LOUD] = true, true
    run(8)
    T.equal(#writes, 0)
    T.equal(reads, 3)
end)

T.test("siren off after it was put right: silent again, the bar stays", function()
    siren_on()
    cars[A].muted = true
    run(6)
    T.equal(loud(A), true)
    Events.emit("key.siren")
    watch()
    run(10)
    T.truthy(cars[A].state > 0)
    T.equal(loud(A), false)
    T.equal(count(MUTE, false), 0)
end)

T.test("another car before the look: neither the old one nor the new one is unmuted", function()
    siren_on()
    cars[A].muted = true
    cars[B].state, cars[B].muted = 1, true -- lights only, as the last driver left it
    driving = B
    run(10)
    T.equal(State.now.lights.car, B)
    T.equal(State.now.lights.siren, false)
    T.equal(count(MUTE, false), 0)
    -- the old one is switched off, two writes, and never touched again; the new one kept silent, as always
    T.equal(#writes, count(MUTE, true, B) + 2)
    T.equal(cars[A].state, 0)
    T.equal(loud(A), false)
    T.equal(loud(B), false)
end)

T.test("the car is gone before the look: nothing is asked of it", function()
    siren_on()
    cars[A].muted, gone[A], driving = true, true, nil
    run(10)
    T.equal(#writes, 0)
    T.equal(State.now.lights.car, nil)
    T.equal(State.now.lights.siren, false)
end)

T.test("unload and the end of the shift: off, and nothing after that makes it loud", function()
    for _, over in { function() Lights.stop("removed") end, function() Events.emit("duty.changed", { on = false }) end } do
        siren_on()
        cars[A].muted = true
        over()
        T.equal(cars[A].state, 0)
        run(10)
        T.equal(cars[A].state, 0)
        T.equal(count(MUTE, false), 0)
    end
end)

T.test("a sound of our own plays: the game's stays muted", function()
    clean()
    custom = true
    Events.emit("key.code3")
    run(8)
    T.truthy(cars[A].state > 0)
    T.equal(State.now.lights.siren, true)
    T.equal(loud(A), false)
    T.equal(count(MUTE, false), 0)
end)

T.test("our own sound ends while the car is still being looked at, and the unmute is lost: it is made good", function()
    clean()
    custom = true
    Events.emit("key.code3")
    run(1.2)
    custom, lost = false, 1
    watch()
    Events.emit("siren.changed")
    T.equal(loud(A), false)
    run(6)
    T.equal(loud(A), true)
    T.equal(count(MUTE, false), 2) -- the event's and one more
    bar_untouched()
end)

-- From here with the real duty/siren in the same order as in the game, only its audio is a stand-in.
local plays, playing, there = 0, {}, true
Siren.audio = {
    play_at = function()
        if not there then return nil end
        plays += 1
        playing[plays] = true
        return plays
    end,
    playing = function(id) return playing[id] == true end,
    stop = function(id) playing[id] = nil end,
    move = function() return true end,
    listener = function() end,
}
Siren.start()

T.test("with duty/siren: the next round of our sound cannot play, and the game's siren takes over although one unmute is lost", function()
    clean()
    Siren.custom = real_custom
    local first = List[1]
    local round = first.round
    first.round = 1.5
    local function both(s) run(s, function() Siren.tick(0.05) end) end
    Events.emit("key.code3")
    both(1.2)
    T.equal(plays, 1)
    T.equal(Siren.custom(), true)
    T.equal(loud(A), false)
    there, lost = false, 1
    watch()
    both(6)
    T.equal(Siren.custom(), false)
    T.equal(loud(A), true)
    T.equal(count(MUTE, false), 2)
    bar_untouched()
    Events.emit("key.code3")
    both(1)
    T.equal(loud(A), false)
    first.round = round
end)
