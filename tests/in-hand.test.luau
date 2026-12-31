--!nonstrict
-- Creation has no returned object handle. The fixture publishes each object
-- separately, sometimes after the owner of its creation request has gone.
local T = require("vise_test")
local Native = require("lfr/world/native")
local Hand = require("lfr/world/in_hand")
local first, second = T.handle(1), T.handle(2)
local objects, requests, deleted, reads, denied, force, drops

local function reset()
    Hand.cleanup.stop("shutdown")
    objects = { [first] = { x = 0 }, [second] = { x = 0.20 } }
    requests, deleted, reads, denied, force, drops = {}, {}, 0, nil, nil, 0
end

local function publish(i, handle)
    local h = handle or T.handle(i + 20)
    objects[h] = table.clone(requests[i])
    return h, objects[h]
end

Native.exists = function(h) return objects[h] ~= nil end
Native.model = function(h) return objects[h].model end
Native.position = function(h)
    local p = objects[h]
    return p.x, p.y or 0, p.z or 2
end
Native.delete = function(h)
    T.truthy(objects[h] and objects[h].model == "camera")
    objects[h] = nil
    table.insert(deleted, h)
end
Native.call = function(name, _, ...)
    local a = { ... }
    local p = objects[a[1]]
    if denied == name then return false end
    if name == "STREAMING::HAS_MODEL_LOADED" then return true, true
    elseif name == "STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED" then drops += 1
    elseif name == "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE" then
        reads += 1
        if force then return true, force end
        for h, o in objects do
            if o.model == a[5] and (a[1]-o.x)^2 + (a[2]-o.y)^2 + (a[3]-o.z)^2 < a[4]^2 then return true, h end
        end
        return true, nil
    elseif name == "VISE::_CREATE_OBJECT" then
        table.insert(requests, { model = a[1], x = a[2], y = a[3], z = a[4] })
        return true, 1
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then return true, 7
    elseif name == "ENTITY::IS_ENTITY_ATTACHED" then return true, p.parent ~= nil
    elseif name == "ENTITY::IS_ENTITY_AN_OBJECT" then return true, not p.not_object
    elseif name == "ENTITY::GET_ENTITY_ATTACHED_TO" then return true, p.parent
    elseif name == "ENTITY::ATTACH_ENTITY_TO_ENTITY" then p.parent = a[2] end
    return true, nil
end

local function request(actor)
    local t = Hand.new("camera", actor)
    Hand.tick(t, 0.05)
    return t
end

T.test("hand prop: dismissal and a natural timeout both collect a late result once", function()
    for _, mode in { "cancel", "timeout", "abandoned" } do
        reset()
        local t = request(first)
        if mode == "timeout" then Hand.tick(t, 3.1)
        elseif mode == "abandoned" then Hand.cleanup.tick(3.1)
        else Hand.stop(t) end
        T.truthy(t.over)
        Hand.cleanup.tick(0.1)
        local h = publish(1)
        Hand.cleanup.tick(0.2)
        Hand.stop(t)
        Hand.cleanup.tick(2)
        T.equal(deleted, { h })
        T.equal(drops, 1)
    end
end)

T.test("hand prop: overlapping requests wait, including a second actor and a reused handle", function()
    for _, actor in { first, second } do
        reset()
        local old, new = request(first), request(actor)
        T.equal(#requests, 1)
        Hand.stop(old)
        Hand.tick(new, 0.1)
        T.equal(#requests, 1)
        local h = publish(1)
        Hand.cleanup.tick(0.2)
        Hand.tick(new, 0.1)
        T.equal(#requests, 2)
        publish(2, h)
        Hand.tick(new, 0.1)
        Hand.stop(old)
        Hand.cleanup.tick(0.2)
        T.equal({ #deleted, new.made, objects[h].parent }, { 1, h, actor })
        Hand.stop(new)
        T.equal(#deleted, 2)
    end
end)

T.test("hand prop: a live object crossing the old spot belongs to its original owner", function()
    reset()
    objects[second].x = 3
    local old, other = request(first), request(second)
    Hand.stop(old)
    local h, o = publish(2)
    Hand.tick(other, 0.1)
    T.equal(other.made, h)
    o.x, o.parent = 0, nil
    Hand.cleanup.tick(0.2)
    T.equal(#deleted, 0)
    o.x, o.parent = 3, second
    local late = publish(1)
    Hand.cleanup.tick(0.2)
    T.equal(deleted, { late })
    Hand.stop(other)
    T.equal(deleted, { late, h })
end)

T.test("hand prop: unreadable, occupied and refused creation sites cannot claim an object", function()
    for _, reason in { "occupied", "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "VISE::_CREATE_OBJECT" } do
        reset()
        local h = T.handle(41)
        denied = reason
        if reason == "occupied" then objects[h] = { x = 0, y = 0, z = 3.2, model = "camera" } end
        local t = request(first)
        Hand.stop(t)
        force, denied = h, nil
        objects[h] = { x = 0, y = 0, z = 3.2, model = "camera" }
        Hand.cleanup.tick(0.1)
        T.equal({ #requests, #deleted }, { 0, 0 })
    end
end)

T.test("hand prop: no cleanup of a changed model, an attached item, or a bad location", function()
    for _, reason in { "model", "parent", "not_object", "failure", "distance" } do
        reset()
        local t = request(first)
        Hand.stop(t)
        local h, o = publish(1)
        force = h
        if reason == "model" then o.model = "unrelated"
        elseif reason == "parent" then o.parent = second
        elseif reason == "not_object" then o.not_object = true
        elseif reason == "failure" then denied = "ENTITY::IS_ENTITY_ATTACHED"
        else o.z += 5 end
        Hand.cleanup.tick(0.2)
        Hand.stop(t)
        if reason ~= "failure" then publish(1, h) end
        Hand.cleanup.tick(0.4)
        Hand.cleanup.tick(0.5)
        local n = reads
        denied = nil
        Hand.cleanup.tick(0.2)
        T.equal({ #deleted, reads }, { 0, n })
    end
end)

T.test("hand prop: reassigned objects and an unloaded script cannot touch a replacement", function()
    reset()
    local t = request(first)
    local h, o = publish(1)
    Hand.tick(t, 0.1)
    o.parent = second
    Hand.stop(t)
    T.equal(#deleted, 0)
    objects[h] = nil
    for _, why in { "reload", "shutdown" } do
        reset()
        local delayed = request(first)
        Hand.stop(delayed)
        publish(1)
        local n = reads
        Hand.cleanup.stop(why)
        if why == "shutdown" then T.equal(reads, n) end
        publish(1)
        Hand.cleanup.tick(0.1)
        T.equal(#deleted, if why == "shutdown" then 0 else 1)
    end
end)
