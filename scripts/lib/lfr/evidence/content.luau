--!strict
-- Validate injected content once, then copy only the fields used by the simulation.
local Content = {}

export type Item = {
    id: string, label: string, category: string, location: string, chance: number,
    plain_view_chance: number, friskable: boolean, opened_alcohol: boolean, check: string, verification: string, offense_id: string?,
}
export type Profile = {
    id: string, weight: number, clean: boolean, bac_milli_min: number, bac_milli_max: number,
    drug_impairment_chance: number, required_item: string?,
}
export type Personality = { personality_id: string, innocent_clue_bonus: number, consent_refusal: number, test_refusal: number }
export type Clue = { id: string, label: string, condition: string, true_chance: number, false_chance: number, personality_sensitive: boolean, personality_bonus_scale: number }
export type RoadTest = { id: string, impaired_fail_chance: number, sober_fail_chance: number }
export type Line = { id: string, speaker: string, situation: string, text_en: string }
export type Model = {
    profiles: { Profile }, items: { Item }, by_item: { [string]: Item },
    personalities: { [string]: Personality }, clues: { Clue }, roadside_tests: { RoadTest },
    lines: { [string]: { Line } }, dui_offense_id: string, clean_weight: number,
    dui_min_roadside_tests: number, dui_min_observed_clues: number,
}

local function validText(v: any, max: number): boolean
    return type(v) == "string" and #v > 0 and #v <= max and string.find(v, "%S") ~= nil
        and string.find(v, "%c") == nil
end

