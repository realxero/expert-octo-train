--!strict
-- Bounded validation, copied data; the engine never trusts mutable pack rows.
local Content = {}

export type Rates = { flee: number, resist: number }
export type Factor = { fact: string, flee: number, resist: number }
export type Moment = { id: string, flee: number, resist: number, sign: string }
export type Choice = { id: string, calm: number, delay: number, trigger: boolean }
export type Band = { id: string, weight: number, vehicle_min: number, vehicle_max: number, foot_min: number, foot_max: number }
export type Line = { id: string, speaker: string, situation: string, text_en: string }
export type Sign = { id: string, text_en: string }
export type Model = {
    rates: { [string]: Rates }, factors: { Factor }, cap: number, moments: { Moment },
    signs: { [string]: Sign }, warning_intent: number, warning_innocent: number,
    choices: { Choice }, bands: { Band }, behavior: { [string]: number }, limits: { [string]: number },
    max_chase: number, vehicle_offense: string, obstruction_offense: string,
    lines: { [string]: { Line } }, line_keys: { string },
}

local function num(v: any, lo: number, hi: number, field: string): number
    assert(type(v) == "number" and v >= lo and v <= hi, field .. ": invalid number")
    return v :: number
end
local function str(v: any, max: number, field: string): string
    assert(type(v) == "string" and #v > 0 and #v <= max and not string.find(v, "%c")
        and string.find(v, "%S") ~= nil, field .. ": invalid text")
    return v :: string
end
local function bool(v: any, field: string): boolean
    assert(type(v) == "boolean", field .. ": expected boolean")
    return v :: boolean
