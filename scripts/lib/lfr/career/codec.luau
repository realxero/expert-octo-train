--!strict
-- Fixed-width, independently checksummed profile rows. No world handles.
local Data = require("lfr/career/data")
local Codec = {}
Codec.MAX = 999999999
Codec.ENTRY_WORDS = 16 -- 512 sequence numbers
Codec.CASE_WORDS = 32 -- 1024 court sequence numbers
export type Counts = {[string]: number}
export type Window = {high: number, words: {number}}
export type Profile = {
    xp: number, awards: number, life: Counts, shift: Counts, points: Counts, window: Counts,
    entries: Window, cases: Window, agency: string, kind: string,
}
local POINTS = {"stop", "arrest", "call", "chase", "verdict", "penalty"}
Codec.pointKeys = POINTS
local WINDOW = {"seconds", "stop", "arrest", "call", "chase", "verdict"}
Codec.windowKeys = WINDOW
local schedules: {[string]: {number}} = {
    stop = Data.rewards.stop, arrest = Data.rewards.arrest, call = Data.rewards.call,
    chase = Data.rewards.chase, verdict = Data.rewards.verdict,
}
local legacyMetrics = table.clone(Data.metrics)
table.remove(legacyMetrics) -- R3 appends qualified_shifts

function Codec.integer(v: any, low: number, high: number): boolean
    return type(v) == "number" and v == math.floor(v) and v >= low and v <= high
end

function Codec.counts(keys: {string}): Counts
    local result: Counts = {}
    for _, key in ipairs(keys) do result[key] = 0 end
    return result
end

local function window(words: number): Window
    local result: {number} = {}
    for i = 1, words do result[i] = 0 end
    return {high = 0, words = result}
end

function Codec.profile(): Profile
    return {xp = 0, awards = 0, life = Codec.counts(Data.metrics), shift = Codec.counts(Data.metrics),
        points = Codec.counts(POINTS), window = Codec.counts(WINDOW),
        entries = window(Codec.ENTRY_WORDS), cases = window(Codec.CASE_WORDS),
        agency = "", kind = ""}
end

