--!nonstrict
-- Deleting: once, in the right way, and what is deleted is never touched again.
local T = require("vise_test")
local Native = require("lfr/world/native")

local CAR, PED = T.handle(1), T.handle(2)
local log = {}
local real = Native.call
Native.call = function(name, _, h, a)
    table.insert(log, name)
    if name == "ENTITY::DOES_ENTITY_EXIST" then return true, true
    elseif name == "ENTITY::GET_ENTITY_TYPE" then return true, if h == PED then 1 else 2
    elseif name == "ENTITY::GET_ENTITY_COORDS" then return true, 1, 2, 3
    elseif name == "PED::DELETE_PED" then buffer.fill(h, 0, 0)
    end
    return true, nil
end

T.test("a car goes out of sight and is deleted once", function()
    Native.delete(CAR)
    T.equal(log[#log], "ENTITY::_DELETE_ENTITY_DEFERRED")
    T.truthy(table.find(log, "ENTITY::SET_ENTITY_VISIBLE"))
    T.equal(table.find(log, "VEHICLE::DELETE_VEHICLE"), nil)
    table.clear(log)
    T.equal(Native.exists(CAR), false)
    Native.delete(CAR)
    Native.let_go(CAR)
    T.equal(#log, 0) -- not one question to the game about it
end)

T.test("a person is gone at once, without being moved: they can sit in your car", function()
    Native.delete(PED)
    T.equal(log[#log], "PED::DELETE_PED")
    T.equal(table.find(log, "ENTITY::SET_ENTITY_COORDS_NO_OFFSET"), nil)
    T.equal(Native.exists(PED), false)
    Native.call = real
end)
