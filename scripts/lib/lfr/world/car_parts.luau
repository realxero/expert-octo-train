--!strict
-- The parts of a car. In this game paint, livery, light bar and all the rest are parts with a hash.
local Native = require("lfr/world/native")


local LIVERY, PAINT = 0x805D8F10, 0xFDB508CB
-- light bar and sirens: a car with one of these is an emergency vehicle
local EMERGENCY = { 0x3B15E7E2, 0x3DF45510, 0x6BB95519, 0x89FF4ACF, 0x290F4879 }
local Parts = { LIVERY = LIVERY, PAINT = PAINT }

local COAT = { PAINT, 0x96853611, 0x5A3D8325, 0x32A87BF6, 0xC22B0BD3, 0x1FD596CB, 0xDD9E4400, 0xACE68306, 0x7F520968, 0x05271C29, LIVERY }
local MAX = 400

-- A roof bar for police cars that came without one, by the last 8 letters of the model: the bar the game itself puts on
-- that model. Models that are not listed have none. All of them take the same siren.
local BARS = { 0x3B15E7E2, 0x3DF45510 }
local BAR: { [string]: number } = {
    ["2349C98F"] = 0xB7EC0DD7, -- Stanier
    ["5D528CAE"] = 0xB7EC0DD7, -- Buffalo
    ["3FEF4C16"] = 0xB7EC0DD7, -- Lowline
    D376E60B = 0xB7EC0DD7, -- Landstalker
    D879B1C4 = 0xB7EC0DD7, -- Montagne
    ["9626C217"] = 0x5D95D924, -- Gauntlet
    ["9079F6FE"] = 0xE858EEB0, -- Bison
}
local SIREN_SOUND, SIREN = 0x6BB95519, 0xE98F6CA0

local out = buffer.create(8)

local function in_slot(car: string, slot: number): number?
    local ok, item = Native.call("VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE", "h,u32->u32", car, slot)
    return if ok and type(item) == "number" and item ~= 0 and item ~= 0xFFFFFFFF then item else nil
end

function Parts.livery(car: string): number?
    return in_slot(car, LIVERY)
end

function Parts.paint(car: string): number?
    return in_slot(car, PAINT)
end

-- What the paint layers and the livery hold now, by slot.
function Parts.coat(car: string): { [number]: number }
    local coat: { [number]: number } = {}
    for _, slot in COAT do
        local item = in_slot(car, slot)
        if item ~= nil then
            coat[slot] = item
        end
    end
    return coat
end

-- The colour of a paint, for the log.
function Parts.rgb(item: number): string
    local r, g, b = buffer.create(8), buffer.create(8), buffer.create(8)
    local ok, known = Native.call("VEHICLE::_GET_PURCHASABLE_PAINT_RGB", "u32,buf,buf,buf->b", item, r, g, b)
    return if ok and known == true
        then string.format("%d %d %d", buffer.readi32(r, 0), buffer.readi32(g, 0), buffer.readi32(b, 0)) else "unknown"
end

function Parts.is_emergency(car: string): boolean
    for _, slot in EMERGENCY do
        if in_slot(car, slot) ~= nil then
            return true
        end
    end
    return false
end

-- What is missing for a patrol car with a light bar and a siren.
function Parts.missing_lights(car: string): { number }
    local bar = BAR[string.sub(Native.model(car) or "", -8)]
    local list: { number } = {}
    if bar ~= nil then
        if in_slot(car, BARS[1]) == nil and in_slot(car, BARS[2]) == nil then
            table.insert(list, bar)
        end
        if in_slot(car, SIREN_SOUND) == nil then
            table.insert(list, SIREN)
        end
    end
    return list
end

-- Every part on the car. The game answers with the address of a list: how many at +0x08, the hashes from +0x28.
function Parts.all(car: string): { number }
    buffer.fill(out, 0, 0)
    if not Native.call("VEHICLE::_GET_MOD_ITEMS_ON_VEHICLE", "h,buf->", car, out) then
        return {}
    end
    local at = buffer.readu32(out, 4) * 4294967296 + buffer.readu32(out, 0)
    if at < 65536 then
        return {}
    end
    local head = vise.memory.read(at, 0x28)
    local count = if head ~= nil then buffer.readu32(head, 8) else 0
    if count == 0 or count > MAX then
        return {}
    end
    local mem = vise.memory.read(at, 0x28 + count * 4)
    if mem == nil then
        return {}
    end
    local list: { number } = {}
    for i = 0, count - 1 do
        local item = buffer.readu32(mem, 0x28 + i * 4)
        if item ~= 0 then
            table.insert(list, item)
        end
    end
    return list
end

function Parts.remove(car: string, item: number)
    Native.call("VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE", "h,u32->", car, item)
end

function Parts.add(car: string, item: number)
    Native.call("VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE", "h,u32,b->", car, item, false)
end

return Parts
