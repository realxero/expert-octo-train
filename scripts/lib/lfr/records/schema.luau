--!strict
-- Compact, versioned, bounded records. No game or storage dependencies.
local Offenses = require("lfr/data/offenses")
local Types = require("lfr/core/types")
local Memory = require("lfr/records/memory")

local Schema = {}
Schema.VERSION = 2
Schema.MAX_PEOPLE = 32
Schema.MAX_VEHICLES = 32
Schema.MAX_HISTORY = 5
Schema.MAX_ACTIONS = 8
Schema.MAX_SEQUENCE = 999999999

export type Citation = {id: string, fine: number}
export type Outcome = {
    general_warning: boolean, warnings: {string}, citations: {Citation}, charges: {string},
    warrant_arrest: boolean, treatment: string,
}
export type Stop = {
    id: string, officer: string, started_at: number, ended_at: number?, status: string,
    vehicle_id: string?, plate: string?, outcome: Outcome,
}
export type Warrant = {status: string, reference: string?}
export type Recall = {officer: string, cooperation: number, again: string?}
export type Person = {
    id: string, name: string, age: number, personality: string, license: string,
    warrant: Warrant, memory: Recall?, history: {Stop},
}
export type Vehicle = {
    id: string, plate: string, model: string, owner_id: string?, owner_name: string?,
    registration: string, insurance: string, stolen: string, last_seen: number,
}
export type Save = {
    version: number, next_id: number, last_person_id: string?, last_repeat: boolean,
    people: {Person}, vehicles: {Vehicle},
}

local offenses: {[string]: Types.Offense} = {}
for _, o in ipairs(Offenses) do offenses[o.id] = o end

local LICENSE = {["license.valid"]=true, ["license.suspended"]=true, ["license.suspended_unaware"]=true,
    ["license.none"]=true, ["license.not_carried"]=true, ["license.unknown"]=true}
local REGISTRATION = {["registration.valid"]=true, ["registration.expired"]=true, ["registration.unknown"]=true}
local INSURANCE = {["insurance.valid"]=true, ["insurance.no_proof"]=true, ["insurance.none"]=true, ["insurance.unknown"]=true}
local STOLEN = {clear=true, stolen=true, unknown=true}
local WARRANT = {none=true, possible=true, active=true, cleared=true}
local TREATMENT = {respectful=true, rude=true, neutral=true}
local STOP_STATE = {open=true, completed=true, interrupted=true}

function Schema.finite(n: any): boolean
    return type(n) == "number" and n == n and math.abs(n) < math.huge
end

function Schema.integer(n: any, lo: number, hi: number): boolean
    return Schema.finite(n) and n >= lo and n <= hi and n == math.floor(n)
end

function Schema.text(v: any, max: number): boolean
    return type(v) == "string" and #v > 0 and #v <= max
        and string.find(v, "%c") == nil and string.find(v, "%S") ~= nil
end

function Schema.optionalText(v: any, max: number): boolean
    return v == nil or Schema.text(v, max)
end

function Schema.plate(v: any): string?
    if type(v) ~= "string" or #v > 32 then return nil end
    local normalized = string.upper((string.gsub(v, "^%s*(.-)%s*$", "%1")))
    if not Schema.text(normalized, 16) or string.find(normalized, "[^A-Z0-9 %-]") or not string.find(normalized, "[A-Z0-9]") then
        return nil
    end
    return normalized
end

function Schema.license(v: any): boolean
    return type(v) == "string" and LICENSE[v] == true
end

function Schema.vehicleStatus(registration: any, insurance: any, stolen: any): boolean
    return type(registration) == "string" and REGISTRATION[registration] == true
        and type(insurance) == "string" and INSURANCE[insurance] == true
        and type(stolen) == "string" and STOLEN[stolen] == true
end

function Schema.sequence(id: any, prefix: string): number?
    if type(id) ~= "string" or #id ~= 11 or string.sub(id,1,2) ~= prefix.."-" then return nil end
    local number = string.match(id, "^%a%-(%d%d%d%d%d%d%d%d%d)$")
    local n = tonumber(number)
    if not Schema.integer(n, 1, Schema.MAX_SEQUENCE-1) then return nil end
    return n
end

-- Reject holes, maps, or overlong arrays at the first extra entry. Never trust
-- # on a deserialized table before verifying its shape.
function Schema.array(value: any, limit: number): number?
    if type(value) ~= "table" then return nil end
    local count, highest = 0, 0
    for k in pairs(value) do
        if not Schema.integer(k, 1, limit) then return nil end
        count = count + 1
        if count > limit then return nil end
        highest = math.max(highest, k)
    end
    if highest ~= count then return nil end
    return count
end

-- Used only on our own validated snapshots/return values, not arbitrary saves.
function Schema.copy(v: any): any
    if type(v) ~= "table" then return v end
    local out: any = {}
    for k, x in pairs(v) do out[k] = Schema.copy(x) end
    return out
end

