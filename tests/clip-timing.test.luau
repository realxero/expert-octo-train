--!nonstrict
-- Synthetic playback clocks, no GTA data or memory needed.
local T = require("vise_test")
local Native = require("lfr/world/native")
local Clips = require("lfr/world/clips")
local OwnClip = require("lfr/world/own_clip")
local Own = require("lfr/data/own_clips")
local ped = T.handle(17)
local clock, requests, drops, missing = nil, 0, 0, false
Native.position = function() return 0, 0, 1 end
Native.call = function(name, sig, entity, dict, id)
    if name == "ENTITY::GET_ENTITY_ANIM_CURRENT_TIME" then
        T.equal(sig, "h,u32,u32->f32")
        T.equal(entity, ped)
        T.truthy(type(dict) == "number" and type(id) == "number")
        return clock ~= nil, clock
    elseif name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, 0, 1, 0
    elseif name == "STREAMING::DOES_ANIM_DICT_EXIST" then return true, not missing
    elseif name == "STREAMING::REQUEST_ANIM_DICT" then requests += 1
    elseif name == "STREAMING::REMOVE_ANIM_DICT" then drops += 1
    else error(name) end
    return true
end

T.test("animation: two actors share the dictionary, the last one releases it", function()
    T.truthy(Clips.ask(71))
    T.truthy(Clips.ask(71))
    T.equal(requests, 1)
    Clips.drop(71)
    T.equal(drops, 0)
    Clips.drop(71)
    Clips.drop(71)
    T.equal(drops, 1)
    missing = true
    T.equal(Clips.ask(71), false)
    Clips.drop(71)
    T.equal(drops, 1)
    missing = false
    T.truthy(Clips.ask(71))
    Clips.drop(71)
    T.equal(drops, 2)
end)

T.test("animation: all eleven scripted clips follow confirmed phase and never rewind", function()
    local count = 0
    for name, clip in Own do
        local r = OwnClip.begin(name, ped)
        count += 1
        local last = 0
        for i = 1, 15 do
            local elapsed = i / 10
            clock = math.max(0, elapsed - 0.24) / clip.seconds
            local at = OwnClip.clock(r, elapsed)
            T.truthy(at >= last)
            last = at
        end
        T.near(last, 1.26, 0.001)
        clock = nil
        T.near(OwnClip.clock(r, 1.6), 1.6, 0.001)
        T.wait(0)
    end
    T.equal(count, 11)
end)

T.test("animation: seconds, invalid values and a frozen native cannot stall a search", function()
    for _, bad in { 0, 0.1, 1, -2, 0/0, math.huge, false, "seconds" } do
        local r = OwnClip.begin("own_trunk_you", ped)
        clock = bad
        for i = 1, 32 do
            T.near(OwnClip.clock(r, i * 0.4), math.min(i * 0.4, 12), 0.001)
        end
        T.wait(0)
    end
    local r = OwnClip.begin("own_trunk_you", ped)
    for i = 1, 19 do
        clock = i / 10
        T.near(OwnClip.clock(r, clock), clock, 0.001)
    end
end)
