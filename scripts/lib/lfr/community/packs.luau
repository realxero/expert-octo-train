--!strict
-- The checkout tools compile data into the package. Only those definitions can appear here.
-- A preference never loads a file, runs code, changes history or claims a vehicle.
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Store = require("lfr/core/store")
local Callouts = require("lfr/data/callouts")
local Fleets = require("lfr/data/fleet_packs")

local Packs = { name = "community", tick = nil :: ((number) -> ())?, stop = nil :: ((string) -> ())? }
local KEY = "lfr.packs"
local MAX = 32
export type Item = { key: string, title: string, info: string, fleet: boolean }
local items: { Item } = {}
local known: { [string]: boolean } = {}
local owners: { [string]: string } = {}
local presets: { [string]: Fleets.Agency } = {}
local disabled: { [string]: boolean } = {}
local writable = false

local function register(key: string, title: string, info: string, fleet: boolean)
    if not known[key] then
        known[key] = true
        table.insert(items, { key = key, title = title, info = info, fleet = fleet })
    end
end

for _, p in Fleets do
    local key = "fleet." .. p.id
    register(key, p.name, p.id .. " v" .. p.version, true)
    for _, a in p.agencies do
        presets[a.id] = a
        owners[a.id] = key
    end
end
for _, c in Callouts do
    local id = string.match(c.id, "^lfr%.callout%.community%.([a-z][a-z0-9_]*)%.")
    if id ~= nil then
        local key = "calls." .. id
        owners[c.id] = key
        register(key, id, c.title, false)
    end
end

local function decode(raw: any): boolean
    if raw == nil then return true end
    if type(raw) ~= "table" or raw.version ~= 1 or type(raw.disabled) ~= "table" then return false end
    local count = 0
    for key, off in raw.disabled do
        count += 1
        if count > MAX or type(key) ~= "string" or #key > 30 or off ~= true
            or not (string.match(key, "^fleet%.[a-z][a-z0-9_]*$") or string.match(key, "^calls%.[a-z][a-z0-9_]*$")) then
            return false
        end
        disabled[key] = true
    end
    return true
end

local function protect()
    writable = false
    Events.emit("notice", { topic = "packs", id = "packs.readonly" })
end

function Packs.start()
    disabled = {} -- the previous snapshot may still belong to the store
    local ok, raw = pcall(Store.get, KEY)
    writable = ok and decode(raw)
    if not writable then protect() end
end

function Packs.list(): { Item }
    return table.clone(items)
end

function Packs.editable(): boolean
    return writable and not State.now.duty.on and State.now.call.stage == nil
end

function Packs.enabled(key: string): boolean
    return known[key] == true and writable and not disabled[key]
end

function Packs.set(key: string, on: boolean): boolean
    if not Packs.editable() or not known[key] or type(on) ~= "boolean" then return false end
    if on == Packs.enabled(key) then return true end
    local nextSet = table.clone(disabled)
    if on then
        nextSet[key] = nil
    else
        local count = 0
        for _ in nextSet do count += 1 end
        if count >= MAX then
            -- Make room by forgetting only packs absent from this build.
            for id in nextSet do
                if not known[id] then nextSet[id] = nil end
            end
            count = 0
            for _ in nextSet do count += 1 end
            if count >= MAX then return false end
        end
        nextSet[key] = true
    end
    local ok, accepted = pcall(Store.set :: any, KEY, { version = 1, disabled = nextSet })
    if not ok or accepted == false then protect(); return false end
    disabled = nextSet
    return true
end

function Packs.allows(id: string): boolean
    local key = owners[id]
    return key == nil or Packs.enabled(key)
end

function Packs.fleet(agency: string?): Fleets.Agency?
    if agency == nil or not Packs.allows(agency) then return nil end
    return presets[agency]
end

return Packs
