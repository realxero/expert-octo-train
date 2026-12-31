--!nonstrict
-- The recorder of the test scenes, with a stand-in for the game.
local T = require("vise_test")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local State = require("lfr/core/state")
local Native = require("lfr/world/native")
local People = require("lfr/calls/people")
local Recorder = require("lfr/stop/recorder")

local ME, THEM, THING = T.handle(1), T.handle(2), T.handle(9)
local peds, lines, notices, clips, held, arm, driving, uneven, lacks, group
local function world()
    peds = { [ME] = { x = 100, y = 200, z = 5, h = 0 }, [THEM] = { x = 120, y = 220, z = 5, h = 0 } }
    lines, notices, clips, held, arm, driving, uneven, lacks, group = {}, {}, {}, 0, 0, false, 0, nil, "ready"
    State.now.stop.driver = nil
end
Log.info = function(text) T.truthy(#text <= 251, "VISE cuts this line: " .. #text); table.insert(lines, text) end
People.new = function() return { list = {} } end
People.tick = function() return group end
People.of = function() return THEM end
People.lost = function() return peds[THEM] == nil end
People.release = function() peds[THEM] = nil end
Native.player_ped = function() return ME end
Native.is_dead = function() return false end
Native.vehicle = function() return if driving then THING else nil end
Native.exists = function(h) return peds[h] ~= nil end
Native.model = function(h) return peds[h] and peds[h].model or "0x1" end
Native.delete = function(h) peds[h] = nil end
Native.position = function(h) local p = peds[h]; if p then return p.x, p.y, p.z end return nil, nil, nil end
Native.place = function(h, x, y, z) local p = peds[h]; p.x, p.y, p.z = x, y, z + (if h == THEM then uneven else 0) end
Native.call = function(name, _, ...)
    local a = { ... }
    local p = peds[a[1]]
    if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, -math.sin(p.h), math.cos(p.h), 0
    elseif name == "STREAMING::DOES_ANIM_DICT_EXIST" then return true, a[1] ~= lacks
    elseif name == "STREAMING::REQUEST_ANIM_DICT" then held += 1
    elseif name == "STREAMING::REMOVE_ANIM_DICT" then held -= 1
    elseif name == "STREAMING::HAS_ANIM_DICT_LOADED" or name == "STREAMING::HAS_MODEL_LOADED" then return true, true
    elseif name == "MISC::GET_HEADING_FROM_VECTOR_2D" then return true, math.atan2(-a[1], a[2])
    elseif name == "ENTITY::SET_ENTITY_HEADING" then p.h = a[2]
    elseif name == "TASK::PLAY_ENTITY_SCRIPTED_ANIM" then clips[a[1]] = buffer.readu32(a[2], 0x0C)
    elseif name == "TASK::STOP_ANIM_TASK" then clips[a[1]] = nil
    elseif name == "ENTITY::GET_ENTITY_ANIM_CURRENT_TIME" then return true, 0.5
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then return true, if a[2] == vise.joaat("SKEL_Neck") then -1 else 7
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then return true, p.x - 12.345, p.y - 12.345, p.z + 1.234 -- long numbers
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then return true, p.x + a[2], p.y + a[3], p.z
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS" then return true, 0, 0, 0.6
    elseif name == "VISE::_CREATE_OBJECT" then peds[THING] = { x = a[2], y = a[3], z = a[4], h = 0, model = a[1] }; return true, 1
    elseif name == "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" then return true, if peds[THING] then THING else nil
    elseif name == "PED::SET_IK_TARGET" then arm += 1
    end
    return true
end
Events.on("notice", function(e) table.insert(notices, e.id) end)
Recorder.start()
local function press() Events.emit("recorder.toggle") end
local function run(s) for i = 1, math.ceil(s / 0.05) do Recorder.tick(0.05); if i % 8 == 0 then T.wait(0) end end end
local function has(text) T.wait(0); local n = 0 for _, l in lines do if string.find(l, text, 1, true) then n += 1 end end return n end
local function clean()
    T.truthy(not Recorder.is_on()); T.equal(held, 0); T.truthy(not peds[THEM]); T.truthy(not peds[THING]); T.equal(next(clips), nil)
end

T.test("recorder: every take is played and written down, and nothing is left", function()
    world(); press(); run(115)
    T.equal(notices[1], "recorder.begin"); T.equal(notices[2], "recorder.done"); clean()
    for _, take in Recorder.takes do T.equal(has("rec: take " .. take.name .. " near"), 1, take.name) end
    T.truthy(has("rec: y1 ") > 700 and has("rec: y1 ") == has("rec: t2 ") and has("rec: p ") > 200)
    T.equal(has("rec: j y SKEL_"), 96); T.equal(has("rec: j t SKEL_"), 96); T.equal(has("rec: size | "), 2) -- standing and in the pose
    T.truthy(has("joints not there: SKEL_Neck") == 2 and arm > 100 and has("rec: mouth off") > 50)
end)

T.test("recorder: our own clips take both along their path, and are left out where the game does not have them", function()
    world(); press(); run(40) -- until the cuffing
    while has("rec: take own_cuff") == 0 do run(0.1) end
    T.equal(clips[ME], vise.joaat("own_cuff_you")); T.equal(clips[THEM], vise.joaat("own_cuff_them"))
    T.near(peds[ME].y - 200, -1, 0.01); run(5); T.near(peds[ME].y - 200, -0.52, 0.01)
    T.near(math.abs(peds[THEM].h), 0, 0.05); Recorder.stop(); clean() -- turned away by now
    world(); lacks = vise.joaat("lfr_own_cuff_them"); press(); run(105)
    T.equal(has("left out: own_cuff"), 1); T.equal(has("rec: take own_cuff"), 0); T.equal(has("rec: take own_trunk"), 1); T.equal(notices[2], "recorder.done"); clean()
end)

T.test("recorder: places are seen from the start, right, ahead and up", function()
    world(); peds[ME].h = math.pi / 2 -- you look along -x
    press(); run(2.5)
    T.truthy(has("| 0 0 0 0 |") > 0); T.truthy(has("| 0 900 0 ") > 0, "they are ahead of you"); Recorder.stop()
end)

T.test("recorder: it does not begin or go on where it cannot work", function()
    world(); driving = true; press(); T.equal(notices[1], "recorder.not_here"); T.truthy(not Recorder.is_on())
    world(); State.now.stop.driver = THEM; press(); T.equal(notices[1], "recorder.not_here")
    for id, change in { ["recorder.failed"] = function() group = "failed" end, ["recorder.level"] = function() uneven = 0.4 end } do
        world(); change(); press(); run(3); T.equal(notices[2], id); clean()
    end
    world(); lacks = 0x678251AA; press(); T.equal(notices[1], "recorder.failed"); clean()
    world(); press(); run(5); driving = true; run(0.1); T.equal(notices[2], "recorder.failed"); clean()
    world(); press(); run(5); press(); T.equal(notices[2], "recorder.stopped"); clean()
    world(); press(); run(5); Recorder.stop(); clean()
end)
