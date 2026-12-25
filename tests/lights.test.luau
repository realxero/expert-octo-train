--!nonstrict
-- The light bar, the siren and the yellow lamps, with a stand-in for the car.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")
local Lights = require("lfr/duty/lights")
local Arrow = require("lfr/duty/arrow")
local Siren = require("lfr/duty/siren")

local ME, CAR = T.handle(1), T.handle(2)
local car = { bar = 0, siren = false, muted = false, left = false, right = false, hazards = false, speed = 0 }
local driving, police, chirps, blocked = CAR, true, 0, 0
local notices = {}
Events.on("notice", function(e) table.insert(notices, e.id) end)

Native.exists = function() return true end
Native.vehicle = function() return driving end
Native.position = function() return 0, 0, 0 end
Native.model = function() return "0xAB8A9425D879B1C4" end -- vise-validate: model-hash
Parts.is_emergency = function() return police end
local missing
local unknown_pattern = nil
local has_nil, reads = nil, 0 -- a pattern the game answers nothing about, and how often it was asked for yellow
local bar_writes = {}
local stuck = {} -- lamp groups somebody switched on by hand
Native.call = function(name, _, _, a, b, c)
    if name == "AUDIO::BLIP_SIREN" then chirps += 1
    elseif name == "VEHICLE::_SET_EMERGENCY_VEHICLE_SIREN_STATE" then
        car.bar = a
        table.insert(bar_writes, a)
    elseif name == "VEHICLE::_SET_VEHICLE_SPECIAL_LIGHTS" then car.siren = a
    elseif name == "VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS" then car.muted = a
    elseif name == "VEHICLE::IS_VEHICLE_SIREN_ON" then return true, car.siren or car.bar > 0
    elseif name == "VEHICLE::IS_VEHICLE_SIREN_AUDIO_ON" then return true, car.siren and not car.muted
    elseif name == "VEHICLE::_GET_LIGHTS_STATE" then return true, if a == 0xE91D4563 then car.left elseif a == 0xF9C8D7FC then car.right elseif a == 0x45497C0D then car.hazards else stuck[a] == true
    elseif name == "VEHICLE::_SET_LIGHTS_STATE" then
        if a == 0x45497C0D then car.hazards = b elseif a == 0xE91D4563 then car.left = b elseif a == 0xF9C8D7FC then car.right = b else stuck[a] = b end
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, car.speed
    elseif name == "VEHICLE::_HAS_NAMED_VEHICLE_CONTROL_INPUT" then
        if a == 0xD3E033B7 then reads += 1 end
        if a == has_nil then return true, nil end
        if a == unknown_pattern then return false, nil end
        return true, not missing[a]
    elseif name == "PAD::DISABLE_CONTROL_ACTION" then blocked += 1
    end
    return true, nil
end

missing = {} -- patterns this car does not have
local custom = false
Siren.custom = function() return custom end

local function run(module, s)
    for _ = 1, math.ceil(s / 0.05) do module.tick(0.05) end
end
local function loud() return car.siren and not car.muted end

State.now.player.ped, State.now.player.visible = ME, true
Lights.start()
Arrow.start()

T.test("lights: off duty the keys do nothing", function()
    Events.emit("key.lights")
    T.equal(car.bar, 0)
    T.equal(notices, {})
    State.now.duty.on = true
end)

T.test("lights: the bar without the siren, and it stays silent", function()
    Events.emit("key.lights")
    T.equal(car.bar, 1)
    T.equal(loud(), false)
    car.muted = false -- the game forgets it
    run(Lights, 2)
    T.equal(car.muted, true)
    T.equal(notices, {}) -- you see it, no message needed
end)

T.test("lights: siren on and off, the bar stays", function()
    Events.emit("key.siren")
    run(Lights, 3)
    T.equal(car.bar, 1)
    T.equal(loud(), true)
    Events.emit("key.siren")
    run(Lights, 1)
    T.equal(car.bar, 1)
    T.equal(loud(), false)
end)

T.test("lights: the next pattern, and off", function()
    Events.emit("key.light_pattern")
    run(Lights, 1)
    T.equal(car.bar, 3) -- 2 is the yellow lamps, not a pattern to choose
    Events.emit("key.siren")
    Events.emit("key.lights") -- while the siren is still starting: only the bar
    run(Lights, 2)
    T.equal(car.bar, 3)
    T.equal(loud(), false)
    Events.emit("key.lights")
    T.equal(car.bar, 0)
    T.equal(car.siren, false)
end)

