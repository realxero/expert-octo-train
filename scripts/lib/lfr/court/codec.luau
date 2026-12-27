--!strict
-- Compact ASCII rows. No live handles, mutable evidence strings or hidden facts.
local Content = require("lfr/court/content")
local Codec = {}

Codec.MAX_CASES = 40
Codec.MAX_CHARGES = 8 -- records/schema.MAX_ACTIONS
Codec.MAX_BYTES = 160
Codec.MAX_DAY = 99999999
Codec.MAX_PRIORS = 999999999
Codec.MAX_SEED = 2147483646
Codec.MAX_FINE = 1000000 -- records/schema citation bound
local NO_FINE = 1048575 -- fffff; outside the valid fine range
export type Charge = { code: number, score: number, excluded: boolean, fine: number? }
export type Case = {
    id: string, person_id: string, source: string, filed_day: number, court_day: number,
    seed: number, priors: number, improper: boolean, ready: boolean, charges: {Charge},
}

function Codec.id(v: any, prefix: string): boolean
    if type(v) ~= "string" or #v ~= 11 or string.sub(v, 1, 2) ~= prefix .. "-" then return false end
    local n = string.match(v, "^%a%-(%d%d%d%d%d%d%d%d%d)$")
    return n ~= nil and Content.integer(tonumber(n), 1, 999999998)
end

-- Park-Miller with exactly representable integer products in Luau doubles.
function Codec.random(seed: number): () -> number
    local state = seed
    return function()
        state = (state * 48271) % 2147483647
        return (state - 1) / 2147483646
    end
end

local function checksum(body: string): string
    local h = 0
    for i = 1, #body do h = (h * 31 + string.byte(body, i)) % 1000000007 end
    return tostring(h)
end

local function encodeBody(format: string, revision: number, c: Case): string
    local charges: {string} = {}
    for _, charge in ipairs(c.charges) do
        if format == "C1" then
            table.insert(charges, string.format("%02x%d%d", charge.code, charge.score, if charge.excluded then 1 else 0))
        else
            -- A-R encode score 0-8 plus exclusion bit; five hex digits encode fine or sentinel.
            local strength = string.char(65 + charge.score + (if charge.excluded then 9 else 0))
            table.insert(charges, string.format("%02x%s%05x", charge.code, strength, charge.fine or NO_FINE))
        end
    end
    return table.concat({format, tostring(revision), c.id, c.person_id,
        if c.source == "citation" then "C" else "A", tostring(c.filed_day), tostring(c.court_day),
        tostring(c.seed), tostring(c.priors), if c.improper then "1" else "0", if c.ready then "1" else "0",
        table.concat(charges)}, "|")
end

function Codec.encode(model: Content.Model, c: Case): string
    local body = encodeBody("C2", model.revision, c)
    local row = body .. "|" .. checksum(body)
    assert(#row <= Codec.MAX_BYTES - 2, "court row exceeds JSON string budget")
    return row
end

function Codec.decode(model: Content.Model, row: any): Case?
    if type(row) ~= "string" or #row > Codec.MAX_BYTES - 2 or #row == 0 then return nil end
    local body, check = string.match(row, "^(.*)|(%d+)$")
    if body == nil or check ~= checksum(body) then return nil end
    local fields = string.split(body, "|")
    local format, revision = fields[1], tonumber(fields[2])
    if #fields ~= 12 or (format ~= "C1" and format ~= "C2") or revision == nil
        or not Content.integer(revision, 1, model.revision)
        or not Codec.id(fields[3], "c") or not Codec.id(fields[4], "p")
        or (fields[5] ~= "C" and fields[5] ~= "A")
        or (fields[10] ~= "0" and fields[10] ~= "1") or (fields[11] ~= "0" and fields[11] ~= "1") then return nil end
    local filed, due, seed, priors = tonumber(fields[6]), tonumber(fields[7]), tonumber(fields[8]), tonumber(fields[9])
    if filed == nil or due == nil or seed == nil or priors == nil
        or not Content.integer(filed, 0, Codec.MAX_DAY) or not Content.integer(due, filed + 1, Codec.MAX_DAY)
        or due - filed > 365 -- historic schema-wide bound, not today's delay settings
        or not Content.integer(seed, 1, Codec.MAX_SEED)
        or not Content.integer(priors, 0, Codec.MAX_PRIORS) then return nil end
    local tokens = fields[12]
    local width = if format == "C1" then 4 else 8
    if #tokens == 0 or #tokens % width ~= 0 or #tokens > width * Codec.MAX_CHARGES then return nil end
    local charges: {Charge} = {}
    local last = 0
    local citation = fields[5] == "C"
    for i = 1, #tokens, width do
        local code = tonumber(string.sub(tokens, i, i + 1), 16)
        local score: number?
        local excluded: boolean
        local fine: number? = nil
        if format == "C1" then
            score = tonumber(string.sub(tokens, i + 2, i + 2))
            local flag = string.sub(tokens, i + 3, i + 3)
            if flag ~= "0" and flag ~= "1" then return nil end
            excluded = flag == "1"
        else
            local strength = string.byte(tokens, i + 2) - 65
            if strength < 0 or strength > 17 then return nil end
            score = strength % 9
            excluded = strength >= 9
            local amount = tonumber(string.sub(tokens, i + 3, i + 7), 16)
            if amount ~= NO_FINE then
                if not citation or amount == nil or not Content.integer(amount, 0, Codec.MAX_FINE) then return nil end
                fine = amount
            end
        end
        if code == nil or score == nil or code <= last or not Content.integer(score, 0, 8) then return nil end
        local offense = model.by_code[code]
        if offense == nil or (citation and not offense.citation) or (not citation and not offense.arrest) then return nil end
        table.insert(charges, {code = code, score = score, excluded = excluded, fine = fine})
        last = code
    end
    local c: Case = {id = fields[3], person_id = fields[4], source = if citation then "citation" else "arrest",
        filed_day = filed, court_day = due, seed = seed, priors = priors,
        improper = fields[10] == "1", ready = fields[11] == "1", charges = charges}
    -- Reject alternate numeric spellings, leading zeroes and other noncanonical rows.
    if encodeBody(format, revision, c) ~= body then return nil end
    return c
end

return Codec
