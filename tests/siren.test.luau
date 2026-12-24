--!nonstrict
-- Our own siren sounds and the glow.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Siren = require("lfr/duty/siren")
local Glow = require("lfr/duty/glow")
local Settings = require("lfr/core/settings")

local CAR = T.handle(2)
local lights = State.now.lights
local there, sounds, moved, lamps = true, {}, 0, {}
Native.exists = function() return true end
Native.position = function() return 5, 6, 7 end
Native.call = function(name, _, ...)
    if name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then
        local _, right, ahead = ...
        return true, 100 + right, ahead, 0
    elseif name == "GRAPHICS::DRAW_LIGHT_WITH_RANGE" then
        table.insert(lamps, { ... })
    elseif string.find(name, "CAMERA::") then
        return true, 1, 2, 3
    end
    return true, nil
end
Siren.audio = {
    play_at = function(file) if not there then return nil end table.insert(sounds, file); return #sounds end,
    playing = function(id) return id == #sounds and not sounds.over end,
    stop = function() sounds.stopped = true end,
    move = function() moved += 1 return true end,
    listener = function() end,
}
Siren.start()

T.test("siren: plays while it is on, follows the car, starts over at the end, and stops", function()
    Siren.tick(0.1)
    T.equal(#sounds, 0)
    lights.car, lights.siren = CAR, true
    for _ = 1, 5 do Siren.tick(0.1) end
    T.equal(#sounds, 1)
    T.equal(moved, 4)
    sounds.over = true
    Siren.tick(0.1)
    sounds.over = nil
    T.equal(#sounds, 2)
    lights.siren = false
    Siren.tick(0.1)
    T.truthy(sounds.stopped)
end)

T.test("siren: the next round starts before the last one ends, without stopping it", function()
    table.clear(sounds)
    local first = require("lfr/data/sirens")[1]
    local round = first.round
    T.truthy(round > 60)
    first.round = 2
    lights.siren = true
    Siren.tick(0.02)
    T.equal(#sounds, 1)
    sounds.stopped = nil
    for _ = 1, 97 do Siren.tick(0.02) end
    T.equal(#sounds, 1)
    for _ = 1, 4 do Siren.tick(0.02) end
    T.equal(#sounds, 2)
    for _ = 1, 50 do Siren.tick(0.02) end
    T.equal(#sounds, 2)
    T.equal(sounds.stopped, nil)
    lights.siren, first.round = false, round
    Siren.tick(0.02)
end)

T.test("siren: another sound from the menu, the last one is the game's own", function()
    T.equal(Siren.tone(), "siren.wail")
    for _ = 1, 4 do Events.emit("siren.next") end
    T.equal(Siren.tone(), "siren.game")
    T.equal(Siren.custom(), false)
    Events.emit("siren.next")
    T.equal(Siren.custom(), true)
end)

T.test("siren: without the files the game's siren sounds, and it is said once", function()
    there = false
    local told = 0
    Events.on("siren.changed", function() told += 1 end)
    lights.siren = true
    for _ = 1, 5 do Siren.tick(0.1) end
    T.equal(told, 1)
    T.equal(Siren.custom(), false)
    lights.siren = false
end)

T.test("glow: red left and blue right in turns, yellow to the back, only while the bar flashes", function()
    Glow.tick(0.1)
    T.equal(#lamps, 0)
    lights.flashing = true
    local red, blue = false, false
    for _ = 1, 10 do
        table.clear(lamps)
        Glow.tick(0.1)
        T.equal(#lamps, 1)
        red = red or (lamps[1][1] < 100 and lamps[1][4] == 255)
        blue = blue or (lamps[1][1] > 100 and lamps[1][6] == 255)
    end
    T.truthy(red and blue)
    Settings.set("glow", false)
    table.clear(lamps)
    Glow.tick(0.1)
    T.equal(#lamps, 0)
    Settings.set("glow", true)
end)
