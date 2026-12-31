--!strict
-- A plate and the vehicle model identify a lookout, never a driver or game handle.
-- Save only requested follow-ups and matches. Dismissed leads, sightings and
-- transfers make room for new work. Never silently drop an open lookout.
local Schema = require("lfr/records/schema")

local Board = {}
Board.KEY = "lfr.lookouts"
Board.MAX = 6

type Store = { get: (string) -> any, set: (string, any) -> ...any }
export type Lead = { plate: string, model: string, stage: string, ready: boolean, stop: string? }
local stages: { [string]: boolean } = { pending = true, stolen = true, clear = true, located = true, referred = true }

local function valid(plate: any, model: any): boolean
    return type(plate) == "string" and #plate <= 8 and Schema.plate(plate) == plate and not string.find(plate, "-", 1, true)
        and type(model) == "string" and #model <= 18 and string.match(model, "^0x[0-9A-F]+$") ~= nil
end

local function active(row: Lead): boolean
    return row.stage == "pending" or row.stage == "stolen"
end

local function load(raw: any): { Lead }?
    local rows: { Lead } = {}
    if raw == nil then return rows end
    if type(raw) ~= "table" or raw.version ~= 1 then return nil end
    local n = Schema.array(raw.rows, Board.MAX)
    if n == nil then return nil end
    local seen: { [string]: boolean } = {}
    for i = 1, n do
        local row = raw.rows[i]
        if type(row) ~= "table" or not valid(row.plate, row.model)
            or type(row.stage) ~= "string" or not stages[row.stage] or type(row.ready) ~= "boolean" then return nil end
        local key = row.plate .. "/" .. row.model
        if seen[key] or (row.ready and not active(row)) then return nil end
        if row.stage == "located" then
            if Schema.sequence(row.stop, "s") == nil then return nil end
        elseif row.stop ~= nil then return nil end
        seen[key] = true
        local lead: Lead = { plate = row.plate, model = row.model, stage = row.stage, ready = row.ready == true, stop = row.stop }
        table.insert(rows, lead)
    end
    return rows
end

-- Stable fictional reports. Running the same plate repeatedly never rerolls the answer.
-- One bucket in a hundred has a report already. Five more can have a late report.
local function bucket(plate: string, model: string): number
    local key = plate .. "/" .. model
    local n = 17
    for i = 1, #key do n = (n * 131 + string.byte(key, i)) % 1000000007 end
    return n % 100
end

function Board.initial(plate: string, model: string): boolean
    return valid(plate, model) and bucket(plate, model) == 0
end

function Board.new(store: Store)
    local ok, raw = pcall(store.get, Board.KEY)
    local saved = if ok then load(raw) else nil
    local rows: { Lead } = saved or {}
    for _, row in rows do table.freeze(row) end
    local usable = saved ~= nil
    local api = {}

    -- The queued Store reports later disk failures through its normal interrupted-save tip.
    -- A synchronous refusal freezes this file so an uncertain write cannot be overwritten.
    local function commit(nextRows: { Lead }): (boolean, string?)
        if usable then
            for _, row in nextRows do
                if not table.isfrozen(row) then table.freeze(row) end
            end
            local wrote, result = pcall(store.set, Board.KEY, { version = 1, rows = nextRows })
            if wrote and result ~= false then
                rows = nextRows
                return true, nil
            end
            usable = false
        end
        return false, "unavailable"
    end

    function api.available(): boolean
        return usable
    end

    -- Rows are read-only snapshots and stable action tokens until the next change.
    function api.list(): { Lead }
        return table.clone(rows)
    end

    function api.find(plate: string, model: string): Lead?
        for _, row in rows do
            if row.plate == plate and row.model == model then return row end
        end
        return nil
    end

    function api.reported(plate: string, model: string): boolean
        local row = api.find(plate, model)
        return row ~= nil and (row.stage == "stolen" or row.stage == "located" or row.stage == "referred")
    end

    -- Called only on a real duty transition, never on a script reload.
    function api.nextShift(): (boolean, string?)
        local nextRows = table.clone(rows)
        local changed = false
        for i, row in rows do
            if active(row) and not row.ready then
                local copy = table.clone(row)
                copy.ready = true
                nextRows[i] = copy
                changed = true
            end
        end
        if changed then return commit(nextRows) end
        return usable, if usable then nil else "unavailable"
    end

    -- An official hit outranks a previous negative reply or pending request.
    function api.add(plate: string, model: string, hit: boolean): (boolean, string?)
        if not usable then return false, "unavailable" end
        if not valid(plate, model) then return false, "invalid" end
        local previous = api.find(plate, model)
        local nextRows = table.clone(rows)
        if previous ~= nil then
            if not hit or api.reported(plate, model) then return false, "duplicate" end
            table.remove(nextRows, table.find(nextRows, previous))
        elseif #rows >= Board.MAX then
            local oldest: number? = nil
            for i = #rows, 1, -1 do
                if not active(rows[i]) then oldest = i break end
            end
            if oldest == nil then return false, "full" end
            table.remove(nextRows, oldest)
        end
        local row: Lead = { plate = plate, model = model, stage = if hit then "stolen" else "pending", ready = false }
        table.insert(nextRows, 1, row)
        return commit(nextRows)
    end

    function api.resolve(row: Lead, stop: string?): (boolean, string?)
        local at = table.find(rows, row)
        if at == nil or not active(row) then return false, "stale" end
        local nextRows, copy = table.clone(rows), table.clone(row)
        if stop ~= nil then
            if row.stage ~= "stolen" or Schema.sequence(stop, "s") == nil then return false, "invalid" end
            copy.stage, copy.stop = "located", stop
        elseif not row.ready then
            return false, "early"
        elseif row.stage == "pending" then
            copy.stage = if bucket(row.plate, row.model) <= 5 then "stolen" else "clear"
        else
            copy.stage = "referred"
        end
        copy.ready = false
        nextRows[at] = copy
        return commit(nextRows)
    end

    return api
end

return Board
