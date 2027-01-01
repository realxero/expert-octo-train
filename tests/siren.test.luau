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
local active, stopped, ids, positions = {}, {}, {}, {}
local next_id, throws = 0, false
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
    play_at = function(file)
        if throws then error("audio failed") end
        if not there then return nil end
        next_id += 1
        table.insert(sounds, file)
        table.insert(ids, next_id)
        active[next_id] = true
        return next_id
    end,
    playing = function(id) return active[id] == true end,
    stop = function(id)
        stopped[id] = (stopped[id] or 0) + 1
        active[id] = nil
    end,
    move = function(id)
        T.truthy(active[id])
        positions[id] = (positions[id] or 0) + 1
        moved += 1
        return true
    end,
    listener = function() end,
}
Siren.start()

T.test("siren: plays while it is on, follows the car, starts over at the end, and stops", function()
    Siren.tick(0.1)
    T.equal(#sounds, 0)
    lights.car, lights.siren = CAR, true
    T.truthy(Siren.custom())
    T.equal(Siren.playing_for(CAR), false)
    for _ = 1, 5 do Siren.tick(0.1) end
    T.equal(#sounds, 1)
    T.equal(moved, 4)
    T.truthy(Siren.playing_for(CAR))
    T.equal(Siren.playing_for(T.handle(9)), false)
    active[ids[1]] = nil
    Siren.tick(0.1)
    T.equal(#sounds, 2)
    lights.siren = false
    Siren.tick(0.1)
    T.equal(stopped[ids[2]], 1)
    T.equal(next(active), nil)
    T.equal(Siren.playing_for(CAR), false)
end)

T.test("siren: the next round starts before the last one ends, without stopping it", function()
    table.clear(sounds)
    table.clear(ids)
    table.clear(stopped)
    local first = require("lfr/data/sirens")[1]
    local round = first.round
    T.truthy(round > 60)
    first.round = 2
    lights.siren = true
    Siren.tick(0.02)
    T.equal(#sounds, 1)
    for _ = 1, 97 do Siren.tick(0.02) end
    T.equal(#sounds, 1)
    for _ = 1, 4 do Siren.tick(0.02) end
    T.equal(#sounds, 2)
    for _ = 1, 50 do Siren.tick(0.02) end
    T.equal(#sounds, 2)
    T.equal(stopped[ids[1]], nil)
    T.truthy(active[ids[1]] and active[ids[2]])
    T.truthy(positions[ids[1]] > 0 and positions[ids[2]] > 0)
    lights.siren, first.round = false, round
    Siren.tick(0.02)
    T.equal(stopped[ids[1]], 1)
    T.equal(stopped[ids[2]], 1)
    T.equal(next(active), nil)
end)

-- Each play returns a distinct handle and remains active until stopped or explicitly ended.
local function overlap()
    Siren.stop("test")
    table.clear(sounds)
    table.clear(ids)
    table.clear(stopped)
    table.clear(positions)
    there, throws = true, false
    local first = require("lfr/data/sirens")[1]
    local old_round = first.round
    first.round = 2
    lights.car, lights.siren = CAR, true
    Siren.tick(0.02)
    for _ = 1, 101 do Siren.tick(0.02) end
    T.equal(#ids, 2)
    T.truthy(ids[1] ~= ids[2])
    T.truthy(active[ids[1]] and active[ids[2]])
    return first, old_round, ids[1], ids[2]
end

local function both_stopped(a, b)
    T.equal(stopped[a], 1)
    T.equal(stopped[b], 1)
    T.equal(next(active), nil)
end

local function reset_tone()
    for _ = 1, #require("lfr/data/sirens") do
        Events.emit("siren.next")
    end
end

T.test("siren: changing tone stops both overlapping handles immediately", function()
    local first, round, a, b = overlap()
    Events.emit("siren.next")
    both_stopped(a, b)
    T.equal(Siren.tone(), "siren.sweep")
    T.equal(Siren.playing_for(CAR), false)
    lights.siren, first.round = false, round
    for _ = 1, 4 do Events.emit("siren.next") end
    T.equal(Siren.tone(), "siren.wail")
end)

T.test("siren: unload stops both handles, even if the siren is still requested", function()
    local first, round, a, b = overlap()
    Siren.stop("removed")
    both_stopped(a, b)
    T.equal(Siren.playing_for(CAR), false)
    Siren.stop("removed")
    both_stopped(a, b)
    lights.siren, first.round = false, round
end)

T.test("siren: failed next playback stops every owned handle before fallback", function()
    local first, round, a, b = overlap()
    local checked = false
    Events.on("siren.changed", function()
        if not Siren.custom() and not checked then
            checked = true
            both_stopped(a, b)
        end
    end)
    there = false
    Siren.tick(2)
    both_stopped(a, b)
    T.truthy(checked)
    T.equal(Siren.playing_for(CAR), false)
    T.equal(Siren.custom(), false)
    Siren.tick(0.02)
    both_stopped(a, b)
    lights.siren, first.round, there = false, round, true
    reset_tone()
end)

T.test("siren: thrown playback failure also releases overlapping handles", function()
    local first, round, a, b = overlap()
    throws = true
    Siren.tick(2)
    both_stopped(a, b)
    T.equal(Siren.custom(), false)
    lights.siren, first.round, throws = false, round, false
    reset_tone()
end)

T.test("siren: naturally finished fade is forgotten and overlap stays bounded", function()
    local first, round, a, b = overlap()
    active[a] = nil
    Siren.tick(0.02)
    T.equal(stopped[a], nil)
    Siren.tick(2)
    local c = ids[3]
    T.truthy(active[b] and active[c])
    Siren.tick(2)
    local d = ids[4]
    T.equal(stopped[b], 1)
    T.truthy(active[c] and active[d])
    Siren.stop("removed")
    T.equal(stopped[a], nil)
    T.equal(stopped[c], 1)
    T.equal(stopped[d], 1)
    T.equal(next(active), nil)
    lights.siren, first.round = false, round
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
