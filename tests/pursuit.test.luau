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
    },
    personalities={
        {["personality_id"]="lfr.personality.friendly",["flee_chance"]=0.003,["resist_chance"]=0.006},
        {["personality_id"]="lfr.personality.nervous",["flee_chance"]=0.012,["resist_chance"]=0.018},
        {["personality_id"]="lfr.personality.hostile",["flee_chance"]=0.045,["resist_chance"]=0.055},
        {["personality_id"]="lfr.personality.reserved",["flee_chance"]=0.004,["resist_chance"]=0.008},
        {["personality_id"]="lfr.personality.hurried",["flee_chance"]=0.016,["resist_chance"]=0.025},
        {["personality_id"]="lfr.personality.confused",["flee_chance"]=0.006,["resist_chance"]=0.014},
        {["personality_id"]="lfr.personality.charming",["flee_chance"]=0.006,["resist_chance"]=0.01},
        {["personality_id"]="lfr.personality.by_the_book",["flee_chance"]=0.002,["resist_chance"]=0.004},
    },
    risk_factors={
        {["fact"]="active_warrant",["flee_multiplier"]=6,["resist_multiplier"]=3},
        {["fact"]="suspended_license",["flee_multiplier"]=2,["resist_multiplier"]=1.6},
        {["fact"]="impaired",["flee_multiplier"]=3,["resist_multiplier"]=2.3},
        {["fact"]="illegal_item",["flee_multiplier"]=4,["resist_multiplier"]=2.5},
    },
    combined_chance_cap=0.6,
    moments={
        {["id"]="lights",["flee_weight"]=0.34,["resist_weight"]=0,["sign"]="lfr.pursuit.sign.mirror"},
        {["id"]="approach",["flee_weight"]=0.26,["resist_weight"]=0,["sign"]="lfr.pursuit.sign.gear"},
        {["id"]="step_out",["flee_weight"]=0.22,["resist_weight"]=0.45,["sign"]="lfr.pursuit.sign.silence"},
        {["id"]="cuffing",["flee_weight"]=0.12,["resist_weight"]=0.4,["sign"]="lfr.pursuit.sign.tense"},
        {["id"]="transport",["flee_weight"]=0.06,["resist_weight"]=0.15,["sign"]="lfr.pursuit.sign.glance"},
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
        {["id"]="short",["weight"]=0.72,["vehicle_seconds"]={12,28},["foot_seconds"]={5,12}},
        {["id"]="medium",["weight"]=0.22,["vehicle_seconds"]={29,55},["foot_seconds"]={13,24}},
        {["id"]="long",["weight"]=0.06,["vehicle_seconds"]={56,85},["foot_seconds"]={25,40}},
    },
    behavior={["risk_chance"]=0.18,["bail_chance"]=0.2,["hide_chance"]=0.15,["initial_delay_min"]=1.5,["initial_delay_max"]=3.5,["resistance_compliance_seconds"]=6,["stop_speed"]=1.0,["bail_damage"]=0.78,["lost_distance"]=90,["lost_visibility_seconds"]=7,["risk_relative_speed"]=3,["risk_distance"]=35},
    state_limits={["contact"]=900,["pending"]=7,["resisting"]=15,["vehicle_fleeing"]=90,["vehicle_slowing"]=18,["vehicle_stopped"]=12,["vehicle_bailing"]=14,["foot_running"]=45,["foot_tiring"]=8,["foot_hiding"]=15,["foot_giving_up"]=12},
    max_chase_seconds=160,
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
    },
    calibration_expected={["flee"]=0.015589,["resist"]=0.01977149,["clean_flee"]=0.00917,["clean_resist"]=0.01457,["comply"]=0.96463951},
}
local OFFENSES={{["id"]="lfr.offense.speeding"},{["id"]="lfr.offense.red_light"},{["id"]="lfr.offense.stop_sign"},{["id"]="lfr.offense.careless_driving"},{["id"]="lfr.offense.unsafe_lane_change"},{["id"]="lfr.offense.no_signal"},{["id"]="lfr.offense.following_close"},{["id"]="lfr.offense.wrong_way"},{["id"]="lfr.offense.failure_yield"},{["id"]="lfr.offense.pedestrian_yield"},{["id"]="lfr.offense.move_over"},{["id"]="lfr.offense.school_bus"},{["id"]="lfr.offense.seat_belt"},{["id"]="lfr.offense.texting"},{["id"]="lfr.offense.headlights"},{["id"]="lfr.offense.defective_lamps"},{["id"]="lfr.offense.illegal_parking"},{["id"]="lfr.offense.open_container"},{["id"]="lfr.offense.expired_registration"},{["id"]="lfr.offense.license_not_carried"},{["id"]="lfr.offense.no_insurance_proof"},{["id"]="lfr.offense.reckless_driving"},{["id"]="lfr.offense.street_racing"},{["id"]="lfr.offense.dui"},{["id"]="lfr.offense.no_license"},{["id"]="lfr.offense.suspended_license"},{["id"]="lfr.offense.hit_run_property"},{["id"]="lfr.offense.hit_run_injury"},{["id"]="lfr.offense.fleeing"},{["id"]="lfr.offense.assault"},{["id"]="lfr.offense.battery"},{["id"]="lfr.offense.aggravated_battery"},{["id"]="lfr.offense.petit_theft"},{["id"]="lfr.offense.vehicle_theft"},{["id"]="lfr.offense.burglary"},{["id"]="lfr.offense.trespass"},{["id"]="lfr.offense.criminal_mischief"},{["id"]="lfr.offense.resist_nonviolent"},{["id"]="lfr.offense.resist_violent"},{["id"]="lfr.offense.disorderly"},{["id"]="lfr.offense.drug_possession"},{["id"]="lfr.offense.unlawful_concealed_firearm"},{["id"]="lfr.offense.false_name"},{["id"]="lfr.offense.no_insurance_coverage"},{["id"]="lfr.offense.suspended_license_unaware"}}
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
local function controlled(kind, moment, opts)
    opts = opts or {}
    -- Friendly clean: .003 flee, .006 resist. Stage midpoint in the corresponding weighted band.
    local first = kind == "flee" and 0 or kind == "resist" and .005 or .99
    local second = .5
    if kind ~= "comply" then
        local total = 0
        for _, m in ipairs(DATA.moments) do
            local w = kind == "flee" and m.flee_weight or m.resist_weight
            if m.id == moment then assert(w > 0); second = total + w/2; break end
            total += w
        end
    end
    local draws = {first, second}
    for i=1,5 do table.insert(draws, opts.signs and opts.signs[i] and 0 or .99) end
    for _, ch in ipairs(DATA.choices) do table.insert(draws, opts.calm and opts.calm[ch.id] and 0 or .99) end
    table.insert(draws, 0) -- minimum wait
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
    local rng = controlled(kind, moment, opts)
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
        return jump(DATA.behavior.initial_delay_min, {in_vehicle=inVehicle})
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
    T.equal(jump(1.5).state,"contact")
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
    T.equal(jump(1.5).state,"pending")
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
    T.equal(bTick(1,{damage=.9}).state,"vehicle_bailing")
    T.equal(b.status().action,"slow_to_exit")
    T.equal(bTick(1,{driver_speed=0}).action,"exit_vehicle")
    T.equal(b.status().state,"vehicle_bailing")
    T.equal(bTick(1,{in_vehicle=false,driver_speed=4}).state,"foot_running")
    T.equal(bTick(1,{in_vehicle=false,caught=true}).state,"foot_caught")
    T.equal(b.status().outcome,"caught")
    T.wait(0)
    local timed,_,expire,go=make("flee","lights",{bail=true})
    go("lights",true)
    T.equal(expire().state,"vehicle_bailing")
    T.equal(expire().state,"vehicle_slowing")
    T.equal(expire().state,"vehicle_lost")
    T.equal(timed.status().outcome,"state_timeout")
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
    T.equal(c.status().state,"foot_lost")
    local v,_,vLimit,vGo=make("flee","lights")
    vGo("lights",true);vLimit()
    vLimit({driver_speed=0})
    T.equal(v.status().state,"vehicle_stopped")
    T.equal(vLimit({driver_speed=0}).state,"vehicle_lost")
    T.wait(0)
    local delayed,jump,_,go=make("flee","lights")
    go("lights",true)
    T.equal(jump(DATA.max_chase_seconds+1).outcome,"chase_timeout")
    local idle,_,idleLimit=make("comply","lights")
    T.equal(idleLimit().outcome,"contact_timeout")
    T.wait(0)
    local bad,tick,_,badGo,setTime=make("flee","lights")
    badGo("lights",true);setTime(0)
    local result,err=tick(0)
    T.equal(result.outcome,"invalid_clock");T.equal(err,"invalid_clock")
    T.equal(bad.status().terminal,true)
    local malformed,mTick,_,mGo=make("flee","lights")
    mGo("lights",true)
    local r,why=mTick(1,{distance=0/0})
    T.equal(why,"invalid_frame");T.equal(r.outcome,"invalid_frame")
    T.equal(malformed.status().terminal,true)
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

