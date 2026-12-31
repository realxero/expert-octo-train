--!strict
-- One records owner, with a supplied queued store, clock (seconds) and random
-- function (uniform [0,1)). No native, rendering or VISE dependency.
local Schema = require("lfr/records/schema")
local Memory = require("lfr/records/memory")

local Records = {}
Records.KEY = "lfr.records"
Records.REPEAT_CHANCE = 0.025

export type Store = {get: (string) -> any, set: (string, any) -> ...any}
export type Candidate = {name: string, age: number, personality: string, license: string}
export type VehicleInput = {
    id: string?, plate: string?, model: string?, owner_is_driver: boolean?,
    owner_id: string?, owner_name: string?, registration: string?, insurance: string?, stolen: string?,
}
export type Encounter = {
    stop_id: string, person: Schema.Person, vehicle: Schema.Vehicle?,
    repeat_encounter: boolean, cooperation: number, again: string?,
}
export type PlateResult = {status: string, matches: {Schema.Vehicle}, situations: {string}}
export type LicenseResult = {status: string, person: Schema.Person?, situations: {string}}
type Clock = () -> number
type Random = () -> number

local function personById(d: Schema.Save, id: string): Schema.Person?
    for _, p in ipairs(d.people) do if p.id == id then return p end end
    return nil
end

local function vehicleById(d: Schema.Save, id: string): Schema.Vehicle?
    for _, v in ipairs(d.vehicles) do if v.id == id then return v end end
    return nil
end

-- Copy the two bounded indexes, then copy only records being edited. The
-- queued Store copies the supplied snapshot itself; we never mutate a prior
-- snapshot and do not expose internal tables to lookups.
local function fork(d: Schema.Save): Schema.Save
    local next: Schema.Save = {version=d.version,next_id=d.next_id,last_person_id=d.last_person_id,
        last_repeat=d.last_repeat,people={},vehicles={}}
    for _, p in ipairs(d.people) do table.insert(next.people,p) end
    for _, v in ipairs(d.vehicles) do table.insert(next.vehicles,v) end
    return next
end

local function editPerson(d: Schema.Save, id: string): Schema.Person?
    for i, p in ipairs(d.people) do
        if p.id == id then
            local copy: Schema.Person = Schema.copy(p)
            d.people[i] = copy
            return copy
        end
    end
    return nil
end

local function editVehicle(d: Schema.Save, id: string): Schema.Vehicle?
    for i, v in ipairs(d.vehicles) do
        if v.id == id then
            local copy: Schema.Vehicle = Schema.copy(v)
            d.vehicles[i] = copy
            return copy
        end
    end
    return nil
end

