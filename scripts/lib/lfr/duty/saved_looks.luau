--!strict
-- How the learned police cars are written into the save file. VISE allows 64 KiB for everything the mod saves, and written out
-- in full 25 cars took half of that. So:
--   a car that is in data/ anyway is only named, by its paint and a hash of its parts
--   the others share one list of part names, and each part of a car is two letters: its place in that list
--   what does not fit into MAX_BYTES stays out, the first cars of each department go in first
--
--   { _parts = "8 hex digits for each part", [agency] = { "model livery paint =hash" or "model livery paint letters" } }
--
-- The form before, { model, livery, paint, parts } for each car, is still read.
local Types = require("lfr/core/types")
local Departments = require("lfr/data/department_looks")
local Known = require("lfr/data/real_looks")

local Saved = {}

Saved.MAX_BYTES = 24000

type Looks = { [string]: { Types.Look } }

local LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local PARTS = "_parts"
local ROW_EXTRA = 4 -- the quotes and the comma around a car, rounded up
local MAX_PARTS = 64 * 64

local value: { [string]: number } = {}
for i = 1, 64 do
    value[string.sub(LETTERS, i, i)] = i - 1
end

-- Cars that are in data/ part by part, and the hash of their parts. The looks are only counted while somebody uses them.
local shipped: { [Types.Look]: string } = setmetatable({}, { __mode = "k" }) :: any

function Saved.parts_of(text: string): { number }
    local parts: { number } = {}
    for hex in string.gmatch(text, "%x%x%x%x%x%x%x%x") do
        table.insert(parts, tonumber(hex, 16) :: number)
    end
    return parts
end

local function hash_of(text: string): string
    return string.format("%08X", vise.joaat(text))
end

-- A look out of data/.
function Saved.from_data(row: { model: string, livery: number, paint: number?, parts: string }): Types.Look
    local look: Types.Look = { model = row.model, livery = row.livery, paint = row.paint, parts = Saved.parts_of(row.parts) }
    shipped[look] = hash_of(row.parts)
    return look
end

local function find_in_data(model: string, livery: number, fits: (string) -> boolean): any
    for _, list in { Departments, Known.looks } :: { any } do
        for _, row in list do
            if row.model == model and row.livery == livery and fits(row.parts) then
                return row
            end
        end
    end
    return nil
end

function Saved.pack(looks: Looks): (any, number)
    local out: { [string]: any } = {}
    local place: { [number]: number } = {}
    local names: { string } = {}
    local bytes, left_out = 0, 0
    local rank, more, full = 1, true, false
    while more do
        more = false
        for agency, list in looks do
            local look = list[rank]
            if look == nil then
                continue
            end
            more = true
            local head = string.format("%s %08X %s ", look.model, look.livery,
                if look.paint ~= nil then string.format("%08X", look.paint) else "-")
            local hash = shipped[look]
            local text, before = nil :: string?, #names
            if hash ~= nil then
                text = head .. "=" .. hash
            elseif not full then -- the first that does not fit ends it: packing takes time
                local letters = table.create(#look.parts, "")
                for i, part in look.parts do
                    local at = place[part]
                    if at == nil then
                        at = #names
                        place[part] = at
                        table.insert(names, string.format("%08X", part))
                    end
                    local high, low = at // 64 % 64 + 1, at % 64 + 1
                    letters[i] = string.sub(LETTERS, high, high) .. string.sub(LETTERS, low, low)
                end
                text = head .. table.concat(letters)
            end
            local cost = if text ~= nil then #text + ROW_EXTRA + (#names - before) * 8 else 0
            if text ~= nil and bytes + cost <= Saved.MAX_BYTES and #names <= MAX_PARTS then
                bytes += cost
                local rows = out[agency] or {}
                out[agency] = rows
                table.insert(rows, text)
            else
                left_out += 1
                full = full or hash == nil
                while #names > before do
                    place[tonumber(table.remove(names) :: string, 16) :: number] = nil
                end
            end
        end
        rank += 1
    end
    out[PARTS] = table.concat(names)
    return out, left_out
end

local function read_text(row: string, names: { number }): Types.Look?
    local model, livery, paint, rest = string.match(row, "^(0x%x+) (%x+) (%S+) (%S+)$")
    if model == nil or livery == nil or rest == nil then
        return nil
    end
    local number = tonumber(livery, 16) :: number
    if string.sub(rest, 1, 1) == "=" then
        local hash = string.sub(rest, 2)
        local found = find_in_data(model, number, function(parts)
            return hash_of(parts) == hash
        end)
        return if found ~= nil then Saved.from_data(found) else nil
    end
    local parts: { number } = {}
    for i = 1, #rest, 2 do
        local high, low = value[string.sub(rest, i, i)], value[string.sub(rest, i + 1, i + 1)]
        local part = if high ~= nil and low ~= nil then names[high * 64 + low + 1] else nil
        if part == nil then
            return nil -- half a car is no car
        end
        table.insert(parts, part)
    end
    return { model = model, livery = number, paint = tonumber(paint :: string, 16), parts = parts }
end

local function read_old(row: any): Types.Look?
    if type(row.model) ~= "string" or type(row.livery) ~= "number" or type(row.parts) ~= "string" then
        return nil
    end
    local found = find_in_data(row.model, row.livery, function(parts)
        return parts == row.parts
    end)
    if found ~= nil then
        return Saved.from_data(found)
    end
    return { model = row.model, livery = row.livery, paint = if type(row.paint) == "number" then row.paint else nil,
        parts = Saved.parts_of(row.parts) }
end

-- What was saved, and whether some of it is in the old form. Rows that make no sense are left out.
function Saved.unpack(saved: any): (Looks, boolean)
    local looks: Looks, old = {}, false
    if type(saved) ~= "table" then
        return looks, old
    end
    local names = if type(saved[PARTS]) == "string" then Saved.parts_of(saved[PARTS]) else {}
    for agency, rows in saved do
        if type(agency) == "string" and agency ~= PARTS and type(rows) == "table" then
            local list: { Types.Look } = {}
            for _, row in rows do
                local look = nil :: Types.Look?
                if type(row) == "string" then
                    look = read_text(row, names)
                elseif type(row) == "table" then
                    old = true
                    look = read_old(row)
                end
                if look ~= nil then
                    table.insert(list, look)
                end
            end
            looks[agency] = list
        end
    end
    return looks, old
end

return Saved
