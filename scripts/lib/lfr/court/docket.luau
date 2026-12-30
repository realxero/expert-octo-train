--!strict
-- What the court keeps in the save file, next to the open cases of court/court: the time in game minutes, the verdicts, and
-- what they mean for each person. Pure: text rows in and out, no game, no storage.
--
-- It has its own place in the file, apart from the records: those hold 16,000 bytes, and all of the mod 64 KiB. The rows here
-- include at most 40 cases plus four waiting. Trim the oldest verdicts first so everything fits, including JSON escapes.
local Codec = require("lfr/court/codec")
local Content = require("lfr/court/content")

local Docket = {}

Docket.VERSION = 1
Docket.MAX_RESULTS = 20
Docket.MAX_RESULT_BYTES = 6000
Docket.MAX_PEOPLE = 40 -- the records have 32
local MAX_MINUTES = Codec.MAX_DAY * 1440
local PREFIX = "lfr.offense."
local OUTCOMES: { [string]: boolean } = { paid = true, guilty_plea = true, plea_deal = true, guilty = true, not_guilty = true, dismissed = true }

export type Charge = {
    offense: string, outcome: string, instead: string?, -- the lesser offense of a plea deal
    fine: number, points: number, suspension: number, probation: number, jail: number, -- days
}
export type Origin = { stop: string, profile: string }
export type Verdict = {
    stop: string?, profile: string?,
    id: string, person: string, name: string, day: number, source: string, missed: boolean, warrant: boolean, note: string,
    charges: { Charge },
}
-- back: the license they get back when the suspension is over
export type Standing = { convictions: number, jail_until: number, suspended_until: number, back: string }
export type Docket = {
    minutes: number, next_id: number, last_stop: number,
    origins: { [string]: Origin }, -- original profile and contact for each pending case
    names: { [string]: string }, -- of the open cases
    verdicts: { Verdict }, -- the newest last
    people: { [string]: Standing },
}

function Docket.empty(): Docket
    return { minutes = 0, next_id = 1, last_stop = 0, origins = {}, names = {}, verdicts = {}, people = {} }
end