function Schema.empty(): Save
    return {version=Schema.VERSION, next_id=1, last_repeat=false, people={}, vehicles={}}
end

function Schema.emptyOutcome(): Outcome
    return {general_warning=false, warnings={}, citations={}, charges={}, warrant_arrest=false, treatment="neutral"}
end

function Schema.warrant(value: any): Warrant?
    if type(value) ~= "table" or type(value.status) ~= "string" or not WARRANT[value.status]
        or not Schema.optionalText(value.reference, 64) then return nil end
    if value.status == "none" and value.reference ~= nil then return nil end
    local status: string = value.status
    local reference: string? = value.reference
    local parsed: Warrant = {status=status,reference=reference}
    return parsed
end

-- New enforcement must use existing IDs, the permitted disposition and
-- in-range fines. Historical IDs remain readable even if retired later.
local function offenseList(value: any, kind: string, historic: boolean): {string}?
    local count = Schema.array(value, Schema.MAX_ACTIONS)
    if not count then return nil end
    local list: {string} = {}
    local seen: {[string]: boolean} = {}
    for i = 1, count do
        local id = value[i]
        if not Schema.text(id, 80) or not string.match(id, "^lfr%.offense%.[%w_]+$") or seen[id] then return nil end
        local o = offenses[id]
        if not historic then
            if not o then return nil end
            if kind == "warning" and not o.warning then return nil end
            if kind == "arrest" and not o.arrest then return nil end
        end
        seen[id] = true
        table.insert(list, id)
    end
    return list
end

function Schema.outcome(value: any, historic: boolean, legacy: boolean): Outcome?
    if type(value) ~= "table" then return nil end
    local treatment = value.treatment
    if legacy and treatment == nil then treatment = "neutral" end
    if type(value.general_warning) ~= "boolean" or type(value.warrant_arrest) ~= "boolean"
        or type(treatment) ~= "string" or not TREATMENT[treatment] then return nil end
    local warnings = offenseList(value.warnings, "warning", historic)
    local charges = offenseList(value.charges, "arrest", historic)
    local count = Schema.array(value.citations, Schema.MAX_ACTIONS)
    if not warnings or not charges or not count or #warnings+#charges+count > Schema.MAX_ACTIONS then return nil end
    local citations: {Citation} = {}
    local seen: {[string]: boolean} = {}
    for i = 1, count do
        local c = value.citations[i]
        if type(c) ~= "table" or not Schema.text(c.id,80)
            or not string.match(c.id, "^lfr%.offense%.[%w_]+$") or seen[c.id]
            or not Schema.integer(c.fine,0,1000000) then return nil end
        local o = offenses[c.id]
        if not historic and (not o or not o.citation or c.fine < o.fine_min or c.fine > o.fine_max) then return nil end
        seen[c.id] = true
        table.insert(citations,{id=c.id,fine=c.fine})
    end
    return {general_warning=value.general_warning,warnings=warnings,citations=citations,charges=charges,
        warrant_arrest=value.warrant_arrest,treatment=treatment}
end

function Schema.profile(v: any): boolean
    return type(v) == "table" and Schema.text(v.name, 80) and Schema.integer(v.age,18,120)
        and type(v.personality) == "string" and Memory[v.personality] ~= nil and Schema.license(v.license)
end

local function recall(v: any): Recall?
    if type(v) ~= "table" or not Schema.text(v.officer,64)
        or not Schema.finite(v.cooperation) or v.cooperation < 0 or v.cooperation > 1
        or (v.again ~= nil and v.again ~= "good" and v.again ~= "bad") then return nil end
    local officer: string = v.officer
    local cooperation: number = v.cooperation
    local again: string? = v.again
    local parsed: Recall = {officer=officer,cooperation=cooperation,again=again}
    return parsed
end

local function stop(v: any, legacy: boolean): Stop?
    if type(v) ~= "table" or not Schema.sequence(v.id,"s") or not Schema.text(v.officer,64)
        or not Schema.finite(v.started_at) or v.started_at < 0 or not STOP_STATE[v.status]
        or (v.vehicle_id ~= nil and not Schema.sequence(v.vehicle_id,"v"))
        or (v.plate ~= nil and Schema.plate(v.plate) ~= v.plate)
        or ((v.vehicle_id == nil) ~= (v.plate == nil)) then return nil end
    if v.status == "open" then
        if v.ended_at ~= nil then return nil end
    elseif not Schema.finite(v.ended_at) or v.ended_at < v.started_at then return nil end
    local outcome = Schema.outcome(v.outcome,true,legacy)
    if not outcome then return nil end
    return {id=v.id,officer=v.officer,started_at=v.started_at,ended_at=v.ended_at,status=v.status,
        vehicle_id=v.vehicle_id,plate=v.plate,outcome=outcome}
end

-- Decode by reconstructing trusted fields, with bounded non-recursive reads.
-- v1: same structure, warrant is a status string, no memory/treatment.
-- Anything damaged or from a newer version stays untouched, not "repaired"
-- by dropping active warrant records or resetting the sequence.
export type DecodeStep = () -> (Save?, string)

