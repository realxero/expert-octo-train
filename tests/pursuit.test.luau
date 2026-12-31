--!nonstrict
local T = require("vise_test")
local Content = require("lfr/pursuit/content")
local Intent = require("lfr/pursuit/intent")
local Pursuit = require("lfr/pursuit/pursuit")
-- BEGIN GENERATED FIXTURE (tests/pursuit-content.py)
local DATA={
    schema_version=1,
    notes={
        "Fictional gameplay tuning only; no finding is a conviction. Hidden intent is not evidence.",
        "Absolute base probabilities per personality; mutually exclusive flee/resist draws; risk multipliers stack, then combined chance is capped.",
        "Calibration contexts describe the synthetic test population only; the host provides actual facts per stop.",
        "Every chance and duration is selected at contact start. Actions may delay, trigger or suppress that intent but cannot redraw it.",
        "Seconds, metres, metres per second and normalized vehicle damage (0 intact, 1 unusable).",
        "Every moment has the same seeded 4–7 second response window; warning at a planned trigger is also noticed at the previous moment when that moment occurs. A successful calming choice there can avert the intent.",
        "At cuffing or transport, flight is always on foot. Vehicle context means the driver is at the wheel of their own car.",
        "Idle contact is untimed; active response and chase states retain content limits. Visible surrender timeouts resolve as surrendered, not lost. A bad-frame grace period does not reset deadlines.",
        "Vehicle flight lasts 3 to 8 minutes unless disabled, continuously immobilized, lost or called off. Early immobilization leads to foot flight.",
        "Radio templates require every blank to be usable; otherwise rotate to a complete sentence with no blanks.",
    },
    personalities={
        {["personality_id"]="lfr.personality.friendly",["flee_chance"]=0.004,["resist_chance"]=0.005},
        {["personality_id"]="lfr.personality.nervous",["flee_chance"]=0.018,["resist_chance"]=0.018},
        {["personality_id"]="lfr.personality.hostile",["flee_chance"]=0.055,["resist_chance"]=0.055},
        {["personality_id"]="lfr.personality.reserved",["flee_chance"]=0.006,["resist_chance"]=0.008},
        {["personality_id"]="lfr.personality.hurried",["flee_chance"]=0.023,["resist_chance"]=0.025},
        {["personality_id"]="lfr.personality.confused",["flee_chance"]=0.009,["resist_chance"]=0.014},
        {["personality_id"]="lfr.personality.charming",["flee_chance"]=0.009,["resist_chance"]=0.01},
        {["personality_id"]="lfr.personality.by_the_book",["flee_chance"]=0.003,["resist_chance"]=0.004},
    },
    risk_factors={
        {["fact"]="active_warrant",["flee_multiplier"]=18,["resist_multiplier"]=3},
        {["fact"]="suspended_license",["flee_multiplier"]=9,["resist_multiplier"]=1.6},
        {["fact"]="impaired",["flee_multiplier"]=14,["resist_multiplier"]=2.3},
        {["fact"]="illegal_item",["flee_multiplier"]=15,["resist_multiplier"]=2.5},
    },
    combined_chance_cap=0.6,
    moments={
        {["id"]="lights",["flee_weight"]=0.39,["resist_weight"]=0,["sign"]="lfr.pursuit.sign.mirror"},
        {["id"]="approach",["flee_weight"]=0.34,["resist_weight"]=0,["sign"]="lfr.pursuit.sign.gear"},
        {["id"]="step_out",["flee_weight"]=0.16,["resist_weight"]=0.45,["sign"]="lfr.pursuit.sign.silence"},
        {["id"]="cuffing",["flee_weight"]=0.08,["resist_weight"]=0.4,["sign"]="lfr.pursuit.sign.tense"},
        {["id"]="transport",["flee_weight"]=0.03,["resist_weight"]=0.15,["sign"]="lfr.pursuit.sign.glance"},
    },
    signs={
        {["id"]="lfr.pursuit.sign.mirror",["text_en"]="Keeps checking the mirrors."},
        {["id"]="lfr.pursuit.sign.gear",["text_en"]="Rests a hand on the gear lever."},
        {["id"]="lfr.pursuit.sign.silence",["text_en"]="Does not answer right away."},
        {["id"]="lfr.pursuit.sign.tense",["text_en"]="Tenses up and shifts their weight."},
        {["id"]="lfr.pursuit.sign.glance",["text_en"]="Keeps looking around."},
    },
    warning_chance_intent=0.58,
    warning_chance_innocent=0.09,
    choices={
        {["id"]="ask_again",["calm_chance"]=0.3,["delay_seconds"]=1.5,["trigger_on_failure"]=false},
        {["id"]="talk_down",["calm_chance"]=0.55,["delay_seconds"]=2,["trigger_on_failure"]=false},
        {["id"]="warn",["calm_chance"]=0.35,["delay_seconds"]=0,["trigger_on_failure"]=true},
        {["id"]="wait",["calm_chance"]=0.15,["delay_seconds"]=1,["trigger_on_failure"]=false},
        {["id"]="call_backup",["calm_chance"]=0.45,["delay_seconds"]=2,["trigger_on_failure"]=false},
    },
    duration_bands={
        {["id"]="short",["weight"]=0.6,["vehicle_seconds"]={180,240},["foot_seconds"]={12,20}},
        {["id"]="medium",["weight"]=0.28,["vehicle_seconds"]={241,360},["foot_seconds"]={21,32}},
        {["id"]="long",["weight"]=0.12,["vehicle_seconds"]={361,480},["foot_seconds"]={33,45}},
    },
    behavior={["risk_chance"]=0.18,["bail_chance"]=0.2,["hide_chance"]=0.15,["initial_delay_min"]=4,["initial_delay_max"]=7,["resistance_compliance_seconds"]=6,["stop_speed"]=1.0,["bail_damage"]=1,["lost_distance"]=90,["lost_visibility_seconds"]=7,["risk_relative_speed"]=3,["risk_distance"]=35,["stationary_seconds"]=60,["early_flight_seconds"]=180,["invalid_frame_grace_seconds"]=5},
    state_limits={["pending"]=14,["resisting"]=15,["vehicle_fleeing"]=480,["vehicle_slowing"]=18,["vehicle_stopped"]=12,["vehicle_bailing"]=14,["foot_running"]=45,["foot_tiring"]=8,["foot_hiding"]=15,["foot_giving_up"]=12},
    max_chase_seconds=540,
    offense_ids={["vehicle_flight"]="lfr.offense.fleeing",["obstruction"]="lfr.offense.resist_nonviolent"},
    calibration={
        {["id"]="clean",["weight"]=0.72,["facts"]={}},
        {["id"]="warrant",["weight"]=0.05,["facts"]={"active_warrant"}},
        {["id"]="suspended",["weight"]=0.08,["facts"]={"suspended_license"}},
        {["id"]="impaired",["weight"]=0.08,["facts"]={"impaired"}},
        {["id"]="illegal",["weight"]=0.07,["facts"]={"illegal_item"}},
    },
    lines={
        {["id"]="lfr.pursuit.line.start.officer.01",["speaker"]="officer",["situation"]="start",["text_en"]="Stop! Pull over now."},
        {["id"]="lfr.pursuit.line.start.officer.02",["speaker"]="officer",["situation"]="start",["text_en"]="Do not run. Stop where you are."},
        {["id"]="lfr.pursuit.line.start.officer.03",["speaker"]="officer",["situation"]="start",["text_en"]="Hold it. Stop moving."},
        {["id"]="lfr.pursuit.line.start.driver.01",["speaker"]="driver",["situation"]="start",["text_en"]="No, no, I can't do this."},
        {["id"]="lfr.pursuit.line.start.driver.02",["speaker"]="driver",["situation"]="start",["text_en"]="I'm not ready for this."},
        {["id"]="lfr.pursuit.line.start.driver.03",["speaker"]="driver",["situation"]="start",["text_en"]="Wait, just leave me alone!"},
        {["id"]="lfr.pursuit.line.start.radio.01",["speaker"]="radio",["situation"]="start",["text_en"]="Pursuit started near {street}."},
        {["id"]="lfr.pursuit.line.start.radio.02",["speaker"]="radio",["situation"]="start",["text_en"]="Driver fleeing in {vehicle}."},
        {["id"]="lfr.pursuit.line.start.radio.03",["speaker"]="radio",["situation"]="start",["text_en"]="Unit in pursuit. Heading {direction}."},
        {["id"]="lfr.pursuit.line.direction.officer.01",["speaker"]="officer",["situation"]="direction",["text_en"]="I still have sight of them."},
        {["id"]="lfr.pursuit.line.direction.officer.02",["speaker"]="officer",["situation"]="direction",["text_en"]="They're continuing ahead."},
        {["id"]="lfr.pursuit.line.direction.officer.03",["speaker"]="officer",["situation"]="direction",["text_en"]="I'm following at a distance."},
        {["id"]="lfr.pursuit.line.direction.driver.01",["speaker"]="driver",["situation"]="direction",["text_en"]="Why won't they leave me alone?"},
        {["id"]="lfr.pursuit.line.direction.driver.02",["speaker"]="driver",["situation"]="direction",["text_en"]="I need a second."},
        {["id"]="lfr.pursuit.line.direction.driver.03",["speaker"]="driver",["situation"]="direction",["text_en"]="This was a bad idea."},
        {["id"]="lfr.pursuit.line.direction.radio.01",["speaker"]="radio",["situation"]="direction",["text_en"]="Continuing {direction} near {street}."},
        {["id"]="lfr.pursuit.line.direction.radio.02",["speaker"]="radio",["situation"]="direction",["text_en"]="Vehicle update: {vehicle}, heading {direction}."},
        {["id"]="lfr.pursuit.line.direction.radio.03",["speaker"]="radio",["situation"]="direction",["text_en"]="Pursuit location update: {street}."},
        {["id"]="lfr.pursuit.line.giving_up.officer.01",["speaker"]="officer",["situation"]="giving_up",["text_en"]="Easy. Keep your hands visible."},
        {["id"]="lfr.pursuit.line.giving_up.officer.02",["speaker"]="officer",["situation"]="giving_up",["text_en"]="Stay still. We can finish this safely."},
        {["id"]="lfr.pursuit.line.giving_up.officer.03",["speaker"]="officer",["situation"]="giving_up",["text_en"]="All right. Don't make any sudden moves."},
        {["id"]="lfr.pursuit.line.giving_up.driver.01",["speaker"]="driver",["situation"]="giving_up",["text_en"]="Okay, okay! I'm done."},
        {["id"]="lfr.pursuit.line.giving_up.driver.02",["speaker"]="driver",["situation"]="giving_up",["text_en"]="I'm stopping. I give up."},
        {["id"]="lfr.pursuit.line.giving_up.driver.03",["speaker"]="driver",["situation"]="giving_up",["text_en"]="Please, I'm not running anymore."},
        {["id"]="lfr.pursuit.line.giving_up.radio.01",["speaker"]="radio",["situation"]="giving_up",["text_en"]="Driver appears to be surrendering near {street}."},
        {["id"]="lfr.pursuit.line.giving_up.radio.02",["speaker"]="radio",["situation"]="giving_up",["text_en"]="Suspect slowing down. Stand by."},
        {["id"]="lfr.pursuit.line.giving_up.radio.03",["speaker"]="radio",["situation"]="giving_up",["text_en"]="Possible surrender. No custody confirmation yet."},
        {["id"]="lfr.pursuit.line.bailing_out.officer.01",["speaker"]="officer",["situation"]="bailing_out",["text_en"]="Stop! Stay where I can see you."},
        {["id"]="lfr.pursuit.line.bailing_out.officer.02",["speaker"]="officer",["situation"]="bailing_out",["text_en"]="Driver is leaving the vehicle."},
        {["id"]="lfr.pursuit.line.bailing_out.officer.03",["speaker"]="officer",["situation"]="bailing_out",["text_en"]="Keep your hands where I can see them."},
        {["id"]="lfr.pursuit.line.bailing_out.driver.01",["speaker"]="driver",["situation"]="bailing_out",["text_en"]="I'm getting out!"},
        {["id"]="lfr.pursuit.line.bailing_out.driver.02",["speaker"]="driver",["situation"]="bailing_out",["text_en"]="I'm leaving the car."},
        {["id"]="lfr.pursuit.line.bailing_out.driver.03",["speaker"]="driver",["situation"]="bailing_out",["text_en"]="Okay, I'm out!"},
        {["id"]="lfr.pursuit.line.bailing_out.radio.01",["speaker"]="radio",["situation"]="bailing_out",["text_en"]="Driver out of {vehicle} near {street}."},
        {["id"]="lfr.pursuit.line.bailing_out.radio.02",["speaker"]="radio",["situation"]="bailing_out",["text_en"]="Driver has left the vehicle."},
        {["id"]="lfr.pursuit.line.bailing_out.radio.03",["speaker"]="radio",["situation"]="bailing_out",["text_en"]="Switching to a foot pursuit."},
        {["id"]="lfr.pursuit.line.lost.officer.01",["speaker"]="officer",["situation"]="lost",["text_en"]="I've lost visual contact."},
        {["id"]="lfr.pursuit.line.lost.officer.02",["speaker"]="officer",["situation"]="lost",["text_en"]="I can't see them anymore."},
        {["id"]="lfr.pursuit.line.lost.officer.03",["speaker"]="officer",["situation"]="lost",["text_en"]="They're out of sight."},
        {["id"]="lfr.pursuit.line.lost.driver.01",["speaker"]="driver",["situation"]="lost",["text_en"]="I can't hear them now."},
        {["id"]="lfr.pursuit.line.lost.driver.02",["speaker"]="driver",["situation"]="lost",["text_en"]="I don't know where they went."},
        {["id"]="lfr.pursuit.line.lost.driver.03",["speaker"]="driver",["situation"]="lost",["text_en"]="What a mess."},
        {["id"]="lfr.pursuit.line.lost.radio.01",["speaker"]="radio",["situation"]="lost",["text_en"]="Lost sight near {street}."},
        {["id"]="lfr.pursuit.line.lost.radio.02",["speaker"]="radio",["situation"]="lost",["text_en"]="Last known direction was {direction}."},
        {["id"]="lfr.pursuit.line.lost.radio.03",["speaker"]="radio",["situation"]="lost",["text_en"]="Visual contact lost. Last vehicle: {vehicle}."},
        {["id"]="lfr.pursuit.line.caught.officer.01",["speaker"]="officer",["situation"]="caught",["text_en"]="Stay still. You're in custody."},
        {["id"]="lfr.pursuit.line.caught.officer.02",["speaker"]="officer",["situation"]="caught",["text_en"]="It's over. Don't move."},
        {["id"]="lfr.pursuit.line.caught.officer.03",["speaker"]="officer",["situation"]="caught",["text_en"]="All right, you're detained."},
        {["id"]="lfr.pursuit.line.caught.driver.01",["speaker"]="driver",["situation"]="caught",["text_en"]="I'm done. Please."},
        {["id"]="lfr.pursuit.line.caught.driver.02",["speaker"]="driver",["situation"]="caught",["text_en"]="Okay. I'm not moving."},
        {["id"]="lfr.pursuit.line.caught.driver.03",["speaker"]="driver",["situation"]="caught",["text_en"]="I messed up, I know."},
        {["id"]="lfr.pursuit.line.caught.radio.01",["speaker"]="radio",["situation"]="caught",["text_en"]="Suspect in custody near {street}."},
        {["id"]="lfr.pursuit.line.caught.radio.02",["speaker"]="radio",["situation"]="caught",["text_en"]="One detained. Pursuit concluded."},
        {["id"]="lfr.pursuit.line.caught.radio.03",["speaker"]="radio",["situation"]="caught",["text_en"]="Custody confirmed. No further pursuit."},
        {["id"]="lfr.pursuit.line.called_off.officer.01",["speaker"]="officer",["situation"]="called_off",["text_en"]="I'm ending the pursuit."},
        {["id"]="lfr.pursuit.line.called_off.officer.02",["speaker"]="officer",["situation"]="called_off",["text_en"]="We're not continuing this chase."},
        {["id"]="lfr.pursuit.line.called_off.officer.03",["speaker"]="officer",["situation"]="called_off",["text_en"]="Disengaging now."},
        {["id"]="lfr.pursuit.line.called_off.driver.01",["speaker"]="driver",["situation"]="called_off",["text_en"]="They're backing off."},
        {["id"]="lfr.pursuit.line.called_off.driver.02",["speaker"]="driver",["situation"]="called_off",["text_en"]="It's over?"},
        {["id"]="lfr.pursuit.line.called_off.driver.03",["speaker"]="driver",["situation"]="called_off",["text_en"]="I need to calm down."},
        {["id"]="lfr.pursuit.line.called_off.radio.01",["speaker"]="radio",["situation"]="called_off",["text_en"]="Pursuit called off near {street}."},
        {["id"]="lfr.pursuit.line.called_off.radio.02",["speaker"]="radio",["situation"]="called_off",["text_en"]="Unit disengaging. Last direction: {direction}."},
        {["id"]="lfr.pursuit.line.called_off.radio.03",["speaker"]="radio",["situation"]="called_off",["text_en"]="Pursuit terminated. Stand by for details."},
        {["id"]="lfr.pursuit.line.start.radio.04",["speaker"]="radio",["situation"]="start",["text_en"]="Pursuit in progress. Stand by."},
        {["id"]="lfr.pursuit.line.start.radio.05",["speaker"]="radio",["situation"]="start",["text_en"]="Driver is fleeing. Units, be advised."},
        {["id"]="lfr.pursuit.line.direction.radio.04",["speaker"]="radio",["situation"]="direction",["text_en"]="Pursuit remains active."},
        {["id"]="lfr.pursuit.line.direction.radio.05",["speaker"]="radio",["situation"]="direction",["text_en"]="Continuing pursuit. Location update pending."},
        {["id"]="lfr.pursuit.line.lost.radio.04",["speaker"]="radio",["situation"]="lost",["text_en"]="Suspect no longer in sight."},
        {["id"]="lfr.pursuit.line.lost.radio.05",["speaker"]="radio",["situation"]="lost",["text_en"]="Lost visual contact."},
        {["id"]="lfr.pursuit.line.called_off.radio.04",["speaker"]="radio",["situation"]="called_off",["text_en"]="Unit ending pursuit."},
    },
}
local OFFENSES={{["id"]="lfr.offense.speeding"},{["id"]="lfr.offense.red_light"},{["id"]="lfr.offense.stop_sign"},{["id"]="lfr.offense.careless_driving"},{["id"]="lfr.offense.unsafe_lane_change"},{["id"]="lfr.offense.no_signal"},{["id"]="lfr.offense.following_close"},{["id"]="lfr.offense.wrong_way"},{["id"]="lfr.offense.failure_yield"},{["id"]="lfr.offense.pedestrian_yield"},{["id"]="lfr.offense.move_over"},{["id"]="lfr.offense.school_bus"},{["id"]="lfr.offense.seat_belt"},{["id"]="lfr.offense.texting"},{["id"]="lfr.offense.headlights"},{["id"]="lfr.offense.defective_lamps"},{["id"]="lfr.offense.illegal_parking"},{["id"]="lfr.offense.open_container"},{["id"]="lfr.offense.expired_registration"},{["id"]="lfr.offense.license_not_carried"},{["id"]="lfr.offense.no_insurance_proof"},{["id"]="lfr.offense.reckless_driving"},{["id"]="lfr.offense.street_racing"},{["id"]="lfr.offense.dui"},{["id"]="lfr.offense.no_license"},{["id"]="lfr.offense.suspended_license"},{["id"]="lfr.offense.hit_run_property"},{["id"]="lfr.offense.hit_run_injury"},{["id"]="lfr.offense.fleeing"},{["id"]="lfr.offense.assault"},{["id"]="lfr.offense.battery"},{["id"]="lfr.offense.aggravated_battery"},{["id"]="lfr.offense.petit_theft"},{["id"]="lfr.offense.vehicle_theft"},{["id"]="lfr.offense.burglary"},{["id"]="lfr.offense.trespass"},{["id"]="lfr.offense.criminal_mischief"},{["id"]="lfr.offense.resist_nonviolent"},{["id"]="lfr.offense.resist_violent"},{["id"]="lfr.offense.disorderly"},{["id"]="lfr.offense.drug_possession"},{["id"]="lfr.offense.unlawful_concealed_firearm"},{["id"]="lfr.offense.false_name"},{["id"]="lfr.offense.no_insurance_coverage"},{["id"]="lfr.offense.suspended_license_unaware"},{["id"]="lfr.offense.armed_robbery"},{["id"]="lfr.offense.reckless_discharge"},{["id"]="lfr.offense.unlawful_restraint"}}
local PERSONALITIES={{["id"]="lfr.personality.friendly",["spawn_weight"]=24},{["id"]="lfr.personality.nervous",["spawn_weight"]=18},{["id"]="lfr.personality.hostile",["spawn_weight"]=5},{["id"]="lfr.personality.reserved",["spawn_weight"]=15},{["id"]="lfr.personality.hurried",["spawn_weight"]=14},{["id"]="lfr.personality.confused",["spawn_weight"]=10},{["id"]="lfr.personality.charming",["spawn_weight"]=8},{["id"]="lfr.personality.by_the_book",["spawn_weight"]=6}}
-- END GENERATED FIXTURE