end
local function rows(v: any, max: number, field: string): { any }
    assert(type(v) == "table" and #v > 0 and #v <= max, field .. ": invalid array size")
    local count = 0
    for k in pairs(v) do
        count += 1
        assert(count <= max and type(k) == "number" and k % 1 == 0 and k >= 1 and k <= #v, field .. ": invalid array")
    end
    assert(count == #v, field .. ": sparse array")
    return v
end
local function row(v: any, field: string)
    assert(type(v) == "table", field .. ": missing table")
end
local function id(v: any, prefix: string): string
    local s = str(v, 96, prefix)
    assert(string.sub(s, 1, #prefix) == prefix and string.match(string.sub(s, #prefix + 1), "^[a-z0-9_][a-z0-9_.]*$")
        and not string.find(s, "..", 1, true) and string.sub(s, -1) ~= ".", prefix .. ": invalid ID")
    return s
end
local function catalog(v: any, max: number, prefix: string): { [string]: boolean }
    local result: { [string]: boolean } = {}
    for _, r in ipairs(rows(v, max, prefix)) do
        row(r, prefix)
        local k = id(r.id, prefix)
        assert(not result[k], prefix .. ": duplicate ID")
        result[k] = true
    end
    return result
end
local function unit(v: number, field: string)
    assert(math.abs(v - 1) < 0.000001, field .. ": weights must sum to one")
end

local MOMENTS = {"lights", "approach", "step_out", "cuffing", "transport"}
local FACTS: { [string]: boolean } = {active_warrant=true, suspended_license=true, impaired=true, illegal_item=true}
local CHOICES: { [string]: boolean } = {ask_again=true, talk_down=true, warn=true, wait=true, call_backup=true}
local SITUATIONS: { [string]: boolean } = {start=true, direction=true, giving_up=true, bailing_out=true, lost=true, caught=true, called_off=true}
local SPEAKERS: { [string]: boolean } = {officer=true, driver=true, radio=true}
local LIMITS = {"pending", "resisting", "vehicle_fleeing", "vehicle_slowing", "vehicle_stopped", "vehicle_bailing",
    "foot_running", "foot_tiring", "foot_hiding", "foot_giving_up"}
local PLACEHOLDERS: { [string]: boolean } = {street=true, direction=true, vehicle=true}

local function build(data: any, offenses: any, personalities: any): Model
    row(data, "pursuits")
    assert(data.schema_version == 1, "pursuits: unsupported schema")
    local offenseIds = catalog(offenses, 128, "lfr.offense.")
    local personalityIds = catalog(personalities, 32, "lfr.personality.")
    row(data.offense_ids, "offense_ids")
    assert(data.offense_ids.vehicle_flight == "lfr.offense.fleeing" and offenseIds[data.offense_ids.vehicle_flight]
        and data.offense_ids.obstruction == "lfr.offense.resist_nonviolent" and offenseIds[data.offense_ids.obstruction], "offense_ids: missing catalog ID")
    local model: Model = {
        rates={}, factors={}, cap=num(data.combined_chance_cap, 0.001, 0.6, "combined_chance_cap"), moments={},
        signs={}, warning_intent=num(data.warning_chance_intent, 0, 1, "warning_chance_intent"),
        warning_innocent=num(data.warning_chance_innocent, 0, 1, "warning_chance_innocent"),
        choices={}, bands={}, behavior={}, limits={}, max_chase=num(data.max_chase_seconds, 1, 900, "max_chase_seconds"),
        vehicle_offense="lfr.offense.fleeing", obstruction_offense="lfr.offense.resist_nonviolent", lines={}, line_keys={},
    }
    for _, r in ipairs(rows(data.personalities, 32, "personalities")) do
        row(r, "personality")
        local key = id(r.personality_id, "lfr.personality.")
        assert(personalityIds[key] and model.rates[key] == nil, "personalities: unknown/duplicate ID")
        model.rates[key] = {flee=num(r.flee_chance, 0, 1, key), resist=num(r.resist_chance, 0, 1, key)}
    end
    for key in pairs(personalityIds) do assert(model.rates[key] ~= nil, "personalities: missing " .. key) end
    local seen: { [string]: boolean } = {}
    for _, r in ipairs(rows(data.risk_factors, 4, "risk_factors")) do
        row(r, "risk factor")
        local key = str(r.fact, 32, "risk factor")
        assert(FACTS[key] and not seen[key], "risk_factors: unknown/duplicate")
        seen[key] = true
        table.insert(model.factors, {fact=key, flee=num(r.flee_multiplier, 1, 20, key), resist=num(r.resist_multiplier, 1, 20, key)})
    end
    for key in pairs(FACTS) do assert(seen[key], "risk_factors: missing " .. key) end
    for _, r in ipairs(rows(data.signs, 16, "signs")) do
        row(r, "sign")
        local key = id(r.id, "lfr.pursuit.sign.")
        assert(not model.signs[key], "signs: duplicate ID")
        model.signs[key] = {id=key, text_en=str(r.text_en, 160, key)}
    end
    local fw, rw = 0, 0
    for i, r in ipairs(rows(data.moments, 5, "moments")) do
        row(r, "moment")
        assert(r.id == MOMENTS[i], "moments: wrong ID/order")
        local f, res = num(r.flee_weight, 0, 1, "flee_weight"), num(r.resist_weight, 0, 1, "resist_weight")
        assert(i >= 3 or res == 0, "moments: resistance before step_out")
        local sign = id(r.sign, "lfr.pursuit.sign.")
        assert(model.signs[sign] ~= nil, "moments: missing sign")
        table.insert(model.moments, {id=MOMENTS[i], flee=f, resist=res, sign=sign})
        fw += f; rw += res
    end
    assert(#model.moments == 5, "moments: require five")
    unit(fw, "flee_weight"); unit(rw, "resist_weight")
    seen = {}
    for _, r in ipairs(rows(data.choices, 5, "choices")) do
        row(r, "choice")
        local key = str(r.id, 32, "choice")
        assert(CHOICES[key] and not seen[key], "choices: unknown/duplicate")
        seen[key] = true
        table.insert(model.choices, {id=key, calm=num(r.calm_chance, 0, 1, key), delay=num(r.delay_seconds, 0, 10, key),
            trigger=bool(r.trigger_on_failure, key)})
    end
    assert(#model.choices == 5, "choices: missing choice")
    local total = 0
    seen = {}
    for _, r in ipairs(rows(data.duration_bands, 4, "duration_bands")) do
        row(r, "duration_band")
        local key = str(r.id, 24, "band")
        assert(not seen[key], "duration_bands: duplicate")
        seen[key] = true
        local v, f = rows(r.vehicle_seconds, 2, key), rows(r.foot_seconds, 2, key)
        assert(#v == 2 and #f == 2, "duration_bands: invalid range")
        local vlo, vhi = num(v[1], 1, 840, key), num(v[2], 1, 840, key)
        local flo, fhi = num(f[1], 1, 90, key), num(f[2], 1, 90, key)
        assert(vlo <= vhi and flo <= fhi, "duration_bands: reversed range")
        local w = num(r.weight, 0.001, 1, key)
        total += w
        table.insert(model.bands, {id=key, weight=w, vehicle_min=vlo, vehicle_max=vhi, foot_min=flo, foot_max=fhi})
    end
    unit(total, "duration_bands")
    row(data.state_limits, "state_limits")
    for _, key in ipairs(LIMITS) do model.limits[key] = num(data.state_limits[key], 0.1, 1800, key) end
    row(data.behavior, "behavior")
    for _, key in ipairs({"risk_chance", "bail_chance", "hide_chance", "bail_damage"}) do
        model.behavior[key] = num(data.behavior[key], 0, 1, key)
    end
    for _, key in ipairs({"initial_delay_min", "initial_delay_max", "resistance_compliance_seconds", "lost_visibility_seconds", "stationary_seconds", "early_flight_seconds", "invalid_frame_grace_seconds"}) do
        model.behavior[key] = num(data.behavior[key], 0.1, 180, key)
    end
    for _, key in ipairs({"stop_speed", "lost_distance", "risk_relative_speed", "risk_distance"}) do
        model.behavior[key] = num(data.behavior[key], 0.1, 1000, key)
    end
    assert(model.behavior.initial_delay_min <= model.behavior.initial_delay_max
        and model.behavior.initial_delay_max <= model.limits.pending, "behavior: invalid delay")
    assert(model.behavior.resistance_compliance_seconds <= model.limits.resisting, "behavior: resistance duration exceeds limit")
    for _, band in ipairs(model.bands) do
        assert(band.vehicle_max <= model.max_chase and band.vehicle_max <= model.limits.vehicle_fleeing and band.foot_max <= model.limits.foot_running,
            "duration_bands: exceeds state limit")
    end
    seen = {}
    for _, r in ipairs(rows(data.lines, 96, "lines")) do
        row(r, "line")
        local key = id(r.id, "lfr.pursuit.line.")
        local speaker, situation = str(r.speaker, 16, key), str(r.situation, 24, key)
        local body = str(r.text_en, 160, key)
        assert(not seen[key] and SPEAKERS[speaker] and SITUATIONS[situation], "lines: duplicate/invalid group")
        seen[key] = true
        local checked = string.gsub(body, "{([^{}]+)}", function(token: string): string
            assert(speaker == "radio" and PLACEHOLDERS[token] ~= nil, "lines: unknown placeholder")
            return ""
        end)
        assert(not string.find(checked, "[{}]"), "lines: invalid placeholders")
        local group = speaker .. ":" .. situation
        local list = model.lines[group]
        if list == nil then list = {}; model.lines[group] = list; table.insert(model.line_keys, group) end
        assert(#list < 6, "lines: too many variants")
        table.insert(list, {id=key, speaker=speaker, situation=situation, text_en=body})
    end
    for speaker in pairs(SPEAKERS) do
        for situation in pairs(SITUATIONS) do
            local list = model.lines[speaker .. ":" .. situation]
            assert(list ~= nil and #list >= 3, "lines: missing variants for " .. speaker .. ":" .. situation)
            if speaker == "radio" then
                local complete = 0
                for _, variant in ipairs(list) do
                    if not string.find(variant.text_en, "[{}]") then complete += 1 end
                end
                assert(complete >= 2, "lines: need two complete radio variants for " .. situation)
            end
        end
    end
    table.sort(model.line_keys)
    -- Calibration is a test population, not a source of hidden facts for actual stops.
    seen = {}; total = 0
    for _, r in ipairs(rows(data.calibration, 8, "calibration")) do
        row(r, "calibration")
        local key = str(r.id, 32, "calibration ID")
        assert(not seen[key], "calibration: duplicate ID")
        seen[key] = true
        total += num(r.weight, 0.001, 1, key)
        assert(type(r.facts) == "table" and #r.facts <= 4, "calibration: invalid facts")
        local count = 0
        local factsSeen: { [string]: boolean } = {}
        for k, fact in pairs(r.facts) do
            count += 1
            assert(count <= 4 and type(k) == "number" and k % 1 == 0 and k >= 1 and k <= #r.facts
                and type(fact) == "string" and FACTS[fact] and not factsSeen[fact], "calibration: bad fact")
            factsSeen[fact] = true
        end
        assert(count == #r.facts, "calibration: sparse facts")
    end
    unit(total, "calibration")
    return model
end

function Content.load(data: any, offenses: any, personalities: any): (Model?, string?)
    local ok, result = pcall(build, data, offenses, personalities)
    if not ok then return nil, tostring(result) end
    return result, nil
end

return Content
