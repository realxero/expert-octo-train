--!strict
-- Compact, versioned, bounded records. No game or storage dependencies.
local Offenses = require("lfr/data/offenses")
local Types = require("lfr/core/types")
local Memory = require("lfr/records/memory")

local Schema = {}
Schema.VERSION = 1
Schema.MAX_ENCODED_BYTES = 16000
-- An open stop must always have room for an interruption timestamp.
Schema.CLOSE_RESERVE = 32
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
export type RowSizes = {[string]: number}
export type Encoded = {
    version: number, next_id: number, last_person_id: string?, last_repeat: boolean,
    people: {string}, vehicles: {string},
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

function Schema.outcome(value: any, historic: boolean): Outcome?
    if type(value) ~= "table" then return nil end
    local treatment = value.treatment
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

function Schema.profile(v: any, historic: boolean?): boolean
    return type(v) == "table" and Schema.text(v.name, 80) and Schema.integer(v.age,18,120)
        and Schema.text(v.personality,80) and string.match(v.personality,"^lfr%.personality%.[%w_.%-]+$") ~= nil
        and (historic == true or Memory[v.personality] ~= nil) and Schema.license(v.license)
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

local function stop(v: any): Stop?
    if type(v) ~= "table" or not Schema.sequence(v.id,"s") or not Schema.text(v.officer,64)
        or not Schema.finite(v.started_at) or v.started_at < 0 or not STOP_STATE[v.status]
        or (v.vehicle_id ~= nil and not Schema.sequence(v.vehicle_id,"v"))
        or (v.plate ~= nil and Schema.plate(v.plate) ~= v.plate)
        or ((v.vehicle_id == nil) ~= (v.plate == nil)) then return nil end
    if v.status == "open" then
        if v.ended_at ~= nil then return nil end
    elseif not Schema.finite(v.ended_at) or v.ended_at < v.started_at then return nil end
    local outcome = Schema.outcome(v.outcome,true)
    if not outcome then return nil end
    return {id=v.id,officer=v.officer,started_at=v.started_at,ended_at=v.ended_at,status=v.status,
        vehicle_id=v.vehicle_id,plate=v.plate,outcome=outcome}
end

-- On disk: one tab-delimited string per vehicle; one person header plus
-- newline-delimited stops per person. All user text rejects controls, and
-- offense/personality prefixes are implicit. Numbers round-trip as doubles.
local function numberText(n: number?): string
    if n == nil then return "" end
    return string.format("%.17g",n)
end

local function bit(value: boolean): string
    if value then return "1" end
    return "0"
end

local STOP_CODE: {[string]: string} = {open="o",completed="c",interrupted="i"}
local STOP_NAME: {[string]: string} = {o="open",c="completed",i="interrupted"}

local function encodeStop(h: Stop): string
    local o = h.outcome
    local fields: {string} = {h.id,h.officer,numberText(h.started_at),numberText(h.ended_at),
        STOP_CODE[h.status],h.vehicle_id or "",h.plate or "",bit(o.general_warning),bit(o.warrant_arrest),
        o.treatment,tostring(#o.warnings),tostring(#o.citations),tostring(#o.charges)}
    for _, id in ipairs(o.warnings) do table.insert(fields,string.sub(id,#"lfr.offense."+1)) end
    for _, c in ipairs(o.citations) do
        table.insert(fields,string.sub(c.id,#"lfr.offense."+1))
        table.insert(fields,tostring(c.fine))
    end
    for _, id in ipairs(o.charges) do table.insert(fields,string.sub(id,#"lfr.offense."+1)) end
    return table.concat(fields,"\t")
end

function Schema.encodePerson(p: Person): string
    local officer, cooperation, again = "","",""
    local m = p.memory
    if m then officer,cooperation,again = m.officer,numberText(m.cooperation),m.again or "" end
    local lines: {string} = {table.concat({p.id,p.name,tostring(p.age),string.sub(p.personality,#"lfr.personality."+1),
        p.license,p.warrant.status,p.warrant.reference or "",officer,cooperation,again},"\t")}
    for _, h in ipairs(p.history) do table.insert(lines,encodeStop(h)) end
    return table.concat(lines,"\n")
end

function Schema.encodeVehicle(v: Vehicle): string
    return table.concat({v.id,v.plate,v.model,v.owner_id or "",v.owner_name or "",v.registration,
        v.insurance,v.stolen,tostring(v.last_seen)},"\t")
end

function Schema.encode(d: Save): Encoded
    local packed: Encoded = {version=d.version,next_id=d.next_id,last_person_id=d.last_person_id,
        last_repeat=d.last_repeat,people={},vehicles={}}
    for _, p in ipairs(d.people) do table.insert(packed.people,Schema.encodePerson(p)) end
    for _, v in ipairs(d.vehicles) do table.insert(packed.vehicles,Schema.encodeVehicle(v)) end
    return packed
end

-- Count the exact compact JSON contribution including the enclosing key
-- and braces, following VISE v0.9.0 storage.cpp serialize_string. Only tab,
-- newline, quotes and backslashes can require escaping in our strings.
-- Count UTF-8 bytes, not characters; reject other controls in damaged input.
local function quotedSize(s: any): number?
    if type(s) ~= "string" or #s > Schema.MAX_ENCODED_BYTES
        or string.find(s,"[%z\1-\8\11-\31\127]") then return nil end
    local _, extra = string.gsub(s,'[\\"\t\n]',"")
    return #s+extra+2
end

-- A writer may pass a bounded cache of already checked, immutable row
-- strings. The loader and standalone measurement never trust such a cache.
function Schema.encodedSize(packed: any, cache: RowSizes?): number?
    if type(packed) ~= "table" or packed.version ~= Schema.VERSION
        or not Schema.integer(packed.next_id,1,Schema.MAX_SEQUENCE)
        or type(packed.last_repeat) ~= "boolean" then return nil end
    local np,nv = Schema.array(packed.people,Schema.MAX_PEOPLE),Schema.array(packed.vehicles,Schema.MAX_VEHICLES)
    if not np or not nv then return nil end
    for k in pairs(packed) do
        if k ~= "version" and k ~= "next_id" and k ~= "last_person_id" and k ~= "last_repeat"
            and k ~= "people" and k ~= "vehicles" then return nil end
    end
    local size = #'{"lfr.records":{"version":' + #tostring(packed.version)
        + #',"next_id":' + #tostring(packed.next_id) + #',"last_repeat":' + #tostring(packed.last_repeat)
        + #',"people":[' + #'],"vehicles":[' + #']}}'
    if packed.last_person_id ~= nil then
        if not Schema.sequence(packed.last_person_id,"p") then return nil end
        local n = quotedSize(packed.last_person_id)
        if not n then return nil end
        size = size + #',"last_person_id":' + n
    end
    for _, list in ipairs({packed.people,packed.vehicles}) do
        for i, row in ipairs(list) do
            if type(row) ~= "string" then return nil end
            local n: number? = nil
            if cache then n = cache[row] end
            if not n then
                n = quotedSize(row)
                if not n then return nil end
                if cache then cache[row] = n end
            end
            if n == nil then return nil end
            size = size + n
            if i > 1 then size = size + 1 end
        end
    end
    return size
end

-- Exact field counts, including empty optional fields. Bound the split before
-- creating many strings from corrupt data. No recursive reads from storage.
local function split(s: any, delim: string, limit: number): {string}?
    if type(s) ~= "string" or #s > Schema.MAX_ENCODED_BYTES then return nil end
    local out: {string} = {}
    local start = 1
    while true do
        if #out >= limit then return nil end
        local at = string.find(s,delim,start,true)
        if not at then table.insert(out,string.sub(s,start)); return out end
        table.insert(out,string.sub(s,start,at-1))
        start = at+1
    end
end

local function optional(s: string): string?
    if s == "" then return nil end
    return s
end

local function unpackStop(line: string): Stop?
    local f = split(line,"\t",13+Schema.MAX_ACTIONS*2)
    if not f or #f < 13 then return nil end
    local nw,nc,na = tonumber(f[11]),tonumber(f[12]),tonumber(f[13])
    if not nw or not nc or not na or not Schema.integer(nw,0,Schema.MAX_ACTIONS)
        or not Schema.integer(nc,0,Schema.MAX_ACTIONS) or not Schema.integer(na,0,Schema.MAX_ACTIONS)
        or nw+nc+na > Schema.MAX_ACTIONS or #f ~= 13+nw+2*nc+na
        or (f[8] ~= "0" and f[8] ~= "1") or (f[9] ~= "0" and f[9] ~= "1") then return nil end
    local warnings: {string} = {}
    local citations: {any} = {}
    local charges: {string} = {}
    local at = 14
    for _ = 1,nw do table.insert(warnings,"lfr.offense."..f[at]); at=at+1 end
    for _ = 1,nc do
        table.insert(citations,{id="lfr.offense."..f[at],fine=tonumber(f[at+1])})
        at=at+2
    end
    for _ = 1,na do table.insert(charges,"lfr.offense."..f[at]); at=at+1 end
    -- Nonempty invalid numerals must not masquerade as absent timestamps.
    local ended = tonumber(f[4])
    if f[4] ~= "" and ended == nil then return nil end
    return stop({id=f[1],officer=f[2],started_at=tonumber(f[3]),ended_at=ended,status=STOP_NAME[f[5]],
        vehicle_id=optional(f[6]),plate=optional(f[7]),outcome={general_warning=f[8]=="1",
        warrant_arrest=f[9]=="1",treatment=f[10],warnings=warnings,citations=citations,charges=charges}})
end

local function unpackPerson(row: any): Person?
    local lines = split(row,"\n",Schema.MAX_HISTORY+1)
    if not lines or #lines < 2 then return nil end
    local f = split(lines[1],"\t",10)
    if not f or #f ~= 10 then return nil end
    local age = tonumber(f[3])
    local personality = "lfr.personality."..f[4]
    if not age or not Schema.profile({name=f[2],age=age,personality=personality,license=f[5]},true) then return nil end
    local w = Schema.warrant({status=f[6],reference=optional(f[7])})
    if not w then return nil end
    local m: Recall? = nil
    if f[8] ~= "" or f[9] ~= "" or f[10] ~= "" then
        m = recall({officer=f[8],cooperation=tonumber(f[9]),again=optional(f[10])})
        if not m then return nil end
    end
    local history: {Stop} = {}
    for j=2,#lines do
        local h = unpackStop(lines[j])
        if not h then return nil end
        table.insert(history,h)
    end
    local person: Person = {id=f[1],name=f[2],age=age,personality=personality,license=f[5],warrant=w,memory=m,history=history}
    return person
end

local function unpackVehicle(row: any): Vehicle?
    local f = split(row,"\t",9)
    if not f or #f ~= 9 then return nil end
    local seen = tonumber(f[9])
    if not seen then return nil end
    local vehicle: Vehicle = {id=f[1],plate=f[2],model=f[3],owner_id=optional(f[4]),owner_name=optional(f[5]),
        registration=f[6],insurance=f[7],stolen=f[8],last_seen=seen}
    return vehicle
end

-- Decode by reconstructing trusted fields, with bounded non-recursive reads.
-- Anything damaged or from a newer version stays untouched, not "repaired"
-- by dropping active warrant records or resetting the sequence.
export type DecodeStep = () -> (Save?, string)

function Schema.decoder(raw: any): (DecodeStep?, Save?, string)
    if raw == nil then return nil,Schema.empty(),"new" end
    if type(raw) ~= "table" then return nil,nil,"damaged" end
    if Schema.integer(raw.version,Schema.VERSION+1,Schema.MAX_SEQUENCE) then return nil,nil,"future_version" end
    if raw.version ~= Schema.VERSION then return nil,nil,"damaged" end
    local size = Schema.encodedSize(raw)
    if not size or size > Schema.MAX_ENCODED_BYTES then return nil,nil,"damaged" end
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
        local p = unpackPerson(raw.people[i])
        if not p or not claim(p.id,"p") then return false end
        local nh = #p.history
        local prev = 0
        for j = 1, nh do
            local h = p.history[j]
            if not claim(h.id,"s") then return false end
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
        end
        people[p.id] = true
        table.insert(data.people,p)
        return true
    end
    local function readVehicle(i: number): boolean
        local v = unpackVehicle(raw.vehicles[i])
        if not v or not claim(v.id,"v") or Schema.plate(v.plate) ~= v.plate or v.plate == nil
            or not Schema.text(v.model,64) or not Schema.optionalText(v.owner_name,80)
            or (v.owner_id ~= nil and (type(v.owner_id) ~= "string" or not people[v.owner_id] or v.owner_name == nil))
            or not Schema.vehicleStatus(v.registration,v.insurance,v.stolen)
            or not Schema.integer(v.last_seen,1,data.next_id-1) then return false end
        table.insert(data.vehicles,v)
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
                if data.last_person_id ~= newestPerson or (newestRepeated and not data.last_repeat)
                    or (newestPerson == nil and data.last_repeat) or (openCount > 0 and openSequence ~= newestStop) then return nil,"damaged" end
                if openCount > 0 then return data,"recovered_interrupted" end
                return data,"ready"
            end
        end
        return nil,"loading"
    end
    return step,nil,"loading"
end

return Schema
