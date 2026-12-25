--!nonstrict
-- The game's siren takes over from a sound of our own long after the siren was switched on, and that one unmute is lost.
-- The rounds keep their real length here. The car is a stand-in, not the game: nothing here says what the game does.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")
local Lights = require("lfr/duty/lights")
local Siren = require("lfr/duty/siren")
local List = require("lfr/data/sirens")

local BAR, SWITCH, MUTE = "VEHICLE::_SET_EMERGENCY_VEHICLE_SIREN_STATE", "VEHICLE::_SET_VEHICLE_SPECIAL_LIGHTS", "VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS"
local ME, CAR = T.handle(1), T.handle(2)
local car = { state = 0, muted = false }
local bars, unmutes, looks, lost = 0, 0, 0, 0
local function loud() return car.state > 0 and not car.muted end

Native.exists = function() return true end
Native.vehicle = function() return CAR end
Native.position = function() return 0, 0, 0 end
Native.model = function() return nil end
Parts.is_emergency = function() return true end
Native.call = function(name, _, _, a)
    if name == BAR then car.state = a; bars += 1
    elseif name == SWITCH then car.state = if a then 1 else 0; bars += 1
    elseif name == MUTE then
        if a == false then unmutes += 1 end
        if a == false and lost > 0 then lost -= 1 else car.muted = a end
    elseif name == "VEHICLE::IS_VEHICLE_SIREN_ON" then return true, car.state > 0
    elseif name == "VEHICLE::IS_VEHICLE_SIREN_AUDIO_ON" then looks += 1; return true, loud()
    elseif name == "VEHICLE::_HAS_NAMED_VEHICLE_CONTROL_INPUT" or name == "VEHICLE::GET_IS_VEHICLE_ENGINE_RUNNING" then return true, true
    end
    return true, nil
end

local files, plays, playing = false, 0, {}
Siren.audio = {
    play_at = function()
        if not files then return nil end
        plays += 1
        playing[plays] = true
        return plays
    end,
    playing = function(id) return playing[id] == true end,
    stop = function(id) playing[id] = nil end,
    move = function() return true end,
    listener = function() end,
}

local function run(s)
    for i = 1, math.ceil(s / 0.05) do
        if i % 200 == 0 then vise.wait(0) end -- only so many steps in one go
        Lights.tick(0.05)
        Siren.tick(0.05)
    end
end
local function watch() bars, unmutes, looks = 0, 0, 0 end

-- The siren on with the first tone, and every look at the car long over.
local function siren_on(with_files)
    vise.wait(0)
    lost, files = 0, true
    Lights.stop("test")
    run(5)
    repeat Events.emit("siren.next") until Siren.tone() == "siren.wail"
    car.state, car.muted, files = 0, false, with_files
    Events.emit("key.code3")
    run(10)
    T.truthy(car.state > 0)
    T.equal(Siren.custom(), with_files)
    T.equal(loud(), not with_files)
    watch()
end

State.now.player.ped, State.now.player.visible, State.now.duty.on = ME, true, true
Lights.start()
Siren.start()

T.test("takeover: no sound files, the next siren sound is asked for, one unmute is lost", function()
    siren_on(false)
    lost = 1
    Events.emit("key.siren_sound")
    run(6)
    T.equal(Siren.custom(), false)
    T.equal(loud(), true)
    T.equal(unmutes, 2)
    T.equal(bars, 0)
end)

T.test("takeover: after a whole round our sound cannot start again, one unmute is lost", function()
    T.truthy(List[1].round > 60)
    siren_on(true)
    files, lost = false, 1
    run(List[1].round)
    T.equal(Siren.custom(), false)
    T.equal(loud(), true)
    T.equal(unmutes, 2)
    T.equal(bars, 0)
end)

T.test("takeover: the game never takes it: the event's one and two more, then it leaves the car alone", function()
    siren_on(false)
    lost = math.huge
    Events.emit("key.siren_sound")
    run(30)
    T.equal(unmutes, 3)
    T.equal(looks, 3)
    T.equal(bars, 0)
end)

T.test("takeover: tries spent when the siren was switched on do not count against it", function()
    siren_on(false)
    Events.emit("key.code3")
    run(5)
    lost = math.huge
    Events.emit("key.code3")
    car.muted = true
    run(10)
    T.equal(loud(), false)
    lost = 1
    watch()
    Events.emit("key.siren_sound")
    run(6)
    T.equal(loud(), true)
    T.equal(unmutes, 2)
end)

T.test("takeover: nothing lost, one look and no more words", function()
    siren_on(false)
    Events.emit("key.siren_sound")
    run(10)
    T.equal(loud(), true)
    T.equal(unmutes, 1)
    T.equal(looks, 1)
end)

T.test("takeover: another sound of our own: the game's stays muted", function()
    siren_on(true)
    Events.emit("key.siren_sound")
    run(10)
    T.equal(Siren.custom(), true)
    T.equal(loud(), false)
    T.equal(unmutes, 0)
    T.equal(looks, 0)
end)

T.test("takeover: siren off right after it: silent, and it stays so", function()
    siren_on(false)
    lost = 1
    Events.emit("key.siren_sound")
    run(0.1)
    Events.emit("key.siren")
    watch()
    run(10)
    T.truthy(car.state > 0)
    T.equal(loud(), false)
    T.equal(unmutes, 0)
end)

T.test("takeover: while the siren still starts, the first look comes no sooner than before", function()
    siren_on(false)
    Events.emit("key.code3")
    run(5)
    files = false
    repeat Events.emit("siren.next") until Siren.tone() == "siren.wail" -- to be tried again, fails on the first tick
    watch()
    Events.emit("key.code3")
    run(2.5)
    T.equal(Siren.custom(), false)
    T.equal(looks, 0)
    run(0.5)
    T.equal(looks, 1)
end)
