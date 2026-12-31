--!nonstrict
local T = require("vise_test")
local Native = require("lfr/world/native")
local Data = require("lfr/data/evidence")
local Exhibits = require("lfr/stop/exhibits")

local me, car, prop = T.handle(1), T.handle(2), T.handle(3)
local model, parent, remove, refuse
Native.exists = function(h) return h ~= prop or model ~= nil end
Native.model = function(h) return if h == prop then model else "sedan" end
Native.position = function() return 0, 1, 2 end
Native.delete = function(h) T.equal(h, prop); remove += 1; model = nil end
Native.call = function(n, _, ...)
    local a = { ... }
    if n == "STREAMING::HAS_MODEL_LOADED" then return true, true
    elseif n == "VISE::_CREATE_OBJECT" then model = a[1]; return true, 1
    elseif n == "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" then return true, if model == a[5] then prop else nil
    elseif n == "ENTITY::ATTACH_ENTITY_TO_ENTITY" then parent = a[2]; return true
    elseif n == "ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY" then return true, not refuse and parent == a[2]
    elseif n == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then return true, 7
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
