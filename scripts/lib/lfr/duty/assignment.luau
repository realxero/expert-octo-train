--!strict
-- Each department keeps its own radio number and preference for requested calls.
-- Automatic offers always use the full list of reachable scenes.
local Types = require("lfr/core/types")
local Store = require("lfr/core/store")
local Packs = require("lfr/community/packs")
local Events = require("lfr/core/events")
local Text = require("lfr/core/text")
local Agencies = require("lfr/data/agencies")
local Assignment = { name = "assignment", tick = nil :: ((number) -> ())?, stop = nil :: ((string) -> ())? }

local KEY = "lfr.assignments"
local numbers = { "12", "14", "21", "24", "31", "36", "42", "51", "72", "81" }
local beats = { "patrol.every", "patrol.shops", "patrol.homes", "patrol.coast", "patrol.road" }
type Choice = { number: number, beat: number }
local chosen: { [string]: Choice } = {}
local writable = true

local kinds: { [string]: number } = {
    shopping_center = 2, clothing_store = 2, retail_store = 2, bar = 2,
    residential = 3, residential_street = 3,
    beach_parking = 4, boat_ramp = 4,
    highway = 5, arterial = 5, gas_station = 5, drive_through = 5,
}

local function defaults(agency: Types.Agency): number
    if agency.id == "lhp" then return 5 end
    if agency.id == "uscg" or agency.id == "vbpd" or agency.id == "klpd" then return 4 end
    if agency.kind == "sheriff" then return 3 end
    if agency.id == "vcpd" or agency.id == "vdpd" or agency.id == "pgpd" then return 2 end
    return 1
end

local function valid(n: any, size: number): boolean
    return type(n) == "number" and n >= 1 and n <= size and n == math.floor(n)
end

function Assignment.start()
    table.clear(chosen)
    local ok, raw = pcall(Store.get, KEY)
    writable = ok
    if ok and raw == nil then return end
    if ok and type(raw) == "table" and raw.version == 1 and type(raw.choices) == "table" then
        for id, v in raw.choices do
            if type(id) ~= "string" or Agencies.get(id) == nil or type(v) ~= "table"
                or not valid(v.number, #numbers) or not valid(v.beat, #beats) then
                writable = false
                break
            end
            chosen[id] = { number = v.number, beat = v.beat }
        end
    else
        writable = false
    end
    if not writable then
        table.clear(chosen)
        Events.emit("notice", { topic = "patrol", id = "patrol.readonly" })
    end
end

function Assignment.options(field: string): { string }
    if field == "number" then return table.clone(numbers) end
    local labels: { string } = {}
    for _, key in beats do table.insert(labels, Text.t(key)) end
    return labels
end

function Assignment.current(id: string?, field: string): number
    local agency = Agencies.get(id)
    if agency == nil then return 1 end
    local c = chosen[agency.id]
    if c ~= nil then return if field == "number" then c.number else c.beat end
    local fleet = Packs.fleet(agency.id)
    if field == "number" then
        return if fleet == nil then 1 else table.find(numbers, fleet.number) or 1
    end
    if fleet ~= nil then
        return table.find(beats, "patrol." .. fleet.beat) or defaults(agency)
    end
    return defaults(agency)
end

function Assignment.editable(id: string?): boolean
    return writable and Agencies.get(id) ~= nil
end

function Assignment.set(id: string?, field: string, index: any): boolean
    if id == nil or not Assignment.editable(id) or (field ~= "beat" and field ~= "number")
        or not valid(index, if field == "beat" then #beats else #numbers) then return false end
    local c: Choice = { number = Assignment.current(id, "number"), beat = Assignment.current(id, "beat") }
    if field == "number" then c.number = index else c.beat = index end
    chosen[id] = c
    Store.set(KEY, { version = 1, choices = table.clone(chosen) })
    return true
end

function Assignment.reset(id: string?): boolean
    if id == nil or not Assignment.editable(id) or chosen[id] == nil then return false end
    chosen[id] = nil
    Store.set(KEY, { version = 1, choices = table.clone(chosen) })
    return true
end

function Assignment.unit(agency: Types.Agency?): string
    if agency ~= nil then
        local index = Assignment.current(agency.id, "number")
        return Text.t("patrol.number", { agency = agency.short, number = numbers[index] })
    end
    return Text.t("call.unit", { agency = if agency ~= nil then agency.short else "LFR" })
end

function Assignment.prefers(id: string?, kind: string): boolean
    local beat = Assignment.current(id, "beat")
    return beat == 1 or kinds[kind] == beat
end

return Assignment :: typeof(Assignment) & Types.Module
