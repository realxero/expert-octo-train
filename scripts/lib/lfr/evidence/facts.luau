--!strict
-- Internal scenario generator. Never expose its output to the player/records.
local Content = require("lfr/evidence/content")
local Facts = {}

export type Random = () -> number
export type HiddenItem = { definition: Content.Item, visible: boolean }
export type Hidden = {
    clean: boolean, bac: number, drugs: boolean, drug_impaired: boolean,
    items: { HiddenItem }, clues: { Content.Clue }, consent: { [string]: boolean },
    refused: { [string]: boolean }, failed: { [string]: boolean }, line_variant: { [string]: number },
}

local function draw(random: Random): number
    local n = random()
    assert(type(n) == "number" and n >= 0 and n < 1, "random must return [0,1)")
    return n
end

function Facts.generate(model: Content.Model, personality: Content.Personality, random: Random, requested: string?): Hidden
    local left = draw(random)
    local profile = model.profiles[#model.profiles]
    for _, row in ipairs(model.profiles) do
        left = left - row.weight
        if (requested == nil and left < 0) or requested == row.id then
            profile = row
            break
        end
    end
    assert(requested == nil or profile.id == requested, "unknown requested evidence profile")
    local bac = profile.bac_milli_min + math.floor(draw(random) * (profile.bac_milli_max - profile.bac_milli_min + 1))
    local drugImpaired = draw(random) < profile.drug_impairment_chance
    local hidden: Hidden = {
        clean = profile.clean, bac = bac / 1000, drugs = false, drug_impaired = drugImpaired,
        items = {}, clues = {}, consent = {}, refused = {}, failed = {}, line_variant = {},
    }
    local required: Content.Item? = nil
    if profile.required_item ~= nil then required = model.by_item[profile.required_item] end
    for _, def in ipairs(model.items) do
        local chosen = draw(random) < def.chance
        local visible = draw(random) < def.plain_view_chance
        -- A required item replaces visually identical innocent alternatives.
        if required ~= nil and def.id ~= required.id and def.label == required.label
            and def.location == required.location and def.check == required.check then chosen = false end
        if (required ~= nil and def.id == required.id) or chosen then
            table.insert(hidden.items, { definition = def, visible = visible })
            if def.category == "drugs" then hidden.drugs = true end
        end
    end
    local impaired = bac >= 80 or drugImpaired
    for _, clue in ipairs(model.clues) do
        local relevant = (clue.condition == "alcohol" and bac > 0) or (clue.condition == "impairment" and impaired)
        local chance = clue.false_chance
        if relevant then chance = clue.true_chance
        elseif clue.personality_sensitive then chance = math.min(1, chance + personality.innocent_clue_bonus * clue.personality_bonus_scale) end
        if draw(random) < chance then table.insert(hidden.clues, clue) end
    end
    for _, target in ipairs({ "person", "vehicle" }) do
        hidden.consent[target] = draw(random) >= personality.consent_refusal
    end
    for _, test in ipairs(model.roadside_tests) do
        hidden.refused[test.id] = draw(random) < personality.test_refusal
        local chance = test.sober_fail_chance
        if impaired then chance = test.impaired_fail_chance end
        hidden.failed[test.id] = draw(random) < chance
    end
    hidden.refused.breath = draw(random) < personality.test_refusal
    -- Fixed order and initial variant per situation: dialogue rotation consumes no more RNG.
    local groups: { string } = {}
    for group in pairs(model.lines) do table.insert(groups, group) end
    table.sort(groups)
    for _, group in ipairs(groups) do hidden.line_variant[group] = math.floor(draw(random) * #model.lines[group]) + 1 end
    return hidden
end

return Facts
