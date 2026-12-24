--!strict
-- The people around the player. The game's list reaches about 50 to 66 m and holds up to 32.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local Nearby = {}

local MAX = 32
local FIRST = 0x28 -- where the handles start in the game's array, 16 bytes each

local out = buffer.create(16)

-- The array belongs to the game and is gone by the next tick, so it is copied here at once.
local function read_handles(): { string }
    local address = buffer.readu32(out, 4) * 4294967296 + buffer.readu32(out, 0)
    if address < 65536 then
        return {}
    end
    local head = vise.memory.read(address, FIRST)
    if head == nil then
        return {}
    end
    local count, size = buffer.readu32(head, 8), buffer.readu32(head, 16)
    if size ~= 16 or count > MAX then
        Log.once("nearby.shape", string.format("nearby: unexpected list, count %d, size %d", count, size))
        return {}
    end
    if count == 0 then
        return {}
    end
    local body = vise.memory.read(address + FIRST, count * 16)
    if body == nil then
        return {}
    end
    local handles: { string } = {}
    for i = 0, count - 1 do
        table.insert(handles, buffer.readstring(body, i * 16, 16))
    end
    return handles
end

function Nearby.people(ped: string): { string }
    buffer.fill(out, 0, 0)
    if not Native.call("PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", ped, out, -1) then
        return {}
    end
    local list: { string } = {}
    for _, h in read_handles() do
        if h ~= ped and vise.native.handle_valid(h) and Native.exists(h) then
            table.insert(list, h)
        end
    end
    return list
end

return Nearby
