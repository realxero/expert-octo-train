--!strict
-- Validation and immutable-by-ownership copies of injected fictional game rules.
local Content = {}

export type Range = { min: number, max: number }
export type Ranges = { fine: Range, points: Range, suspension_days: Range, probation_days: Range, jail_days: Range }
export type Line = { id: string, situation: string, text_en: string }
export type Offense = { id: string, code: number, severity: string, rank: number, road: boolean, parking: boolean,
    suspend_infraction: boolean, serious_driving: boolean, citation: boolean, arrest: boolean, lesser: string?,
    weights: {[string]: number}, advice: string }
export type Model = {
    revision: number, delay: Range, chances: {number}, weights: {[string]: number},
    paid: number, plea: number, deal: number, miss: number, warrant: number, repeat_fraction: number,
    repeat_source_fraction: number, strong_score: number, suspension: {[string]: number},
    sentences: {[string]: Ranges}, by_id: {[string]: Offense}, by_code: {[number]: Offense},
    lines: {[string]: {Line}},
}
local ranks: {[string]: number} = { infraction = 1, misdemeanor = 2, felony = 3 }
local sources = {"observation", "record", "measurement", "witness", "photo", "admission", "roadside", "breath",
    "pat_down", "search_person", "search_vehicle", "plain_view"}
local groups = {"filed", "court_date", "paid", "guilty_plea", "plea_deal", "guilty", "not_guilty", "dismissed",
    "note_excluded", "note_improper", "note_weak", "note_strong", "warrant", "guilty_absent",
    "note_won_strong", "note_won_thin", "note_lost_thin", "note_lost_strong",
    "advice_speed", "advice_dui", "advice_documents", "advice_traffic", "advice_property", "advice_witness", "advice_item", "advice_general"}
local suspensionGroups = {"repeat_infraction", "first_misdemeanor", "first_serious_driving", "repeat_misdemeanor", "felony"}
local adviceGroups: {[string]: boolean} = {}
for _, group in ipairs(groups) do
    if string.sub(group, 1, 7) == "advice_" then adviceGroups[group] = true end
end

function Content.integer(v: any, lo: number, hi: number): boolean
    return type(v) == "number" and v >= lo and v <= hi and v % 1 == 0
end

function Content.array(v: any, limit: number): number?
    if type(v) ~= "table" then return nil end
    local n, highest = 0, 0
    for k in pairs(v) do
        if not Content.integer(k, 1, limit) then return nil end
        n += 1
        if n > limit then return nil end
        highest = math.max(highest, k)
    end
    return if n == highest then n else nil
end

local function array(v: any, limit: number, name: string): {any}
    local n = Content.array(v, limit)
    assert(n ~= nil and n > 0, name .. ": invalid array")
    return v
end

local function probability(v: any): boolean
    return type(v) == "number" and v >= 0 and v <= 1
end

local function range(v: any, min: number, max: number): Range
    assert(type(v) == "table" and Content.integer(v.min, min, max) and Content.integer(v.max, v.min, max), "invalid range")
    return {min = v.min, max = v.max}
end

local function ranges(v: any): Ranges
    assert(type(v) == "table", "missing sentence ranges")
    return {fine = range(v.fine, 0, 1000000), points = range(v.points, 0, 100),
        suspension_days = range(v.suspension_days, 0, 3650), probation_days = range(v.probation_days, 0, 3650),
        jail_days = range(v.jail_days, 0, 3650)}
end

local function enforcement(row: any): (boolean, boolean)
    -- Accept either content/offenses.json rows or the existing generated data/offenses rows.
    if row.enforcement ~= nil then
        local citation, arrest = false, false
        local seen: {[string]: boolean} = {}
        for _, how in ipairs(array(row.enforcement, 3, "enforcement")) do
            assert((how == "warning" or how == "citation" or how == "arrest") and not seen[how], "invalid enforcement")
            seen[how] = true
            if how == "citation" then citation = true elseif how == "arrest" then arrest = true end
        end
        assert(row.arrest_allowed == arrest, "inconsistent arrest flag")
        return citation, arrest
    end
    assert(type(row.citation) == "boolean" and type(row.arrest) == "boolean", "missing enforcement flags")
    return row.citation, row.arrest
end

