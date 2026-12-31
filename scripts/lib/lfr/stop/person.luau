--!strict
-- Makes up who sits at the wheel. The personality only decides how somebody talks, never what they did: the two are drawn
-- apart from each other. The rows are in data/offenses and data/personalities, made from content/.
local Types = require("lfr/core/types")
local Offenses = require("lfr/data/offenses")
local Personalities = require("lfr/data/personalities")
local Names = require("lfr/data/names")

local Age = require("lfr/data/age_bands")

local Person = {}

type Random = () -> number -- 0 to 1, without the 1

local offenses: { [string]: Types.Offense } = {}
for _, o in Offenses do
    offenses[o.id] = o
end

-- nil for an id the content does not have (any more).
function Person.offense(id: string): Types.Offense?
    return offenses[id]
end

local function pick(list: { string }, random: Random): string
    return list[math.min(#list, math.floor(random() * #list) + 1)]
end

local function personality(random: Random): string
    local total = 0
    for _, p in Personalities do
        total += p.weight
    end
    local left = random() * total
    for _, p in Personalities do
        left -= p.weight
        if left < 0 then
            return p.id
        end
    end
    return Personalities[#Personalities].id
end

-- What the papers can be: how often, what it says on them, and the offense it shows. The rest is in order.
type Row = { chance: number, says: string, offense: string }
local LICENSE: { Row } = {
    { chance = 0.05, says = "license.suspended", offense = "lfr.offense.suspended_license" },
    { chance = 0.03, says = "license.suspended_unaware", offense = "lfr.offense.suspended_license_unaware" },
    { chance = 0.04, says = "license.none", offense = "lfr.offense.no_license" },
    { chance = 0.06, says = "license.not_carried", offense = "lfr.offense.license_not_carried" },
}
local REGISTRATION: { Row } = {
    { chance = 0.12, says = "registration.expired", offense = "lfr.offense.expired_registration" },
}
local INSURANCE: { Row } = {
    { chance = 0.07, says = "insurance.no_proof", offense = "lfr.offense.no_insurance_proof" },
    { chance = 0.05, says = "insurance.none", offense = "lfr.offense.no_insurance_coverage" },
}
-- An open bottle or can is not here: what lies in the car comes from stop/checks.
local VISIBLE: { { chance: number, offense: string } } = {
    { chance = 0.15, offense = "lfr.offense.seat_belt" },
    { chance = 0.10, offense = "lfr.offense.texting" },
    { chance = 0.07, offense = "lfr.offense.defective_lamps" },
}

local function draw(rows: { Row }, fine: string, into: { string }, random: Random): string
    local left = random()
    for _, row in rows do
        left -= row.chance
        if left < 0 and offenses[row.offense] ~= nil then
            table.insert(into, row.offense)
            return row.says
        end
    end
    return fine
end

local function look(random: Random): { string }
    local visible: { string } = {}
    for _, row in VISIBLE do
        if random() < row.chance and offenses[row.offense] ~= nil then
            table.insert(visible, row.offense)
        end
    end
    return visible
end

function Person.make(random: Random, model: string?): Types.Person
    local visible, papers = look(random), {} :: { string }
    return {
        name = pick(Names.first, random) .. " " .. pick(Names.last, random),
        age = Age.draw(model, random()),
        personality = personality(random),
        license = draw(LICENSE, "license.valid", papers, random),
        registration = draw(REGISTRATION, "registration.valid", papers, random),
        insurance = draw(INSURANCE, "insurance.valid", papers, random),
        visible = visible,
        papers = papers,
    }
end

-- What a paper from the records shows. nil or something these rows do not know: it is drawn as for somebody new.
local function shown(rows: { Row }, says: string?, fine: string, into: { string }, random: Random): string
    if says == fine then
        return fine
    end
    for _, row in rows do
        if row.says == says then
            if offenses[row.offense] ~= nil then
                table.insert(into, row.offense)
            end
            return row.says
        end
    end
    return draw(rows, fine, into, random)
end

-- Somebody from the records at the wheel again. registration and insurance belong to the car, nil for another car than last
-- time. What you see at the window is new each time.
function Person.again(who: { name: string, age: number, personality: string, license: string }, registration: string?,
    insurance: string?, random: Random): Types.Person
    local papers: { string } = {}
    return {
        name = who.name,
        age = who.age,
        personality = who.personality,
        license = shown(LICENSE, who.license, "license.valid", papers, random),
        registration = shown(REGISTRATION, registration, "registration.valid", papers, random),
        insurance = shown(INSURANCE, insurance, "insurance.valid", papers, random),
        visible = look(random),
        papers = papers,
    }
end

-- The offense that goes with what a paper or the records say, nil for papers in order.
function Person.proves(says: string): string?
    for _, rows in { LICENSE, REGISTRATION, INSURANCE } do
        for _, row in rows do
            if row.says == says and offenses[row.offense] ~= nil then
                return row.offense
            end
        end
    end
    return nil
end

-- A round sum between the two ends of the fine.
function Person.fine(offense: Types.Offense, random: Random): number
    local sum = offense.fine_min + random() * (offense.fine_max - offense.fine_min)
    return math.clamp(math.floor(sum / 5 + 0.5) * 5, offense.fine_min, offense.fine_max)
end

return Person