function Schema.decoder(raw: any): (DecodeStep?, Save?, string)
    if raw == nil then return nil,Schema.empty(),"new" end
    if type(raw) ~= "table" then return nil,nil,"damaged" end
    if Schema.integer(raw.version,Schema.VERSION+1,Schema.MAX_SEQUENCE) then return nil,nil,"future_version" end
    local legacy = raw.version == 1
    if not legacy and raw.version ~= Schema.VERSION then return nil,nil,"damaged" end
    if not Schema.integer(raw.next_id,1,Schema.MAX_SEQUENCE) or type(raw.last_repeat) ~= "boolean" then return nil,nil,"damaged" end
    local np, nv = Schema.array(raw.people,Schema.MAX_PEOPLE), Schema.array(raw.vehicles,Schema.MAX_VEHICLES)
    if not np or not nv then return nil,nil,"damaged" end
    local peopleCount, vehicleCount = np,nv
    local data = Schema.empty()
    data.next_id, data.last_person_id, data.last_repeat = raw.next_id, raw.last_person_id, raw.last_repeat
    local used: {[number]: boolean} = {}
    local people: {[string]: boolean} = {}
    local openCount, newestStop, openSequence = 0, 0, 0
    local newestPerson: string? = nil
    local newestRepeated = false
    local function claim(id: any, prefix: string): boolean
        local n = Schema.sequence(id,prefix)
        if not n or n >= data.next_id or used[n] then return false end
        used[n] = true
        return true
    end
    local function readPerson(i: number): boolean
        local p = raw.people[i]
        if not Schema.profile(p) or not claim(p.id,"p") then return false end
        local warrantValue = p.warrant
        if legacy then warrantValue = {status=p.warrant} end
        local w = Schema.warrant(warrantValue)
        local m: Recall? = nil
        if not legacy and p.memory ~= nil then
            m = recall(p.memory)
            if not m then return false end
        end
        local nh = Schema.array(p.history,Schema.MAX_HISTORY)
        if not w or not nh or nh == 0 then return false end
        local history: {Stop} = {}
        local prev = 0
        for j = 1, nh do
            local h = stop(p.history[j],legacy)
            if not h or not claim(h.id,"s") then return false end
            local seq = Schema.sequence(h.id,"s") or 0
            if seq <= prev then return false end
            prev = seq
            if seq > newestStop then
                newestStop,newestPerson,newestRepeated = seq,p.id,nh>1
            end
            if h.vehicle_id and (Schema.sequence(h.vehicle_id,"v") or data.next_id) >= data.next_id then return false end
            if h.status == "open" then
                openCount = openCount + 1
                openSequence = seq
                if openCount > 1 or j ~= nh then return false end
                -- A reload cannot finish the old live interaction. Retain the
                -- encounter as interrupted, with no invented outcome or memory.
                h.status, h.ended_at = "interrupted", h.started_at
            end
            table.insert(history,h)
        end
        people[p.id] = true
        table.insert(data.people,{id=p.id,name=p.name,age=p.age,personality=p.personality,license=p.license,
            warrant=w,memory=m,history=history})
        return true
    end
    local function readVehicle(i: number): boolean
        local v = raw.vehicles[i]
        if type(v) ~= "table" or not claim(v.id,"v") or Schema.plate(v.plate) ~= v.plate or v.plate == nil
            or not Schema.text(v.model,64) or not Schema.optionalText(v.owner_name,80)
            or (v.owner_id ~= nil and (type(v.owner_id) ~= "string" or not people[v.owner_id] or v.owner_name == nil))
            or not Schema.vehicleStatus(v.registration,v.insurance,v.stolen)
            or not Schema.integer(v.last_seen,1,data.next_id-1) then return false end
        table.insert(data.vehicles,{id=v.id,plate=v.plate,model=v.model,owner_id=v.owner_id,owner_name=v.owner_name,
            registration=v.registration,insurance=v.insurance,stolen=v.stolen,last_seen=v.last_seen})
        return true
    end
    local personIndex, vehicleIndex = 1, 1
    local function step(): (Save?, string)
        for _ = 1, 2 do
            if personIndex <= peopleCount then
                if not readPerson(personIndex) then return nil,"damaged" end
                personIndex = personIndex + 1
            elseif vehicleIndex <= vehicleCount then
                if not readVehicle(vehicleIndex) then return nil,"damaged" end
                vehicleIndex = vehicleIndex + 1
            else
                if data.last_person_id ~= newestPerson or data.last_repeat ~= newestRepeated
                    or (openCount > 0 and openSequence ~= newestStop) then return nil,"damaged" end
                if legacy then return data,"upgraded" end
                if openCount > 0 then return data,"recovered_interrupted" end
                return data,"ready"
            end
        end
        return nil,"loading"
    end
    return step,nil,"loading"
end

return Schema
