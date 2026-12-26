--!nonstrict
-- The icons on the map and the prompt at the door, with a stand-in for the game's UI.
local T = require("vise_test")
local GameUI = require("game_ui")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Agencies = require("lfr/data/agencies")
local Places = require("lfr/duty/places")
local Native = require("lfr/world/native")
local Stations = require("lfr/duty/stations")

local blips, count, prompts, asked = {}, 0, {}, {}
local at, driving = { 0, 0, 0 }, nil
GameUI.update = function() end
GameUI.map.sprite = function() return 1 end
GameUI.map.style = function(_, o) return if o.parent == 0x85C4987B then 2 else 3 end -- 2: the waypoint kind
GameUI.blip = function(o)
    count += 1
    blips[count] = o
    return count
end
GameUI.remove_blip = function(id) blips[id] = nil end
GameUI.prompt_at = function(x, _, _, text, press)
    local p = { x = x, text = text, press = press, there = true }
    function p:exists() return self.there end
    function p:remove() self.there = false end
    table.insert(prompts, p)
    return p
end
Native.position = function() return at[1], at[2], at[3] end
Native.vehicle = function() return driving end
Events.on("duty.at_station", function(e) table.insert(asked, e.agency) end)

local function on_map()
    local n = 0
    for _ in blips do n += 1 end
    return n
end
local function shown()
    local p = prompts[#prompts]
    return if p ~= nil and p.there then p else nil
end

State.now.player.ped, State.now.player.visible = T.handle(1), true
Stations.start()

T.test("every station is on the map once, by its name", function()
    Stations.tick(1)
    Stations.tick(1)
    T.equal(on_map(), #Agencies.places)
    T.equal(blips[1].text, "Key Lento Police Department")
    T.equal(blips[1].style, 3)
    T.equal(shown(), nil)
end)

T.test("the door asks to go on duty, then to go off duty, and not from a car", function()
    local hamlet = Places.nearest(-2662, -3541)
    at = { hamlet.x + 2, hamlet.y, hamlet.z }
    Stations.tick(1)
    Stations.tick(1)
    T.equal(#prompts, 1)
    T.equal(shown().text, "Go on duty")
    shown().press()
    T.equal(asked, { "hpd" })
    State.now.duty.on = true
    Events.emit("duty.changed", { on = true })
    Stations.tick(1)
    T.equal(shown().text, "Go off duty")
    driving = T.handle(9)
    Stations.tick(1)
    T.equal(shown(), nil)
    driving = nil
    State.now.duty.on = false
end)

T.test("with a prisoner the door does not ask to go off duty: that would set them free", function()
    Stations.tick(1); T.truthy(shown())
    State.now.custody.on = true
    Stations.tick(1); T.equal(shown(), nil)
    State.now.custody.on = false
    Stations.tick(1); T.truthy(shown())
end)

T.test("only the closest station stays on the rim of the small map", function()
    local parents = {}
    T.equal(on_map(), #Agencies.places)
    for _, b in blips do parents[b.style] = (parents[b.style] or 0) + 1 end
    T.equal(parents[2], 1)
    T.equal(parents[3], #Agencies.places - 1)
end)

T.test("another floor is not the door", function()
    at[3] += 20
    Stations.tick(1)
    T.equal(shown(), nil)
    at[3] -= 20
end)

T.test("where the door is not known the prompt comes along, until the marker is put at the door", function()
    local sands = Places.nearest(144, 4109)
    T.equal(sands.agency, "wspd")
    sands.door = false -- all doors are known by now; this keeps the case for a new station
    local back = at
    at = { sands.x + 30, sands.y, 40 }
    Stations.tick(1)
    T.near(shown().x, at[1])
    at = { sands.x + 20, sands.y, 40 }
    Stations.tick(1)
    T.near(shown().x, at[1])
    Events.emit("station.move_here")
    T.equal(sands.door, true)
    at = back
    Stations.tick(1)
end)

T.test("travel: to the door at the waypoint, held until the ground is there", function()
    local Travel = require("lfr/duty/travel")
    local put, frozen, active, ground, told = nil, false, false, false, {}
    Events.on("notice", function(e) if e.topic == "travel" then table.insert(told, e.id) end end)
    Native.exists = function() return true end
    Native.place = function(_, x, y, z) put = { x, y, z } end
    Native.freeze = function(_, on) frozen = on end
    local goal = { 0, 0 }
    Native.call = function(name)
        if name == "MAP::IS_WAYPOINT_ACTIVE" then return true, active end
        if name == "MAP::_GET_WAYPOINT_COORDS" then return true, goal[1], goal[2], 0 end
        if name == "ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY" then return true, ground end
        return true, nil
    end
    Travel.start()
    Events.emit("station.travel")
    active = true
    Events.emit("station.travel")
    goal = { -1451, 2860 }
    Places.nearest(goal[1], goal[2]).door = false
    Events.emit("station.travel")
    T.equal(told, { "travel.no_waypoint", "travel.not_a_station", "travel.no_door" })
    T.equal(put, nil)
    goal = { -795, 800 }
    Events.emit("station.travel")
    T.near(put[1], -791.26)
    T.equal(frozen, true)
    Travel.tick(2)
    T.equal(frozen, true)
    ground = true
    Travel.tick(0.1)
    T.equal(frozen, false)
end)

T.test("the marker moves to where you stand, with its icon", function()
    at[1] += 10
    Events.emit("station.move_here")
    Stations.tick(1)
    T.equal(on_map(), #Agencies.places)
    T.near(blips[count].coords.x, at[1])
    T.near(shown().x, at[1])
end)

T.test("icons can be switched off, and nothing stays behind when the mod goes", function()
    Settings.set("station_icons", false)
    Stations.tick(1)
    T.equal(on_map(), 0)
    T.truthy(shown()) -- the door still works
    Settings.set("station_icons", true)
    Stations.tick(1)
    Stations.stop("reload")
    T.equal(on_map(), 0)
    T.equal(shown(), nil)
end)