T.test("all dialogue groups rotate, placeholders resolve with long missing and malformed values", function()
    local c=make("comply","lights")
    local groups={}
    for _, line in ipairs(DATA.lines) do groups[line.speaker..":"..line.situation]={line.speaker,line.situation} end
    for _, g in pairs(groups) do
        local a=c.line(g[1],g[2],{street="Ocean Drive",direction="north",vehicle="a blue sedan"})
        local b=c.line(g[1],g[2],{street=string.rep("x",500),direction="{bad}",vehicle=""})
        local d=c.line(g[1],g[2])
        local e=c.line(g[1],g[2])
        T.truthy(a.id~=b.id and b.id~=d.id and a.id~=d.id)
        T.equal(a.id,e.id)
        for _, line in ipairs({a,b,d,e}) do
            T.truthy(#line.text_en<=160 and not string.find(line.text_en,"[{}]"))
            T.equal(line.speaker,g[1]);T.equal(line.situation,g[2])
        end
    end
    T.equal(c.line("radio","unknown"),nil)
    T.equal(c.summary(),"p1")
end)

T.test("content-calibrated 10000 seeded plans, short chases dominate, clean calm rarely flee", function()
    local m=assert(Content.load(DATA,OFFENSES,PERSONALITIES))
    local random=seeded(271828)
    local expected={flee=0,resist=0,comply=0,clean_flee=0,clean_resist=0}
    local totalWeight=0
    for _,p in ipairs(PERSONALITIES) do totalWeight+=p.spawn_weight end
    local function selectRow(rows,weight,total)
        local left=random()*total
        for _,r in ipairs(rows) do left-=r[weight];if left<0 then return r end end
        return rows[#rows]
    end
    for _, ctx in ipairs(DATA.calibration) do
        local facts={};for _, k in ipairs(ctx.facts) do facts[k]=true end
        for _,p in ipairs(PERSONALITIES) do
            local rates=Intent.rates(m,p.id,facts)
            local w=p.spawn_weight/totalWeight
            expected.flee+=w*ctx.weight*rates.flee
            expected.resist+=w*ctx.weight*rates.resist
            if ctx.id=="clean" then expected.clean_flee+=w*rates.flee;expected.clean_resist+=w*rates.resist end
        end
    end
    expected.comply=1-expected.flee-expected.resist
    for k,v in pairs(expected) do T.truthy(math.abs(DATA.calibration_expected[k]-v)<.000001,k) end
    T.truthy(Intent.rates(m,FRIENDLY,{}).flee<.005)
    for _, factor in ipairs(DATA.risk_factors) do
        local r=Intent.rates(m,FRIENDLY,{[factor.fact]=true})
        T.truthy(r.flee>Intent.rates(m,FRIENDLY,{}).flee and r.resist>Intent.rates(m,FRIENDLY,{}).resist)
    end
    local capped=Intent.rates(m,HOSTILE,{active_warrant=true,suspended_license=true,impaired=true,illegal_item=true})
    T.truthy(math.abs(capped.flee+capped.resist-DATA.combined_chance_cap)<.000001)
    local counts={flee=0,resist=0,comply=0}
    local clean,cc,cr,short,signs,noSigns=0,0,0,0,0,0
    for i=1,10000 do
        local p=selectRow(PERSONALITIES,"spawn_weight",totalWeight)
        local ctx=selectRow(DATA.calibration,"weight",1)
        local facts={};for _, k in ipairs(ctx.facts) do facts[k]=true end
        local plan=Intent.generate(m,p.id,facts,random)
        counts[plan.kind]+=1
        if ctx.id=="clean" then
            clean+=1
            if plan.kind=="flee" then cc+=1 elseif plan.kind=="resist" then cr+=1 end
        end
        if plan.kind=="flee" then
            if plan.band=="short" then short+=1 end
            if plan.signs[plan.moment] then signs+=1 else noSigns+=1 end
        end
        if i%4==0 then T.wait(0) end
    end
    T.truthy(math.abs(counts.flee/10000-expected.flee)<.005)
    T.truthy(math.abs(counts.resist/10000-expected.resist)<.006)
    T.truthy(math.abs(counts.comply/10000-expected.comply)<.008)
    T.truthy(math.abs(cc/clean-expected.clean_flee)<.005)
    T.truthy(math.abs(cr/clean-expected.clean_resist)<.006)
    T.truthy(short/counts.flee>.60 and short/counts.flee<.85)
    T.truthy(signs>0 and noSigns>0)
    -- Exact seeded counts make the observed distribution available through real CI.
    T.equal(counts.flee,159); T.equal(counts.resist,185); T.equal(counts.comply,9656)
    T.equal(clean,7223); T.equal(cc,69); T.equal(cr,106)
    T.equal(short,116); T.equal(signs,93); T.equal(noSigns,66)
end)