T.test("lights: another pattern does not stop the siren", function()
    Events.emit("key.siren")
    run(Lights, 2)
    local before = car.bar
    Events.emit("key.light_pattern")
    run(Lights, 2)
    T.truthy(car.bar ~= before)
    T.equal(loud(), true)
    for _ = 1, 3 do Events.emit("key.light_pattern"); run(Lights, 2) end -- all the way round
    T.equal(car.bar, before)
    Events.emit("key.code3")
    T.equal(car.bar, 0)
end)

T.test("lights: both together, both off again", function()
    Events.emit("key.code3")
    run(Lights, 2)
    T.equal(car.bar, 3)
    T.equal(loud(), true)
    Events.emit("key.code3")
    run(Lights, 2)
    T.equal(car.bar, 0)
    T.equal(loud(), false)
end)

T.test("lights: a chirp, after which a lit bar is silent again", function()
    Events.emit("key.lights")
    Events.emit("key.chirp")
    T.equal(chirps, 1)
    T.equal(car.muted, false)
    run(Lights, 1)
    T.equal(car.muted, true)
    Events.emit("key.lights")
end)

T.test("lights: on foot the buttons do nothing, not even a message", function()
    driving = nil
    Events.emit("key.lights")
    T.equal(notices, {})
    driving = CAR
end)

