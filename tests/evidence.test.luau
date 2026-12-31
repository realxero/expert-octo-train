--!nonstrict
local T = require("vise_test")
local Content = require("lfr/evidence/content")
local Facts = require("lfr/evidence/facts")
local Evidence = require("lfr/evidence/evidence")
-- BEGIN GENERATED FIXTURE (tests/evidence-content.py)
local DATA={
    schema_version=1,
    notes={
        "Fictional LFR balancing, not actual search law or medical testing guidance. No finding is a conviction.",
        "Clean means no modeled illicit item, no drug impairment and BAC below 0.08; unrelated traffic/paperwork offenses excluded. Profile weights sum to 1; clean share 0.85. All draws happen once.",
        "Item chance is independent legal-item probability; zero-chance items only appear as a required profile item. Duplicate check/location/label alternatives are mutually exclusive.",
        "Personality changes innocuous behavior and willingness only, not actual guilt; refusal alone does not establish authority.",
        "Stolen property is not linked to theft without independent evidence of taking and intent; no receiving-stolen-property ID exists.",
        "Roadside grounds require observed driving, two completed clue-present roadside tests and one observed clue. Breath refusal alone is never grounds; a low breath result does not rule out other impairment.",
        "Innocent personality bonuses are scaled by clue. Open alcohol appearance is observable; packets and handguns require verification.",
    },
    profiles={
        {["id"]="lfr.evidence.profile.sober",["weight"]=0.81,["clean"]=true,["bac_milli_min"]=0,["bac_milli_max"]=0,["drug_impairment_chance"]=0},
        {["id"]="lfr.evidence.profile.light_alcohol",["weight"]=0.04,["clean"]=true,["bac_milli_min"]=5,["bac_milli_max"]=35,["drug_impairment_chance"]=0},
        {["id"]="lfr.evidence.profile.alcohol_over_limit",["weight"]=0.075,["clean"]=false,["bac_milli_min"]=80,["bac_milli_max"]=220,["drug_impairment_chance"]=0},
        {["id"]="lfr.evidence.profile.possession",["weight"]=0.0175,["clean"]=false,["bac_milli_min"]=0,["bac_milli_max"]=0,["drug_impairment_chance"]=0.2,["required_item"]="lfr.evidence.item.controlled_packet"},
        {["id"]="lfr.evidence.profile.open_container",["weight"]=0.02,["clean"]=false,["bac_milli_min"]=0,["bac_milli_max"]=25,["drug_impairment_chance"]=0,["required_item"]="lfr.evidence.item.open_beer"},
        {["id"]="lfr.evidence.profile.stolen_property",["weight"]=0.012,["clean"]=false,["bac_milli_min"]=0,["bac_milli_max"]=0,["drug_impairment_chance"]=0,["required_item"]="lfr.evidence.item.stolen_speaker"},
        {["id"]="lfr.evidence.profile.prohibited_carry",["weight"]=0.004,["clean"]=false,["bac_milli_min"]=0,["bac_milli_max"]=0,["drug_impairment_chance"]=0,["required_item"]="lfr.evidence.item.prohibited_firearm"},
        {["id"]="lfr.evidence.profile.possession_vehicle",["weight"]=0.0175,["clean"]=false,["bac_milli_min"]=0,["bac_milli_max"]=0,["drug_impairment_chance"]=0.2,["required_item"]="lfr.evidence.item.controlled_packet_vehicle"},
        {["id"]="lfr.evidence.profile.prohibited_carry_vehicle",["weight"]=0.004,["clean"]=false,["bac_milli_min"]=0,["bac_milli_max"]=0,["drug_impairment_chance"]=0,["required_item"]="lfr.evidence.item.prohibited_firearm_vehicle"},
    },
    items={
        {["id"]="lfr.evidence.item.wallet",["label"]="Wallet",["category"]="legal",["location"]="person",["chance"]=0.7,["plain_view_chance"]=0,["friskable"]=false,["check"]="none",["verification"]="",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.phone",["label"]="Phone",["category"]="legal",["location"]="person",["chance"]=0.82,["plain_view_chance"]=0,["friskable"]=false,["check"]="none",["verification"]="",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.snacks",["label"]="Bag of chips",["category"]="legal",["location"]="vehicle",["chance"]=0.46,["plain_view_chance"]=0.55,["friskable"]=false,["check"]="none",["verification"]="",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.sunscreen",["label"]="Sunscreen",["category"]="legal",["location"]="vehicle",["chance"]=0.32,["plain_view_chance"]=0.55,["friskable"]=false,["check"]="none",["verification"]="",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.sealed_beer",["label"]="Sealed beer can",["category"]="legal",["location"]="vehicle",["chance"]=0.07,["plain_view_chance"]=0.35,["friskable"]=false,["check"]="none",["verification"]="",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.medicine",["label"]="Small unmarked packet",["category"]="legal",["location"]="person",["chance"]=0.05,["plain_view_chance"]=0,["friskable"]=false,["check"]="substance",["verification"]="Verified lawful medication or harmless contents.",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.tool",["label"]="Folding utility tool",["category"]="legal",["location"]="person",["chance"]=0.08,["plain_view_chance"]=0,["friskable"]=true,["check"]="none",["verification"]="",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.lawful_firearm",["label"]="Concealed handgun",["category"]="weapon",["location"]="person",["chance"]=0.055,["plain_view_chance"]=0,["friskable"]=true,["check"]="carry",["verification"]="Carry eligibility confirmed; no prohibited carry established.",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.speaker",["label"]="Portable speaker",["category"]="legal",["location"]="vehicle",["chance"]=0.12,["plain_view_chance"]=0.25,["friskable"]=false,["check"]="ownership",["verification"]="Ownership check clear.",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.open_beer",["label"]="Opened beer can",["category"]="open_alcohol",["location"]="vehicle",["chance"]=0,["plain_view_chance"]=0.55,["friskable"]=false,["check"]="container",["verification"]="Open beverage; verified alcohol, occupant control and applicable location; exceptions checked.",["offense_id"]="lfr.offense.open_container",["opened_alcohol"]=true},
        {["id"]="lfr.evidence.item.controlled_packet",["label"]="Small unmarked packet",["category"]="drugs",["location"]="person",["chance"]=0,["plain_view_chance"]=0,["friskable"]=false,["check"]="substance",["verification"]="Controlled substance identified; qualifying quantity, knowing possession and lack of authorization verified.",["offense_id"]="lfr.offense.drug_possession",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.stolen_speaker",["label"]="Portable speaker",["category"]="stolen_goods",["location"]="vehicle",["chance"]=0,["plain_view_chance"]=0.2,["friskable"]=false,["check"]="ownership",["verification"]="Item matches a confirmed stolen property report; possession alone does not establish theft.",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.prohibited_firearm",["label"]="Concealed handgun",["category"]="weapon",["location"]="person",["chance"]=0,["plain_view_chance"]=0,["friskable"]=true,["check"]="carry",["verification"]="Concealed knowing carry and ineligibility verified; applicable exceptions checked.",["offense_id"]="lfr.offense.unlawful_concealed_firearm",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.medicine_vehicle",["label"]="Small unmarked packet",["category"]="legal",["location"]="vehicle",["chance"]=0.025,["plain_view_chance"]=0.15,["friskable"]=false,["check"]="substance",["verification"]="Verified lawful medication or harmless contents.",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.controlled_packet_vehicle",["label"]="Small unmarked packet",["category"]="drugs",["location"]="vehicle",["chance"]=0,["plain_view_chance"]=0.15,["friskable"]=false,["check"]="substance",["verification"]="Controlled substance identified; qualifying quantity, knowing possession and lack of authorization verified.",["offense_id"]="lfr.offense.drug_possession",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.lawful_firearm_vehicle",["label"]="Handgun",["category"]="weapon",["location"]="vehicle",["chance"]=0.02,["plain_view_chance"]=0.1,["friskable"]=false,["check"]="carry",["verification"]="Carry eligibility confirmed; no prohibited carry established.",["opened_alcohol"]=false},
        {["id"]="lfr.evidence.item.prohibited_firearm_vehicle",["label"]="Handgun",["category"]="weapon",["location"]="vehicle",["chance"]=0,["plain_view_chance"]=0.1,["friskable"]=false,["check"]="carry",["verification"]="Concealed knowing carry and ineligibility verified; applicable exceptions checked.",["offense_id"]="lfr.offense.unlawful_concealed_firearm",["opened_alcohol"]=false},
    },
    personalities={
        {["personality_id"]="lfr.personality.friendly",["innocent_clue_bonus"]=0.02,["consent_refusal"]=0.08,["test_refusal"]=0.06},
        {["personality_id"]="lfr.personality.nervous",["innocent_clue_bonus"]=0.22,["consent_refusal"]=0.2,["test_refusal"]=0.24},
        {["personality_id"]="lfr.personality.hostile",["innocent_clue_bonus"]=0.05,["consent_refusal"]=0.62,["test_refusal"]=0.53},
        {["personality_id"]="lfr.personality.reserved",["innocent_clue_bonus"]=0.04,["consent_refusal"]=0.24,["test_refusal"]=0.22},
        {["personality_id"]="lfr.personality.hurried",["innocent_clue_bonus"]=0.08,["consent_refusal"]=0.31,["test_refusal"]=0.28},
        {["personality_id"]="lfr.personality.confused",["innocent_clue_bonus"]=0.13,["consent_refusal"]=0.2,["test_refusal"]=0.22},
        {["personality_id"]="lfr.personality.charming",["innocent_clue_bonus"]=0.02,["consent_refusal"]=0.19,["test_refusal"]=0.17},
        {["personality_id"]="lfr.personality.by_the_book",["innocent_clue_bonus"]=0.01,["consent_refusal"]=0.37,["test_refusal"]=0.23},
    },
    clues={
        {["id"]="lfr.evidence.clue.alcohol_odor",["label"]="Smell of alcohol",["condition"]="alcohol",["true_chance"]=0.72,["false_chance"]=0.035,["personality_sensitive"]=false,["personality_bonus_scale"]=0},
        {["id"]="lfr.evidence.clue.slurred_speech",["label"]="Slurred speech",["condition"]="impairment",["true_chance"]=0.56,["false_chance"]=0.035,["personality_sensitive"]=true,["personality_bonus_scale"]=0.03},
        {["id"]="lfr.evidence.clue.red_eyes",["label"]="Red or watery eyes",["condition"]="impairment",["true_chance"]=0.62,["false_chance"]=0.12,["personality_sensitive"]=true,["personality_bonus_scale"]=0.03},
        {["id"]="lfr.evidence.clue.shaking_hands",["label"]="Shaking hands",["condition"]="impairment",["true_chance"]=0.36,["false_chance"]=0.055,["personality_sensitive"]=true,["personality_bonus_scale"]=1},
        {["id"]="lfr.evidence.clue.slow_responses",["label"]="Slow responses",["condition"]="impairment",["true_chance"]=0.48,["false_chance"]=0.06,["personality_sensitive"]=true,["personality_bonus_scale"]=0.12},
    },
    roadside_tests={
        {["id"]="eye",["impaired_fail_chance"]=0.71,["sober_fail_chance"]=0.07},
        {["id"]="walk_turn",["impaired_fail_chance"]=0.76,["sober_fail_chance"]=0.12},
        {["id"]="one_leg",["impaired_fail_chance"]=0.67,["sober_fail_chance"]=0.14},
    },
    dui_offense_id="lfr.offense.dui",
    lines={
        {["id"]="lfr.evidence.line.consent_person.01",["speaker"]="officer",["situation"]="consent_person",["text_en"]="May I search your person?"},
        {["id"]="lfr.evidence.line.consent_person.02",["speaker"]="officer",["situation"]="consent_person",["text_en"]="Would you agree to a search of your pockets?"},
        {["id"]="lfr.evidence.line.consent_person.03",["speaker"]="officer",["situation"]="consent_person",["text_en"]="Do I have your consent to search you?"},
        {["id"]="lfr.evidence.line.consent_vehicle.01",["speaker"]="officer",["situation"]="consent_vehicle",["text_en"]="May I search the vehicle?"},
        {["id"]="lfr.evidence.line.consent_vehicle.02",["speaker"]="officer",["situation"]="consent_vehicle",["text_en"]="Do you agree to a search of your car?"},
        {["id"]="lfr.evidence.line.consent_vehicle.03",["speaker"]="officer",["situation"]="consent_vehicle",["text_en"]="Would you consent to a vehicle search?"},
        {["id"]="lfr.evidence.line.consent_agree.01",["speaker"]="driver",["situation"]="consent_agree",["text_en"]="That's fine with me."},
        {["id"]="lfr.evidence.line.consent_agree.02",["speaker"]="driver",["situation"]="consent_agree",["text_en"]="Okay, go ahead."},
        {["id"]="lfr.evidence.line.consent_agree.03",["speaker"]="driver",["situation"]="consent_agree",["text_en"]="Sure, you have my permission."},
        {["id"]="lfr.evidence.line.consent_refuse.01",["speaker"]="driver",["situation"]="consent_refuse",["text_en"]="No, I don't consent."},
        {["id"]="lfr.evidence.line.consent_refuse.02",["speaker"]="driver",["situation"]="consent_refuse",["text_en"]="I'd rather not agree to a search."},
        {["id"]="lfr.evidence.line.consent_refuse.03",["speaker"]="driver",["situation"]="consent_refuse",["text_en"]="I'm not giving permission."},
        {["id"]="lfr.evidence.line.eye.01",["speaker"]="officer",["situation"]="eye",["text_en"]="Follow the target with your eyes."},
        {["id"]="lfr.evidence.line.eye.02",["speaker"]="officer",["situation"]="eye",["text_en"]="Keep your head still and watch the target."},
        {["id"]="lfr.evidence.line.eye.03",["speaker"]="officer",["situation"]="eye",["text_en"]="Ready for the eye test?"},
        {["id"]="lfr.evidence.line.walk_turn.01",["speaker"]="officer",["situation"]="walk_turn",["text_en"]="We'll do the walk and turn test here."},
        {["id"]="lfr.evidence.line.walk_turn.02",["speaker"]="officer",["situation"]="walk_turn",["text_en"]="Please step over to the marked line."},
        {["id"]="lfr.evidence.line.walk_turn.03",["speaker"]="officer",["situation"]="walk_turn",["text_en"]="I'll explain the walking test first."},
        {["id"]="lfr.evidence.line.one_leg.01",["speaker"]="officer",["situation"]="one_leg",["text_en"]="Next is the balance test."},
        {["id"]="lfr.evidence.line.one_leg.02",["speaker"]="officer",["situation"]="one_leg",["text_en"]="We'll check your balance now."},
        {["id"]="lfr.evidence.line.one_leg.03",["speaker"]="officer",["situation"]="one_leg",["text_en"]="Ready for the one-leg stand?"},
        {["id"]="lfr.evidence.line.breath.01",["speaker"]="officer",["situation"]="breath",["text_en"]="I'd like you to take a breath test."},
        {["id"]="lfr.evidence.line.breath.02",["speaker"]="officer",["situation"]="breath",["text_en"]="This device will measure your breath alcohol."},
        {["id"]="lfr.evidence.line.breath.03",["speaker"]="officer",["situation"]="breath",["text_en"]="Are you willing to provide a breath sample?"},
        {["id"]="lfr.evidence.line.test_agree.01",["speaker"]="driver",["situation"]="test_agree",["text_en"]="All right, I'll give it a try."},
        {["id"]="lfr.evidence.line.test_agree.02",["speaker"]="driver",["situation"]="test_agree",["text_en"]="Okay, I'm ready."},
        {["id"]="lfr.evidence.line.test_agree.03",["speaker"]="driver",["situation"]="test_agree",["text_en"]="Sure. Tell me when."},
        {["id"]="lfr.evidence.line.test_refuse.01",["speaker"]="driver",["situation"]="test_refuse",["text_en"]="No, I'm not taking that test."},
        {["id"]="lfr.evidence.line.test_refuse.02",["speaker"]="driver",["situation"]="test_refuse",["text_en"]="I don't want to do that."},
        {["id"]="lfr.evidence.line.test_refuse.03",["speaker"]="driver",["situation"]="test_refuse",["text_en"]="I'm declining the test."},
        {["id"]="lfr.evidence.line.found.01",["speaker"]="officer",["situation"]="found",["text_en"]="I've located an item. We'll check what it is."},
        {["id"]="lfr.evidence.line.found.02",["speaker"]="officer",["situation"]="found",["text_en"]="There's something here that needs a closer look."},
        {["id"]="lfr.evidence.line.found.03",["speaker"]="officer",["situation"]="found",["text_en"]="I found an item. Let's verify the details."},
        {["id"]="lfr.evidence.line.nothing.01",["speaker"]="officer",["situation"]="nothing",["text_en"]="Nothing turned up in this search."},
        {["id"]="lfr.evidence.line.nothing.02",["speaker"]="officer",["situation"]="nothing",["text_en"]="I didn't find anything in that area."},
        {["id"]="lfr.evidence.line.nothing.03",["speaker"]="officer",["situation"]="nothing",["text_en"]="Nothing located here."},
        {["id"]="lfr.evidence.line.found_driver.01",["speaker"]="driver",["situation"]="found_driver",["text_en"]="Can you tell me what you found?"},
        {["id"]="lfr.evidence.line.found_driver.02",["speaker"]="driver",["situation"]="found_driver",["text_en"]="Is there something we need to clear up?"},
        {["id"]="lfr.evidence.line.found_driver.03",["speaker"]="driver",["situation"]="found_driver",["text_en"]="Okay. What happens next?"},
        {["id"]="lfr.evidence.line.nothing_driver.01",["speaker"]="driver",["situation"]="nothing_driver",["text_en"]="All right, thanks."},
        {["id"]="lfr.evidence.line.nothing_driver.02",["speaker"]="driver",["situation"]="nothing_driver",["text_en"]="Can we finish up now?"},
        {["id"]="lfr.evidence.line.nothing_driver.03",["speaker"]="driver",["situation"]="nothing_driver",["text_en"]="I appreciate you letting me know."},
        {["id"]="lfr.evidence.line.eye_driver.01",["speaker"]="driver",["situation"]="eye_driver",["text_en"]="Okay, I'm watching."},
        {["id"]="lfr.evidence.line.eye_driver.02",["speaker"]="driver",["situation"]="eye_driver",["text_en"]="I'll try to keep still."},
        {["id"]="lfr.evidence.line.eye_driver.03",["speaker"]="driver",["situation"]="eye_driver",["text_en"]="I can see the target."},
        {["id"]="lfr.evidence.line.walk_turn_driver.01",["speaker"]="driver",["situation"]="walk_turn_driver",["text_en"]="I'll try my best."},
        {["id"]="lfr.evidence.line.walk_turn_driver.02",["speaker"]="driver",["situation"]="walk_turn_driver",["text_en"]="This shoulder is a little uneven."},
        {["id"]="lfr.evidence.line.walk_turn_driver.03",["speaker"]="driver",["situation"]="walk_turn_driver",["text_en"]="All right, I'm listening."},
        {["id"]="lfr.evidence.line.one_leg_driver.01",["speaker"]="driver",["situation"]="one_leg_driver",["text_en"]="Balance isn't my strong suit."},
        {["id"]="lfr.evidence.line.one_leg_driver.02",["speaker"]="driver",["situation"]="one_leg_driver",["text_en"]="I'll give it a shot."},
        {["id"]="lfr.evidence.line.one_leg_driver.03",["speaker"]="driver",["situation"]="one_leg_driver",["text_en"]="Okay, I'm ready."},
        {["id"]="lfr.evidence.line.breath_driver.01",["speaker"]="driver",["situation"]="breath_driver",["text_en"]="Ready when you are."},
        {["id"]="lfr.evidence.line.breath_driver.02",["speaker"]="driver",["situation"]="breath_driver",["text_en"]="Okay, I'll provide a sample."},
        {["id"]="lfr.evidence.line.breath_driver.03",["speaker"]="driver",["situation"]="breath_driver",["text_en"]="Let's get this done."},
    },
    dui_min_roadside_tests=2,
    dui_min_observed_clues=1,
}
local OFFENSES={{["id"]="lfr.offense.speeding"},{["id"]="lfr.offense.red_light"},{["id"]="lfr.offense.stop_sign"},{["id"]="lfr.offense.careless_driving"},{["id"]="lfr.offense.unsafe_lane_change"},{["id"]="lfr.offense.no_signal"},{["id"]="lfr.offense.following_close"},{["id"]="lfr.offense.wrong_way"},{["id"]="lfr.offense.failure_yield"},{["id"]="lfr.offense.pedestrian_yield"},{["id"]="lfr.offense.move_over"},{["id"]="lfr.offense.school_bus"},{["id"]="lfr.offense.seat_belt"},{["id"]="lfr.offense.texting"},{["id"]="lfr.offense.headlights"},{["id"]="lfr.offense.defective_lamps"},{["id"]="lfr.offense.illegal_parking"},{["id"]="lfr.offense.open_container"},{["id"]="lfr.offense.expired_registration"},{["id"]="lfr.offense.license_not_carried"},{["id"]="lfr.offense.no_insurance_proof"},{["id"]="lfr.offense.reckless_driving"},{["id"]="lfr.offense.street_racing"},{["id"]="lfr.offense.dui"},{["id"]="lfr.offense.no_license"},{["id"]="lfr.offense.suspended_license"},{["id"]="lfr.offense.hit_run_property"},{["id"]="lfr.offense.hit_run_injury"},{["id"]="lfr.offense.fleeing"},{["id"]="lfr.offense.assault"},{["id"]="lfr.offense.battery"},{["id"]="lfr.offense.aggravated_battery"},{["id"]="lfr.offense.petit_theft"},{["id"]="lfr.offense.vehicle_theft"},{["id"]="lfr.offense.burglary"},{["id"]="lfr.offense.trespass"},{["id"]="lfr.offense.criminal_mischief"},{["id"]="lfr.offense.resist_nonviolent"},{["id"]="lfr.offense.resist_violent"},{["id"]="lfr.offense.disorderly"},{["id"]="lfr.offense.drug_possession"},{["id"]="lfr.offense.unlawful_concealed_firearm"},{["id"]="lfr.offense.false_name"},{["id"]="lfr.offense.no_insurance_coverage"},{["id"]="lfr.offense.suspended_license_unaware"},{["id"]="lfr.offense.armed_robbery"},{["id"]="lfr.offense.reckless_discharge"},{["id"]="lfr.offense.unlawful_restraint"}}
local PERSONALITIES={{["id"]="lfr.personality.friendly"},{["id"]="lfr.personality.nervous"},{["id"]="lfr.personality.hostile"},{["id"]="lfr.personality.reserved"},{["id"]="lfr.personality.hurried"},{["id"]="lfr.personality.confused"},{["id"]="lfr.personality.charming"},{["id"]="lfr.personality.by_the_book"}}
-- END GENERATED FIXTURE

local FRIENDLY = "lfr.personality.friendly"
local NERVOUS = "lfr.personality.nervous"
local CONTACT = {lawful_contact = true}
local PC = {lawful_contact = true, person_probable_cause = true, vehicle_probable_cause = true}

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end
local function same(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local function seeded(seed)
    return function()
        seed = (seed * 16807) % 2147483647
        return (seed - 1) / 2147483646
    end
end
-- First draw selects the desired content profile. Remaining draws deterministic.
local function fixed(profile, rest)
    local sum = 0
    local first
    for _, row in ipairs(DATA.profiles) do
        if row.id == "lfr.evidence.profile." .. profile then first = sum + row.weight / 2; break end
        sum = sum + row.weight
    end
    assert(first)
    return function()
        if first ~= nil then local n = first; first = nil; return n end
        return rest
    end
end
local function engine(random, data, clock)
    local e, err = Evidence.new(clock or function() return 100 end, random, data or DATA, OFFENSES, PERSONALITIES)
    assert(e, err)
    return e
end
local function begin(profile, rest, data, personality, driving)
    local e = engine(fixed(profile, rest), data)
    if driving == nil then driving = true end
    local case, err = e.begin(personality or FRIENDLY, driving)
    assert(case, err)
    return case
end
local function itemByCheck(rows, check)
    for _, item in ipairs(rows) do if item.check == check then return item end end
    error("item not found: " .. check)
end

T.test("evidence validates real content and dialogue IDs", function()
    local m, err = Content.load(DATA, OFFENSES, PERSONALITIES)
    T.truthy(m, err)
    T.truthy(math.abs(m.clean_weight - 0.85) < 0.000001)
    local case = begin("sober", 0.5)
    local seen = {}
    for _, line in ipairs(DATA.lines) do
        T.truthy(#line.text_en <= 160)
        T.truthy(not seen[line.id])
        seen[line.id] = true
        local chosen = case.line(line.situation)
        T.equal(chosen.situation, line.situation)
        T.equal(chosen.speaker, line.speaker)
        T.truthy(chosen.id ~= case.line(line.situation).id)
    end
end)

T.test("bad content rejected with errors and no crash", function()
    local corruptions = {
        function(d) d.schema_version = 9 end,
        function(d) d.profiles[1].weight = -1 end,
        function(d) d.profiles[1].weight = 0.01 end,
        function(d) d.profiles[1].bac_milli_max = 80 end,
        function(d) d.profiles[1].drug_impairment_chance = 0.5 end,
        function(d) d.profiles[2].id = d.profiles[1].id end,
        function(d) d.profiles[4].required_item = "lfr.evidence.item.nope" end,
        function(d) d.items[1].chance = 1.1 end,
        function(d) d.items[1].offense_id = "lfr.offense.not_real" end,
        function(d) d.items[10].offense_id = "lfr.offense.petit_theft" end,
        function(d) d.items[1].id = d.items[2].id end,
        function(d) d.items[1].id = "lfr.evidence.item..invalid" end,
        function(d) d.items[1].plain_view_chance = 0/0 end,
        function(d) d.personalities[1].personality_id = "unknown" end,
        function(d) table.remove(d.personalities) end,
        function(d) d.clues[1].false_chance = -0.2 end,
        function(d) d.roadside_tests[2].id = "eye" end,
        function(d) d.lines[1].text_en = string.rep("x", 161) end,
        function(d) d.lines[1].speaker = "dispatcher" end,
        function(d) d.lines[2].id = d.lines[1].id end,
        function(d) d.lines[1] = nil end,
        function(d) d.dui_offense_id = "lfr.offense.not_real" end,
        function(d) d.dui_min_roadside_tests = 0 end,
        function(d) d.dui_min_roadside_tests = 2.5 end,
        function(d) d.dui_min_observed_clues = 6 end,
        function(d) d.clues[2].personality_bonus_scale = 1.1 end,
        function(d) d.items[1].opened_alcohol = true end,
    }
    for _, corrupt in ipairs(corruptions) do
        local d = copy(DATA); corrupt(d)
        local e, err = Evidence.new(function() return 0 end, seeded(12), d, OFFENSES, PERSONALITIES)
        T.equal(e, nil)
        T.truthy(type(err) == "string" and #err > 0)
        T.wait(0)
    end
end)

T.test("same random seed and immutable results, including caller mutation", function()
    local a = engine(seeded(121)).begin(NERVOUS, true)
    local b = engine(seeded(121)).begin(NERVOUS, true)
    T.truthy(same(a.observe(true), b.observe(true)))
    for _, id in ipairs({"breath", "eye", "walk_turn", "one_leg"}) do
        local result = a.test(id)
        T.truthy(same(result, b.test(id)))
        result.status = "tampered"
        T.truthy(same(a.test(id), b.test(id)))
    end
    local first = a.search("search_vehicle", PC)
    local second = b.search("search_vehicle", PC)
    T.truthy(same(first, second))
    first.permission.allowed = false
    if #first.items > 0 then first.items[1].label = "tampered" end
    local repeated = a.search("search_vehicle", CONTACT)
    T.truthy(repeated.already_done and repeated.permission.allowed and not repeated.improper)
    repeated.already_done = false
    T.truthy(same(repeated, second))
    T.equal(a.summary(), b.summary())
    -- No action consumes more random or mutates the validated input.
    local d = copy(DATA)
    local e = engine(fixed("alcohol_over_limit", 0.9), d)
    d.profiles[3].bac_milli_min = 0; d.profiles[3].bac_milli_max = 0
    local c = e.begin(FRIENDLY, true)
    T.truthy(c.test("breath").over_limit)
    T.wait(0)
    -- All random work must finish at begin; action order and repetitions cannot draw again.
    local rng, locked = fixed("open_container", 0.5), false
    local frozen = engine(function() assert(not locked, "RNG after begin"); return rng() end).begin(FRIENDLY, true)
    locked = true
    frozen.test("walk_turn"); frozen.askConsent("vehicle", CONTACT); frozen.observe(true)
    frozen.search("search_vehicle", PC); frozen.test("breath"); frozen.line("found")
    frozen.observe(true); frozen.search("search_vehicle", CONTACT); frozen.close()
end)

T.test("sober and impaired all tests, thresholds and roadside errors", function()
    local cfg = copy(DATA)
    for _, p in ipairs(cfg.personalities) do p.test_refusal = 0 end
    local sober = begin("sober", 0.9, cfg)
    local drunk = begin("alcohol_over_limit", 0.5, cfg)
    for _, id in ipairs({"eye", "walk_turn", "one_leg"}) do
        T.equal(sober.test(id).result, "no_clues")
        T.equal(drunk.test(id).result, "clues_present")
        T.equal(begin("sober", 0, cfg).test(id).result, "clues_present") -- false positive
        T.equal(begin("alcohol_over_limit", 0.99, cfg).test(id).result, "no_clues") -- false negative
        T.wait(0)
    end
    T.equal(sober.test("breath").bac, 0)
    T.equal(#sober.findings(), 0)
    T.truthy(drunk.test("breath").bac >= 0.08)
    T.equal(drunk.findings()[1].offense_id, "lfr.offense.dui")
    T.equal(drunk.findings()[1].conviction, false)
    T.equal(#begin("alcohol_over_limit", 0.5, cfg, FRIENDLY, false).findings(), 0)
    local unobserved = begin("alcohol_over_limit", 0.5, cfg, FRIENDLY, false)
    T.truthy(unobserved.test("breath").over_limit)
    T.equal(#unobserved.findings(), 0)
    local threshold = begin("alcohol_over_limit", 0, cfg)
    T.equal(threshold.test("breath").bac, 0.08)
    T.truthy(threshold.test("breath").over_limit)
    T.equal(#threshold.findings(), 1)
    local low = begin("light_alcohol", 0.5, cfg)
    T.truthy(low.test("breath").bac < 0.08)
    T.equal(#low.findings(), 0)
end)

T.test("refusals, innocent nervous clues and guilty drivers without clues", function()
    local cfg = copy(DATA)
    for _, p in ipairs(cfg.personalities) do p.test_refusal = 1; p.consent_refusal = 1 end
    local c = begin("alcohol_over_limit", 0.99, cfg)
    T.equal(#c.observe(true).clues, 0)
    for _, id in ipairs({"eye", "walk_turn", "one_leg", "breath"}) do
        local r = c.test(id)
        T.equal(r.status, "refused"); T.equal(r.bac, nil); T.equal(r.result, nil)
        T.truthy(same(r, c.test(id)))
    end
    T.equal(c.askConsent("person", CONTACT).status, "refused")
    T.equal(c.askConsent("vehicle", CONTACT).status, "refused")
    T.equal(c.permission("search_vehicle", CONTACT).reason, "no_authority")
    T.equal(#c.findings(), 0)
    local nervous = begin("sober", 0.19, DATA, NERVOUS)
    local friendly = begin("sober", 0.19, DATA, FRIENDLY)
    T.truthy(#nervous.observe(true).clues > #friendly.observe(true).clues)
    T.equal(#nervous.findings(), 0)
end)

T.test("authorization matrix: consent, probable cause, arrest, safety, plain view and improper", function()
    local actions = {"pat_down", "search_person", "search_vehicle"}
    for _, action in ipairs(actions) do
        local target = "person"; if action == "search_vehicle" then target = "vehicle" end
        local cases = {
            {auth = {}, allowed = false, reason = "no_lawful_contact"},
            {auth = CONTACT, allowed = false, reason = "no_authority"},
            {auth = PC, allowed = true, reason = "probable_cause"},
            {auth = {lawful_contact = true, lawful_arrest = true, vehicle_incident_to_arrest = true}, allowed = true, reason = "after_arrest"},
            {auth = {lawful_contact = true, lawful_arrest = true}, allowed = target == "person", reason = target == "person" and "after_arrest" or "no_authority"},
            {auth = {lawful_contact = true, protective_frisk = true}, allowed = action == "pat_down", reason = action == "pat_down" and "safety_concern" or "no_authority"},
            {auth = {lawful_contact = true, plain_view_access = true, plain_view_incriminating = true}, allowed = false, reason = "no_authority"},
            {auth = {lawful_contact = true, person_probable_cause = target == "vehicle", vehicle_probable_cause = target == "person"}, allowed = false, reason = "no_authority"},
        }
        for _, row in ipairs(cases) do
            local c = begin("sober", 0.5)
            local p = c.permission(action, row.auth)
            T.equal(p.allowed, row.allowed)
            T.equal(p.reason, row.reason)
            local r = c.search(action, row.auth)
            T.equal(r.improper, not row.allowed)
            T.equal(r.permission.reason, row.reason)
            T.wait(0)
        end
        local consentCase = begin("sober", 0.9)
        T.equal(consentCase.askConsent(target, CONTACT).status, "granted")
        local consentSearch = consentCase.search(action, CONTACT)
        T.equal(consentSearch.permission.reason, "consent"); T.equal(consentSearch.improper, false)
        T.wait(0)
        local c = begin("sober", 0.9)
        T.equal(c.askConsent(target, CONTACT).status, "granted")
        T.equal(c.permission(action, CONTACT).reason, "consent")
        T.truthy(c.revokeConsent(target))
        T.equal(c.askConsent(target, CONTACT).status, "withdrawn")
        T.equal(c.permission(action, CONTACT).allowed, false)
        local other = target == "person" and "vehicle" or "person"
        T.equal(c.askConsent(other, CONTACT).status, "granted")
        T.equal(c.permission(action, CONTACT).allowed, false)
        T.equal(c.search(action, CONTACT).improper, true)
        T.wait(0)
    end
    local open = begin("open_container", 0)
    T.equal(open.search("plain_view", CONTACT, "item.999"), nil)
    local item = itemByCheck(open.observe(true).items, "container")
    local auth = {lawful_contact = true, plain_view_access = true, plain_view_incriminating = true}
    T.equal(open.permission("plain_view", auth, item.slot).reason, "plain_view")
    local result = open.search("plain_view", auth, item.slot)
    T.equal(#result.items, 1); T.equal(result.improper, false)
    T.equal(open.permission("search_vehicle", auth).reason, "probable_cause")
    T.equal(open.permission("search_person", auth).allowed, false)
    T.equal(open.permission("plain_view", CONTACT, item.slot).allowed, false)
    T.equal(open.askConsent("unknown", CONTACT), nil)
    T.equal(open.askConsent("person", {}), nil)
end)

T.test("frisk scope, verification, and no offense for lawful gun or stolen possession", function()
    local legal = begin("sober", 0)
    local frisk = legal.search("pat_down", {lawful_contact = true, protective_frisk = true})
    T.truthy(#frisk.items > 0)
    for _, item in ipairs(frisk.items) do
        T.truthy(item.label == "Concealed handgun" or item.label == "Folding utility tool")
    end
    local legalGun = itemByCheck(frisk.items, "carry")
    T.equal(legal.inspect(legalGun.slot, false), nil)
    T.equal(legal.inspect(legalGun.slot, true).offense_id, nil)
    T.equal(#legal.findings(), 0)
    local stolen = begin("stolen_property", 0)
    local item = itemByCheck(stolen.search("search_vehicle", PC).items, "ownership")
    local check = stolen.inspect(item.slot, true)
    T.truthy(string.find(check.detail, "stolen", 1, true))
    T.equal(check.offense_id, nil)
    T.equal(#stolen.findings(), 0)
    for _, row in ipairs({
        {"possession", "search_person", "substance", "lfr.offense.drug_possession"},
        {"prohibited_carry", "search_person", "carry", "lfr.offense.unlawful_concealed_firearm"},
        {"open_container", "search_vehicle", "container", "lfr.offense.open_container"},
    }) do
        local c = begin(row[1], 0)
        T.equal(c.inspect("item.999", true), nil)
        T.equal(#c.findings(), 0)
        local found = itemByCheck(c.search(row[2], CONTACT).items, row[3])
        T.equal(found.improper, true)
        T.equal(found.offense_id, nil)
        T.equal(#c.findings(), 0)
        T.equal(c.inspect(found.slot, false), nil)
        local checked = c.inspect(found.slot, true)
        T.equal(checked.offense_id, row[4])
        local proper = begin(row[1], 0)
        local properItem = itemByCheck(proper.search(row[2], PC).items, row[3])
        T.equal(proper.inspect(properItem.slot, true).offense_id, row[4])
        T.equal(proper.findings()[1].improper, false)
        T.truthy(checked.improper)
        T.equal(c.findings()[1].offense_id, row[4])
        T.equal(c.findings()[1].conviction, false)
        T.truthy(c.findings()[1].improper)
        T.truthy(c.search(row[2], PC).improper) -- retry cannot launder provenance
        T.truthy(same(checked, c.inspect(found.slot, true)))
        T.equal(#c.findings(), 1)
        T.truthy(string.find(c.summary(), "improper=1", 1, true))
        T.wait(0)
    end
    local open = begin("open_container", 0)
    local visible = itemByCheck(open.observe(true).items, "container")
    T.truthy(open.search("plain_view", CONTACT, visible.slot).improper)
    T.truthy(open.inspect(visible.slot, true).improper)
    T.equal(#open.findings(), 1)
    T.truthy(string.find(open.findings()[1].source, "plain_view", 1, true))
end)

T.test("summary only observed evidence, bounded, close always closes", function()
    local clock = 100
    local c = engine(fixed("possession", 0), DATA, function() return clock end).begin(FRIENDLY, true)
    T.equal(c.summary(), "e1")
    T.equal(c.observe(false), nil)
    T.equal(c.summary(), "e1")
    T.equal(c.test("bad"), nil)
    T.equal(c.search("bad", PC), nil)
    c.observe(true)
    for _, id in ipairs({"eye", "walk_turn", "one_leg", "breath"}) do c.test(id) end
    for _, action in ipairs({"pat_down", "search_person", "search_vehicle"}) do
        local r = c.search(action, CONTACT)
        for _, item in ipairs(r.items) do if item.check ~= "none" then c.inspect(item.slot, true) end end
    end
    local summary = c.summary()
    T.truthy(#summary <= 200)
    T.truthy(string.find(summary, "drug_possession!", 1, true))
    T.truthy(not string.find(summary, "lfr.evidence.item.", 1, true))
    clock = -1
    local closed, err = c.close()
    T.equal(closed, summary); T.equal(err, "invalid_clock")
    T.equal(c.test("breath"), nil)
    T.equal(c.observe(true), nil)
    T.equal(c.search("search_person", PC), nil)
    T.equal(c.close(), summary)
    T.equal(engine(function() return 1 end).begin(FRIENDLY, true), nil)
    T.equal(engine(seeded(1)).begin("unknown", true), nil)
    T.equal(engine(seeded(1), DATA, function() return -1 end).begin(FRIENDLY, true), nil)
end)

T.test("10000 seeded stops match configured clean distribution and stay bounded", function()
    local m = assert(Content.load(DATA, OFFENSES, PERSONALITIES))
    local random = seeded(271828)
    local clean = 0
    local soberWithClues, impairedWithoutClues = 0, 0
    for i = 1, 10000 do
        local personality = m.personalities[PERSONALITIES[((i - 1) % #PERSONALITIES) + 1].id]
        local hidden = Facts.generate(m, personality, random)
        if hidden.clean then
            clean = clean + 1
            T.truthy(hidden.bac < 0.08 and not hidden.drug_impaired)
            for _, item in ipairs(hidden.items) do T.equal(item.definition.offense_id, nil) end
            if #hidden.clues > 0 then soberWithClues = soberWithClues + 1 end
        elseif hidden.bac >= 0.08 and #hidden.clues == 0 then
            impairedWithoutClues = impairedWithoutClues + 1
        end
        T.truthy(#hidden.items <= #DATA.items)
        -- Do a few scenarios per callback, not 10,000 in one VISE frame.
        if i % 5 == 0 then T.wait(0) end
    end
    T.truthy(math.abs(clean / 10000 - m.clean_weight) < 0.012)
    T.truthy(soberWithClues > 0 and impairedWithoutClues > 0)
    T.equal(clean, 8556, "deterministic seed distribution")
end)

-- Draw-controlled scenarios: all facts originate from the real generator. Only
-- named draws are overridden; all other draws default to 0.99.
local function controlled(profile, opts, data, driving, personality)
    opts = opts or {}
    data = data or DATA
    local first = fixed(profile, 0.99)
    local draws = {first(), opts.bac or 0.5, opts.drug or 0.99}
    for _, item in ipairs(data.items) do
        local short = string.sub(item.id, #"lfr.evidence.item." + 1)
        table.insert(draws, opts.items and opts.items[short] and 0 or 0.99)
        table.insert(draws, opts.visible and opts.visible[short] and 0 or 0.99)
    end
    for _, clue in ipairs(data.clues) do
        local short = string.sub(clue.id, #"lfr.evidence.clue." + 1)
        table.insert(draws, opts.clues and opts.clues[short] or 0.99)
    end
    table.insert(draws, 0.99); table.insert(draws, 0.99)
    for _, test in ipairs(data.roadside_tests) do
        table.insert(draws, opts.refuse and opts.refuse[test.id] and 0 or 0.99)
        table.insert(draws, opts.fail and opts.fail[test.id] and 0 or 0.99)
    end
    table.insert(draws, opts.refuse and opts.refuse.breath and 0 or 0.99)
    local n = 0
    local e = engine(function() n = n + 1; return draws[n] or 0.5 end, data)
    if driving == nil then driving = true end
    return assert(e.begin(personality or FRIENDLY, driving))
end
local function noGrounds(c)
    local g = c.grounds()
    T.equal(g.person_probable_cause, false)
    T.equal(g.vehicle_probable_cause, false)
    T.equal(g.dui_suspected, false)
    T.equal(#g.reasons, 0)
end
local function bothGrounds(c, dui)
    local g = c.grounds()
    T.truthy(g.person_probable_cause and g.vehicle_probable_cause)
    T.equal(g.dui_suspected, dui)
    T.truthy(#g.reasons > 0)
    T.equal(c.permission("search_person", CONTACT).reason, "probable_cause")
    T.equal(c.permission("search_vehicle", CONTACT).reason, "probable_cause")
    T.equal(c.permission("search_person", {}).allowed, false)
end

T.test("roadside grounds: refused breath, drug impairment and unlucky sober driver", function()
    for _, profile in ipairs({"alcohol_over_limit", "possession_vehicle", "sober"}) do
        local c = controlled(profile, {
            drug = 0, clues = {red_eyes = 0}, fail = {eye = true, walk_turn = true},
            refuse = {breath = profile == "alcohol_over_limit"},
        })
        noGrounds(c) -- hidden impairment, clues, objects alone do not give grounds
        local breath = c.test("breath")
        if profile == "alcohol_over_limit" then T.equal(breath.status, "refused")
        else T.equal(breath.bac, 0) end
        noGrounds(c)
        T.equal(c.test("eye").result, "clues_present")
        T.equal(c.test("walk_turn").result, "clues_present")
        noGrounds(c) -- no observation yet
        T.equal(#c.findings(), 0)
        local obs = c.observe(true)
        T.equal(#obs.clues, 1)
        obs.clues[1].label = "tampered"
        bothGrounds(c, true)
        local f = c.findings()
        T.equal(#f, 1)
        T.equal(f[1].source, "roadside")
        T.equal(f[1].offense_id, "lfr.offense.dui")
        T.equal(f[1].conviction, false)
        T.truthy(string.find(f[1].evidence, "eye, walk_turn", 1, true))
        T.truthy(string.find(f[1].evidence, "Red or watery eyes", 1, true))
        T.truthy(string.find(f[1].evidence, profile == "alcohol_over_limit" and "refused" or "0.000", 1, true))
        T.equal(c.search("search_vehicle", CONTACT).improper, false)
        T.equal(c.search("search_person", CONTACT).improper, false)
        T.wait(0)
    end
end)

T.test("agreeing to try a balance test never records it or grants a search", function()
    local c = controlled("alcohol_over_limit", {
        clues = {red_eyes = 0}, fail = {eye = true, walk_turn = true}, refuse = {one_leg = true},
    })
    c.observe(true); c.test("eye")
    local before = c.summary()
    T.truthy(c.acceptsTest("walk_turn")); T.truthy(c.acceptsTest("walk_turn"))
    T.equal(c.acceptsTest("one_leg"), false); T.equal(c.acceptsTest("unknown"), false)
    T.equal(c.summary(), before); T.equal(#c.findings(), 0); noGrounds(c)
    T.equal(c.test("one_leg").status, "refused"); noGrounds(c)
    T.equal(c.test("walk_turn").result, "clues_present"); bothGrounds(c, true)
    c.close(); T.equal(c.acceptsTest("walk_turn"), false)
end)

T.test("grounds thresholds, order, refusals and one DUI finding", function()
    local full = {clues = {red_eyes = 0}, fail = {eye = true, walk_turn = true}}
    local c = controlled("alcohol_over_limit", full)
    c.observe(true); c.test("eye"); c.test("eye")
    noGrounds(c) -- one distinct roadside test, even after repeating it
    c.test("walk_turn")
    bothGrounds(c, true)
    T.equal(c.findings()[1].source, "roadside")
    c.test("breath")
    T.equal(#c.findings(), 1)
    T.truthy(string.find(c.findings()[1].evidence, "at/above", 1, true))
    T.wait(0)
    local reversed = controlled("alcohol_over_limit", full)
    reversed.test("breath")
    T.equal(reversed.findings()[1].source, "breath")
    bothGrounds(reversed, true)
    reversed.test("eye"); reversed.test("walk_turn"); reversed.observe(true)
    T.truthy(same(c.findings(), reversed.findings()))
    T.equal(#c.findings(), 1)
    T.wait(0)
    local low = controlled("sober", full)
    low.observe(true); low.test("eye"); low.test("walk_turn")
    low.test("breath")
    T.equal(#low.findings(), 1)
    T.truthy(string.find(low.findings()[1].evidence, "below", 1, true))
    for _, row in ipairs({
        {opts = {fail = full.fail}}, -- zero observed clues
        {opts = full, driving = false}, -- driving not observed
        {opts = {clues = full.clues, fail = full.fail, refuse = {walk_turn = true}}},
        {opts = {refuse = {eye = true, walk_turn = true, one_leg = true, breath = true}}},
    }) do
        T.wait(0)
        local missing = controlled("alcohol_over_limit", row.opts, nil, row.driving)
        missing.observe(true)
        missing.test("eye"); missing.test("walk_turn"); missing.test("one_leg")
        if row.opts.refuse and row.opts.refuse.breath then missing.test("breath") end
        noGrounds(missing)
        T.equal(#missing.findings(), 0)
    end
    -- Both cutoffs really come from content rather than hardcoded numbers.
    T.wait(0)
    local cfg = copy(DATA)
    cfg.dui_min_roadside_tests = 3; cfg.dui_min_observed_clues = 2
    local stricter = controlled("sober", full, cfg)
    stricter.observe(true); stricter.test("eye"); stricter.test("walk_turn")
    noGrounds(stricter)
    T.wait(0)
    local enough = controlled("sober", {clues = {red_eyes = 0, shaking_hands = 0},
        fail = {eye = true, walk_turn = true, one_leg = true}}, cfg)
    enough.observe(true); enough.test("eye"); enough.test("walk_turn")
    noGrounds(enough)
    enough.test("one_leg"); bothGrounds(enough, true)
end)

T.test("only visible open alcohol or properly recovered confirmed illegal items establish item grounds", function()
    local visible = controlled("open_container", {visible = {open_beer = true}})
    noGrounds(visible)
    visible.observe(true)
    T.truthy(visible.grounds().vehicle_probable_cause)
    T.equal(visible.grounds().person_probable_cause, false)
    T.equal(visible.permission("search_vehicle", CONTACT).reason, "probable_cause")
    T.wait(0)
    local sealed = controlled("sober", {items = {sealed_beer = true}, visible = {sealed_beer = true}})
    sealed.observe(true); noGrounds(sealed)
    T.wait(0)
    local unseen = controlled("open_container")
    unseen.observe(true); noGrounds(unseen)
    T.wait(0)
    local illegal = controlled("possession")
    local item = itemByCheck(illegal.search("search_person", PC).items, "substance")
    noGrounds(illegal)
    T.equal(illegal.inspect(item.slot, false), nil)
    noGrounds(illegal)
    T.equal(illegal.inspect(item.slot, true).offense_id, "lfr.offense.drug_possession")
    bothGrounds(illegal, false)
    T.wait(0)
    local bad = controlled("possession")
    local badItem = itemByCheck(bad.search("search_person", CONTACT).items, "substance")
    T.truthy(bad.inspect(badItem.slot, true).improper)
    noGrounds(bad)
    T.wait(0)
    local legal = controlled("sober", {items = {lawful_firearm = true}})
    local gun = itemByCheck(legal.search("pat_down", PC).items, "carry")
    T.equal(legal.inspect(gun.slot, true).offense_id, nil)
    noGrounds(legal)
end)

T.test("first actual recovery fixes provenance independent of subsequent search and inspection order", function()
    for _, inspectFirst in ipairs({true, false}) do
        local c = controlled("prohibited_carry")
        local first = itemByCheck(c.search("pat_down", PC).items, "carry")
        T.equal(first.improper, false)
        if inspectFirst then
            T.equal(c.inspect(first.slot, true).improper, false)
            bothGrounds(c, false) -- lawfully contacted search would now be authorized
        end
        local second = c.search("search_person", inspectFirst and {} or CONTACT)
        T.truthy(second.improper)
        local again = itemByCheck(second.items, "carry")
        T.equal(again.slot, first.slot)
        T.equal(again.improper, false)
        T.equal(again.source, "pat_down")
        T.equal(c.inspect(first.slot, true).improper, false)
        T.equal(c.findings()[1].improper, false)
        T.truthy(string.find(c.summary(), "improper=1", 1, true))
        T.wait(0)
        local bad = controlled("prohibited_carry")
        local badGun = itemByCheck(bad.search("pat_down", CONTACT).items, "carry")
        if inspectFirst then T.truthy(bad.inspect(badGun.slot, true).improper) end
        local properSearch = bad.search("search_person", PC)
        T.equal(properSearch.improper, false)
        T.truthy(itemByCheck(properSearch.items, "carry").improper)
        T.truthy(bad.inspect(badGun.slot, true).improper)
        noGrounds(bad)
        T.wait(0)
        local window = controlled("possession_vehicle", {visible = {controlled_packet_vehicle = true}})
        local seen = itemByCheck(window.observe(true).items, "substance")
        noGrounds(window)
        if inspectFirst then window.inspect(seen.slot, true); noGrounds(window) end
        T.truthy(window.search("plain_view", CONTACT, seen.slot).improper)
        T.truthy(window.inspect(seen.slot, true).improper)
        T.truthy(window.findings()[1].improper)
        T.equal(#window.findings(), 1)
        noGrounds(window)
        T.wait(0)
    end
end)

T.test("vehicle alternatives share labels, vary legality, visibility and correct scopes", function()
    for _, row in ipairs({
        {profile = "possession_vehicle", illegal = "controlled_packet_vehicle", legal = "medicine_vehicle",
            check = "substance", offense = "lfr.offense.drug_possession"},
        {profile = "prohibited_carry_vehicle", illegal = "prohibited_firearm_vehicle", legal = "lawful_firearm_vehicle",
            check = "carry", offense = "lfr.offense.unlawful_concealed_firearm"},
    }) do
        local a = controlled(row.profile, {items = {[row.legal] = true}, visible = {[row.illegal] = true}})
        T.wait(0)
        local b = controlled("sober", {items = {[row.legal] = true}, visible = {[row.legal] = true}})
        local illegal = itemByCheck(a.observe(true).items, row.check)
        local legal = itemByCheck(b.observe(true).items, row.check)
        T.truthy(same(illegal, legal)) -- public item views indistinguishable
        noGrounds(a); noGrounds(b)
        T.equal(#a.search("pat_down", PC).items, 0)
        T.equal(#a.search("search_person", PC).items, 0)
        local av = a.search("search_vehicle", PC)
        local bv = b.search("search_vehicle", PC)
        T.equal(#av.items, 1); T.equal(#bv.items, 1)
        T.equal(a.inspect(illegal.slot, true).offense_id, row.offense)
        bothGrounds(a, false)
        T.equal(b.inspect(legal.slot, true).offense_id, nil)
        noGrounds(b)
        T.wait(0)
        local hidden = controlled(row.profile)
        T.equal(#hidden.observe(true).items, 0)
        T.equal(#hidden.search("search_vehicle", PC).items, 1)
        T.wait(0)
    end
end)

T.test("dialogue rotates seeded variants independently without further RNG", function()
    local random, locked = seeded(722), false
    local c = engine(function() assert(not locked, "RNG after begin"); return random() end).begin(FRIENDLY, true)
    local twin = engine(seeded(722)).begin(FRIENDLY, true)
    locked = true
    local first = c.line("test_agree")
    T.equal(first.id, twin.line("test_agree").id)
    local other = c.line("test_refuse")
    local second = c.line("test_agree")
    local third = c.line("test_agree")
    T.truthy(first.id ~= second.id and second.id ~= third.id and first.id ~= third.id)
    T.equal(c.line("test_agree").id, first.id)
    T.truthy(c.line("test_refuse").id ~= other.id)
    T.equal(c.summary(), "e1")
end)

T.test("nervous innocent bonus mainly affects hands, not slurred speech or eyes", function()
    local opts = {clues = {slurred_speech = 0.08, red_eyes = 0.17, shaking_hands = 0.19, slow_responses = 0.15}}
    local nervous = controlled("sober", opts, nil, true, NERVOUS).observe(true).clues
    local friendly = controlled("sober", opts, nil, true, FRIENDLY).observe(true).clues
    T.equal(#nervous, 1); T.equal(nervous[1].id, "lfr.evidence.clue.shaking_hands")
    T.equal(#friendly, 0)
end)

T.test("an exterior indication is limited to the vehicle and never identifies a slot or proves a charge", function()
    for _, profile in { "possession", "possession_vehicle", "sober", "stolen_property" } do
        local c = controlled(profile, { items = { medicine_vehicle = true } })
        T.equal(c.vehicle_scent(), profile == "possession_vehicle")
        T.equal(#c.findings(), 0)
        T.equal(c.permission("search_vehicle", CONTACT).allowed, false)
        T.equal(c.permission("search_person", CONTACT).allowed, false)
        c.close()
        T.equal(c.vehicle_scent(), nil)
    end
end)

T.test("props and acting cues cannot recover evidence or create grounds before completion", function()
    local c = controlled("possession_vehicle")
    local before = c.summary()
    T.equal(c.vehicleProps(CONTACT), nil)
    local props = c.vehicleProps(PC)
    T.equal(props[1], "Small unmarked packet")
    props[1] = "tampered"
    T.equal(c.vehicleProps(PC)[1], "Small unmarked packet")
    T.equal(c.inspect("item.1", true), nil)
    T.equal(c.summary(), before)
    noGrounds(c)
    T.equal(#c.findings(), 0)
    local result = c.search("search_vehicle", PC)
    T.equal(result.already_done, false)
    T.equal(result.items[1].label, "Small unmarked packet")
    T.equal(c.inspect(result.items[1].slot, true).improper, false)
    T.equal(#c.findings(), 1)
    c.close()
    T.equal(c.vehicleProps(PC), nil)
    local d = controlled("alcohol_over_limit", { fail = { eye = true }, refuse = { one_leg = true } })
    local old = d.summary()
    T.equal(d.testScene("eye"), "eye_signs")
    T.equal(d.testScene("breath"), "breath")
    T.equal(d.testScene("one_leg"), nil)
    T.equal(d.testScene("unknown"), nil)
    T.equal(d.summary(), old)
    T.equal(#d.findings(), 0)
    noGrounds(d)
    d.close()
    T.equal(d.testScene("eye"), nil)
end)
