--!strict
-- Internal deterministic plan. Never expose it to a player, records or UI.
local Content = require("lfr/pursuit/content")
local Intent = {}
export type Random = () -> number
export type Facts = {active_warrant: boolean?, suspended_license: boolean?, impaired: boolean?, illegal_item: boolean?}
export type Plan = {
    kind: string, moment: number, signs: { [number]: boolean }, responses: { [string]: number },
    delay: number, vehicle_seconds: number, foot_seconds: number, band: string,
    risk: boolean, bail: boolean, hide: boolean, variants: { [string]: number },
}

local function draw(random: Random): number
    local value = random()
    assert(type(value) == "number" and value >= 0 and value < 1, "random must return [0,1)")
    return value
end
function Intent.rates(model: Content.Model, personality: string, facts: Facts): Content.Rates
    local base = model.rates[personality]
    assert(base ~= nil, "unknown_personality")
    assert(type(facts) == "table", "facts_required")
    local f, r = base.flee, base.resist
    local supplied = facts :: any
    for _, factor in ipairs(model.factors) do
        local value = supplied[factor.fact]
        assert(value == nil or type(value) == "boolean", "invalid_fact:" .. factor.fact)
        if value == true then f *= factor.flee; r *= factor.resist end
    end
    if f + r > model.cap then
        local scale = model.cap / (f + r)
        f *= scale; r *= scale
    end
    return {flee=f, resist=r}
end

function Intent.generate(model: Content.Model, personality: string, facts: Facts, random: Random): Plan
    local rates = Intent.rates(model, personality, facts)
    local roll = draw(random)
    local kind = if roll < rates.flee then "flee" elseif roll < rates.flee + rates.resist then "resist" else "comply"
    local momentRoll = draw(random)
    local moment = 0
    if kind ~= "comply" then
        for i, row in ipairs(model.moments) do
            local weight = if kind == "flee" then row.flee else row.resist
            momentRoll -= weight
            if weight > 0 and momentRoll < 0 then moment = i; break end
        end
        -- Roundoff immediately below 1 must still select the final eligible moment.
        if moment == 0 then moment = #model.moments end
    end
    local signs: { [number]: boolean } = {}
    for i in ipairs(model.moments) do
        signs[i] = draw(random) < (if i == moment then model.warning_intent else model.warning_innocent)
    end
    -- The same warning may be noticed one moment earlier. Keep the innocent
    -- draw there too, and never consume another random number.
    if moment > 1 and signs[moment] then signs[moment - 1] = true end
    local responses: { [string]: number } = {}
    for _, choice in ipairs(model.choices) do responses[choice.id] = draw(random) end
    local b = model.behavior
    local delay = b.initial_delay_min + draw(random) * (b.initial_delay_max - b.initial_delay_min)
    local bandRoll = draw(random)
    local band = model.bands[#model.bands]
    for _, candidate in ipairs(model.bands) do
        bandRoll -= candidate.weight
        if bandRoll < 0 then band = candidate; break end
    end
    local vehicleSeconds = band.vehicle_min + draw(random) * (band.vehicle_max - band.vehicle_min)
    local footSeconds = band.foot_min + draw(random) * (band.foot_max - band.foot_min)
    local risk, bail, hide = draw(random) < b.risk_chance, draw(random) < b.bail_chance, draw(random) < b.hide_chance
    local variants: { [string]: number } = {}
    for _, group in ipairs(model.line_keys) do variants[group] = math.floor(draw(random) * #model.lines[group]) + 1 end
    return {
        kind=kind, moment=moment, signs=signs, responses=responses, delay=delay, vehicle_seconds=vehicleSeconds,
        foot_seconds=footSeconds, band=band.id, risk=risk, bail=bail, hide=hide, variants=variants,
    }
end
return Intent