local FRIENDLY = "lfr.personality.friendly"
local HOSTILE = "lfr.personality.hostile"
local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end
local function same(a,b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k,v in pairs(a) do if not same(v,b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local function seeded(seed)
    return function()
        seed = seed * 16807 % 2147483647
        return (seed - 1) / 2147483646
    end
end
local function controlled(kind, moment, opts, config)
    opts = opts or {}
    config = config or DATA
    -- Select midpoints from the current content, not hardcoded probabilities.
    local f, r
    for _, row in ipairs(config.personalities) do
        if row.personality_id == FRIENDLY then f=row.flee_chance; r=row.resist_chance; break end
    end
    assert(f and r)
    if f+r>config.combined_chance_cap then
        local scale=config.combined_chance_cap/(f+r)
        f*=scale; r*=scale
    end
    local first = kind == "flee" and f/2 or kind == "resist" and f+r/2 or (1+f+r)/2
    local second = .5
    if kind ~= "comply" then
        local total = 0
        for _, m in ipairs(config.moments) do
            local w = kind == "flee" and m.flee_weight or m.resist_weight
            if m.id == moment then assert(w > 0); second = total + w/2; break end
            total += w
        end
    end
    local draws = {first, second}
    for i=1,5 do table.insert(draws, opts.signs and opts.signs[i] and 0 or .99) end
    for _, ch in ipairs(config.choices) do table.insert(draws, opts.calm and opts.calm[ch.id] and 0 or .99) end
    table.insert(draws, opts.delay_roll or 0) -- configurable point within the response window
    table.insert(draws, opts.band or 0) -- short
    table.insert(draws, 0); table.insert(draws, 0)
    table.insert(draws, opts.risk and 0 or .99)
    table.insert(draws, opts.bail and 0 or .99)
    table.insert(draws, opts.hide and 0 or .99)
    local n=0
    return function() n+=1; return draws[n] or .5 end
end
local function frame(changes)
    local f = {distance=20, driver_speed=12, officer_speed=10, visible=true, damage=0, in_vehicle=true}
    for k,v in pairs(changes or {}) do f[k]=v end
    return f
end
local function make(kind, moment, opts, config)
    local now, locked = 100, false
    local rng = controlled(kind, moment, opts, config)
    local engine, err = Pursuit.new(function() return now end, function()
        assert(not locked, "RNG after begin")
        return rng()
    end, config or DATA, OFFENSES, PERSONALITIES)
    assert(engine, err)
    local c = assert(engine.begin(FRIENDLY, {}))
    locked = true
    local function jump(seconds, changes)
        now += seconds
        return c.tick(frame(changes))
    end
    local function untilLimit(changes)
        local deadline = assert(c.status().state_deadline)
        now = deadline
        return c.tick(frame(changes))
    end
    local function activate(stage, inVehicle)
        T.equal(c.advance(stage, inVehicle).state, "pending")
        local b=(config or DATA).behavior
        local wait=b.initial_delay_min+((opts and opts.delay_roll) or 0)*(b.initial_delay_max-b.initial_delay_min)
        return jump(wait, {in_vehicle=inVehicle})
    end
    return c,jump,untilLimit,activate,function(t) now=t end
end

T.test("pursuit content validates actual catalog, copies inputs and refuses invalid rows", function()
    local m,err=Content.load(DATA,OFFENSES,PERSONALITIES)
    T.truthy(m,err)
    T.equal(#m.moments,5); T.equal(#m.line_keys,21)
    local bad = {
        function(d) d.schema_version=9 end,
        function(d) d.personalities[1].flee_chance=-1 end,
        function(d) d.personalities[2].personality_id=d.personalities[1].personality_id end,
        function(d) table.remove(d.personalities) end,
        function(d) d.risk_factors[1].flee_multiplier=0 end,
        function(d) d.risk_factors[1].fact="unknown" end,
        function(d) d.combined_chance_cap=.9 end,
        function(d) d.moments[1].flee_weight=.1 end,
        function(d) d.moments[1].resist_weight=.1 end,
        function(d) d.moments[1].sign="lfr.pursuit.sign.missing" end,
        function(d) d.choices[1].trigger_on_failure="yes" end,
        function(d) d.duration_bands[1].foot_seconds={30,2} end,
        function(d) d.state_limits.foot_running=1 end,
        function(d) d.behavior.initial_delay_max=999 end,
        function(d) d.offense_ids.vehicle_flight="lfr.offense.missing" end,
        function(d) d.lines[1].id=d.lines[2].id end,
        function(d) d.lines[1].text_en="{street}" end,
        function(d) d.lines[7].text_en="Report {unit}" end,
        function(d) d.lines[1].text_en=string.rep("x",161) end,
        function(d) d.calibration[1].weight=.1 end,
        function(d) d.behavior.stationary_seconds=0 end,
        function(d) d.behavior.invalid_frame_grace_seconds=-1 end,
        function(d)
            for _, line in ipairs(d.lines) do
                if line.speaker=="radio" and line.situation=="direction" then line.text_en="Heading {direction}." end
            end
        end,
    }
    for _, mutate in ipairs(bad) do
        local d=copy(DATA); mutate(d)
        local model, reason=Content.load(d,OFFENSES,PERSONALITIES)
        T.equal(model,nil); T.truthy(type(reason)=="string" and #reason>0)
        T.wait(0)
    end
    local clone=copy(DATA)
    local e=assert(Pursuit.new(function() return 100 end,controlled("flee","lights"),clone,OFFENSES,PERSONALITIES))
    clone.personalities[1].flee_chance=0
    clone.moments[1].flee_weight=0
    T.equal(e.begin(FRIENDLY,{}).advance("lights",true).state,"pending")
    T.equal(e.begin("missing",{}),nil)
    T.equal(e.begin(FRIENDLY,{impaired="yes"}),nil)
    local invalid=assert(Pursuit.new(function() return 100 end,function() return 1 end,DATA,OFFENSES,PERSONALITIES))
    T.equal(invalid.begin(FRIENDLY,{}),nil)
end)

T.test("seed replay and immutable hidden plan; ordinary response windows do not leak intent", function()
    local m=assert(Content.load(DATA,OFFENSES,PERSONALITIES))
    local a=Intent.generate(m,HOSTILE,{active_warrant=true},seeded(451))
    local b=Intent.generate(m,HOSTILE,{active_warrant=true},seeded(451))
    T.truthy(same(a,b))
    local c,jump,_,activate=make("flee","approach",{signs={[1]=true,[2]=true}})
    local quiet,_,_,quietActivate=make("comply","lights",{signs={[1]=true}})
    T.truthy(same(c.advance("lights",true),quiet.advance("lights",true)))
    T.truthy(same(c.signs(true),quiet.signs(true)))
    T.equal(#c.signs(false),0)
    local sign=c.signs(true)[1];sign.text_en="changed"
    T.truthy(c.signs(true)[1].text_en~="changed")
    T.equal(jump(DATA.behavior.initial_delay_min).state,"contact")
    T.equal(quietActivate("lights",true).state,"contact")
    T.equal(c.advance("lights",true).state,"contact")
    T.equal(c.advance("unknown",true),nil)
    T.equal(activate("approach",true).state,"vehicle_fleeing")
    T.equal(c.advance("step_out",false),nil)
    T.equal(#c.findings(),0)
    T.equal(#c.signs(true),0)
    T.wait(0)
    local noSigns,_,_,go=make("flee","lights")
    noSigns.advance("lights",true)
    T.equal(#noSigns.signs(true),0)
    T.equal(go("lights",true).state,"vehicle_fleeing")
    local skipped,_,_,skip=make("flee","lights")
    T.equal(skip("cuffing",false).state,"contact")
    T.equal(skipped.advance("approach",false),nil)
end)

T.test("all five intent moments, three resistance forms and bounded nonviolent choices", function()
    for i, m in ipairs(DATA.moments) do
        local c,_,_,activate=make("flee",m.id)
        T.equal(activate(m.id,i<=2).state,i<=2 and "vehicle_fleeing" or "foot_running")
        T.equal(#c.findings(),0)
        T.wait(0)
    end
    for _, row in ipairs({{"step_out","refusing_exit"},{"cuffing","struggling"},{"transport","pulling_away"}}) do
        local c,_,limit,activate=make("resist",row[1])
        local s=activate(row[1],false)
        T.equal(s.state,"resisting"); T.equal(s.resistance,row[2])
        T.equal(#s.choices,5)
        for _, choice in ipairs(DATA.choices) do
            local result=c.choose(choice.id)
            T.equal(result.state,"resisting")
            T.equal(c.choose(choice.id),nil)
        end
        T.equal(limit({in_vehicle=false}).state,"contact")
        T.truthy(string.find(c.summary(),"end=complied",1,true))
        T.wait(0)
    end
    local c,_,_,activate=make("resist","cuffing",{calm={call_backup=true}})
    activate("cuffing",false)
    T.equal(c.choose("call_backup").state,"contact")
    T.equal(c.advance("cuffing",false).state,"contact")
    T.equal(activate("transport",false).state,"contact")
end)

T.test("choices delay, trigger or talk down without changing the plan or renewing deadlines", function()
    local c,jump,limit=make("flee","lights")
    local pending=c.advance("lights",true)
    local expiry=pending.state_deadline
    T.equal(c.choose("ask_again").state,"pending")
    T.equal(c.choose("ask_again"),nil)
    T.equal(jump(DATA.behavior.initial_delay_min).state,"pending")
    T.equal(c.choose("wait").state_deadline,expiry)
    T.equal(c.choose("call_backup").state_deadline,expiry)
    T.equal(c.choose("talk_down").state_deadline,expiry)
    T.equal(limit().state,"vehicle_fleeing")
    T.wait(0)
    local warn,tick=make("flee","lights")
    warn.advance("lights",true)
    T.equal(warn.choose("warn").state,"pending")
    T.equal(tick(0).state,"vehicle_fleeing")
    T.wait(0)
    local calm,_,_,activate=make("flee","lights",{calm={talk_down=true}})
    calm.advance("lights",true)
    T.equal(calm.choose("talk_down").state,"contact")
    T.equal(activate("approach",true).state,"contact")
    T.equal(calm.summary(),"p1")
end)

T.test("vehicle pursuit: drive, risk, slow, stop, confirmed surrender and bail on actual exit", function()
    local c,jump,limit,activate=make("flee","lights",{risk=true})
    T.equal(activate("lights",true).action,"drive_off")
    T.equal(jump(.1,{officer_speed=5}).action,"take_risks")
    T.equal(jump(.1,{officer_speed=20}).action,"drive_off")
    T.equal(limit().state,"vehicle_slowing")
    T.equal(jump(1,{driver_speed=0}).state,"vehicle_stopped")
    T.equal(jump(1,{driver_speed=0,in_vehicle=false}).state,"vehicle_stopped")
    T.equal(c.status().terminal,false)
    local endState=jump(0,{driver_speed=0,surrendered=true})
    T.equal(endState.state,"ended");T.equal(endState.outcome,"surrendered")
    T.truthy(#c.summary()<=200)
    T.wait(0)
    local b,bTick,_,start=make("flee","approach",{bail=true})
    start("approach",true)
    T.equal(bTick(1,{damage=.9}).state,"vehicle_fleeing")
    T.equal(bTick(1,{damage=1}).state,"vehicle_bailing")
    T.equal(b.status().action,"slow_to_exit")
    T.equal(bTick(1,{driver_speed=0}).action,"exit_vehicle")
    T.equal(b.status().state,"vehicle_bailing")
    T.equal(bTick(1,{in_vehicle=false,driver_speed=4}).state,"foot_running")
    T.equal(bTick(1,{in_vehicle=false,caught=true}).state,"foot_caught")
    T.equal(b.status().outcome,"caught")
    T.wait(0)
    local timed,_,expire,go=make("flee","lights",{bail=true})
    go("lights",true)
    T.equal(expire().state,"vehicle_slowing")
    T.equal(expire().state,"vehicle_stopped")
    T.equal(expire().outcome,"surrendered")
    T.equal(timed.status().state,"ended")
end)

T.test("foot pursuit: running, tiring, giving up, hiding, loss, capture and call off", function()
    local c,jump,limit,activate=make("flee","step_out")
    activate("step_out",false)
    T.equal(limit({in_vehicle=false}).state,"foot_tiring")
    T.equal(limit({in_vehicle=false}).state,"foot_giving_up")
    T.equal(jump(1,{in_vehicle=false,surrendered=true}).outcome,"surrendered")
    T.equal(c.status().terminal,true)
    T.wait(0)
    local hidden,hTick,hLimit,hGo=make("flee","cuffing",{hide=true})
    hGo("cuffing",false)
    hLimit({in_vehicle=false})
    T.equal(hLimit({in_vehicle=false,visible=false}).state,"foot_hiding")
    T.equal(hTick(1,{in_vehicle=false,visible=true}).state,"foot_giving_up")
    T.equal(hTick(1,{in_vehicle=false,caught=true}).state,"foot_caught")
    T.wait(0)
    local lost,_,lLimit,lGo=make("flee","transport",{hide=true})
    lGo("transport",false); lLimit({in_vehicle=false})
    lLimit({in_vehicle=false,visible=false})
    T.equal(lLimit({in_vehicle=false,visible=false}).state,"foot_lost")
    T.equal(lost.status().outcome,"state_timeout")
    local off,_,_,oGo=make("flee","step_out")
    oGo("step_out",false)
    T.equal(off.close("called_off").outcome,"called_off")
    T.equal(off.close("death").outcome,"called_off")
end)

T.test("both modes have explicit capture, surrender, measured loss and cancellation", function()
    for _, vehicle in ipairs({true,false}) do
        for _, reason in ipairs({"caught","surrendered","called_off","lost","off_duty","death","reload","ownership_lost","stop_complete"}) do
            local c,tick,_,activate=make("flee",vehicle and "lights" or "step_out")
            activate(vehicle and "lights" or "step_out",vehicle)
            local s
            if reason=="lost" then
                tick(0,{in_vehicle=vehicle,distance=100,visible=false})
                s=tick(DATA.behavior.lost_visibility_seconds,{in_vehicle=vehicle,distance=100,visible=false})
                T.equal(s.state,vehicle and "vehicle_lost" or "foot_lost")
            elseif reason=="caught" or reason=="surrendered" then
                s=tick(0,{in_vehicle=vehicle,[reason]=true})
            else s=c.close(reason) end
            T.equal(s.outcome,reason)
            T.truthy(s.terminal)
            T.truthy(#c.summary()<=200)
            T.wait(0)
        end
    end
end)

T.test("state deadlines and global chase limit, sparse ticks, invalid time and bad telemetry", function()
    local c,_,limit,activate=make("flee","step_out")
    activate("step_out",false)
    for _, state in ipairs({"foot_running","foot_tiring","foot_giving_up"}) do
        T.equal(c.status().state,state)
        T.truthy(limit({in_vehicle=false}).state~=state)
    end
    T.equal(c.status().state,"ended")
    T.equal(c.status().outcome,"surrendered")
    local v,_,vLimit,vGo=make("flee","lights")
    vGo("lights",true);vLimit()
    vLimit({driver_speed=0})
    T.equal(v.status().state,"vehicle_stopped")
    T.equal(vLimit({driver_speed=0}).outcome,"surrendered")
    T.wait(0)
    local delayed,jump,_,go=make("flee","lights")
    go("lights",true)
    local expired=jump(DATA.max_chase_seconds+1)
    T.equal(expired.outcome,"chase_timeout"); T.equal(expired.state,"ended")
    T.wait(0)
    local bad,tick,_,badGo,setTime=make("flee","lights")
    badGo("lights",true);setTime(0)
    local result,err=tick(0)
    T.equal(result.outcome,"invalid_clock");T.equal(err,"invalid_clock")
    T.equal(bad.status().terminal,true)
    local malformed,mTick,_,mGo=make("flee","lights")
    mGo("lights",true)
    local r,why=mTick(1,{distance=0/0})
    T.equal(why,"invalid_frame");T.equal(r.state,"vehicle_fleeing")
    T.equal(malformed.status().terminal,false)
end)

T.test("findings require actual observed conduct and authority; no hidden facts, duplicate or invented charges", function()
    local c,tick,_,activate=make("flee","lights")
    activate("lights",true)
    local flags={flight_observed=true,lawful_order=true,aware=true,vehicle_eluding_context=true,identity_confirmed=true}
    for _, field in ipairs({"flight_observed","lawful_order","aware","vehicle_eluding_context","identity_confirmed"}) do
        local incomplete=copy(flags);incomplete[field]=false
        tick(0,incomplete);T.equal(#c.findings(),0)
    end
    tick(0,flags);tick(0,flags)
    T.equal(#c.findings(),1);T.equal(c.findings()[1].offense_id,"lfr.offense.fleeing")
    T.equal(c.findings()[1].conviction,false)
    local f=c.findings()[1];f.offense_id="changed";T.equal(c.findings()[1].offense_id,"lfr.offense.fleeing")
    T.wait(0)
    local foot,t,_,go=make("flee","step_out")
    go("step_out",false)
    t(0,{in_vehicle=false,flight_observed=true,lawful_order=true,aware=true,vehicle_eluding_context=true,identity_confirmed=true})
    T.equal(#foot.findings(),0)
    t(0,{in_vehicle=false,obstruction_observed=true,lawful_duty=false,identity_confirmed=true})
    T.equal(#foot.findings(),0)
    t(0,{in_vehicle=false,obstruction_observed=true,lawful_duty=true,identity_confirmed=true})
    T.equal(foot.findings()[1].offense_id,"lfr.offense.resist_nonviolent")
    T.wait(0)
    local res,rt,_,rGo=make("resist","step_out")
    rGo("step_out",true)
    rt(0,{lawful_duty=true,identity_confirmed=true})
    T.equal(#res.findings(),0)
    rt(0,{lawful_duty=true,identity_confirmed=true,obstruction_observed=true})
    T.equal(res.findings()[1].offense_id,"lfr.offense.resist_nonviolent")
    T.truthy(#res.summary()<=200)
end)

T.test("all dialogue groups rotate, skipping unusable templates and keeping complete alternatives", function()
    local c=make("comply","lights")
    local groups={}
    for _, line in ipairs(DATA.lines) do
        local key=line.speaker..":"..line.situation
        if not groups[key] then groups[key]={speaker=line.speaker,situation=line.situation,lines={}} end
        groups[key].lines[line.id]=line.text_en
    end
    for _, g in pairs(groups) do
        local last=nil
        local visited={}
        local count=0
        for _ in pairs(g.lines) do count+=1 end
        -- Complete values rotate through every original/new ID once.
        for _=1,count do
            local item=c.line(g.speaker,g.situation,{street="Ocean Drive",direction="north",vehicle="a blue sedan"})
            T.truthy(item.id~=last and not visited[item.id])
            visited[item.id]=true;last=item.id
            T.truthy(#item.text_en<=160 and not string.find(item.text_en,"[{}]"))
        end
        -- Missing, excessively long, malformed, then partial values. No fake
        -- location/direction/vehicle placeholders or repeated version.
        for _, values in ipairs({{}, {street=string.rep("x",500),direction="{bad}",vehicle=""}, {street="Ocean Drive"}, {direction="north"}, {vehicle="a blue sedan"}, {}}) do
            local item=c.line(g.speaker,g.situation,values)
            T.truthy(item.id~=last);last=item.id
            T.truthy(#item.text_en<=160 and not string.find(item.text_en,"[{}]"))
            T.equal(item.speaker,g.speaker);T.equal(item.situation,g.situation)
            local template=g.lines[item.id]
            if next(values)==nil or values.street==string.rep("x",500) then
                T.truthy(not string.find(template,"[{}]"))
                T.equal(item.text_en,template)
            end
        end
        local a=c.line(g.speaker,g.situation)
        local b=c.line(g.speaker,g.situation)
        T.truthy(a.id~=last and a.id~=b.id)
        T.wait(0)
    end
    T.equal(c.line("radio","unknown"),nil)
    T.equal(c.summary(),"p1")
end)

T.test("content-calibrated 10000 seeded plans, early flight and risk shares follow actual content", function()
    local m=assert(Content.load(DATA,OFFENSES,PERSONALITIES))
    local random=seeded(271828)
    local expected={flee=0,resist=0,comply=0,clean_flee=0,clean_resist=0,early=0,risky_early=0}
    local totalWeight=0
    local earlyWeight=m.moments[1].flee+m.moments[2].flee
    local cleanWeight=0
    for _,p in ipairs(PERSONALITIES) do totalWeight+=p.spawn_weight end
    local function selectRow(rows,weight,total)
        local left=random()*total
        for _,r in ipairs(rows) do left-=r[weight];if left<0 then return r end end
        return rows[#rows]
    end
    for _, ctx in ipairs(DATA.calibration) do
        local facts={};for _, k in ipairs(ctx.facts) do facts[k]=true end
        if #ctx.facts==0 then cleanWeight+=ctx.weight end
        for _,p in ipairs(PERSONALITIES) do
            local rates=Intent.rates(m,p.id,facts)
            local w=p.spawn_weight/totalWeight
            expected.flee+=w*ctx.weight*rates.flee
            expected.resist+=w*ctx.weight*rates.resist
            expected.early+=w*ctx.weight*rates.flee*earlyWeight
            if #ctx.facts==0 then
                expected.clean_flee+=w*ctx.weight*rates.flee
                expected.clean_resist+=w*ctx.weight*rates.resist
            else expected.risky_early+=w*ctx.weight*rates.flee*earlyWeight end
        end
    end
    expected.clean_flee/=cleanWeight; expected.clean_resist/=cleanWeight
    expected.comply=1-expected.flee-expected.resist
    local friendly=Intent.rates(m,FRIENDLY,{})
    T.truthy(friendly.flee+friendly.resist<.01)
    T.truthy(expected.risky_early>expected.early/2)
    for _, factor in ipairs(DATA.risk_factors) do
        local r=Intent.rates(m,FRIENDLY,{[factor.fact]=true})
        T.truthy(r.flee>friendly.flee and r.resist>friendly.resist)
    end
    local capped=Intent.rates(m,HOSTILE,{active_warrant=true,suspended_license=true,impaired=true,illegal_item=true})
    T.truthy(capped.flee+capped.resist<=DATA.combined_chance_cap+.000001)
    local counts={flee=0,resist=0,comply=0}
    local clean,cc,cr,short,signs,noSigns,early,riskyEarly=0,0,0,0,0,0,0,0
    local shortWeight=0
    for _, b in ipairs(DATA.duration_bands) do if b.id=="short" then shortWeight=b.weight end end
    for i=1,10000 do
        local p=selectRow(PERSONALITIES,"spawn_weight",totalWeight)
        local ctx=selectRow(DATA.calibration,"weight",1)
        local facts={};for _, k in ipairs(ctx.facts) do facts[k]=true end
        local plan=Intent.generate(m,p.id,facts,random)
        counts[plan.kind]+=1
        if #ctx.facts==0 then
            clean+=1
            if plan.kind=="flee" then cc+=1 elseif plan.kind=="resist" then cr+=1 end
        end
        if plan.kind=="flee" then
            if plan.band=="short" then short+=1 end
            if plan.signs[plan.moment] then signs+=1 else noSigns+=1 end
            if plan.moment<=2 then
                early+=1
                if #ctx.facts>0 then riskyEarly+=1 end
            end
        end
        if i%4==0 then T.wait(0) end
    end
    -- Tolerances scale with the content-derived probability and sample size,
    -- rather than locking a particular seed's exact counts into source.
    local function near(count,n,p)
        T.truthy(n>0)
        local tolerance=5*math.sqrt(p*(1-p)/n)+1/n
        T.truthy(math.abs(count/n-p)<=tolerance)
    end
    near(counts.flee,10000,expected.flee)
    near(counts.resist,10000,expected.resist)
    near(counts.comply,10000,expected.comply)
    near(cc,clean,expected.clean_flee)
    near(cr,clean,expected.clean_resist)
    near(early,10000,expected.early)
    near(riskyEarly,10000,expected.risky_early)
    T.truthy(riskyEarly>early/2)
    near(short,counts.flee,shortWeight)
    near(signs,counts.flee,DATA.warning_chance_intent)
    T.truthy(signs>0 and noSigns>0)
end)

T.test("visible stopped or giving-up drivers surrender at deadline; only unseen may be lost", function()
    for _, vehicle in ipairs({true,false}) do
        for _, visible in ipairs({true,false}) do
            local c,_,limit,go=make("flee",vehicle and "lights" or "step_out")
            go(vehicle and "lights" or "step_out",vehicle)
            if vehicle then
                limit()
                T.equal(limit({driver_speed=0,distance=3,visible=true}).state,"vehicle_stopped")
            else
                limit({in_vehicle=false})
                T.equal(limit({in_vehicle=false,visible=true}).state,"foot_giving_up")
            end
            local s=limit({in_vehicle=vehicle,visible=visible,distance=3,driver_speed=0})
            if visible then T.equal(s.state,"ended");T.equal(s.outcome,"surrendered")
            else T.equal(s.state,vehicle and "vehicle_lost" or "foot_lost");T.equal(s.outcome,"state_timeout") end
            T.truthy(s.terminal);T.equal(#c.findings(),0)
            T.wait(0)
        end
    end
end)

T.test("visible slowing and global chase expiry cannot report lost", function()
    for _, visible in ipairs({true,false}) do
        local c,_,limit,go=make("flee","lights")
        go("lights",true);T.equal(limit().state,"vehicle_slowing")
        local s=limit({distance=5,driver_speed=5,visible=visible})
        if visible then
            T.equal(s.state,"vehicle_stopped");T.equal(s.action,"stop")
            T.equal(limit({distance=5,driver_speed=0}).outcome,"surrendered")
        else T.equal(s.state,"vehicle_lost");T.equal(s.outcome,"state_timeout") end
        T.wait(0)
        for _, vehicle in ipairs({true,false}) do
            local other,tick,_,start=make("flee",vehicle and "lights" or "step_out")
            start(vehicle and "lights" or "step_out",vehicle)
            local ended=tick(DATA.max_chase_seconds,{visible=visible,in_vehicle=vehicle,distance=5})
            T.equal(ended.state,visible and "ended" or (vehicle and "vehicle_lost" or "foot_lost"))
            T.equal(ended.outcome,"chase_timeout")
            T.wait(0)
        end
    end
end)

T.test("custody stages always flee on foot and earlier stages require own-wheel context twice", function()
    for _, stage in ipairs({"cuffing","transport"}) do
        local c,_,_,go=make("flee",stage)
        local s=go(stage,true) -- deliberately erroneous prisoner-in-car context
        T.equal(s.state,"foot_running");T.equal(s.action,"run")
        T.truthy(string.find(c.summary(),"mode=foot",1,true))
        T.wait(0)
    end
    local a,tick=make("flee","approach")
    a.advance("approach",false)
    T.equal(tick(DATA.behavior.initial_delay_min,{in_vehicle=true}).state,"foot_running")
    local b,bTick=make("flee","approach")
    b.advance("approach",true)
    T.equal(bTick(DATA.behavior.initial_delay_min,{in_vehicle=false}).state,"foot_running")
end)

T.test("early warning, equal ordinary waiting time and a chance to calm before the trigger", function()
    for i=2,#DATA.moments do
        local previous,stage=DATA.moments[i-1].id,DATA.moments[i].id
        local c,tick,_,go=make("flee",stage,{signs={[i]=true},calm={talk_down=true}})
        c.advance(previous,true)
        -- The preceding sign was not drawn, but the trigger warning propagates.
        T.equal(#c.signs(true),1)
        T.equal(c.choose("talk_down").state,"contact")
        T.equal(go(stage,true).state,"contact")
        T.equal(c.summary(),"p1")
        T.wait(0)
    end
    local planned,aTick=make("flee","approach",{signs={[2]=true},delay_roll=.9})
    local ordinary,bTick=make("comply","approach",{signs={[1]=true},delay_roll=.9})
    T.truthy(same(planned.advance("lights",true),ordinary.advance("lights",true)))
    local wait=DATA.behavior.initial_delay_min+.9*(DATA.behavior.initial_delay_max-DATA.behavior.initial_delay_min)
    T.truthy(wait>=4 and wait<=7)
    T.equal(aTick(wait-.1).state,"pending")
    T.equal(bTick(wait-.1).state,"pending")
    T.equal(aTick(.2).state,"contact");T.equal(bTick(.2).state,"contact")
    T.truthy(DATA.state_limits.pending>=DATA.behavior.initial_delay_max+4)
end)

T.test("all three driving bands continue through 40 seconds, traffic and repairable damage", function()
    for i, roll in {0, .7, .99} do
        local c, tick, limit, go = make("flee", "lights", {band=roll, bail=true})
        local start = go("lights", true)
        local seconds = start.state_deadline - 100 - DATA.behavior.initial_delay_min
        T.equal(seconds, DATA.duration_bands[i].vehicle_seconds[1])
        T.truthy(seconds >= 180 and seconds <= 480)
        T.equal(tick(40, {damage=.99, driver_speed=24}).state, "vehicle_fleeing")
        tick(1, {driver_speed=0})
        T.equal(tick(40, {driver_speed=0}).state, "vehicle_fleeing")
        T.equal(tick(1, {driver_speed=25}).state, "vehicle_fleeing")
        T.equal(tick(1, {in_vehicle=false}).state, "foot_running")
        local back = tick(.2, {in_vehicle=true,driver_confirmed=true,driver_speed=28})
        T.equal(back.state, "vehicle_fleeing")
        T.equal(back.state_deadline, start.state_deadline)
        T.equal(limit().state, "vehicle_slowing")
        T.equal(tick(1, {driver_speed=0}).state, "vehicle_stopped")
        T.equal(tick(1, {driver_speed=0, surrendered=true}).outcome, "surrendered")
        T.wait(0)
    end
end)

T.test("stationary boxed-in car: early they always leave it, later by plan; movement resets timer", function()
    local threshold=DATA.behavior.stop_speed
    local duration=DATA.behavior.stationary_seconds
    for _, bail in ipairs({true,false}) do
        local c,tick,_,go=make("flee","lights",{bail=bail,band=.99})
        go("lights",true)
        T.equal(tick(0,{driver_speed=threshold}).state,"vehicle_fleeing")
        T.equal(tick(duration-.1,{driver_speed=threshold}).state,"vehicle_fleeing")
        T.equal(tick(.1,{driver_speed=threshold+1}).state,"vehicle_fleeing")
        T.equal(tick(0,{driver_speed=0}).state,"vehicle_fleeing")
        T.equal(tick(duration-.1,{driver_speed=0}).state,"vehicle_fleeing")
        local s=tick(.2,{driver_speed=0})
        T.equal(s.state,"vehicle_bailing")
        T.equal(s.action,"exit_vehicle")
        T.equal(#c.findings(),0)
        local late,lateTick,_,lateGo=make("flee","lights",{bail=bail,band=.99})
        lateGo("lights",true)
        lateTick(DATA.behavior.early_flight_seconds,{driver_speed=20})
        lateTick(.1,{driver_speed=0})
        s=lateTick(duration,{driver_speed=0})
        T.equal(s.state,bail and "vehicle_bailing" or "vehicle_stopped")
        T.equal(s.action,bail and "exit_vehicle" or "surrender")
        T.equal(late.status().terminal,false)
        T.wait(0)
    end
    local c,tick,_,go=make("flee","lights",{bail=false})
    go("lights",true)
    T.equal(tick(0,{damage=1,driver_speed=0}).state,"vehicle_bailing")
    T.equal(tick(.1,{in_vehicle=false,driver_speed=0}).state,"foot_running")
    c,tick,_,go=make("flee","lights",{bail=false,band=.99})
    go("lights",true)
    tick(DATA.behavior.early_flight_seconds,{driver_speed=20})
    T.equal(tick(0,{damage=1,driver_speed=0}).state,"vehicle_slowing")
    T.equal(tick(.1,{damage=1,driver_speed=0}).state,"vehicle_stopped")
    c,tick,_,go=make("flee","lights",{bail=false}) -- out of the car, however: they run
    go("lights",true)
    T.equal(tick(1,{in_vehicle=false,driver_speed=0}).state,"foot_running")
    T.equal(c.status().terminal,false)
end)

T.test("bad frames are tolerated briefly, never extend deadlines and cannot establish loss", function()
    local grace=DATA.behavior.invalid_frame_grace_seconds
    local c,tick,_,go=make("flee","lights",{band=.99})
    go("lights",true)
    local deadline=c.status().state_deadline
    local bad,err=tick(1,{distance=0/0})
    T.equal(err,"invalid_frame");T.equal(bad.state,"vehicle_fleeing")
    T.equal(bad.state_deadline,deadline)
    T.equal(tick(grace-.1,{distance=-1}).terminal,false)
    T.equal(tick(0).state,"vehicle_fleeing") -- recovered; grace starts over next time
    T.equal(tick(1,{distance=0/0}).terminal,false)
    local ended,why=tick(grace+.1,{distance=0/0})
    T.equal(why,"invalid_frame");T.equal(ended.state,"ended");T.equal(ended.outcome,"invalid_frame")
    T.equal(#c.findings(),0)
    T.wait(0)
    local p,pTick,pLimit,pGo=make("flee","lights")
    pGo("lights",true)
    local due=p.status().state_deadline
    local atLimit,why2=pLimit({distance=0/0})
    T.equal(why2,"invalid_frame");T.equal(atLimit.state,"vehicle_fleeing");T.equal(atLimit.state_deadline,due)
    T.equal(pTick(.1).state,"vehicle_slowing")
    T.wait(0)
    local timeout,tTick,_,tGo=make("flee","lights")
    tGo("lights",true)
    local capped=tTick(DATA.max_chase_seconds,{distance=0/0})
    T.equal(capped.state,"ended");T.equal(capped.outcome,"chase_timeout")
end)

T.test("chase choices request backup without resetting a deadline, and call off cleanly", function()
    for _, vehicle in ipairs({true,false}) do
        local c,_,_,go=make("flee",vehicle and "lights" or "step_out")
        local s=go(vehicle and "lights" or "step_out",vehicle)
        local choices={}
        for _, option in ipairs(s.choices) do choices[option.id]=option.possible[1] end
        T.equal(choices.call_backup,"request_backup");T.equal(choices.call_off,"called_off")
        local backup=c.choose("call_backup")
        T.truthy(same(backup,s))
        T.equal(c.choose("warn"),nil)
        T.equal(c.choose("call_off").outcome,"called_off")
        T.equal(#c.status().choices,0)
        T.wait(0)
    end
end)

T.test("long idle stop and prisoner transport do not expire ordinary contact", function()
    local c,tick,_,go=make("flee","transport")
    T.equal(c.status().state_deadline,nil)
    T.equal(tick(7200).state,"contact")
    T.equal(go("cuffing",false).state,"contact")
    T.equal(tick(24*60*60,{in_vehicle=false}).state,"contact")
    T.equal(c.status().state_deadline,nil)
    T.equal(go("transport",true).state,"foot_running")
end)
