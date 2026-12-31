--!nonstrict
local T = require("vise_test")
local Native = require("lfr/world/native")
local Data = require("lfr/data/evidence")
local Exhibits = require("lfr/stop/exhibits")

local me, car, prop = T.handle(1), T.handle(2), T.handle(3)
local model, parent, remove, refuse
local distance, lifted_bone, lose_hand, deny, missing = 0.08, nil, false, false, false
Native.exists = function(h) return h ~= prop or model ~= nil end
Native.model = function(h) return if h == prop then model else "sedan" end
Native.position = function() return 0, 1, 2 end
Native.delete = function(h) T.equal(h, prop); remove += 1; model, parent = nil, nil end
Native.call = function(n, _, ...)
    local a = { ... }
    if n == "STREAMING::HAS_MODEL_LOADED" then return true, true
    elseif n == "VISE::_CREATE_OBJECT" then model = a[1]; return true, 1
    elseif n == "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" then return true, if model == a[5] then prop else nil
    elseif n == "ENTITY::ATTACH_ENTITY_TO_ENTITY" then
        if a[2] == me then
            if deny then return false end
            lifted_bone = a[3]
        end
        parent = a[2]; return true
    elseif n == "ENTITY::DETACH_ENTITY" then parent = nil; return true
    elseif n == "ENTITY::GET_ENTITY_ATTACHED_TO" then return true, parent
    elseif n == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then
        if missing then return false end
        return true, distance, 1, 2
    elseif n == "ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY" then return true, not refuse and parent == a[2]
    elseif n == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then
        if lose_hand then return true, -1 end
        return true, if a[2] == vise.joaat("PH_L_Hand") or a[2] == vise.joaat("SKEL_L_Hand") then 8 else 7
    end
    return true
end

local function cycle(g)
    for _ = 1, 7 do Exhibits.tick(g, 0.1, 0.1) end
end

T.test("exhibits: every vehicle item has one model, with no visual leak of possession or ownership", function()
    local seen = {}
    remove, refuse = 0, false
    local total = 0
    for _, def in Data.items do
        if def.location ~= "vehicle" then continue end
        total += 1
        local door = Exhibits.begin({ def.label }, me, car, "sedan", 0, 0.9, -2)
        local trunk = Exhibits.begin({ def.label }, me, car, "sedan", 5, 0.9, -2)
        T.equal(#door.items + #trunk.items, 1)
        local g = if #door.items > 0 then door else trunk
        cycle(g)
        T.truthy(model); T.equal(parent, car)
        if seen[def.label] then T.equal(seen[def.label], model) end
        seen[def.label] = model
        Exhibits.tick(g, 0.1, 0.6); T.equal(parent, me)
        Exhibits.stop(g); Exhibits.stop(g)
        T.equal(model, nil)
    end
    T.equal(remove, total); T.truthy(total >= 10)
    T.truthy(seen["Sealed beer can"] ~= seen["Opened beer can"])
    T.truthy(seen["Small unmarked packet"] ~= seen["Handgun"])
end)

T.test("exhibits: an occupied creation point and a recycled handle never become ours", function()
    remove, refuse = 0, false
    local g = Exhibits.begin({ "Handgun" }, me, car, "sedan", 2, 1, -2)
    model = g.items[1].thing.model
    cycle(g); Exhibits.stop(g); T.equal(remove, 0)
    model = nil
    g = Exhibits.begin({ "Opened beer can" }, me, car, "sedan", 2, 1, -2)
    cycle(g); model = "other"; Exhibits.stop(g)
    T.equal(remove, 0); model = nil
    refuse = true
    g = Exhibits.begin({ "Portable speaker" }, me, car, "sedan", 5, 1, -2)
    cycle(g); T.equal(remove, 1)
    Exhibits.stop(g); T.equal(remove, 1)
end)

T.test("exhibits: contact selects the correct hand and honors the measured hinge and floor", function()
    for _, door in { 0, 2, 5 } do
        remove, refuse, model, lifted_bone, distance = 0, false, nil, nil, 0.6
        local shift = { x = if door == 0 then -0.08 else 0.08, y = 0.1 }
        local g = Exhibits.begin({ if door == 5 then "Portable speaker" else "Small unmarked packet" },
            me, car, "sedan", door, 1, -2, shift, -0.4)
        local mount = g.items[1].thing.mount
        T.near(mount.x, if door == 0 then -0.5 elseif door == 2 then 0.5 else 0.17, 0.001)
        T.near(mount.y, if door == 5 then -1.66 else 0.38, 0.001)
        T.near(mount.z, if door == 5 then 0.4 else 0.34, 0.001)
        cycle(g)
        Exhibits.tick(g, 0.1, 0.35)
        T.equal(parent, car); T.equal(lifted_bone, nil)
        distance = 0.09
        Exhibits.tick(g, 0.1, 0.4)
        T.equal(parent, me)
        T.equal(lifted_bone, if door == 2 then 8 else 7)
        Exhibits.stop(g)
        T.equal(remove, 1)
    end
end)

T.test("exhibits: missing data, a miss, or attachment refusal leaves the item in the vehicle", function()
    for _, mode in { "hand", "position", "distance", "broken", "refused", "late" } do
        remove, refuse, model, lifted_bone = 0, false, nil, nil
        missing, deny, lose_hand = mode == "position", mode == "refused", mode == "hand"
        distance = if mode == "distance" then 1.5 elseif mode == "broken" then 0/0 else 0.02
        local g = Exhibits.begin({ "Handgun" }, me, car, "sedan", 0, 1, -2)
        cycle(g)
        Exhibits.tick(g, 0.1, if mode == "late" then 0.95 else 0.58)
        T.equal(parent, car)
        T.equal(lifted_bone, nil)
        T.equal(g.hand, false)
        Exhibits.stop(g)
        T.equal(remove, 1)
    end
end)

T.test("exhibits: one usable opening receives both sets of objects exactly once", function()
    local labels = { "Handgun", "Opened beer can", "Small unmarked packet", "Portable speaker" }
    for _, door in { 0, 2, 5 } do
        local group = Exhibits.begin(labels, me, car, "sedan", door, 1, -2, nil, nil, true)
        T.equal(#group.items, #labels)
        local found = {}
        for _, item in group.items do
            local thing = item.thing
            T.equal(found[thing.model], nil)
            found[thing.model] = true
            T.equal(thing.mount.car, car)
            T.equal(thing.mount.y < -1, door == 5)
        end
        Exhibits.stop(group)
    end
end)