local function build(data: any, offenseRows: any): Model
    assert(type(data) == "table" and data.schema_version == 1 and Content.integer(data.rules_version, 1, 999), "invalid court schema/rules version")
    local chances = array(data.conviction_chance, 9, "conviction chance")
    assert(#chances == 9 and chances[1] == 0, "invalid conviction curve")
    local prev = -1
    local copied: {number} = {}
    for _, p in ipairs(chances) do
        assert(probability(p) and p > prev, "conviction chance must strictly increase")
        table.insert(copied, p)
        prev = p
    end
    assert(copied[2] < 0.5 and copied[9] > 0.5, "weak/strong conviction balance")
    assert(type(data.disposition) == "table", "missing disposition weights")
    local d = data.disposition
    assert(probability(d.paid) and probability(d.guilty_plea) and probability(d.plea_deal)
        and d.paid > 0 and d.guilty_plea > 0 and d.plea_deal > 0
        and d.paid + d.guilty_plea < 1 and d.guilty_plea + d.plea_deal < 1, "invalid disposition weights")
    assert(probability(data.miss_chance) and probability(data.warrant_chance)
        and probability(data.repeat_fraction) and data.repeat_fraction > 0
        and probability(data.repeat_source_fraction) and data.repeat_source_fraction > 0 and data.repeat_source_fraction < 1
        and Content.integer(data.strong_score, 1, 8), "invalid court probability")
    local model: Model = {
        revision = data.rules_version, delay = range(data.court_delay_days, 1, 365), chances = copied, weights = {},
        paid = d.paid, plea = d.guilty_plea, deal = d.plea_deal, miss = data.miss_chance,
        warrant = data.warrant_chance, repeat_fraction = data.repeat_fraction,
        repeat_source_fraction = data.repeat_source_fraction, strong_score = data.strong_score, suspension = {},
        sentences = {}, by_id = {}, by_code = {}, lines = {},
    }
    assert(type(data.evidence_weights) == "table", "missing evidence weights")
    for _, source in ipairs(sources) do
        local weight = data.evidence_weights[source]
        assert(Content.integer(weight, 1, 8), "invalid weight: " .. source)
        model.weights[source] = weight
    end
    assert(model.weights.roadside >= model.weights.breath, "aggregate DUI finding must not lose strength")
    local n = 0
    for key in pairs(data.evidence_weights) do
        n += 1
        assert(n <= #sources and model.weights[key] ~= nil, "unknown evidence source")
    end
    assert(type(data.suspension_chance) == "table", "missing suspension chances")
    for _, key in ipairs(suspensionGroups) do
        assert(probability(data.suspension_chance[key]), "invalid suspension chance: " .. key)
        model.suspension[key] = data.suspension_chance[key]
    end
    assert(type(data.sentences) == "table", "missing sentences")
    for kind in pairs(ranks) do model.sentences[kind] = ranges(data.sentences[kind]) end
    local minor = model.sentences.infraction
    assert(minor.jail_days.max == 0 and minor.probation_days.max == 0, "infractions cannot have custody/probation")

    local catalog: {[string]: any} = {}
    assert(type(offenseRows) == "table", "missing offenses")
    local rows = if offenseRows.offenses ~= nil then offenseRows.offenses else offenseRows
    for _, row in ipairs(array(rows, 128, "offenses")) do
        assert(type(row) == "table" and type(row.id) == "string" and #row.id <= 80
            and string.match(row.id, "^lfr%.offense%.[a-z0-9_]+$") ~= nil and catalog[row.id] == nil
            and type(row.severity) == "string" and ranks[row.severity] ~= nil and type(row.category) == "string", "invalid offense catalog")
        catalog[row.id] = row
    end
    local codes = array(data.offenses, 128, "offense codes")
    for _, row in ipairs(codes) do
        assert(type(row) == "table" and type(row.id) == "string" and catalog[row.id] ~= nil
            and Content.integer(row.code, 1, 255) and model.by_code[row.code] == nil and model.by_id[row.id] == nil
            and (row.lesser == nil or type(row.lesser) == "string"), "invalid or duplicate offense code")
        local o = catalog[row.id]
        local citation, arrest = enforcement(o)
        assert(citation or arrest, "offense cannot be filed")
        assert(not arrest or o.severity ~= "infraction", "infraction cannot authorize arrest")
        local weights = table.clone(model.weights)
        if row.weights ~= nil then
            assert(type(row.weights) == "table", "invalid offense weights")
            local count = 0
            for key, value in pairs(row.weights) do
                count += 1
                assert(count <= #sources and weights[key] ~= nil and Content.integer(value, 1, 8), "invalid offense weight")
                weights[key] = value
            end
        end
        assert(weights.roadside >= weights.breath, "aggregate DUI finding must not lose strength")
        assert(type(row.advice) == "string" and adviceGroups["advice_" .. row.advice], "invalid offense advice")
        local parking = row.id == "lfr.offense.illegal_parking"
        local entry: Offense = {id = row.id, code = row.code, severity = o.severity, rank = ranks[o.severity],
            road = not parking and (o.category == "moving" or o.category == "impaired" or o.category == "documents"),
            parking = parking, suspend_infraction = not parking and (o.category == "moving" or o.category == "impaired"),
            serious_driving = row.id == "lfr.offense.dui" or row.id == "lfr.offense.reckless_driving" or row.id == "lfr.offense.street_racing",
            citation = citation, arrest = arrest, lesser = row.lesser, weights = weights, advice = "advice_" .. row.advice}
        model.by_id[entry.id], model.by_code[entry.code] = entry, entry
    end
    for id in pairs(catalog) do assert(model.by_id[id] ~= nil, "missing permanent code: " .. id) end
    for _, o in pairs(model.by_id) do
        local lesser = o.lesser
        if lesser ~= nil then
            local target = model.by_id[lesser]
            assert(target ~= nil and ranks[target.severity] < ranks[o.severity]
                and catalog[target.id].category == catalog[o.id].category, "invalid lesser offense: " .. o.id)
        end
    end
    for _, group in ipairs(groups) do model.lines[group] = {} end
    local seen: {[string]: boolean} = {}
    for _, line in ipairs(array(data.lines, 128, "lines")) do
        assert(type(line) == "table" and type(line.situation) == "string" and model.lines[line.situation] ~= nil, "invalid line group")
        local prefix = "lfr.court." .. line.situation .. "."
        assert(type(line.id) == "string" and #line.id <= 80 and string.sub(line.id, 1, #prefix) == prefix
            and string.match(string.sub(line.id, #prefix + 1), "^[1-9][0-9]*$") ~= nil and not seen[line.id], "invalid or duplicate line ID")
        local t = line.text_en
        assert(type(t) == "string" and #t <= 160 and string.match(t, "^[A-Z].*[%.!?]$") ~= nil
            and string.find(t, "[%c{}]") == nil, "line must be a complete sentence without placeholders")
        seen[line.id] = true
        table.insert(model.lines[line.situation], {id = line.id, situation = line.situation, text_en = t})
    end
    for _, group in ipairs(groups) do assert(#model.lines[group] >= 4, "missing line variants: " .. group) end
    -- Bound the combined feedback text without constructing every possible pair.
    local longestAdvice, longestNote = 0, 0
    for group, lines in pairs(model.lines) do
        for _, line in ipairs(lines) do
            if adviceGroups[group] then longestAdvice = math.max(longestAdvice, #line.text_en)
            elseif group == "note_excluded" or string.sub(group, 1, 9) == "note_won_" or string.sub(group, 1, 10) == "note_lost_" then
                longestNote = math.max(longestNote, #line.text_en)
            end
        end
    end
    assert(longestAdvice + longestNote + 1 <= 160, "combined feedback too long")
    return model
end

function Content.load(data: any, offenses: any): (Model?, string?)
    local ok, result = pcall(build, data, offenses)
    if not ok then return nil, tostring(result) end
    return result, nil
end

function Content.line(model: Model, group: string, variant: number): Line
    local rows = model.lines[group]
    return table.clone(rows[variant % #rows + 1])
end

-- The two permanent line IDs form a stable ID for the combined spoken note.
function Content.note(model: Model, group: string, advice: string, variant: number): Line
    local line = Content.line(model, group, variant)
    local tip = Content.line(model, advice, math.floor(variant / 4))
    line.id ..= "." .. string.sub(tip.id, #"lfr.court." + 1)
    line.text_en ..= " " .. tip.text_en
    return line
end

return Content