local function lastSeen(p: Schema.Person): number
    local h = p.history[#p.history]
    return Schema.sequence(h.id,"s") or 0
end

-- Eviction never removes active or possible warrant holders. Preserve owner
-- name as a snapshot if their person record is pruned; never invent an owner.
-- Keep defendants before other eligible records. If every eligible identity has a pending case,
-- the oldest is archived and the court still holds its ID and name for the verdict.
type Pending = { [string]: boolean }
local function evictPerson(d: Schema.Save, protected: string?, keepLast: boolean, pending: Pending): boolean
    local oldest, index = math.huge, 0
    for i, p in ipairs(d.people) do
        local seq = lastSeen(p) + (if pending[p.id] then Schema.MAX_SEQUENCE else 0)
        if p.id ~= protected and (not keepLast or p.id ~= d.last_person_id)
            and p.warrant.status ~= "active" and p.warrant.status ~= "possible" and seq < oldest then
            oldest,index = seq,i
        end
    end
    if index == 0 then return false end
    local gone = d.people[index].id
    table.remove(d.people,index)
    for i, v in ipairs(d.vehicles) do
        if v.owner_id == gone then
            local copy: Schema.Vehicle = Schema.copy(v)
            copy.owner_id = nil
            d.vehicles[i] = copy
        end
    end
    return true
end

local function makePersonRoom(d: Schema.Save, protected: string?, pending: Pending): boolean
    if #d.people < Schema.MAX_PEOPLE then return true end
    return evictPerson(d,protected,false,pending)
end

-- First discard the oldest historical stops globally, keeping each person's
-- newest contact for identity/recency. Only then evict the least recent
-- unprotected person. The last person (and an explicitly edited person)
-- must survive the mutation. Work on the fork, not the committed state.
local function fit(d: Schema.Save, protected: string?, previousSizes: Schema.RowSizes, pending: Pending): (Schema.Encoded?, string?, Schema.RowSizes?)
    -- Only changed immutable rows need their escaped byte counts rescanned.
    -- Copy the previous accepted cache so a failed mutation cannot retain
    -- rows. Restrict the returned cache to the accepted snapshot.
    local sizes: Schema.RowSizes = {}
    for row,n in pairs(previousSizes) do sizes[row] = n end
    local packed = Schema.encode(d)
    local limit = Schema.MAX_ENCODED_BYTES
    local newest = d.last_person_id
    if newest then
        local p = personById(d,newest)
        if p and p.history[#p.history].status == "open" then limit = limit - Schema.CLOSE_RESERVE end
    end
    while true do
        local bytes = Schema.encodedSize(packed,sizes)
        if not bytes then return nil,"invalid_encoding",nil end
        if bytes <= limit then
            local kept: Schema.RowSizes = {}
            for _,row in ipairs(packed.people) do kept[row] = sizes[row] end
            for _,row in ipairs(packed.vehicles) do kept[row] = sizes[row] end
            return packed,nil,kept
        end
        local oldest,index = math.huge,0
        for i,p in ipairs(d.people) do
            if #p.history > 1 then
                local seq = Schema.sequence(p.history[1].id,"s") or 0
                if seq < oldest then oldest,index = seq,i end
            end
        end
        if index ~= 0 then
            local copy: Schema.Person = Schema.copy(d.people[index])
            table.remove(copy.history,1)
            d.people[index] = copy
            packed.people[index] = Schema.encodePerson(copy)
        else
            if not evictPerson(d,protected,true,pending) then return nil,"people_full_protected",nil end
            packed = Schema.encode(d)
        end
    end
end

local function makeVehicleRoom(d: Schema.Save)
    if #d.vehicles < Schema.MAX_VEHICLES then return end
    local oldest, index = math.huge, 1
    for i, v in ipairs(d.vehicles) do
        if v.last_seen < oldest then oldest,index = v.last_seen,i end
    end
    table.remove(d.vehicles,index)
end

local function allocate(d: Schema.Save, prefix: string): string?
    if d.next_id >= Schema.MAX_SEQUENCE then return nil end
    local id = string.format("%s-%09d",prefix,d.next_id)
    d.next_id = d.next_id + 1
    return id
end

local function score(p: Schema.Person, officer: string): (number, string?)
    local rule = Memory[p.personality]
    if not rule then return 0.75,nil end
    local m = p.memory
    if m and m.officer == officer then return m.cooperation,m.again end
    return rule.base,nil
end

local function remember(p: Schema.Person, officer: string, o: Schema.Outcome)
    local rule = Memory[p.personality]
    if not rule then
        -- Retired/unknown personality: retain ID, neutral cooperation and no
        -- invented good/bad reaction. Existing historical outcomes survive.
        p.memory = {officer=officer,cooperation=0.75}
        return
    end
    local before = score(p,officer)
    local delta = 0
    -- One disposition, strongest applicable, plus one treatment, once.
    if #o.charges > 0 or o.warrant_arrest then delta = rule.arrest
    elseif #o.citations > 0 then delta = rule.citation
    elseif #o.warnings > 0 or o.general_warning then delta = rule.warning end
    if o.treatment == "respectful" then delta = delta + rule.respectful
    elseif o.treatment == "rude" then delta = delta + rule.rude end
    local again: string? = nil
    if delta > 0 then again = "good" elseif delta < 0 then again = "bad" end
    p.memory = {officer=officer,cooperation=math.max(0,math.min(1,before+delta)),again=again}
end

local function includes(list: {string}, id: string): boolean
    for _, item in ipairs(list) do if item == id then return true end end
    return false
end

local function preserves(old: Schema.Outcome, new: Schema.Outcome): boolean
    if (old.general_warning and not new.general_warning) or (old.warrant_arrest and not new.warrant_arrest) then return false end
    for _, id in ipairs(old.warnings) do if not includes(new.warnings,id) then return false end end
    for _, id in ipairs(old.charges) do if not includes(new.charges,id) then return false end end
    for _, a in ipairs(old.citations) do
        local found = false
        for _, b in ipairs(new.citations) do
            if a.id == b.id and a.fine == b.fine then found = true; break end
        end
        if not found then return false end
    end
    return true
end

function Records.new(store: Store, clock: Clock, random: Random, lastIssued: number?)
    -- A later stop can already be on disk in a different file. IDs for the person and
    -- vehicle are allocated before the stop, all from the same sequence.
    local firstFree = if lastIssued ~= nil and Schema.integer(lastIssued,0,Schema.MAX_SEQUENCE-1) then lastIssued+1 else 1
    local ok, raw = pcall(store.get,Records.KEY)
    local decoded: Schema.Save? = nil
    local loader: Schema.DecodeStep? = nil
    local loadState = "read_failed"
    if ok then
        local valid, step, value, detail = pcall(Schema.decoder,raw)
        if valid then loader,decoded,loadState = step,value,detail else loadState = "damaged" end
    end
    local data: Schema.Save = decoded or Schema.empty()
    local writable = decoded ~= nil
    -- Only one live contact. A reload interrupted persisted open history in
    -- decode; never resume an old stop by game handle.
    local openId: string? = nil
    local openPerson: string? = nil
    local warrantConfirmedFor: string? = nil
    local rolled = false
    local API = {}
    local rowSizes: Schema.RowSizes = {}
    local pending: Pending = {}

    -- Derived from the court file on load and after each change. Never duplicate this in the records save.
    function API.setPending(ids: Pending)
        pending = table.clone(ids)
    end

    -- Queue an immutable whole snapshot once per logical mutation. Core Store
    -- coalesces writes and owns actual disk retries/flush. No disk-success claim.
    -- Failure could occur after enqueueing: freeze this instance, do not retry
    -- over an ambiguous state. Host must reopen from the authoritative store.
    local function commit(next: Schema.Save, protected: string?): (boolean, string?)
        local packed, reason, sizes = fit(next,protected,rowSizes,pending)
        if not packed then return false,reason end
        local success, result = pcall(store.set,Records.KEY,packed)
        if not success or result == false then
            writable,loadState = false,"write_uncertain"
            return false,loadState
        end
        data,loadState = next,"ready"
        rowSizes = sizes or {}
        return true,nil
    end

    local function now(): number?
        local success, n = pcall(clock)
        if not success or not Schema.finite(n) or n < 0 then return nil end
        return n
    end

    -- Host calls once per update while loading. No partial results, mutations,
    -- or clear radio replies until all records and references pass validation.
    function API.loadStep(): (string, boolean)
        local step = loader
        if not step then return loadState,writable end
        local okStep, value, detail = pcall(step)
        if not okStep then
            loader,loadState = nil,"damaged"
        else
            loadState = detail
            if detail ~= "loading" then
                loader = nil
                if value then data,writable = value,true end
            end
        end
        return loadState,writable
    end

    function API.status(): (string, boolean)
        return loadState,writable
    end

    -- Return copies only. Names and plates are search keys, not identity.
    function API.getPerson(id: string): Schema.Person?
        if not writable then return nil end
        return Schema.copy(personById(data,id))
    end
    function API.getVehicle(id: string): Schema.Vehicle?
        if not writable then return nil end
        return Schema.copy(vehicleById(data,id))
    end
    function API.searchName(query: string): ({Schema.Person}, string)
        local list: {Schema.Person} = {}
        if not writable then return list,"unavailable" end
        if not Schema.text(query,80) then return list,"invalid" end
        local needle = string.lower(query)
        for _, p in ipairs(data.people) do
            if string.find(string.lower(p.name),needle,1,true) then table.insert(list,Schema.copy(p)) end
        end
        return list,"ready"
    end

    -- Most recently encountered identities, newest first. Use stop sequence
    -- rather than clock (which can go backwards across sessions).
    function API.recent(limit: number): {Schema.Person}
        local list: {Schema.Person} = {}
        if not writable or not Schema.finite(limit) or limit < 1 then return list end
        for _, p in ipairs(data.people) do table.insert(list,p) end
        table.sort(list,function(a,b) return lastSeen(a)>lastSeen(b) end)
        local result: {Schema.Person} = {}
        for i=1,math.min(#list,math.floor(limit)) do table.insert(result,Schema.copy(list[i])) end
        return result
    end

    function API.lookupPlate(plate: string): PlateResult
        local matches: {Schema.Vehicle} = {}
        local situations: {string} = {}
        if not writable then return {status="unavailable",matches=matches,situations=situations} end
        local normalized = Schema.plate(plate)
        if not normalized then return {status="invalid",matches=matches,situations=situations} end
        for _, v in ipairs(data.vehicles) do
            if v.plate == normalized then table.insert(matches,Schema.copy(v)) end
        end
        local status = "not_found"
        if #matches > 1 then status = "ambiguous"
        elseif #matches == 1 then
            status = "match"
            local v = matches[1]
            if v.stolen == "stolen" then table.insert(situations,"stolen_vehicle")
            elseif v.stolen == "clear" and v.registration == "registration.valid" and v.insurance == "insurance.valid" then
                table.insert(situations,"plate_clear")
            end
        end
        return {status=status,matches=matches,situations=situations}
    end

    function API.lookupLicense(id: string): LicenseResult
        local situations: {string} = {}
        if not writable then return {status="unavailable",situations=situations} end
        local p = personById(data,id)
        if not p then return {status="not_found",situations=situations} end
        local hit = p.warrant.status == "possible" or p.warrant.status == "active"
        if p.license == "license.suspended" or p.license == "license.suspended_unaware" then
            table.insert(situations,"license_suspended")
        elseif not hit and (p.license == "license.valid" or p.license == "license.not_carried") then
            table.insert(situations,"license_clear")
        end
        if hit then table.insert(situations,"warrant_hit") end
        return {status="match",person=Schema.copy(p),situations=situations}
    end

    -- Call once per prospective contact, not every frame. Only the host can
    -- attach the returned fictional identity to an eligible scenario. A roll
    -- never persists/generates a person. The last actual contact cannot be
    -- picked; no random return immediately after any known-person encounter.
    function API.pickRepeat(): (Schema.Person?, string)
        if not writable then return nil,"unavailable" end
        if openId or rolled then return nil,"already_rolled" end
        rolled = true
        if data.last_repeat then return nil,"cooldown" end
        local candidates: {Schema.Person} = {}
        for _, p in ipairs(data.people) do
            if p.id ~= data.last_person_id then table.insert(candidates,p) end
        end
        if #candidates == 0 then return nil,"empty" end
        local success, chance = pcall(random)
        if not success or not Schema.finite(chance) or chance < 0 or chance >= 1 then return nil,"invalid_random" end
        if chance >= Records.REPEAT_CHANCE then return nil,"new" end
        local picked, n = pcall(random)
        if not picked or not Schema.finite(n) or n < 0 or n >= 1 then return nil,"invalid_random" end
        return Schema.copy(candidates[math.floor(n*#candidates)+1]),"repeat"
    end

    function API.discardCandidate()
        if not openId then rolled = false end
    end

    -- Call ONLY at actual player contact (not ambient generation/targeting).
    -- knownId is from an explicit scenario/confirmed identity, never a guessed
    -- name, model, plate, or reused game handle. For known people, the durable
    -- profile wins over a freshly generated candidate.
    function API.begin(candidate: Candidate?, vehicle: VehicleInput?, officer: string, knownId: string?,
        initialWarrant: Schema.Warrant?): (Encounter?, string?)
        if not writable then return nil,loadState end
        if openId then return nil,"contact_open" end
        if not Schema.text(officer,64) then return nil,"invalid_officer" end
        local time = now()
        if not time then return nil,"invalid_clock" end
        if knownId ~= nil and not Schema.sequence(knownId,"p") then return nil,"invalid_identity" end
        if vehicle ~= nil and type(vehicle) ~= "table" then return nil,"invalid_vehicle" end
        if knownId ~= nil and initialWarrant ~= nil then return nil,"known_warrant_update_requires_resolution" end
        local next = fork(data)
        -- Apply on allocation, even when the records finished loading asynchronously.
        next.next_id = math.max(next.next_id,firstFree)
        local p: Schema.Person?
        if knownId then
            p = editPerson(next,knownId)
            if not p then return nil,"person_not_found" end
        else
            if not candidate or not Schema.profile(candidate) then return nil,"invalid_person" end
            local w = Schema.warrant(initialWarrant or {status="none"})
            if not w then return nil,"invalid_warrant" end
            local preserve: string? = nil
            if vehicle then
                preserve = vehicle.owner_id
                if vehicle.id then
                    local existing = vehicleById(next,vehicle.id)
                    if existing then preserve = existing.owner_id end
                end
            end
            if not makePersonRoom(next,preserve,pending) then return nil,"people_full_protected" end
            local id = allocate(next,"p")
            if not id then return nil,"id_exhausted" end
            local created: Schema.Person = {id=id,name=candidate.name,age=candidate.age,personality=candidate.personality,
                license=candidate.license,warrant=w,history={}}
            table.insert(next.people,created)
            p = created
        end
        -- p is always present after the branches above, but keep the boundary
        -- explicit for type narrowing and corrupted caller arguments.
        if not p then return nil,"person_not_found" end

        local v: Schema.Vehicle? = nil
        if vehicle then
            if vehicle.id ~= nil then
                if not Schema.sequence(vehicle.id,"v") then return nil,"invalid_vehicle" end
                v = editVehicle(next,vehicle.id)
                if not v then return nil,"vehicle_not_found" end
                if (vehicle.plate ~= nil and Schema.plate(vehicle.plate) ~= v.plate)
                    or (vehicle.model ~= nil and vehicle.model ~= v.model) then return nil,"vehicle_mismatch" end
                -- Reuse only explicitly identified vehicles; statuses and
                -- ownership do not change just because somebody else drives.
            else
                local plate = Schema.plate(vehicle.plate)
                local model = vehicle.model
                local reg, ins, stolen = vehicle.registration,vehicle.insurance,vehicle.stolen
                if not plate or not model or not Schema.text(model,64) or not reg or not ins or not stolen
                    or not Schema.vehicleStatus(reg,ins,stolen) or not Schema.optionalText(vehicle.owner_name,80)
                    or (vehicle.owner_is_driver ~= nil and type(vehicle.owner_is_driver) ~= "boolean")
                    or (vehicle.owner_is_driver and (vehicle.owner_id ~= nil or vehicle.owner_name ~= nil))
                    or (vehicle.owner_id ~= nil and vehicle.owner_name ~= nil) then return nil,"invalid_vehicle" end
                local ownerId, ownerName = vehicle.owner_id,vehicle.owner_name
                if vehicle.owner_is_driver then ownerId,ownerName = p.id,p.name
                elseif ownerId then
                    local owner = personById(next,ownerId)
                    if not owner then return nil,"owner_not_found" end
                    ownerName = owner.name
                end
                makeVehicleRoom(next)
                local id = allocate(next,"v")
                if not id then return nil,"id_exhausted" end
                local created: Schema.Vehicle = {id=id,plate=plate,model=model,owner_id=ownerId,owner_name=ownerName,
                    registration=reg,insurance=ins,stolen=stolen,last_seen=0}
                table.insert(next.vehicles,created)
                v = created
            end
        end
        local stopId = allocate(next,"s")
        if not stopId then return nil,"id_exhausted" end
        local vehicleId: string? = nil
        local plate: string? = nil
        if v then v.last_seen = next.next_id-1; vehicleId,plate = v.id,v.plate end
        if #p.history >= Schema.MAX_HISTORY then table.remove(p.history,1) end
        table.insert(p.history,{id=stopId,officer=officer,started_at=time,status="open",
            vehicle_id=vehicleId,plate=plate,outcome=Schema.emptyOutcome()})
        local repeated = knownId ~= nil
        next.last_person_id,next.last_repeat = p.id,repeated
        local cooperation, again = score(p,officer)
        local saved, err = commit(next,p.id)
        if not saved then return nil,err end
        openId,openPerson,warrantConfirmedFor,rolled = stopId,p.id,nil,false
        -- Size pruning can replace p or remove an unrelated vehicle owner.
        local retained = personById(data,p.id) or p
        local retainedVehicle: Schema.Vehicle? = nil
        if v then retainedVehicle = vehicleById(data,v.id) end
        return {stop_id=stopId,person=Schema.copy(retained),vehicle=Schema.copy(retainedVehicle),repeat_encounter=repeated,
            cooperation=cooperation,again=again},nil
    end

    -- Confirm/clear only after the host actually establishes identity and
    -- warrant validity. A radio hit or active flag alone is not confirmation.
    function API.setWarrant(id: string, warrant: Schema.Warrant): (boolean, string?)
        if not writable then return false,loadState end
        local w = Schema.warrant(warrant)
        if not w then return false,"invalid_warrant" end
        local next = fork(data)
        local p = editPerson(next,id)
        if not p then return false,"person_not_found" end
        -- A live/possible warrant cannot be silently erased. It must be cleared.
        if w.status == "none" and p.warrant.status ~= "none" then return false,"use_cleared" end
        local unchanged = w.status == p.warrant.status and w.reference == p.warrant.reference
        if not unchanged then
            p.warrant = w
            local saved, err = commit(next,id)
            if not saved then return false,err end
        end
        if openPerson == id then
            warrantConfirmedFor = nil
            if w.status == "active" then warrantConfirmedFor = openId end
        end
        if w.status == "active" then return true,"warrant_confirmed" end
        if w.status == "cleared" then return true,"warrant_cleared" end
        if w.status == "possible" then return true,"warrant_hit" end
        return true,nil
    end

    function API.setLicense(id: string, license: string): (boolean, string?)
        if not writable then return false,loadState end
        if not Schema.license(license) then return false,"invalid_license" end
        local next = fork(data)
        local p = editPerson(next,id)
        if not p then return false,"person_not_found" end
        if p.license == license then return true,nil end
        p.license = license
        return commit(next,id)
    end

    function API.setVehicleStatus(id: string, registration: string, insurance: string, stolen: string): (boolean, string?)
        if not writable then return false,loadState end
        if not Schema.vehicleStatus(registration,insurance,stolen) then return false,"invalid_vehicle_status" end
        local next = fork(data)
        local v = editVehicle(next,id)
        if not v then return false,"vehicle_not_found" end
        if v.registration == registration and v.insurance == insurance and v.stolen == stolen then return true,nil end
        v.registration,v.insurance,v.stolen = registration,insurance,stolen
        return commit(next,v.owner_id)
    end

    -- Update a cumulative outcome, optionally closing the contact. Persist
    -- actual actions at their occurrence; changing treatment can wait until
    -- finish. Never remove already issued warnings/citations/arrests.
    local function record(stopId: string, outcome: Schema.Outcome, finish: boolean, completed: boolean,
        endedAt: number?, servedReference: string?): (boolean, string?)
        if not writable then return false,loadState end
        local personId = openPerson
        if not openId or stopId ~= openId or not personId then return false,"stop_not_open" end
        if type(completed) ~= "boolean" then return false,"invalid_completion" end
        local o = Schema.outcome(outcome,false)
        if not o then return false,"invalid_outcome" end
        local next = fork(data)
        local p = editPerson(next,personId)
        if not p then return false,"person_not_found" end
        local h = p.history[#p.history]
        if h.id ~= stopId or h.status ~= "open" then return false,"stop_not_open" end
        if not preserves(h.outcome,o) then return false,"action_already_recorded" end
        -- The warrant must be confirmed and active when the arrest first
        -- occurs. A checkpointed arrest is historical even if it is cleared.
        if o.warrant_arrest and not h.outcome.warrant_arrest
            and (warrantConfirmedFor ~= stopId or p.warrant.status ~= "active") then return false,"warrant_not_confirmed" end
        -- Booking serves only the warrant confirmed for this stop. Clearance and the
        -- completed outcome must fit and commit together, or both are refused.
        if servedReference ~= nil then
            if not finish or not completed or not o.warrant_arrest or warrantConfirmedFor ~= stopId
                or p.warrant.status ~= "active" or p.warrant.reference ~= servedReference then
                return false,"warrant_not_confirmed"
            end
            p.warrant = {status="cleared",reference=servedReference}
        end
        if not finish and preserves(o,h.outcome) and o.treatment == h.outcome.treatment then return true,nil end
        h.outcome = o
        if finish then
            if not endedAt then return false,"invalid_clock" end
            h.ended_at = math.max(endedAt,h.started_at)
            h.status = "interrupted"
            if completed then h.status = "completed"; remember(p,h.officer,o) end
        end
        local saved, err = commit(next,personId)
        if not saved then return false,err end
        if finish then openId,openPerson,warrantConfirmedFor = nil,nil,nil end
        return true,nil
    end

    function API.checkpoint(stopId: string, outcome: Schema.Outcome): (boolean, string?)
        return record(stopId,outcome,false,false,nil)
    end

    -- A matching finish is terminal even if its proposed outcome is refused.
    -- Keep the last checkpoint, do not invent any new enforcement or memory.
    -- A stale/mismatched stop ID must never close a different current stop.
    function API.finish(stopId: string, outcome: Schema.Outcome, completed: boolean, servedReference: string?): (boolean, string?)
        local personId = openPerson
        if not openId or stopId ~= openId or not personId then return false,"stop_not_open" end
        local endedAt = now()
        local saved, err = record(stopId,outcome,true,completed,endedAt,servedReference)
        if saved then return true,nil end

        -- If a store write may have succeeded, do not overwrite an ambiguous
        -- revision. Otherwise the reserved bytes guarantee a checkpoint-only
        -- close fits even when every retained person has a protected warrant.
        if writable then
            local next = fork(data)
            local p = editPerson(next,personId)
            if p then
                local h = p.history[#p.history]
                if h.id == stopId and h.status == "open" then
                    h.status,h.ended_at = "interrupted",math.max(endedAt or h.started_at,h.started_at)
                    local closed, closeErr = commit(next,personId)
                    if not closed then
                        writable,loadState = false,closeErr or "close_failed"
                        err = loadState
                    end
                else
                    writable,loadState,err = false,"close_failed","close_failed"
                end
            else
                writable,loadState,err = false,"close_failed","close_failed"
            end
        end
        openId,openPerson,warrantConfirmedFor,rolled = nil,nil,nil,false
        return false,err
    end

    return API
end

return Records