T.test("lights: a car without any says so", function()
    driving, police = T.handle(3), false
    Events.emit("key.lights")
    T.equal(notices[#notices], "lights.none")
    driving, police = CAR, true
end)

T.test("lights: the end of the shift switches them off", function()
    Events.emit("key.lights")
    T.equal(car.bar, 3)
    Events.emit("duty.changed", { on = false })
    T.equal(car.bar, 0)
end)

local function both(seconds)
    for _ = 1, seconds / 0.05 do Arrow.tick(0.05); Lights.tick(0.05) end
end

-- without the plugin
T.test("turn signal: without the plugin a blinker is only a blinker while the emergency lights are off", function()
    State.now.duty.on = true
    car.left = true
    both(2)
    T.equal(car.bar, 0)
    car.left = false
    both(2)
end)

T.test("turn signal: standing with the lights on the blinker brings the yellow lamps, then the old pattern again", function()
    Events.emit("key.light_pattern")
    both(2)
    Events.emit("key.light_pattern")
    both(2)
    local before = car.bar
    T.truthy(before ~= Arrow.PATTERN and before > 0)
    car.left = true
    both(2)
    T.equal(car.bar, Arrow.PATTERN)
    car.speed = 3 -- rolling on slowly: it stays
    both(2)
    T.equal(car.bar, Arrow.PATTERN)
    car.speed = 5 -- driving: no yellow next to red and blue
    both(2)
    T.equal(car.bar, before)
    car.speed = 3
    both(2)
    T.equal(car.bar, before)
    car.speed = 1
    both(2)
    T.equal(car.bar, Arrow.PATTERN)
    car.left, car.speed = false, 0
    both(3)
    T.equal(car.bar, before)
    T.equal(loud(), false)
end)

T.test("turn signal: the siren is not interrupted", function()
    Events.emit("key.siren")
    run(Lights, 3)
    local with = car.bar
    car.right = true
    both(2)
    T.equal(car.bar, with)
    T.equal(loud(), true)
    car.right = false
    both(2)
    Events.emit("key.lights"); Events.emit("key.lights")
    run(Lights, 1)
    T.equal(car.bar, 0)
end)

T.test("turn signal: by hand it outlasts another pattern, and ends with the lights", function()
    Events.emit("lights.yellow")
    both(2)
    T.equal(car.bar, Arrow.PATTERN)
    T.equal(loud(), false)
    Events.emit("key.lights") -- the emergency lights on: still there while you stand
    both(4)
    T.equal(car.bar, Arrow.PATTERN)
    Events.emit("key.light_pattern")
    both(4)
    T.equal(car.bar, Arrow.PATTERN)
    Events.emit("lights.yellow") -- taken back
    both(2)
    T.truthy(car.bar > 0 and car.bar ~= Arrow.PATTERN)
    Events.emit("lights.yellow")
    both(2)
    Events.emit("key.lights")
    both(2)
    T.equal(car.bar, 0)
    T.equal(Arrow.by_hand, 0)
end)

T.test("turn signal: with the blinker only when the menu says so", function()
    Events.emit("key.lights")
    Events.emit("arrow.next")
    T.equal(Arrow.with_blinker(), false)
    car.right = true
    both(2)
    T.truthy(car.bar ~= Arrow.PATTERN)
    Events.emit("arrow.next")
    both(2)
    T.equal(car.bar, Arrow.PATTERN)
    car.right = false
    both(3)
    Events.emit("key.lights")
    both(1)
    T.equal(car.bar, 0)
end)

T.test("hazard lights: on and off with the button, and they end a blinker", function()
    car.left = true
    Events.emit("key.hazards")
    T.equal(car.hazards, true)
    T.equal(car.left, false)
    Events.emit("key.hazards")
    T.equal(car.hazards, false)
    both(2)
end)

T.test("the game's own button is kept off L3 in a police car, and nowhere else", function()
    local pad = State.now.pad
    State.now.pad, blocked = true, 0
    run(Lights, 0.2)
    T.truthy(blocked > 0)
    driving, police, blocked = T.handle(9), false, 0
    run(Lights, 0.2)
    T.equal(blocked, 0)
    driving, police, State.now.pad = CAR, true, pad
end)

T.test("lights: what the game switched on by itself is switched off again", function()
    Events.emit("key.lights")
    run(Lights, 0.3)
    car.siren, car.muted = true, false
    run(Lights, 2.5)
    T.equal(loud(), false)
    Events.emit("key.lights")
    run(Lights, 1)
end)

T.test("lights: only the patterns this car has, the others would stay dark", function()
    missing = { [0x4033CB99] = true, [0x30A142F2] = true } -- 1 and 3
    driving = T.handle(20)
    Events.emit("key.lights")
    run(Lights, 1)
    T.truthy(car.bar == 4 or car.bar == 5)
    for _ = 1, 4 do
        Events.emit("key.light_pattern")
        run(Lights, 1)
        T.truthy(car.bar == 4 or car.bar == 5)
    end
    Events.emit("key.lights")
    run(Lights, 1)
    missing[0xD3E033B7] = true -- no yellow lamps
    driving = T.handle(21)
    Events.emit("lights.yellow")
    both(2)
    T.equal(car.bar, 0)
    missing, driving = {}, CAR
end)

T.test("lights: with a siren sound of our own the game's stays quiet, and it comes back when that ends", function()
    custom = true
    Events.emit("key.code3")
    run(Lights, 3)
    T.truthy(car.bar > 0)
    T.equal(loud(), false)
    T.equal(State.now.lights.siren, true)
    custom = false
    Events.emit("siren.changed")
    T.equal(loud(), true)
    Events.emit("key.code3")
    run(Lights, 1)
    local now = State.now.lights
    T.equal(now.car, CAR)
    T.equal(now.flashing or now.siren, false)
    T.equal(now.yellow, 0)
end)

-- the plugin, as far as the script sees it
local Lamps = require("lfr/duty/lamps")
local asked, says, there = {}, "yes", true -- there = the plugin knows this version of the game
vise.events.on("lfr:lamps", function(text)
    local session = string.match(text, "^hello2 (%x+)$")
    if session ~= nil then
        vise.events.emit("lfr:lamps.answer", (if there then "ready2 " else "off2 ") .. session)
        return
    end
    local token, seq, side, mode, hex = string.match(text, "^v2 (%x+) (%x+) (%d) (%d) (%x+)$")
    T.truthy(token ~= nil)
    -- Keep the pre-existing assertions about side, mode and car, independent of the wire envelope.
    table.insert(asked, side .. " " .. mode .. " " .. hex)
    if side ~= "0" then
        vise.events.emit("lfr:lamps.answer", says .. "2 " .. token .. " " .. seq .. " " .. hex)
    end
end)
local function all(seconds)
    for _ = 1, seconds / 0.05 do Arrow.tick(0.05); Lamps.tick(0.05); Lights.tick(0.05) end
end
local function last() return string.sub(asked[#asked] or "", 1, 3) end

T.test("one side: without an answer from the plugin both sides light up", function()
    T.equal(Lamps.can(CAR), false)
    Lamps.start()
    all(0.2)
    T.equal(Lamps.can(CAR), true)
end)

T.test("whole bar: with the emergency lights off the bar follows the blinker, without a flash pattern", function()
    car.left = true
    all(1)
    T.equal(car.bar, 0)
    T.equal(last(), "1 1")
    T.equal(#asked[#asked], 36)
    T.equal(State.now.lights.yellow, 1)
    T.equal(State.now.lights.flashing, true)
    car.speed = 30 -- at any speed, like any blinker
    all(2)
    T.equal(last(), "1 1")
    car.left, car.right = false, true
    all(1)
    T.equal(last(), "2 1")
    Events.emit("key.hazards")
    all(1)
    T.equal(last(), "3 1")
    Events.emit("key.hazards")
    all(3)
    T.equal(last(), "0 0")
    T.equal(State.now.lights.flashing, false)
    car.speed = 0
end)

T.test("whole bar: getting into a police car is enough, no button first", function()
    driving = nil
    all(0.2)
    driving = T.handle(40)
    all(0.2)
    car.right = true
    all(1)
    T.equal(last(), "2 1")
    car.right, driving = false, CAR
    all(3)
end)

T.test("one side: with the emergency lights on only the back, at walking speed, and the old pattern again", function()
    Events.emit("key.lights")
    all(3)
    while car.bar == 1 do
        Events.emit("key.light_pattern")
        all(3)
    end
    local before = car.bar
    T.truthy(before ~= 1 and before > 0)
    car.left = true
    all(1)
    T.equal(car.bar, 1)
    T.equal(last(), "1 0")
    car.speed = 10
    all(1)
    T.equal(car.bar, before)
    T.equal(last(), "0 0")
    T.equal(State.now.lights.yellow, 0)
    car.speed = 0
    car.left, car.right = false, true
    all(2)
    T.equal(last(), "2 0")
    Events.emit("key.light_pattern") -- another pattern does not take it away
    all(2)
    T.equal(last(), "2 0")
    T.equal(car.bar, 1)
    car.right = false
    all(3)
    T.truthy(car.bar ~= 1 or before == 5)
    Events.emit("key.lights")
    all(1)
    T.equal(car.bar, 0)
end)

T.test("one side: by hand off, left, right, both; off means dark, also what was lit by hand", function()
    Events.emit("lights.yellow")
    all(1)
    T.equal(last(), "1 1")
    Events.emit("lights.yellow")
    all(1)
    T.equal(last(), "2 1")
    Events.emit("key.lights") -- the emergency lights come on, the arrow stays at the back
    all(3)
    T.equal(car.bar, 1)
    T.equal(last(), "2 0")
    Events.emit("lights.yellow")
    all(1)
    T.equal(last(), "3 0")
    stuck[0xC84B7B84] = true
    Events.emit("key.lights")
    all(1)
    T.equal(car.bar, 0)
    T.equal(last(), "0 0")
    T.equal(Arrow.by_hand, 0)
    T.equal(stuck[0xC84B7B84], false)
end)

T.test("one side: a car whose lamps the plugin does not know", function()
    says = "no"
    driving = T.handle(30)
    all(0.2)
    car.left = true
    all(2)
    T.equal(Lamps.can(driving), false)
    T.equal(car.bar, 0) -- a mere blinker is no reason for white flashes to the front
    car.left = false
    all(2)
    Events.emit("lights.yellow")
    all(2)
    T.equal(car.bar, Arrow.PATTERN)
    Events.emit("lights.yellow")
    all(1)
    T.equal(car.bar, 0)
    says, driving = "yes", CAR
end)

T.test("another siren sound with both sticks, only while you hear one", function()
    local nexts = 0
    Events.on("siren.next", function() nexts += 1 end)
    Events.emit("key.siren_sound")
    T.equal(nexts, 0)
    Events.emit("key.code3")
    all(2)
    Events.emit("key.siren_sound")
    T.equal(nexts, 1)
    Events.emit("key.code3")
    all(1)
end)

-- SIG-01: native pattern 2 and the plugin's pattern-1 lamp tables are independent.
-- The event mock below represents a plugin candidate and its reply, not a real car's lamp layout.
local FIRST_HASH, YELLOW_HASH = 0x4033CB99, 0xD3E033B7
-- The plugin only answers a question, so another answer needs a new conversation.
local function plugin(known)
    there = known
    Lamps.stop()
    Lamps.start()
    all(0.1)
end
local function signal_car(id, yellow, first, ready, reply, unknown)
    T.wait(1) -- VISE counts the steps of all tests that run in one go, and stops them at 120000
    has_nil = nil
    State.now.duty.on = false
    Events.emit("duty.changed", { on = false })
    all(1)
    car.bar, car.siren, car.muted = 0, false, false
    car.left, car.right, car.hazards, car.speed = false, false, false, 0
    missing = { [YELLOW_HASH] = not yellow, [FIRST_HASH] = not first }
    unknown_pattern = if unknown then YELLOW_HASH else nil
    says = reply or "yes"
    plugin(ready)
    driving, police, State.now.duty.on = T.handle(id), true, true
    all(0.3) -- adopt a fresh car and read its capabilities
    table.clear(asked)
    table.clear(bar_writes)
end
local function no_native_yellow()
    for _, n in bar_writes do T.truthy(n ~= Arrow.PATTERN) end
end

T.test("SIG-01: candidate plugin follows blinkers and hazards without native yellow", function()
    signal_car(51, false, true, true)
    car.left = true
    all(2)
    T.equal(last(), "1 1")
    T.equal(car.bar, 0)
    T.equal(State.now.lights.yellow, Lamps.LEFT)
    car.left, car.right = false, true
    all(2)
    T.equal(last(), "2 1")
    Events.emit("key.hazards")
    all(2)
    T.equal(last(), "3 1")
    Events.emit("key.hazards")
    all(2)
    T.equal(last(), "0 0")
    T.equal(State.now.lights.yellow, Lamps.OFF)
    T.equal(State.now.lights.flashing, false)
    no_native_yellow()
end)

T.test("SIG-01: native-only fallback retains manual and slow emergency behavior", function()
    signal_car(52, true, true, false)
    car.left = true
    all(2)
    T.equal(car.bar, 0) -- no white front flashes from a mere blinker
    car.left = false
    all(2)
    Events.emit("lights.yellow")
    all(2)
    T.equal(Arrow.by_hand, Lamps.BOTH)
    T.equal(car.bar, Arrow.PATTERN)
    Events.emit("lights.yellow")
    all(2)
    T.equal(Arrow.by_hand, Lamps.OFF)
    T.equal(car.bar, 0)
    Events.emit("key.lights")
    all(2)
    local before = car.bar
    T.truthy(before > 0 and before ~= Arrow.PATTERN)
    car.right = true
    all(2)
    T.equal(car.bar, Arrow.PATTERN)
    car.speed = 10
    all(2)
    T.equal(car.bar, before)
    car.right, car.speed = false, 0
    all(2)
    T.equal(#asked, 0)
end)

T.test("SIG-01: neither capability leaves blinkers and emergency patterns alone", function()
    signal_car(53, false, true, false)
    car.left = true
    Events.emit("lights.yellow")
    all(2)
    T.equal(Arrow.by_hand, Lamps.OFF)
    T.equal(car.bar, 0)
    T.equal(car.left, true)
    T.equal(#asked, 0)
    T.equal(#bar_writes, 0)
    Events.emit("key.lights")
    all(2)
    local before = car.bar
    T.truthy(before > 0)
    table.clear(bar_writes)
    Events.emit("lights.yellow")
    all(2)
    T.equal(car.bar, before)
    T.equal(State.now.lights.yellow, Lamps.OFF)
    T.equal(Arrow.by_hand, Lamps.OFF)
    T.equal(#bar_writes, 0)
    T.equal(#asked, 0)
end)

T.test("SIG-01: no native pattern 1 retains the existing plugin guard", function()
    signal_car(54, false, false, true)
    car.right = true
    Events.emit("lights.yellow")
    all(2)
    T.equal(#asked, 0)
    T.equal(Arrow.by_hand, Lamps.OFF)
    T.equal(car.bar, 0)
    T.equal(#bar_writes, 0)
end)

T.test("SIG-01: an unknown native yellow capability is not a fallback", function()
    signal_car(55, true, true, false, nil, true)
    Events.emit("lights.yellow")
    all(2)
    T.equal(Arrow.by_hand, Lamps.OFF)
    T.equal(car.bar, 0)
    T.equal(#asked, 0)
    T.equal(#bar_writes, 0)
end)

T.test("SIG-01: manual directional cycle is available without native yellow", function()
    signal_car(56, false, true, true)
    for _, side in { Lamps.LEFT, Lamps.RIGHT, Lamps.BOTH, Lamps.OFF } do
        Events.emit("lights.yellow")
        all(2)
        T.equal(Arrow.by_hand, side)
        T.equal(last(), if side == Lamps.OFF then "0 0" else tostring(side) .. " 1")
        T.equal(State.now.lights.yellow, side)
        T.equal(car.bar, 0)
    end
    no_native_yellow()
end)

T.test("SIG-01: no native yellow, emergency transitions keep directional intent and speed rules", function()
    signal_car(57, false, true, true)
    car.right = true
    all(2)
    T.equal(last(), "2 1")
    Events.emit("key.lights")
    all(3)
    T.equal(car.bar, 1)
    T.equal(last(), "2 0")
    car.speed = 10
    all(2)
    T.equal(last(), "0 0")
    T.equal(State.now.lights.yellow, Lamps.OFF)
    T.truthy(car.bar > 0)
    car.speed = 0
    all(2)
    T.equal(last(), "2 0")
    Events.emit("key.siren")
    all(3)
    T.equal(loud(), true)
    T.equal(last(), "0 0")
    T.equal(State.now.lights.yellow, Lamps.OFF)
    Events.emit("key.siren")
    all(3)
    T.equal(loud(), false)
    T.equal(last(), "2 0")
    Events.emit("key.lights")
    all(3)
    T.equal(car.bar, 0)
    T.equal(last(), "2 1") -- blinker still on, whole bar again
    car.right = false
    all(2)
    T.equal(last(), "0 0")
    no_native_yellow()
end)

T.test("SIG-01: plugin refusal without native yellow clears manual intent and restores emergency pattern", function()
    signal_car(58, false, true, true, "no")
    Events.emit("key.lights")
    all(2)
    local before = car.bar
    T.truthy(before > 0 and before ~= Arrow.PATTERN)
    Events.emit("lights.yellow")
    all(3)
    local attempted = false
    for _, request in asked do
        if string.sub(request, 1, 3) == "1 0" then attempted = true end
    end
    T.truthy(attempted) -- the refusal must follow an actual request, not a bypass
    T.equal(Lamps.can(driving), false)
    T.equal(Arrow.by_hand, Lamps.OFF)
    T.equal(State.now.lights.yellow, Lamps.OFF)
    T.equal(car.bar, before)
    table.clear(bar_writes)
    local sent = #asked
    car.left = true
    Events.emit("lights.yellow")
    all(2)
    T.equal(#asked, sent)
    T.equal(#bar_writes, 0)
    T.equal(car.bar, before)
    no_native_yellow()
    State.now.duty.on = false
    Events.emit("duty.changed", { on = false })
    all(1)
    T.equal(car.bar, 0)
    missing, unknown_pattern, says = {}, nil, "yes"
end)

T.test("SIG-01: plugin refusal with native yellow falls back to both sides, not darkness", function()
    signal_car(59, true, true, true, "no")
    Events.emit("lights.yellow")
    all(3)
    T.equal(Lamps.can(driving), false)
    T.equal(car.bar, Arrow.PATTERN)
    T.equal(State.now.lights.yellow, Lamps.BOTH)
    Events.emit("lights.yellow")
    all(2)
    T.equal(Arrow.by_hand, Lamps.OFF)
    T.equal(car.bar, 0)
    State.now.duty.on = false
    Events.emit("duty.changed", { on = false })
    all(1)
    missing, unknown_pattern, says = {}, nil, "yes"
end)

-- From the review: reads that fail, plugin losses and cleanup.

T.test("SIG-01 review: a yellow read that fails once at the door is asked again", function()
    signal_car(101, true, true, false, nil, true)
    unknown_pattern = nil
    all(2)
    Events.emit("lights.yellow")
    all(2)
    T.equal(car.bar, Arrow.PATTERN)
end)

T.test("SIG-01 review: the same with the emergency lights on, for a mere blinker", function()
    signal_car(102, true, true, false, nil, true)
    unknown_pattern = nil
    Events.emit("key.lights")
    all(3)
    car.right = true
    all(2)
    T.equal(car.bar, Arrow.PATTERN)
end)

T.test("SIG-01 review: the same after getting out and in", function()
    signal_car(103, true, true, false, nil, true)
    unknown_pattern = nil
    driving = nil
    all(0.5)
    driving = T.handle(103)
    all(0.5)
    Events.emit("lights.yellow")
    all(2)
    T.equal(car.bar, Arrow.PATTERN)
end)

T.test("SIG-01 review: an answer without a yes or no is no fallback", function()
    signal_car(104, true, true, false)
    has_nil = YELLOW_HASH
    driving = T.handle(105)
    all(0.3)
    table.clear(bar_writes)
    Events.emit("lights.yellow")
    all(2)
    T.equal(Arrow.by_hand, 0)
    T.equal(#bar_writes, 0)
end)

T.test("SIG-01 review: a read that never works is not asked every tick", function()
    signal_car(106, true, true, false, nil, true)
    reads = 0
    all(10)
    T.truthy(reads <= 12)
end)

T.test("SIG-01 review: the plugin loses the lamps three times: the old pattern, nothing yellow", function()
    signal_car(110, false, true, true)
    Events.emit("key.light_pattern")
    all(2)
    Events.emit("key.light_pattern")
    all(2)
    local before = car.bar
    T.truthy(before > 1)
    car.left = true
    all(2)
    T.equal(car.bar, 1)
    says = "lost"
    all(4)
    T.equal(Lamps.can(driving), false)
    T.equal(car.bar, before)
    T.equal(State.now.lights.yellow, 0)
    no_native_yellow()
    car.left = false
    all(1)
end)

T.test("SIG-01 review: lost once is not the end", function()
    signal_car(111, false, true, true)
    car.left = true
    all(1)
    says = "lost"
    all(1.1) -- the next heartbeat is answered with it
    says = "yes"
    all(3)
    T.equal(Lamps.can(driving), true)
    T.equal(last(), "1 1")
    T.equal(State.now.lights.yellow, 1)
end)

T.test("SIG-01 review: refused by one car, the next one works", function()
    signal_car(112, false, true, true, "no")
    Events.emit("lights.yellow")
    all(2)
    T.equal(Arrow.by_hand, 0)
    says = "yes"
    driving = T.handle(113)
    all(0.3)
    Events.emit("lights.yellow")
    all(2)
    T.equal(last(), "1 1")
end)

T.test("SIG-01 review: the end of the shift with the signal on", function()
    signal_car(114, false, true, true)
    Events.emit("lights.yellow")
    all(2)
    T.equal(last(), "1 1")
    State.now.duty.on = false
    Events.emit("duty.changed", { on = false })
    all(1)
    T.equal(last(), "0 0")
    T.equal(car.bar, 0)
    T.equal(Arrow.by_hand, 0)
    T.equal(State.now.lights.flashing, false)
    local n = #asked
    all(3)
    T.equal(#asked, n)
end)

T.test("SIG-01 review: the mod stops or reloads with the signal on", function()
    for i, why in { "removed", "reload" } do
        signal_car(115 + i, false, true, true)
        car.right = true
        all(2)
        T.equal(last(), "2 1")
        Lights.stop(why)
        Lamps.stop()
        T.equal(last(), "0 0")
        T.equal(car.bar, 0)
        car.right = false
        plugin(true)
        all(1)
    end
end)

T.test("SIG-01 review: the car vanishes with the signal on", function()
    signal_car(118, false, true, true)
    Events.emit("lights.yellow")
    all(2)
    local real = Native.exists
    Native.exists = function(h) return h ~= T.handle(118) end
    driving = nil
    all(1)
    T.equal(last(), "0 0")
    T.equal(Arrow.by_hand, 0)
    T.equal(State.now.lights.yellow, 0)
    Native.exists = real
end)

T.test("SIG-01 review: the plugin switches off in the middle", function()
    signal_car(120, false, true, true)
    Events.emit("lights.yellow")
    all(2)
    T.equal(State.now.lights.yellow, 1)
    plugin(false)
    all(2)
    T.equal(last(), "0 0")
    T.equal(Arrow.by_hand, 0)
    T.equal(State.now.lights.flashing, false)
    no_native_yellow()
    plugin(true)
end)