local function slot(w: Window, id: number): (number, number)
    local pos = (id - 1) % (#w.words * 32)
    return math.floor(pos / 32) + 1, bit32.lshift(1, pos % 32)
end

-- Exact inside the window; older IDs fail closed, even if previously unseen.
-- The host must maintain independent increasing sequences for each profile.
function Codec.seen(w: Window, id: number): string
    if id <= w.high - #w.words * 32 then return "stale" end
    if id > w.high then return "new" end
    local i, mask = slot(w, id)
    return if bit32.band(w.words[i], mask) ~= 0 then "duplicate" else "new"
end

function Codec.mark(w: Window, id: number)
    if id > w.high then
        if id - w.high >= #w.words * 32 then
            for i = 1, #w.words do w.words[i] = 0 end
        else
            for n = w.high + 1, id do
                local i, mask = slot(w, n)
                w.words[i] = bit32.band(w.words[i], bit32.bnot(mask))
            end
        end
        w.high = id
    end
    local i, mask = slot(w, id)
    w.words[i] = bit32.bor(w.words[i], mask)
end

function Codec.agency(v: any): boolean
    return type(v) == "string" and #v <= 32 and string.match(v, "^[a-zA-Z0-9_.%-]+$") ~= nil
end

local function hex(n: number): string
    return string.format("%04x%04x", math.floor(n / 65536), n % 65536)
end

local function encodeCounts(c: Counts, keys: {string}): string
    local parts: {string} = {}
    for _, key in ipairs(keys) do table.insert(parts, hex(c[key])) end
    return table.concat(parts)
end

local function decodeCounts(s: string, keys: {string}): Counts?
    if #s ~= #keys * 8 or string.match(s, "^[0-9a-f]+$") == nil then return nil end
    local result: Counts = {}
    for i, key in ipairs(keys) do
        local value = tonumber(string.sub(s, i * 8 - 7, i * 8), 16)
        if value == nil or value > Codec.MAX then return nil end
        result[key] = value
    end
    return result
end

local function encodeWindow(w: Window): string
    local parts = {hex(w.high)}
    for _, word in ipairs(w.words) do table.insert(parts, hex(word)) end
    return table.concat(parts)
end

local function decodeWindow(s: string, size: number): Window?
    if #s ~= (size + 1) * 8 or string.match(s, "^[0-9a-f]+$") == nil then return nil end
    local high = tonumber(string.sub(s, 1, 8), 16)
    if high == nil or high > Codec.MAX then return nil end
    local w = window(size)
    w.high = high
    for i = 1, size do
        local word = tonumber(string.sub(s, i * 8 + 1, i * 8 + 8), 16)
        if word == nil then return nil end
        w.words[i] = word
    end
    if high > 0 and Codec.seen(w, high) ~= "duplicate" then return nil end
    if high < size * 32 then
        -- Before the ring has wrapped, only its first high bits can be set.
        -- Validate entire words rather than walking up to 1024 individual bits.
        local full, partial = math.floor(high / 32), high % 32
        for i = full + 1, size do
            local allowed = if i == full + 1 then 2 ^ partial - 1 else 0
            if bit32.band(w.words[i], bit32.bnot(allowed)) ~= 0 then return nil end
        end
    end
    return w
end

local function checksum(body: string): string
    local h = 0
    for i = 1, #body do h = (h * 31 + string.byte(body, i)) % 1000000007 end
    return tostring(h)
end

function Codec.checked(body: string): string
    return body .. "|" .. checksum(body)
end

local function fields(row: any): ({string}?, string?)
    if type(row) ~= "string" or #row > 1450 then return nil, nil end
    local body, check = string.match(row, "^(.*)|(%d+)$")
    if body == nil or check ~= checksum(body) then return nil, nil end
    return string.split(body, "|"), body
end

local function name(v: string): boolean
    return v == "career" or v == "sandbox"
end

function Codec.selection(profile: string): string
    return Codec.checked("S2|" .. profile)
end

function Codec.readSelection(row: any): string?
    local f = fields(row)
    if f and #f == 2 and (f[1] == "S2" or f[1] == "S1") and name(f[2]) then return f[2] end
    return nil
end

local function body(format: string, profile: string, p: Profile): string
    local metrics = if format == "R3" then Data.metrics else legacyMetrics
    local parts = {format, profile, hex(p.xp), hex(p.awards), encodeCounts(p.life, metrics),
        encodeWindow(p.entries), encodeWindow(p.cases)}
    if format ~= "R1" then
        table.insert(parts, p.agency)
        table.insert(parts, p.kind)
        table.insert(parts, encodeCounts(p.shift, metrics))
        table.insert(parts, encodeCounts(p.points, POINTS))
        if format == "R3" then table.insert(parts, encodeCounts(p.window, WINDOW)) end
    end
    return table.concat(parts, "|")
end

function Codec.encode(profile: string, p: Profile): string
    return Codec.checked(body("R3", profile, p))
end

function Codec.decode(row: any): (string?, Profile?)
    local f, originalBody = fields(row)
    if f == nil or not ((f[1] == "R3" and #f == 12) or (f[1] == "R2" and #f == 11)
        or (f[1] == "R1" and #f == 7)) or not name(f[2]) then
        return nil, nil
    end
    local xp, awards = tonumber(f[3], 16), tonumber(f[4], 16)
    if xp == nil or awards == nil or not Codec.integer(xp, 0, Codec.MAX)
        or not Codec.integer(awards, 0, 2 ^ #Data.commendations - 1) or (f[2] == "sandbox" and xp ~= 0) then
        return nil, nil
    end
    local metrics = if f[1] == "R3" then Data.metrics else legacyMetrics
    local life = decodeCounts(f[5], metrics)
    local entries, cases = decodeWindow(f[6], Codec.ENTRY_WORDS), decodeWindow(f[7], Codec.CASE_WORDS)
    if life == nil or entries == nil or cases == nil or cases.high > Codec.MAX - 1 then return nil, nil end
    local p = Codec.profile()
    p.xp, p.awards, p.life, p.entries, p.cases = xp, awards, life, entries, cases
    -- Older rows never stored individual shift lengths. Keep past awards
    -- and raw totals without counting unverified shifts toward another award.
    if f[1] ~= "R3" then life.qualified_shifts = 0 end
    if life.qualified_shifts > life.shifts then return nil, nil end
    if f[1] ~= "R1" then
        local agency, kind = f[8], f[9]
        if not ((agency == "" and kind == "") or (Codec.agency(agency) and (kind == "police" or kind == "sheriff"))) then
            return nil, nil
        end
        local shift, points = decodeCounts(f[10], metrics), decodeCounts(f[11], POINTS)
        if shift == nil or points == nil or shift.shifts ~= 0 then return nil, nil end
        if f[1] == "R2" then shift.qualified_shifts = 0 end
        if shift.qualified_shifts ~= 0 then return nil, nil end
        if agency == "" then
            -- Only verdicts may be queued outside a shift.
            for _, key in ipairs(Data.metrics) do
                if key ~= "verdicts" and key ~= "verdict_charges" and key ~= "paid" and key ~= "guilty_plea"
                    and key ~= "plea_deal" and key ~= "guilty" and key ~= "dismissed" and key ~= "not_guilty"
                    and key ~= "upheld_cases" and key ~= "upheld_charges" and shift[key] ~= 0 then return nil, nil end
            end
            for _, key in ipairs(POINTS) do
                if key ~= "verdict" and key ~= "penalty" and points[key] ~= 0 then return nil, nil end
            end
        end
        if points.penalty > Data.rewards.penalty_cap then return nil, nil end
        for key, schedule in pairs(schedules) do
            local cap = 0
            for _, v in ipairs(schedule) do cap += v end
            if points[key] > cap then return nil, nil end
        end
        p.agency, p.kind, p.shift, p.points = agency, kind, shift, points
    end
    if f[1] == "R3" then
        local counters = decodeCounts(f[12], WINDOW)
        if counters == nil or counters.seconds >= Data.reward_window_seconds then return nil, nil end
        for key, schedule in pairs(schedules) do
            if counters[key] > #schedule then return nil, nil end
        end
        p.window = counters
    end
    -- Verify the original representation before migrating an unfinished shift.
    if body(f[1], f[2], p) ~= originalBody then return nil, nil end
    if f[1] == "R2" then
        local c = p.shift
        -- R2 counted payments as supported. Only unfinished credit can change.
        c.upheld_charges = math.min(Codec.MAX, c.guilty + c.guilty_plea + c.plea_deal)
        c.upheld_cases = math.min(c.upheld_cases, c.upheld_charges)
        if c.upheld_cases == 0 then p.points.verdict = 0 end
    end
    return f[2], p
end

return Codec