local function short(id: string): string
    return string.sub(id, #PREFIX + 1)
end

local function clean(s: string): string
    return (string.gsub(s, "%c", " "))
end

local function encode_verdict(v: Verdict): string
    local lines = { table.concat({ v.id, v.person, clean(v.name), tostring(v.day), if v.source == "arrest" then "A" else "C",
        if v.missed then "1" else "0", if v.warrant then "1" else "0", clean(v.note) }, "\t") }
    for _, c in v.charges do
        table.insert(lines, table.concat({ short(c.offense), c.outcome, if c.instead ~= nil then short(c.instead) else "", tostring(c.fine),
            tostring(c.points), tostring(c.suspension), tostring(c.probation), tostring(c.jail) }, "\t"))
    end
    return table.concat(lines, "\n")
end

local function whole(s: string, most: number): number?
    local n = tonumber(s)
    return if n ~= nil and Content.integer(n, 0, most) then n else nil
end

local function decode_verdict(row: any): Verdict?
    if type(row) ~= "string" or #row > Docket.MAX_RESULT_BYTES then
        return nil
    end
    local lines = string.split(row, "\n")
    local f = string.split(lines[1], "\t")
    if #f ~= 8 or #lines < 2 or #lines > Codec.MAX_CHARGES + 1 or not Codec.id(f[1], "c") or not Codec.id(f[2], "p") then
        return nil
    end
    local day = whole(f[4], Codec.MAX_DAY)
    if day == nil then
        return nil
    end
    local charges: { Charge } = {}
    for i = 2, #lines do
        local c = string.split(lines[i], "\t")
        if #c ~= 8 or not OUTCOMES[c[2]] or string.match(c[1], "^[a-z0-9_]+$") == nil or string.match(c[3], "^[a-z0-9_]*$") == nil then
            return nil
        end
        local fine, points, suspension = whole(c[4], Codec.MAX_FINE), whole(c[5], 100), whole(c[6], 3650)
        local probation, jail = whole(c[7], 3650), whole(c[8], 3650)
        if fine == nil or points == nil or suspension == nil or probation == nil or jail == nil then
            return nil
        end
        table.insert(charges, { offense = PREFIX .. c[1], outcome = c[2], instead = if c[3] ~= "" then PREFIX .. c[3] else nil, fine = fine,
            points = points, suspension = suspension, probation = probation, jail = jail })
    end
    return { id = f[1], person = f[2], name = f[3], day = day, source = if f[5] == "A" then "arrest" else "citation", missed = f[6] == "1",
        warrant = f[7] == "1", note = f[8], charges = charges }
end

-- Reserve room for JSON string quotes, separator and array index even if the writer uses object keys.
local function size(s: string): number
    local _, extra = string.gsub(s, '[\\"\t\n]', "")
    return #s + extra + 10
end

function Docket.encode(d: Docket, cases: { string }, waiting: { string }?): any
    local left = 16000 - 256 -- top-level field names, counters, braces and storage key
    local people: { string } = {}
    for id, p in d.people do
        local row = table.concat({ id, tostring(p.convictions), tostring(p.jail_until), tostring(p.suspended_until), p.back }, "\t")
        table.insert(people, row)
        left -= size(row)
    end
    table.sort(people)
    local held: { string } = waiting or {}
    for _, row in cases do left -= size(row) end
    for _, row in held do left -= size(row) end
    -- One compact row per active or waiting case. The two parts of a filing share a contact ID.
    -- Keep this separate from the case codec so old rows need no invented owner.
    local links: { string } = {}
    local function remember(id: string, stop: string, profile: string)
        local row = string.sub(id, 3) .. (if profile == "career" then "C" else "S") .. string.sub(stop, 3)
        table.insert(links, row)
        left -= #row
    end
    for id, source in d.origins do
        remember(id, source.stop, source.profile)
    end
    local names: { [string]: string } = {}
    for id, name in d.names do
        local cost = size(id) + size(name)
        -- A pathological all-escaped name may be omitted. The case and its person ID always stay.
        if cost <= left then
            names[id] = name
            left -= cost
        end
    end
    local verdicts: { string } = {}
    local bytes = 0
    for i = #d.verdicts, math.max(1, #d.verdicts - Docket.MAX_RESULTS + 1), -1 do
        local row = encode_verdict(d.verdicts[i])
        bytes += #row
        local cost = size(row)
        local v = d.verdicts[i]
        local linked = v.stop ~= nil and v.profile ~= nil
        if cost + (if linked then 19 else 0) > left or bytes > Docket.MAX_RESULT_BYTES then
            break
        end
        if v.stop ~= nil and v.profile ~= nil then
            remember(v.id, v.stop, v.profile)
        end
        table.insert(verdicts, 1, row)
        left -= cost
    end
    table.sort(links)
    return { version = Docket.VERSION, minutes = math.floor(d.minutes), next_id = d.next_id, last_stop = d.last_stop, links = table.concat(links),
        cases = cases, waiting = held, names = names, verdicts = verdicts, people = people }
end

-- nil when the file is damaged or from a newer version: it must not be written over then. Otherwise a row that does not make sense
-- is left out. The second value: the rows for court/court, which looks at them itself.
function Docket.decode(raw: any): (Docket?, { any }, { any })
    if raw == nil then
        return Docket.empty(), {}, {}
    elseif type(raw) ~= "table" or raw.version ~= Docket.VERSION or not Content.integer(raw.minutes, 0, MAX_MINUTES)
        or not Content.integer(raw.next_id, 1, 999999999) or type(raw.cases) ~= "table" or type(raw.names) ~= "table"
        or type(raw.verdicts) ~= "table" or type(raw.people) ~= "table"
        or (raw.waiting ~= nil and type(raw.waiting) ~= "table")
        or (raw.last_stop ~= nil and not Content.integer(raw.last_stop, 0, 999999998)) then
        return nil, {}, {}
    end
    local d = Docket.empty()
    d.minutes, d.next_id, d.last_stop = raw.minutes, raw.next_id, raw.last_stop or 0
    -- Ignore legacy rows with no owner. A damaged mapping must never award the other profile.
    local links = raw.links
    if links ~= nil then
        if type(links) ~= "string" or #links % 19 ~= 0 or #links > 19 * (Codec.MAX_CASES + 4 + Docket.MAX_RESULTS) then
            return nil, {}, {}
        end
        local owners: { [string]: string } = {}
        for i = 1, #links, 19 do
            local id = "c-" .. string.sub(links, i, i + 8)
            local tag = string.sub(links, i + 9, i + 9)
            local stop = "s-" .. string.sub(links, i + 10, i + 18)
            if not Codec.id(id, "c") or not Codec.id(stop, "s") or (tag ~= "C" and tag ~= "S") or d.origins[id] ~= nil
                or (tonumber(string.sub(id, 3)) or 0) >= d.next_id or (tonumber(string.sub(stop, 3)) or 0) > d.last_stop
                or (owners[stop] ~= nil and owners[stop] ~= tag) then
                return nil, {}, {}
            end
            owners[stop] = tag
            d.origins[id] = { stop = stop, profile = if tag == "C" then "career" else "sandbox" }
        end
    end
    for id, name in raw.names do
        if Codec.id(id, "c") and type(name) == "string" and #name <= 80 then
            d.names[id] = clean(name)
        end
    end
    for i = 1, Docket.MAX_RESULTS do
        local v = decode_verdict(raw.verdicts[i])
        if v ~= nil then
            local from = d.origins[v.id]
            if from ~= nil then
                v.profile, v.stop = from.profile, from.stop
                d.origins[v.id] = nil
            end
            table.insert(d.verdicts, v)
        end
    end
    for i = 1, Docket.MAX_PEOPLE do
        local row = raw.people[i]
        local f = if type(row) == "string" and #row < 200 then string.split(row, "\t") else {}
        if #f == 5 and Codec.id(f[1], "p") then
            local convictions, jail, suspended = whole(f[2], Codec.MAX_PRIORS), whole(f[3], Codec.MAX_DAY), whole(f[4], Codec.MAX_DAY)
            if convictions ~= nil and jail ~= nil and suspended ~= nil then
                d.people[f[1]] = { convictions = convictions, jail_until = jail, suspended_until = suspended, back = f[5] }
            end
        end
    end
    return d, raw.cases, raw.waiting or {}
end

return Docket