local function id(v: any, prefix: string): boolean
    return validText(v, 96) and string.sub(v, 1, #prefix) == prefix
        and string.match(string.sub(v, #prefix + 1), "^[a-z0-9_]+[a-z0-9_.]*$") ~= nil
        and string.find(v, "..", 1, true) == nil and string.sub(v, -1) ~= "."
end

local function probability(v: any): boolean
    return type(v) == "number" and v >= 0 and v <= 1
end

local function milli(v: any): boolean
    return type(v) == "number" and v >= 0 and v <= 300 and v % 1 == 0
end

-- Reject maps, sparse arrays, and oversized collections before any expensive work.
local function rows(v: any, max: number, name: string): { any }
    assert(type(v) == "table" and #v > 0 and #v <= max, name .. ": invalid array size")
    local count = 0
    for k, row in pairs(v) do
        count = count + 1
        assert(count <= max and type(k) == "number" and k % 1 == 0 and k >= 1 and k <= #v
            and type(row) == "table", name .. ": invalid row")
    end
    assert(count == #v, name .. ": sparse array")
    return v
end

local function catalog(v: any, max: number, prefix: string): { [string]: boolean }
    local ids: { [string]: boolean } = {}
    for _, row in ipairs(rows(v, max, prefix)) do
        assert(id(row.id, prefix) and not ids[row.id], prefix .. ": invalid/duplicate ID")
        ids[row.id] = true
    end
    return ids
end

local function lineGroups(): { [string]: string }
    return {
        consent_person = "officer", consent_vehicle = "officer", consent_agree = "driver", consent_refuse = "driver",
        eye = "officer", walk_turn = "officer", one_leg = "officer", breath = "officer",
        eye_driver = "driver", walk_turn_driver = "driver", one_leg_driver = "driver", breath_driver = "driver",
        test_agree = "driver", test_refuse = "driver", found = "officer", nothing = "officer",
        found_driver = "driver", nothing_driver = "driver",
    }
end

local function build(data: any, offenseRows: any, personalityRows: any): Model
    assert(type(data) == "table" and data.schema_version == 1, "evidence: unsupported schema_version")
    local offenses = catalog(offenseRows, 128, "lfr.offense.")
    local personalities = catalog(personalityRows, 32, "lfr.personality.")
    assert(data.dui_offense_id == "lfr.offense.dui" and offenses[data.dui_offense_id], "evidence: missing DUI offense")
    assert(type(data.dui_min_roadside_tests) == "number" and data.dui_min_roadside_tests % 1 == 0
        and data.dui_min_roadside_tests >= 1 and data.dui_min_roadside_tests <= 3, "evidence: invalid roadside threshold")
    assert(type(data.dui_min_observed_clues) == "number" and data.dui_min_observed_clues % 1 == 0
        and data.dui_min_observed_clues >= 1 and data.dui_min_observed_clues <= 12, "evidence: invalid clue threshold")
    local result: Model = {
        profiles = {}, items = {}, by_item = {}, personalities = {}, clues = {}, roadside_tests = {},
        lines = {}, dui_offense_id = data.dui_offense_id, clean_weight = 0,
        dui_min_roadside_tests = data.dui_min_roadside_tests, dui_min_observed_clues = data.dui_min_observed_clues,
    }
    local categories: { [string]: boolean } = { legal = true, open_alcohol = true, drugs = true, stolen_goods = true, weapon = true }
    local checks: { [string]: boolean } = { none = true, container = true, substance = true, ownership = true, carry = true }
    local offenseChecks: { [string]: string } = {
        open_alcohol = "lfr.offense.open_container", drugs = "lfr.offense.drug_possession", weapon = "lfr.offense.unlawful_concealed_firearm",
    }
    local categoryCheck: { [string]: string } = { open_alcohol = "container", drugs = "substance", weapon = "carry", stolen_goods = "ownership" }
    for _, r in ipairs(rows(data.items, 24, "items")) do
        assert(id(r.id, "lfr.evidence.item.") and not result.by_item[r.id], "items: invalid/duplicate ID")
        assert(validText(r.label, 80) and categories[r.category] and checks[r.check]
            and (r.location == "person" or r.location == "vehicle"), r.id .. ": invalid item description")
        assert(probability(r.chance) and probability(r.plain_view_chance) and type(r.friskable) == "boolean"
            and (not r.friskable or r.location == "person"), r.id .. ": invalid item chance/scope")
        assert((r.check == "none" and r.verification == "") or (r.check ~= "none" and validText(r.verification, 160)),
            r.id .. ": invalid verification")
        assert(r.category == "legal" or r.check == categoryCheck[r.category], r.id .. ": invalid check for category")
        if r.offense_id ~= nil then
            assert(type(r.offense_id) == "string" and offenses[r.offense_id] and r.offense_id == offenseChecks[r.category]
                and r.chance == 0 and r.check ~= "none", r.id .. ": invalid offense link")
        end
        assert(r.category == "legal" or r.category == "weapon" or (r.chance == 0
            and (r.category == "stolen_goods" or r.offense_id ~= nil)), r.id .. ": invalid illegal item")
        assert(type(r.opened_alcohol) == "boolean" and r.opened_alcohol == (r.category == "open_alcohol")
            and (not r.opened_alcohol or r.location == "vehicle"), r.id .. ": invalid opened alcohol appearance")
        local item: Item = {
            id = r.id, label = r.label, category = r.category, location = r.location, chance = r.chance,
            plain_view_chance = r.plain_view_chance, friskable = r.friskable, opened_alcohol = r.opened_alcohol, check = r.check,
            verification = r.verification, offense_id = r.offense_id,
        }
        result.by_item[item.id] = item
        table.insert(result.items, item)
    end
    local total = 0
    local seen: { [string]: boolean } = {}
    local required: { [string]: boolean } = {}
    for _, r in ipairs(rows(data.profiles, 12, "profiles")) do
        assert(id(r.id, "lfr.evidence.profile.") and not seen[r.id], "profiles: invalid/duplicate ID")
        seen[r.id] = true
        assert(probability(r.weight) and r.weight > 0 and type(r.clean) == "boolean"
            and milli(r.bac_milli_min) and milli(r.bac_milli_max) and r.bac_milli_min <= r.bac_milli_max
            and probability(r.drug_impairment_chance), r.id .. ": invalid weight/BAC/drug chance")
        if r.required_item ~= nil then
            local item = result.by_item[r.required_item]
            assert(type(r.required_item) == "string" and item, r.id .. ": invalid required item")
            local drugItem = item.category == "drugs"
            assert(item.chance == 0
                and (item.offense_id ~= nil or item.category == "stolen_goods"), r.id .. ": invalid required item")
            assert(r.drug_impairment_chance == 0 or drugItem, r.id .. ": drug impairment requires drug item")
            required[r.required_item] = true
        end
        assert(r.required_item ~= nil or r.drug_impairment_chance == 0, r.id .. ": drug impairment requires item")
        assert((r.clean and r.bac_milli_max < 80 and r.drug_impairment_chance == 0 and r.required_item == nil)
            or (not r.clean and (r.bac_milli_min >= 80 or r.required_item ~= nil)), r.id .. ": inconsistent clean classification")
        if r.clean then result.clean_weight = result.clean_weight + r.weight end
        total = total + r.weight
        table.insert(result.profiles, {
            id = r.id, weight = r.weight, clean = r.clean :: boolean, bac_milli_min = r.bac_milli_min,
            bac_milli_max = r.bac_milli_max, drug_impairment_chance = r.drug_impairment_chance, required_item = r.required_item,
        })
    end
    assert(math.abs(total - 1) < 0.000001 and result.clean_weight > 0.5 and result.clean_weight < 1,
        "profiles: weights must sum to one and most (not all) must be clean")
    for _, item in ipairs(result.items) do
        assert(item.chance > 0 or required[item.id], item.id .. ": unreachable item")
    end
    for _, r in ipairs(rows(data.personalities, 32, "personalities")) do
        assert(type(r.personality_id) == "string" and personalities[r.personality_id]
            and not result.personalities[r.personality_id], "personalities: invalid/duplicate ID")
        assert(probability(r.innocent_clue_bonus) and probability(r.consent_refusal) and probability(r.test_refusal),
            r.personality_id .. ": invalid chance")
        result.personalities[r.personality_id] = {
            personality_id = r.personality_id, innocent_clue_bonus = r.innocent_clue_bonus,
            consent_refusal = r.consent_refusal, test_refusal = r.test_refusal,
        }
    end
    for key in pairs(personalities) do
        assert(result.personalities[key], "personalities: missing " .. key)
    end
    seen = {}
    for _, r in ipairs(rows(data.clues, 12, "clues")) do
        assert(id(r.id, "lfr.evidence.clue.") and not seen[r.id] and validText(r.label, 80)
            and (r.condition == "alcohol" or r.condition == "impairment")
            and probability(r.true_chance) and probability(r.false_chance)
            and type(r.personality_sensitive) == "boolean" and probability(r.personality_bonus_scale)
            and (r.personality_sensitive or r.personality_bonus_scale == 0), "clues: invalid/duplicate row")
        seen[r.id] = true
        table.insert(result.clues, {
            id = r.id, label = r.label, condition = r.condition :: string, true_chance = r.true_chance,
            false_chance = r.false_chance, personality_sensitive = r.personality_sensitive :: boolean, personality_bonus_scale = r.personality_bonus_scale,
        })
    end
    assert(result.dui_min_observed_clues <= #result.clues, "evidence: unreachable clue threshold")
    local roadIds: { [string]: boolean } = { eye = true, walk_turn = true, one_leg = true }
    for _, r in ipairs(rows(data.roadside_tests, 3, "roadside_tests")) do
        assert(type(r.id) == "string" and roadIds[r.id] and probability(r.impaired_fail_chance)
            and probability(r.sober_fail_chance), "roadside_tests: invalid/duplicate row")
        roadIds[r.id] = nil
        table.insert(result.roadside_tests, { id = r.id, impaired_fail_chance = r.impaired_fail_chance, sober_fail_chance = r.sober_fail_chance })
    end
    assert(#result.roadside_tests == 3, "roadside_tests: require eye, walk_turn, one_leg")
    local groups = lineGroups()
    seen = {}
    for _, r in ipairs(rows(data.lines, 96, "lines")) do
        assert(id(r.id, "lfr.evidence.line.") and not seen[r.id] and type(r.situation) == "string"
            and groups[r.situation] == r.speaker and groups[r.situation] ~= nil
            and validText(r.text_en, 160), "lines: invalid/duplicate row")
        seen[r.id] = true
        local list = result.lines[r.situation]
        if list == nil then list = {}; result.lines[r.situation] = list end
        assert(#list < 4, r.situation .. ": too many variants")
        table.insert(list, { id = r.id, speaker = r.speaker, situation = r.situation, text_en = r.text_en })
    end
    for group in pairs(groups) do
        local list = result.lines[group]
        assert(list ~= nil and #list >= 3, "lines: missing variants for " .. group)
    end
    return result
end

function Content.load(data: any, offenses: any, personalities: any): (Model?, string?)
    local ok, result = pcall(build, data, offenses, personalities)
    if not ok then return nil, tostring(result) end
    return result, nil
end

return Content
