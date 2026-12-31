--!nonstrict
-- Real content, isolated logic + real storage test below. No game access.
local T=require("vise_test")
local Content=require("lfr/callouts/content")
local Dispatch=require("lfr/callouts/dispatch")
local Radio=require("lfr/callouts/radio")
local History=require("lfr/callouts/history")
local Store=require("lfr/core/store")
-- BEGIN GENERATED FIXTURE (tests/callouts-content.py)
local DATA={
    callouts={
        {["id"]="lfr.callout.pool_float",["title"]="Float in the Fast Lane",["priority"]="low",["location_type"]="arterial",["dispatch_line"]="Caller reports a giant inflatable flamingo blocking a lane.",["setup"]="A driver stopped to retrieve a pool float. Establish who left it and whether driving was unsafe.",["people_involved"]={{["id"]="driver",["role"]="driver",["personality_id"]="lfr.personality.confused"},{["id"]="caller",["role"]="witness",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.pool_float.outcome.01",["description"]="Driver removes float; no violation established.",["record_updates"]={{["person_id"]="driver",["disposition"]="contact",["offense_ids"]={},["note"]="Assistance only; no offense.",["conviction"]=false}},["later_encounter"]={["person_id"]="driver",["trigger"]="Later roadside assistance: driver recognizes officer.",["require_same_persistent_person"]=true}},{["id"]="lfr.callout.pool_float.outcome.02",["description"]="Observed unsafe driving supports a citation.",["record_updates"]={{["person_id"]="driver",["disposition"]="citation",["offense_ids"]={"lfr.offense.careless_driving"},["note"]="Citation pending adjudication.",["conviction"]=false}},["later_encounter"]={["person_id"]="driver",["trigger"]="Later routine stop: driver recalls the citation.",["require_same_persistent_person"]=true}}}},
        {["id"]="lfr.callout.parking_lot_bump",["title"]="The Missing Bumper",["priority"]="medium",["location_type"]="shopping_center",["dispatch_line"]="Report of a parking lot collision; one driver may have left.",["setup"]="A damaged parked car and a witness. Compare vehicle damage and accounts; confirm duty to stop.",["people_involved"]={{["id"]="suspect",["role"]="driver",["personality_id"]="lfr.personality.hurried"},{["id"]="owner",["role"]="complainant",["personality_id"]="lfr.personality.friendly"}},["outcomes"]={{["id"]="lfr.callout.parking_lot_bump.outcome.01",["description"]="Driver stayed and exchanged details; allegation disproved.",["record_updates"]={{["person_id"]="suspect",["disposition"]="contact",["offense_ids"]={},["note"]="Collision contact only.",["conviction"]=false}}},{["id"]="lfr.callout.parking_lot_bump.outcome.02",["description"]="Evidence establishes leaving after property damage.",["record_updates"]={{["person_id"]="suspect",["disposition"]="citation",["offense_ids"]={"lfr.offense.hit_run_property"},["note"]="Citation and collision report; no conviction.",["conviction"]=false}},["later_encounter"]={["person_id"]="suspect",["trigger"]="Later follow-up: same driver provides repair paperwork.",["require_same_persistent_person"]=true}}}},
        {["id"]="lfr.callout.gator_queue",["title"]="Gator at the Drive-Thru",["priority"]="medium",["location_type"]="drive_through",["dispatch_line"]="Customers report an alligator near a drive-through queue.",["setup"]="Clear customers away from the alligator. Determine how it reached the queue and isolate that route while wildlife responders are requested.",["people_involved"]={{["id"]="customer",["role"]="subject",["personality_id"]="lfr.personality.nervous"},{["id"]="manager",["role"]="complainant",["personality_id"]="lfr.personality.friendly"}},["outcomes"]={{["id"]="lfr.callout.gator_queue.outcome.01",["description"]="Block the drive-through approach where the gator crossed the entrance.",["record_updates"]={{["person_id"]="customer",["disposition"]="contact",["offense_ids"]={},["note"]="Wildlife hazard at the vehicle entrance. No offense.",["conviction"]=false}}},{["id"]="lfr.callout.gator_queue.outcome.02",["description"]="Keep people off the patio beside the open canal gate.",["record_updates"]={{["person_id"]="customer",["disposition"]="contact",["offense_ids"]={},["note"]="Wildlife hazard at the patio gate. No offense.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.missing_sedan",["title"]="Not My Sedan",["priority"]="high",["location_type"]="residential_street",["dispatch_line"]="Possible stolen sedan located; caller requests an officer.",["setup"]="Verify vehicle identity and theft report; distinguish innocent borrower from knowing thief.",["people_involved"]={{["id"]="driver",["role"]="subject",["personality_id"]="lfr.personality.nervous"},{["id"]="owner",["role"]="complainant",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.missing_sedan.outcome.01",["description"]="Owner confirms authorized use.",["record_updates"]={{["person_id"]="driver",["disposition"]="contact",["offense_ids"]={},["note"]="Vehicle cleared; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.missing_sedan.outcome.02",["description"]="Independent evidence establishes vehicle theft.",["record_updates"]={{["person_id"]="driver",["disposition"]="arrest",["offense_ids"]={"lfr.offense.vehicle_theft"},["note"]="Arrest and alleged charge; no conviction.",["conviction"]=false}}},{["id"]="lfr.callout.missing_sedan.outcome.03",["description"]="Follow-up requested. No arrest made at the scene.",["record_updates"]={{["person_id"]="driver",["disposition"]="contact",["offense_ids"]={},["note"]="Referred for further investigation. No charge.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.beach_bag",["title"]="Beach Bag Mix-Up",["priority"]="medium",["location_type"]="beach_parking",["dispatch_line"]="Visitor reports a missing bag near the beach access.",["setup"]="Two similar bags; witness and ownership evidence may resolve the dispute.",["people_involved"]={{["id"]="visitor",["role"]="complainant",["personality_id"]="lfr.personality.nervous"},{["id"]="holder",["role"]="subject",["personality_id"]="lfr.personality.charming"}},["outcomes"]={{["id"]="lfr.callout.beach_bag.outcome.01",["description"]="Accidental swap confirmed; bags returned.",["record_updates"]={{["person_id"]="holder",["disposition"]="contact",["offense_ids"]={},["note"]="Property returned; no offense.",["conviction"]=false}},["later_encounter"]={["person_id"]="holder",["trigger"]="Later beach contact: same person recognizes officer.",["require_same_persistent_person"]=true}},{["id"]="lfr.callout.beach_bag.outcome.02",["description"]="Evidence establishes intentional low-value theft.",["record_updates"]={{["person_id"]="holder",["disposition"]="citation",["offense_ids"]={"lfr.offense.petit_theft"},["note"]="Theft citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.late_night_swerve",["title"]="Lane Trouble",["priority"]="high",["location_type"]="arterial",["dispatch_line"]="Caller reports a vehicle weaving across lanes.",["setup"]="Locate vehicle and independently establish driving behavior and impairment; medical causes remain possible.",["people_involved"]={{["id"]="driver",["role"]="driver",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.late_night_swerve.outcome.01",["description"]="Medical issue suspected; EMS takes over.",["record_updates"]={{["person_id"]="driver",["disposition"]="contact",["offense_ids"]={},["note"]="Medical assistance only; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.late_night_swerve.outcome.02",["description"]="Evidence establishes impaired driving.",["record_updates"]={{["person_id"]="driver",["disposition"]="arrest",["offense_ids"]={"lfr.offense.dui"},["note"]="DUI arrest and alleged charge.",["conviction"]=false}}},{["id"]="lfr.callout.late_night_swerve.outcome.03",["description"]="Only careless driving established.",["record_updates"]={{["person_id"]="driver",["disposition"]="citation",["offense_ids"]={"lfr.offense.careless_driving"},["note"]="Traffic citation pending adjudication.",["conviction"]=false}}},{["id"]="lfr.callout.late_night_swerve.outcome.04",["description"]="Roadside investigation completed without a supported impairment booking or careless driving citation.",["record_updates"]={{["person_id"]="driver",["disposition"]="contact",["offense_ids"]={},["note"]="Traffic inquiry closed. Any independent action is on the original stop.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.sprinkler_feud",["title"]="Sprinkler Diplomacy",["priority"]="medium",["location_type"]="residential",["dispatch_line"]="Neighbors arguing over a sprinkler spraying a driveway.",["setup"]="One neighbor alleges deliberate damage to a sprinkler; inspect damage and establish intent.",["people_involved"]={{["id"]="neighbor",["role"]="subject",["personality_id"]="lfr.personality.by_the_book"},{["id"]="caller",["role"]="complainant",["personality_id"]="lfr.personality.hostile"}},["outcomes"]={{["id"]="lfr.callout.sprinkler_feud.outcome.01",["description"]="Accidental damage; parties separate.",["record_updates"]={{["person_id"]="neighbor",["disposition"]="contact",["offense_ids"]={},["note"]="Civil dispute contact only.",["conviction"]=false}}},{["id"]="lfr.callout.sprinkler_feud.outcome.02",["description"]="Intentional low-value damage established.",["record_updates"]={{["person_id"]="neighbor",["disposition"]="citation",["offense_ids"]={"lfr.offense.criminal_mischief"},["note"]="Property damage citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.store_alarm",["title"]="After Closing",["priority"]="high",["location_type"]="retail_store",["dispatch_line"]="Alarm company reports possible unauthorized entry.",["setup"]="A person is outside a closed shop. Verify access authorization and evidence of entry and intent.",["people_involved"]={{["id"]="subject",["role"]="subject",["personality_id"]="lfr.personality.hurried"},{["id"]="manager",["role"]="witness",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.store_alarm.outcome.01",["description"]="Authorized cleaner confirmed.",["record_updates"]={{["person_id"]="subject",["disposition"]="contact",["offense_ids"]={},["note"]="Alarm cleared; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.store_alarm.outcome.02",["description"]="Evidence establishes burglary.",["record_updates"]={{["person_id"]="subject",["disposition"]="arrest",["offense_ids"]={"lfr.offense.burglary"},["note"]="Arrest and alleged burglary charge.",["conviction"]=false}}},{["id"]="lfr.callout.store_alarm.outcome.03",["description"]="Follow-up requested. No arrest made at the scene.",["record_updates"]={{["person_id"]="subject",["disposition"]="contact",["offense_ids"]={},["note"]="Referred for further investigation. No charge.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.boat_ramp",["title"]="Ramp Rage",["priority"]="high",["location_type"]="boat_ramp",["dispatch_line"]="Caller reports a physical altercation at a boat ramp.",["setup"]="Separate parties and obtain witness accounts; distinguish verbal dispute from unlawful physical contact.",["people_involved"]={{["id"]="subject",["role"]="subject",["personality_id"]="lfr.personality.hostile"},{["id"]="other",["role"]="complainant",["personality_id"]="lfr.personality.friendly"}},["outcomes"]={{["id"]="lfr.callout.boat_ramp.outcome.01",["description"]="No offense established; parties separate.",["record_updates"]={{["person_id"]="subject",["disposition"]="contact",["offense_ids"]={},["note"]="Dispute contact only.",["conviction"]=false}}},{["id"]="lfr.callout.boat_ramp.outcome.02",["description"]="Evidence establishes unlawful battery.",["record_updates"]={{["person_id"]="subject",["disposition"]="arrest",["offense_ids"]={"lfr.offense.battery"},["note"]="Battery arrest and alleged charge.",["conviction"]=false}}},{["id"]="lfr.callout.boat_ramp.outcome.03",["description"]="Follow-up requested. No arrest made at the scene.",["record_updates"]={{["person_id"]="subject",["disposition"]="contact",["offense_ids"]={},["note"]="Referred for further investigation. No charge.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.warrant_check",["title"]="Wrong Name, Right Person",["priority"]="medium",["location_type"]="gas_station",["dispatch_line"]="Caller requests assistance with a disputed identity.",["setup"]="A person may match an active warrant. Confirm identity and warrant validity independently; no detention solely for personality.",["people_involved"]={{["id"]="subject",["role"]="subject",["personality_id"]="lfr.personality.charming"}},["outcomes"]={{["id"]="lfr.callout.warrant_check.outcome.01",["description"]="Identity mismatch; no independent offense.",["record_updates"]={{["person_id"]="subject",["disposition"]="contact",["offense_ids"]={},["note"]="Identity cleared; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.warrant_check.outcome.02",["description"]="Confirmed applicable active warrant.",["record_updates"]={{["person_id"]="subject",["disposition"]="arrest",["offense_ids"]={},["note"]="Warrant execution recorded separately; no new offense.",["conviction"]=false}}},{["id"]="lfr.callout.warrant_check.outcome.03",["description"]="Evidence establishes false name during lawful detention; no valid warrant.",["record_updates"]={{["person_id"]="subject",["disposition"]="citation",["offense_ids"]={"lfr.offense.false_name"},["note"]="False-name citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.unpaid_pump",["title"]="Pump and Forget",["priority"]="low",["location_type"]="gas_station",["dispatch_line"]="A clerk reports a customer who left without paying for gas.",["setup"]="The customer is back at the station. Compare both accounts and the receipt; establish whether leaving was a mistake.",["people_involved"]={{["id"]="customer",["role"]="subject",["personality_id"]="lfr.personality.nervous"},{["id"]="clerk",["role"]="complainant",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.unpaid_pump.outcome.01",["description"]="Payment confirmed; the pump had not reported it.",["record_updates"]={{["person_id"]="customer",["disposition"]="contact",["offense_ids"]={},["note"]="Payment confirmed; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.unpaid_pump.outcome.02",["description"]="Evidence establishes leaving on purpose without paying.",["record_updates"]={{["person_id"]="customer",["disposition"]="citation",["offense_ids"]={"lfr.offense.petit_theft"},["note"]="Theft citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.last_song",["title"]="One Last Song",["priority"]="low",["location_type"]="bar",["dispatch_line"]="Bar staff report a loud one-person concert that will not end.",["setup"]="Somebody plays music from a portable speaker outside a bar. Singing alone is no offense; establish what else was done.",["people_involved"]={{["id"]="singer",["role"]="subject",["personality_id"]="lfr.personality.charming"},{["id"]="bartender",["role"]="complainant",["personality_id"]="lfr.personality.by_the_book"}},["outcomes"]={{["id"]="lfr.callout.last_song.outcome.01",["description"]="Loud music only; the singer turns it down.",["record_updates"]={{["person_id"]="singer",["disposition"]="contact",["offense_ids"]={},["note"]="Asked to turn the music down; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.last_song.outcome.02",["description"]="Evidence establishes blocking the door and shoving tables at guests.",["record_updates"]={{["person_id"]="singer",["disposition"]="citation",["offense_ids"]={"lfr.offense.disorderly"},["note"]="Disorderly conduct citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.plastic_date",["title"]="Plastic Date",["priority"]="medium",["location_type"]="clothing_store",["dispatch_line"]="A store reports a customer walking off with a mannequin.",["setup"]="A customer stands outside with a store mannequin. Establish ownership, permission and intent.",["people_involved"]={{["id"]="customer",["role"]="subject",["personality_id"]="lfr.personality.confused"},{["id"]="clerk",["role"]="complainant",["personality_id"]="lfr.personality.friendly"}},["outcomes"]={{["id"]="lfr.callout.plastic_date.outcome.01",["description"]="The mannequin was sold; the clerk was not told.",["record_updates"]={{["person_id"]="customer",["disposition"]="contact",["offense_ids"]={},["note"]="Purchase confirmed; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.plastic_date.outcome.02",["description"]="Evidence establishes taking the mannequin without paying.",["record_updates"]={{["person_id"]="customer",["disposition"]="citation",["offense_ids"]={"lfr.offense.petit_theft"},["note"]="Theft citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.fruit_stand",["title"]="The Mango Audit",["priority"]="low",["location_type"]="residential",["dispatch_line"]="Caller reports six missing mangoes. Stand by for a description of all six.",["setup"]="A customer left a front yard stand with six mangoes. The vendor can describe every one, right down to the one shaped like a duck.",["people_involved"]={{["id"]="customer",["role"]="subject",["personality_id"]="lfr.personality.charming"},{["id"]="vendor",["role"]="complainant",["personality_id"]="lfr.personality.by_the_book"}},["outcomes"]={{["id"]="lfr.callout.fruit_stand.outcome.01",["description"]="The vendor finds the customer's twelve dollars under the scale.",["record_updates"]={{["person_id"]="customer",["disposition"]="contact",["offense_ids"]={},["note"]="Contact only; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.fruit_stand.outcome.02",["description"]="The customer ignored the vendor's demand for payment and took all twelve dollars' worth of mangoes to make drinks.",["record_updates"]={{["person_id"]="customer",["disposition"]="citation",["offense_ids"]={"lfr.offense.petit_theft"},["note"]="Citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.tile_critic",["title"]="The Tile Critic",["priority"]="low",["location_type"]="clothing_store",["dispatch_line"]="Store reports a missing beak. The flamingo is on a tile.",["setup"]="The flamingo on a hand-painted tile outside a clothing store has lost its beak. A shopper has pink paint under one thumbnail.",["people_involved"]={{["id"]="shopper",["role"]="subject",["personality_id"]="lfr.personality.by_the_book"},{["id"]="manager",["role"]="complainant",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.tile_critic.outcome.01",["description"]="The manager asked the shopper to scrape off a bad touch-up so the flamingo could get a new beak.",["record_updates"]={{["person_id"]="shopper",["disposition"]="contact",["offense_ids"]={},["note"]="Contact only; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.tile_critic.outcome.02",["description"]="After a coupon was refused, the shopper scraped the beak off the store's flamingo tile in retaliation. Repainting costs forty dollars.",["record_updates"]={{["person_id"]="shopper",["disposition"]="citation",["offense_ids"]={"lfr.offense.criminal_mischief"},["note"]="Citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.patio_clubhouse",["title"]="The Patio Clubhouse",["priority"]="low",["location_type"]="bar",["dispatch_line"]="Bar staff report a one-person club on the patio. The bar is closed.",["setup"]="The bar has closed. A customer waiting for a ride has declared the patio a private club with a membership of one.",["people_involved"]={{["id"]="customer",["role"]="subject",["personality_id"]="lfr.personality.charming"},{["id"]="manager",["role"]="complainant",["personality_id"]="lfr.personality.by_the_book"}},["outcomes"]={{["id"]="lfr.callout.patio_clubhouse.outcome.01",["description"]="The manager let the customer wait on the patio for a ride after closing.",["record_updates"]={{["person_id"]="customer",["disposition"]="contact",["offense_ids"]={},["note"]="Contact only; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.patio_clubhouse.outcome.02",["description"]="The customer heard the manager order them off the bar's patio and past the rope to the sidewalk, but stayed inside.",["record_updates"]={{["person_id"]="customer",["disposition"]="citation",["offense_ids"]={"lfr.offense.trespass"},["note"]="Citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.chair_holiday",["title"]="Chair of the Year",["priority"]="low",["location_type"]="beach_parking",["dispatch_line"]="Two people at the beach arguing over Earl. Earl is a chair.",["setup"]="A beachgoer brought a folding chair back to a rental stand after the vendor called out. The chair still says RENTAL. The beachgoer calls it Earl.",["people_involved"]={{["id"]="beachgoer",["role"]="subject",["personality_id"]="lfr.personality.confused"},{["id"]="vendor",["role"]="complainant",["personality_id"]="lfr.personality.by_the_book"}},["outcomes"]={{["id"]="lfr.callout.chair_holiday.outcome.01",["description"]="The vendor sold the chair for twenty dollars and forgot to take off the rental tag.",["record_updates"]={{["person_id"]="beachgoer",["disposition"]="contact",["offense_ids"]={},["note"]="Contact only; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.chair_holiday.outcome.02",["description"]="The beachgoer took the vendor's twenty-dollar chair to bolt down at home after the vendor said no. The chair was returned.",["record_updates"]={{["person_id"]="beachgoer",["disposition"]="citation",["offense_ids"]={"lfr.offense.petit_theft"},["note"]="Citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.lizard_tour",["title"]="The Lizard Tour",["priority"]="low",["location_type"]="residential",["dispatch_line"]="Neighbors arguing over a lizard count. Is that seven or is that four again?",["setup"]="Keep people back from a live iguana, secure a trap and determine why a neighbor brought it into the yard during a lizard count.",["people_involved"]={{["id"]="neighbor",["role"]="subject",["personality_id"]="lfr.personality.friendly"},{["id"]="homeowner",["role"]="complainant",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.lizard_tour.outcome.01",["description"]="The homeowner asked a neighbor to help with a damaged trap. The iguana is clear of it.",["record_updates"]={{["person_id"]="neighbor",["disposition"]="contact",["offense_ids"]={},["note"]="Contact only; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.lizard_tour.outcome.02",["description"]="The neighbor admits deliberately bending the owner's trap in a dispute over collecting iguanas.",["record_updates"]={{["person_id"]="neighbor",["disposition"]="citation",["offense_ids"]={"lfr.offense.criminal_mischief"},["note"]="Citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.squeegee_review",["title"]="One Star Squeegee",["priority"]="low",["location_type"]="gas_station",["dispatch_line"]="Dispute at a gas station. One squeegee, two pieces, one star.",["setup"]="A customer gave the station one star and brought the clerk both halves of a squeegee.",["people_involved"]={{["id"]="customer",["role"]="subject",["personality_id"]="lfr.personality.hurried"},{["id"]="clerk",["role"]="complainant",["personality_id"]="lfr.personality.by_the_book"}},["outcomes"]={{["id"]="lfr.callout.squeegee_review.outcome.01",["description"]="A cracked handle broke during a normal wipe. The customer gave the station one star for the equipment.",["record_updates"]={{["person_id"]="customer",["disposition"]="contact",["offense_ids"]={},["note"]="Contact only; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.squeegee_review.outcome.02",["description"]="The customer snapped the station's squeegee over a knee to get even for a refused refill. A new one costs eighteen dollars.",["record_updates"]={{["person_id"]="customer",["disposition"]="citation",["offense_ids"]={"lfr.offense.criminal_mischief"},["note"]="Citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.human_turnstile",["title"]="The Human Turnstile",["priority"]="low",["location_type"]="bar",["dispatch_line"]="Bar staff report a disputed cover charge. One laugh.",["setup"]="A patron is collecting laughs at the bar door. How far can you get with a straight face?",["people_involved"]={{["id"]="patron",["role"]="subject",["personality_id"]="lfr.personality.charming"},{["id"]="bartender",["role"]="complainant",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.human_turnstile.outcome.01",["description"]="The patron told jokes beside the door. Everyone was free to walk past.",["record_updates"]={{["person_id"]="patron",["disposition"]="contact",["offense_ids"]={},["note"]="Contact only; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.human_turnstile.outcome.02",["description"]="The patron kept stepping in people's way at the only door, leaving customers stuck inside and outside the busy bar.",["record_updates"]={{["person_id"]="patron",["disposition"]="citation",["offense_ids"]={"lfr.offense.disorderly"},["note"]="Citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.button_tax",["title"]="The Button Tax",["priority"]="low",["location_type"]="clothing_store",["dispatch_line"]="Store reports a shirt missing six buttons. All six are with the customer.",["setup"]="A shopper has six pink buttons from a flamingo shirt. The shirt is still on the rack.",["people_involved"]={{["id"]="shopper",["role"]="subject",["personality_id"]="lfr.personality.by_the_book"},{["id"]="clerk",["role"]="complainant",["personality_id"]="lfr.personality.friendly"}},["outcomes"]={{["id"]="lfr.callout.button_tax.outcome.01",["description"]="The clerk asked the shopper to collect six loose buttons for a repair.",["record_updates"]={{["person_id"]="shopper",["disposition"]="contact",["offense_ids"]={},["note"]="Contact only; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.button_tax.outcome.02",["description"]="The shopper ripped six buttons off the store's shirt in retaliation for a refused discount. Repairs cost fifteen dollars.",["record_updates"]={{["person_id"]="shopper",["disposition"]="citation",["offense_ids"]={"lfr.offense.criminal_mischief"},["note"]="Citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.vip_lunch",["title"]="The Lunch VIP",["priority"]="low",["location_type"]="gas_station",["dispatch_line"]="Parking dispute at a gas station. Driver calls it the sandwich lane.",["setup"]="The driver is on foot now. A station attendant remembers where the car was parked while the driver waited for a pressed Cuban.",["people_involved"]={{["id"]="driver",["role"]="subject",["personality_id"]="lfr.personality.charming"},{["id"]="attendant",["role"]="complainant",["personality_id"]="lfr.personality.by_the_book"}},["outcomes"]={{["id"]="lfr.callout.vip_lunch.outcome.01",["description"]="The driver parked in a marked space by the sandwich sign, beyond the fire lane.",["record_updates"]={{["person_id"]="driver",["disposition"]="contact",["offense_ids"]={},["note"]="Contact only; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.vip_lunch.outcome.02",["description"]="The driver left the car unattended in a signed no-parking fire lane to wait for a sandwich.",["record_updates"]={{["person_id"]="driver",["disposition"]="citation",["offense_ids"]={"lfr.offense.illegal_parking"},["note"]="Citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.sandcastle_charge",["title"]="The Sand Tax",["priority"]="low",["location_type"]="beach_parking",["dispatch_line"]="Dispute over a sandcastle at the beach. One bucket down.",["setup"]="A sandcastle builder and a beachgoer are arguing over a broken bucket. The castle has a swim-up bar and one very bad review.",["people_involved"]={{["id"]="visitor",["role"]="subject",["personality_id"]="lfr.personality.hostile"},{["id"]="owner",["role"]="complainant",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.sandcastle_charge.outcome.01",["description"]="The owner lent the visitor a bucket. Its cracked handle gave way under wet sand and the bucket split when it fell.",["record_updates"]={{["person_id"]="visitor",["disposition"]="contact",["offense_ids"]={},["note"]="Contact only; no offense.",["conviction"]=false}}},{["id"]="lfr.callout.sandcastle_charge.outcome.02",["description"]="The visitor stomped the beachgoer's bucket flat in retaliation for a joke about the castle. A new bucket costs ten dollars.",["record_updates"]={{["person_id"]="visitor",["disposition"]="citation",["offense_ids"]={"lfr.offense.criminal_mischief"},["note"]="Citation pending adjudication.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.store_robbery",["title"]="Hold-Up at the Register",["priority"]="high",["location_type"]="gas_station",["dispatch_line"]="Store robbery reported. Clerk outside with a possible armed suspect.",["setup"]="Get the clerk clear, check a dropped till bag and identify who demanded the cash.",["people_involved"]={{["id"]="subject",["role"]="suspect",["personality_id"]="lfr.personality.nervous"},{["id"]="witness",["role"]="clerk",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.store_robbery.outcome.01",["description"]="The scene was resolved without booking. No charge based on a report alone.",["record_updates"]={}},{["id"]="lfr.callout.store_robbery.outcome.02",["description"]="The identified person was booked on evidence gathered at the scene.",["record_updates"]={{["person_id"]="subject",["disposition"]="arrest",["offense_ids"]={"lfr.offense.armed_robbery"},["note"]="Allegation at booking. Refer the observed conduct and statements to court.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.shots_fired",["title"]="Shots Across the Block",["priority"]="high",["location_type"]="residential",["dispatch_line"]="Multiple reports of shots fired. A witness is still outside.",["setup"]="Find the shooter, separate the witness and check whether the officer saw a shot or a witness identifies the shooter.",["people_involved"]={{["id"]="subject",["role"]="suspect",["personality_id"]="lfr.personality.nervous"},{["id"]="witness",["role"]="witness",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.shots_fired.outcome.01",["description"]="The scene was resolved without booking. No charge based on a report alone.",["record_updates"]={}},{["id"]="lfr.callout.shots_fired.outcome.02",["description"]="The identified person was booked on evidence gathered at the scene.",["record_updates"]={{["person_id"]="subject",["disposition"]="arrest",["offense_ids"]={"lfr.offense.reckless_discharge"},["note"]="Allegation at booking. Refer the observed conduct and statements to court.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.bank_robbery",["title"]="Silent Alarm at the Bank",["priority"]="high",["location_type"]="bank",["dispatch_line"]="Bank robbery alarm. Teller reports a weapon at the exit.",["setup"]="Respond to the exterior, isolate the alarmed cash bag and confirm its owner with the teller.",["people_involved"]={{["id"]="subject",["role"]="suspect",["personality_id"]="lfr.personality.nervous"},{["id"]="witness",["role"]="teller",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.bank_robbery.outcome.01",["description"]="The scene was resolved without booking. No charge based on a report alone.",["record_updates"]={}},{["id"]="lfr.callout.bank_robbery.outcome.02",["description"]="The identified person was booked on evidence gathered at the scene.",["record_updates"]={{["person_id"]="subject",["disposition"]="arrest",["offense_ids"]={"lfr.offense.armed_robbery"},["note"]="Allegation at booking. Refer the observed conduct and statements to court.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.atm_robbery",["title"]="Cashpoint Ambush",["priority"]="high",["location_type"]="atm",["dispatch_line"]="Possible robbery at an ATM. Caller is still at the machine.",["setup"]="Check a dropped wallet, separate a customer from an armed person and establish whether the customer was robbed.",["people_involved"]={{["id"]="subject",["role"]="suspect",["personality_id"]="lfr.personality.nervous"},{["id"]="witness",["role"]="customer",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.atm_robbery.outcome.01",["description"]="The scene was resolved without booking. No charge based on a report alone.",["record_updates"]={}},{["id"]="lfr.callout.atm_robbery.outcome.02",["description"]="The identified person was booked on evidence gathered at the scene.",["record_updates"]={{["person_id"]="subject",["disposition"]="arrest",["offense_ids"]={"lfr.offense.armed_robbery"},["note"]="Allegation at booking. Refer the observed conduct and statements to court.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.drive_by",["title"]="Shots from a Moving Car",["priority"]="high",["location_type"]="arterial",["dispatch_line"]="Shots fired from a moving car. Witness reports one driver.",["setup"]="Protect the witness, follow the actual vehicle and secure the same driver. Require a positive identification.",["people_involved"]={{["id"]="subject",["role"]="suspect",["personality_id"]="lfr.personality.nervous"},{["id"]="witness",["role"]="witness",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.drive_by.outcome.01",["description"]="The scene was resolved without booking. No charge based on a report alone.",["record_updates"]={}},{["id"]="lfr.callout.drive_by.outcome.02",["description"]="The identified person was booked on evidence gathered at the scene.",["record_updates"]={{["person_id"]="subject",["disposition"]="arrest",["offense_ids"]={"lfr.offense.reckless_discharge"},["note"]="Allegation at booking. Refer the observed conduct and statements to court.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.knife_threat",["title"]="Blade at Closing Time",["priority"]="high",["location_type"]="bar",["dispatch_line"]="Caller reports a person with a knife outside a bar.",["setup"]="Keep the bystander out of reach, de-escalate and identify an actual threat before arrest.",["people_involved"]={{["id"]="subject",["role"]="suspect",["personality_id"]="lfr.personality.nervous"},{["id"]="witness",["role"]="witness",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.knife_threat.outcome.01",["description"]="The scene was resolved without booking. No charge based on a report alone.",["record_updates"]={}},{["id"]="lfr.callout.knife_threat.outcome.02",["description"]="The identified person was booked on evidence gathered at the scene.",["record_updates"]={{["person_id"]="subject",["disposition"]="arrest",["offense_ids"]={"lfr.offense.assault"},["note"]="Allegation at booking. Refer the observed conduct and statements to court.",["conviction"]=false}}}}},
        {["id"]="lfr.callout.hostage",["title"]="Trapped Outside the Store",["priority"]="high",["location_type"]="shopping_center",["dispatch_line"]="Possible hostage outside a store. One person cannot leave.",["setup"]="Negotiate for a civilian to get clear, verify the separation and hear the released civilian before arrest.",["people_involved"]={{["id"]="subject",["role"]="suspect",["personality_id"]="lfr.personality.nervous"},{["id"]="witness",["role"]="hostage",["personality_id"]="lfr.personality.reserved"}},["outcomes"]={{["id"]="lfr.callout.hostage.outcome.01",["description"]="The scene was resolved without booking. No charge based on a report alone.",["record_updates"]={}},{["id"]="lfr.callout.hostage.outcome.02",["description"]="The identified person was booked on evidence gathered at the scene.",["record_updates"]={{["person_id"]="subject",["disposition"]="arrest",["offense_ids"]={"lfr.offense.unlawful_restraint"},["note"]="Allegation at booking. Refer the observed conduct and statements to court.",["conviction"]=false}}}}},
    },
    radio_lines={
        {["id"]="lfr.radio.officer.on_duty.01",["speaker"]="officer",["situation"]="on_duty",["text_en"]="Dispatch, {unit} is on duty and available."},
        {["id"]="lfr.radio.officer.on_duty.02",["speaker"]="officer",["situation"]="on_duty",["text_en"]="{unit} checking in for patrol at {location}."},
        {["id"]="lfr.radio.officer.on_duty.03",["speaker"]="officer",["situation"]="on_duty",["text_en"]="Show {unit} in service. Ready for calls."},
        {["id"]="lfr.radio.dispatcher.on_duty.01",["speaker"]="dispatcher",["situation"]="on_duty",["text_en"]="Copy, {unit}. You're on duty."},
        {["id"]="lfr.radio.dispatcher.on_duty.02",["speaker"]="dispatcher",["situation"]="on_duty",["text_en"]="{unit}, I've got you available for calls."},
        {["id"]="lfr.radio.dispatcher.on_duty.03",["speaker"]="dispatcher",["situation"]="on_duty",["text_en"]="Welcome back, {unit}. You're on the board."},
        {["id"]="lfr.radio.officer.off_duty.01",["speaker"]="officer",["situation"]="off_duty",["text_en"]="Dispatch, show {unit} off duty."},
        {["id"]="lfr.radio.officer.off_duty.02",["speaker"]="officer",["situation"]="off_duty",["text_en"]="{unit} signing off. Thanks for the help."},
        {["id"]="lfr.radio.officer.off_duty.03",["speaker"]="officer",["situation"]="off_duty",["text_en"]="{unit} ending shift. Take me out of service."},
        {["id"]="lfr.radio.dispatcher.off_duty.01",["speaker"]="dispatcher",["situation"]="off_duty",["text_en"]="Copy, {unit}. You're off duty."},
        {["id"]="lfr.radio.dispatcher.off_duty.02",["speaker"]="dispatcher",["situation"]="off_duty",["text_en"]="{unit}, you're signed off. Take care."},
        {["id"]="lfr.radio.dispatcher.off_duty.03",["speaker"]="dispatcher",["situation"]="off_duty",["text_en"]="Got it, {unit}. Thanks for the help out there."},
        {["id"]="lfr.radio.officer.traffic_stop.01",["speaker"]="officer",["situation"]="traffic_stop",["text_en"]="{unit} on a traffic stop at {location}."},
        {["id"]="lfr.radio.officer.traffic_stop.02",["speaker"]="officer",["situation"]="traffic_stop",["text_en"]="Dispatch, {unit} stopping plate {plate} at {location}."},
        {["id"]="lfr.radio.officer.traffic_stop.03",["speaker"]="officer",["situation"]="traffic_stop",["text_en"]="{unit} out with a vehicle for {offense}."},
        {["id"]="lfr.radio.dispatcher.traffic_stop.01",["speaker"]="dispatcher",["situation"]="traffic_stop",["text_en"]="Copy, {unit}. Traffic stop logged."},
        {["id"]="lfr.radio.dispatcher.traffic_stop.02",["speaker"]="dispatcher",["situation"]="traffic_stop",["text_en"]="{unit}, I have your stop at {location}."},
        {["id"]="lfr.radio.dispatcher.traffic_stop.03",["speaker"]="dispatcher",["situation"]="traffic_stop",["text_en"]="Traffic stop acknowledged, {unit}. Go ahead with the plate when ready."},
        {["id"]="lfr.radio.officer.plate_clear.01",["speaker"]="officer",["situation"]="plate_clear",["text_en"]="{unit} copies, plate {plate} returns clear."},
        {["id"]="lfr.radio.officer.plate_clear.02",["speaker"]="officer",["situation"]="plate_clear",["text_en"]="Copy the clear return on {plate}."},
        {["id"]="lfr.radio.officer.plate_clear.03",["speaker"]="officer",["situation"]="plate_clear",["text_en"]="{unit} received. No flags on that plate."},
        {["id"]="lfr.radio.dispatcher.plate_clear.01",["speaker"]="dispatcher",["situation"]="plate_clear",["text_en"]="{unit}, plate {plate} comes back clear."},
        {["id"]="lfr.radio.dispatcher.plate_clear.02",["speaker"]="dispatcher",["situation"]="plate_clear",["text_en"]="No flags on {plate}, {unit}."},
        {["id"]="lfr.radio.dispatcher.plate_clear.03",["speaker"]="dispatcher",["situation"]="plate_clear",["text_en"]="{unit}, that plate checks out. No alerts."},
        {["id"]="lfr.radio.officer.license_clear.01",["speaker"]="officer",["situation"]="license_clear",["text_en"]="{unit} copies, license valid."},
        {["id"]="lfr.radio.officer.license_clear.02",["speaker"]="officer",["situation"]="license_clear",["text_en"]="Copy that. Driver's license checks out."},
        {["id"]="lfr.radio.officer.license_clear.03",["speaker"]="officer",["situation"]="license_clear",["text_en"]="{unit} received the clear license return."},
        {["id"]="lfr.radio.dispatcher.license_clear.01",["speaker"]="dispatcher",["situation"]="license_clear",["text_en"]="{unit}, driver's license is valid and clear."},
        {["id"]="lfr.radio.dispatcher.license_clear.02",["speaker"]="dispatcher",["situation"]="license_clear",["text_en"]="License check complete, {unit}. No restrictions or alerts listed."},
        {["id"]="lfr.radio.dispatcher.license_clear.03",["speaker"]="dispatcher",["situation"]="license_clear",["text_en"]="{unit}, that license comes back valid. No flags."},
        {["id"]="lfr.radio.officer.license_suspended.01",["speaker"]="officer",["situation"]="license_suspended",["text_en"]="Copy, {unit}. License shows suspended."},
        {["id"]="lfr.radio.officer.license_suspended.02",["speaker"]="officer",["situation"]="license_suspended",["text_en"]="{unit} copies the suspension. Can you confirm the effective date?"},
        {["id"]="lfr.radio.officer.license_suspended.03",["speaker"]="officer",["situation"]="license_suspended",["text_en"]="Received. I'll check the driver's details against that suspension."},
        {["id"]="lfr.radio.dispatcher.license_suspended.01",["speaker"]="dispatcher",["situation"]="license_suspended",["text_en"]="{unit}, license status comes back suspended."},
        {["id"]="lfr.radio.dispatcher.license_suspended.02",["speaker"]="dispatcher",["situation"]="license_suspended",["text_en"]="License check shows an active suspension, {unit}."},
        {["id"]="lfr.radio.dispatcher.license_suspended.03",["speaker"]="dispatcher",["situation"]="license_suspended",["text_en"]="{unit}, that driver's license is listed as suspended."},
        {["id"]="lfr.radio.officer.warrant_hit.01",["speaker"]="officer",["situation"]="warrant_hit",["text_en"]="{unit} copies a possible warrant. Please confirm."},
        {["id"]="lfr.radio.officer.warrant_hit.02",["speaker"]="officer",["situation"]="warrant_hit",["text_en"]="Copy the warrant hit. I'll verify identity."},
        {["id"]="lfr.radio.officer.warrant_hit.03",["speaker"]="officer",["situation"]="warrant_hit",["text_en"]="{unit} standing by for warrant confirmation."},
        {["id"]="lfr.radio.dispatcher.warrant_hit.01",["speaker"]="dispatcher",["situation"]="warrant_hit",["text_en"]="{unit}, possible warrant match. Confirmation pending."},
        {["id"]="lfr.radio.dispatcher.warrant_hit.02",["speaker"]="dispatcher",["situation"]="warrant_hit",["text_en"]="Warrant hit on that name, {unit}. Verify the date of birth."},
        {["id"]="lfr.radio.dispatcher.warrant_hit.03",["speaker"]="dispatcher",["situation"]="warrant_hit",["text_en"]="{unit}, I'm checking an outstanding warrant with the issuing agency."},
        {["id"]="lfr.radio.officer.stolen_vehicle.01",["speaker"]="officer",["situation"]="stolen_vehicle",["text_en"]="{unit} copies, vehicle reported stolen."},
        {["id"]="lfr.radio.officer.stolen_vehicle.02",["speaker"]="officer",["situation"]="stolen_vehicle",["text_en"]="Copy the stolen vehicle return. I'll verify the vehicle details."},
        {["id"]="lfr.radio.officer.stolen_vehicle.03",["speaker"]="officer",["situation"]="stolen_vehicle",["text_en"]="{unit} received. Please confirm the theft report on {plate}."},
        {["id"]="lfr.radio.dispatcher.stolen_vehicle.01",["speaker"]="dispatcher",["situation"]="stolen_vehicle",["text_en"]="{unit}, the vehicle on plate {plate} is reported stolen."},
        {["id"]="lfr.radio.dispatcher.stolen_vehicle.02",["speaker"]="dispatcher",["situation"]="stolen_vehicle",["text_en"]="Stolen vehicle alert on {plate}, {unit}. Check the vehicle description."},
        {["id"]="lfr.radio.dispatcher.stolen_vehicle.03",["speaker"]="dispatcher",["situation"]="stolen_vehicle",["text_en"]="{unit}, that plate links to a vehicle reported stolen."},
        {["id"]="lfr.radio.officer.request_backup.01",["speaker"]="officer",["situation"]="request_backup",["text_en"]="Dispatch, send another unit to {location}."},
        {["id"]="lfr.radio.officer.request_backup.02",["speaker"]="officer",["situation"]="request_backup",["text_en"]="{unit} requesting backup at {location}."},
        {["id"]="lfr.radio.officer.request_backup.03",["speaker"]="officer",["situation"]="request_backup",["text_en"]="Can I get a second unit for this stop?"},
        {["id"]="lfr.radio.officer.request_backup.04",["speaker"]="officer",["situation"]="request_backup",["text_en"]="{unit}, can you send another car my way?"},
        {["id"]="lfr.radio.officer.request_backup.05",["speaker"]="officer",["situation"]="request_backup",["text_en"]="Dispatch, {unit}. I need another unit at my location."},
        {["id"]="lfr.radio.dispatcher.request_backup.01",["speaker"]="dispatcher",["situation"]="request_backup",["text_en"]="Copy, {unit}. I'll find the closest available car."},
        {["id"]="lfr.radio.dispatcher.request_backup.02",["speaker"]="dispatcher",["situation"]="request_backup",["text_en"]="Backup request received, {unit}. Stand by for an assignment."},
        {["id"]="lfr.radio.dispatcher.request_backup.03",["speaker"]="dispatcher",["situation"]="request_backup",["text_en"]="{unit}, I'm checking for units near {location}."},
        {["id"]="lfr.radio.officer.driver_fleeing.01",["speaker"]="officer",["situation"]="driver_fleeing",["text_en"]="{unit}, driver just took off from the stop."},
        {["id"]="lfr.radio.officer.driver_fleeing.02",["speaker"]="officer",["situation"]="driver_fleeing",["text_en"]="Dispatch, the vehicle's pulling away from {location}. Driver's refusing to stop."},
        {["id"]="lfr.radio.officer.driver_fleeing.03",["speaker"]="officer",["situation"]="driver_fleeing",["text_en"]="{unit} reporting a fleeing vehicle, plate {plate}."},
        {["id"]="lfr.radio.dispatcher.driver_fleeing.01",["speaker"]="dispatcher",["situation"]="driver_fleeing",["text_en"]="Copy, {unit}. What's your direction of travel?"},
        {["id"]="lfr.radio.dispatcher.driver_fleeing.02",["speaker"]="dispatcher",["situation"]="driver_fleeing",["text_en"]="{unit}, I have a fleeing vehicle. Are you following?"},
        {["id"]="lfr.radio.dispatcher.driver_fleeing.03",["speaker"]="dispatcher",["situation"]="driver_fleeing",["text_en"]="Received, {unit}. Give me your next cross street when able."},
        {["id"]="lfr.radio.officer.arrest.01",["speaker"]="officer",["situation"]="arrest",["text_en"]="{unit} has one under arrest at {location}."},
        {["id"]="lfr.radio.officer.arrest.02",["speaker"]="officer",["situation"]="arrest",["text_en"]="Dispatch, show one in custody for {offense}."},
        {["id"]="lfr.radio.officer.arrest.03",["speaker"]="officer",["situation"]="arrest",["text_en"]="{unit} reporting an arrest. One in custody."},
        {["id"]="lfr.radio.dispatcher.arrest.01",["speaker"]="dispatcher",["situation"]="arrest",["text_en"]="Copy, {unit}. One in custody."},
        {["id"]="lfr.radio.dispatcher.arrest.02",["speaker"]="dispatcher",["situation"]="arrest",["text_en"]="Arrest logged, {unit}. Do you need transport?"},
        {["id"]="lfr.radio.dispatcher.arrest.03",["speaker"]="dispatcher",["situation"]="arrest",["text_en"]="{unit}, I have one under arrest at {location}."},
        {["id"]="lfr.radio.officer.callout_accept.01",["speaker"]="officer",["situation"]="callout_accept",["text_en"]="{unit} can take that call."},
        {["id"]="lfr.radio.officer.callout_accept.02",["speaker"]="officer",["situation"]="callout_accept",["text_en"]="Dispatch, assign that one to {unit}. I'm en route."},
        {["id"]="lfr.radio.officer.callout_accept.03",["speaker"]="officer",["situation"]="callout_accept",["text_en"]="{unit} responding to {location}."},
        {["id"]="lfr.radio.dispatcher.callout_accept.01",["speaker"]="dispatcher",["situation"]="callout_accept",["text_en"]="Copy, {unit}. That call is yours."},
        {["id"]="lfr.radio.dispatcher.callout_accept.02",["speaker"]="dispatcher",["situation"]="callout_accept",["text_en"]="{unit}, I've got you responding to {location}."},
        {["id"]="lfr.radio.dispatcher.callout_accept.03",["speaker"]="dispatcher",["situation"]="callout_accept",["text_en"]="Received, {unit}. You're assigned. I'll pass along any updates."},
        {["id"]="lfr.radio.officer.callout_decline.01",["speaker"]="officer",["situation"]="callout_decline",["text_en"]="{unit} can't take that call."},
        {["id"]="lfr.radio.officer.callout_decline.02",["speaker"]="officer",["situation"]="callout_decline",["text_en"]="Dispatch, pass that one to another unit, please."},
        {["id"]="lfr.radio.officer.callout_decline.03",["speaker"]="officer",["situation"]="callout_decline",["text_en"]="{unit} unavailable for that assignment."},
        {["id"]="lfr.radio.dispatcher.callout_decline.01",["speaker"]="dispatcher",["situation"]="callout_decline",["text_en"]="Copy, {unit}. I'll offer it to another car."},
        {["id"]="lfr.radio.dispatcher.callout_decline.02",["speaker"]="dispatcher",["situation"]="callout_decline",["text_en"]="Received, {unit}. You're clear of that assignment."},
        {["id"]="lfr.radio.dispatcher.callout_decline.03",["speaker"]="dispatcher",["situation"]="callout_decline",["text_en"]="Understood, {unit}. I'll keep looking for an available unit."},
        {["id"]="lfr.radio.officer.plate_check_request.01",["speaker"]="officer",["situation"]="plate_check_request",["text_en"]="Dispatch, run plate {plate} for {unit}, please."},
        {["id"]="lfr.radio.officer.plate_check_request.02",["speaker"]="officer",["situation"]="plate_check_request",["text_en"]="{unit} requesting a plate check on {plate}."},
        {["id"]="lfr.radio.officer.plate_check_request.03",["speaker"]="officer",["situation"]="plate_check_request",["text_en"]="Can you check plate {plate} for me?"},
        {["id"]="lfr.radio.dispatcher.plate_check_request.01",["speaker"]="dispatcher",["situation"]="plate_check_request",["text_en"]="Stand by, {unit}. I'm running that plate."},
        {["id"]="lfr.radio.dispatcher.plate_check_request.02",["speaker"]="dispatcher",["situation"]="plate_check_request",["text_en"]="Plate {plate} received. Stand by for the return."},
        {["id"]="lfr.radio.dispatcher.plate_check_request.03",["speaker"]="dispatcher",["situation"]="plate_check_request",["text_en"]="Copy, {unit}. Stand by while I check the registration."},
        {["id"]="lfr.radio.officer.license_check_request.01",["speaker"]="officer",["situation"]="license_check_request",["text_en"]="Dispatch, can you run the driver's license for {unit}?"},
        {["id"]="lfr.radio.officer.license_check_request.02",["speaker"]="officer",["situation"]="license_check_request",["text_en"]="{unit} requesting a license check on the driver."},
        {["id"]="lfr.radio.officer.license_check_request.03",["speaker"]="officer",["situation"]="license_check_request",["text_en"]="I've got the driver's license ready. Can you check it?"},
        {["id"]="lfr.radio.dispatcher.license_check_request.01",["speaker"]="dispatcher",["situation"]="license_check_request",["text_en"]="Stand by, {unit}. I'll run the license."},
        {["id"]="lfr.radio.dispatcher.license_check_request.02",["speaker"]="dispatcher",["situation"]="license_check_request",["text_en"]="Copy, {unit}. Stand by for the license return."},
        {["id"]="lfr.radio.dispatcher.license_check_request.03",["speaker"]="dispatcher",["situation"]="license_check_request",["text_en"]="Checking the driver's license now. Stand by."},
        {["id"]="lfr.radio.officer.warrant_confirmed.01",["speaker"]="officer",["situation"]="warrant_confirmed",["text_en"]="{unit} copies. Warrant confirmed active."},
        {["id"]="lfr.radio.officer.warrant_confirmed.02",["speaker"]="officer",["situation"]="warrant_confirmed",["text_en"]="Received, dispatch. I copy the active warrant."},
        {["id"]="lfr.radio.officer.warrant_confirmed.03",["speaker"]="officer",["situation"]="warrant_confirmed",["text_en"]="Copy that, {unit} received warrant confirmation."},
        {["id"]="lfr.radio.dispatcher.warrant_confirmed.01",["speaker"]="dispatcher",["situation"]="warrant_confirmed",["text_en"]="{unit}, the issuing agency confirms the warrant is active."},
        {["id"]="lfr.radio.dispatcher.warrant_confirmed.02",["speaker"]="dispatcher",["situation"]="warrant_confirmed",["text_en"]="Warrant confirmed, {unit}. It's still active."},
        {["id"]="lfr.radio.dispatcher.warrant_confirmed.03",["speaker"]="dispatcher",["situation"]="warrant_confirmed",["text_en"]="{unit}, I have confirmation. That warrant remains active."},
        {["id"]="lfr.radio.officer.warrant_cleared.01",["speaker"]="officer",["situation"]="warrant_cleared",["text_en"]="{unit} copies. Disregarding that warrant hit."},
        {["id"]="lfr.radio.officer.warrant_cleared.02",["speaker"]="officer",["situation"]="warrant_cleared",["text_en"]="Received. No active warrant from that check."},
        {["id"]="lfr.radio.officer.warrant_cleared.03",["speaker"]="officer",["situation"]="warrant_cleared",["text_en"]="Copy, dispatch. That warrant doesn't apply to this driver."},
        {["id"]="lfr.radio.dispatcher.warrant_cleared.01",["speaker"]="dispatcher",["situation"]="warrant_cleared",["text_en"]="{unit}, different person. Disregard the warrant hit."},
        {["id"]="lfr.radio.dispatcher.warrant_cleared.02",["speaker"]="dispatcher",["situation"]="warrant_cleared",["text_en"]="{unit}, the issuing agency confirms that warrant is no longer active."},
        {["id"]="lfr.radio.dispatcher.warrant_cleared.03",["speaker"]="dispatcher",["situation"]="warrant_cleared",["text_en"]="{unit}, that warrant has been recalled. Disregard the alert."},
        {["id"]="lfr.radio.officer.backup_en_route.01",["speaker"]="officer",["situation"]="backup_en_route",["text_en"]="{unit} copies. Backup's on the way."},
        {["id"]="lfr.radio.officer.backup_en_route.02",["speaker"]="officer",["situation"]="backup_en_route",["text_en"]="Received, dispatch. I'll watch for the second unit."},
        {["id"]="lfr.radio.officer.backup_en_route.03",["speaker"]="officer",["situation"]="backup_en_route",["text_en"]="Copy. I'll update the responding unit if anything changes."},
        {["id"]="lfr.radio.dispatcher.backup_en_route.01",["speaker"]="dispatcher",["situation"]="backup_en_route",["text_en"]="{unit}, backup is en route to {location}."},
        {["id"]="lfr.radio.dispatcher.backup_en_route.02",["speaker"]="dispatcher",["situation"]="backup_en_route",["text_en"]="I've got a second unit headed your way."},
        {["id"]="lfr.radio.dispatcher.backup_en_route.03",["speaker"]="dispatcher",["situation"]="backup_en_route",["text_en"]="{unit}, another car is on the way to you."},
        {["id"]="lfr.radio.officer.backup_arrived.01",["speaker"]="officer",["situation"]="backup_arrived",["text_en"]="{unit} here. My backup just arrived."},
        {["id"]="lfr.radio.officer.backup_arrived.02",["speaker"]="officer",["situation"]="backup_arrived",["text_en"]="Dispatch, the second unit is on scene with me."},
        {["id"]="lfr.radio.officer.backup_arrived.03",["speaker"]="officer",["situation"]="backup_arrived",["text_en"]="{unit} at {location}. Backup's here."},
        {["id"]="lfr.radio.dispatcher.backup_arrived.01",["speaker"]="dispatcher",["situation"]="backup_arrived",["text_en"]="Copy, {unit}. I'll mark backup on scene."},
        {["id"]="lfr.radio.dispatcher.backup_arrived.02",["speaker"]="dispatcher",["situation"]="backup_arrived",["text_en"]="Received. I've got both units at {location}."},
        {["id"]="lfr.radio.dispatcher.backup_arrived.03",["speaker"]="dispatcher",["situation"]="backup_arrived",["text_en"]="Copy that. Second unit on scene with {unit}."},
        {["id"]="lfr.radio.officer.backup_unavailable.01",["speaker"]="officer",["situation"]="backup_unavailable",["text_en"]="{unit} copies. No backup available."},
        {["id"]="lfr.radio.officer.backup_unavailable.02",["speaker"]="officer",["situation"]="backup_unavailable",["text_en"]="Understood. Let me know when a unit clears."},
        {["id"]="lfr.radio.officer.backup_unavailable.03",["speaker"]="officer",["situation"]="backup_unavailable",["text_en"]="Copy, dispatch. Keep my request open."},
        {["id"]="lfr.radio.dispatcher.backup_unavailable.01",["speaker"]="dispatcher",["situation"]="backup_unavailable",["text_en"]="{unit}, no units are free right now."},
        {["id"]="lfr.radio.dispatcher.backup_unavailable.02",["speaker"]="dispatcher",["situation"]="backup_unavailable",["text_en"]="All nearby cars are tied up, {unit}. Nobody available yet."},
        {["id"]="lfr.radio.dispatcher.backup_unavailable.03",["speaker"]="dispatcher",["situation"]="backup_unavailable",["text_en"]="{unit}, I don't have a unit to send you."},
        {["id"]="lfr.radio.officer.stop_complete.01",["speaker"]="officer",["situation"]="stop_complete",["text_en"]="{unit} clear of the traffic stop and available."},
        {["id"]="lfr.radio.officer.stop_complete.02",["speaker"]="officer",["situation"]="stop_complete",["text_en"]="Dispatch, stop complete at {location}. I'm back in service."},
        {["id"]="lfr.radio.officer.stop_complete.03",["speaker"]="officer",["situation"]="stop_complete",["text_en"]="Traffic stop's wrapped up. Show {unit} available for calls."},
        {["id"]="lfr.radio.dispatcher.stop_complete.01",["speaker"]="dispatcher",["situation"]="stop_complete",["text_en"]="Copy, {unit}. Stop closed. You're back in service."},
        {["id"]="lfr.radio.dispatcher.stop_complete.02",["speaker"]="dispatcher",["situation"]="stop_complete",["text_en"]="Received. I've cleared the stop and marked you available."},
        {["id"]="lfr.radio.dispatcher.stop_complete.03",["speaker"]="dispatcher",["situation"]="stop_complete",["text_en"]="{unit}, traffic stop complete. You're available for calls."},
    },
    offenses={
        {["id"]="lfr.offense.speeding",["name"]="Speeding",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.red_light",["name"]="Running a red light",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.stop_sign",["name"]="Running a stop sign",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.careless_driving",["name"]="Careless driving",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.unsafe_lane_change",["name"]="Unsafe lane change",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.no_signal",["name"]="Failure to signal",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.following_close",["name"]="Following too closely",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.wrong_way",["name"]="Wrong-way driving",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.failure_yield",["name"]="Failure to yield at intersection",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.pedestrian_yield",["name"]="Failure to yield to pedestrian",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.move_over",["name"]="Failure to move over or slow down",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.school_bus",["name"]="Passing stopped school bus",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.seat_belt",["name"]="Seat belt violation",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.texting",["name"]="Texting while driving",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.headlights",["name"]="Required headlights not used",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.defective_lamps",["name"]="Defective rear lamps",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.illegal_parking",["name"]="Prohibited parking",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.open_container",["name"]="Open alcohol container in vehicle",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.expired_registration",["name"]="Expired registration, six months or less",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.license_not_carried",["name"]="Driver license not carried",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.no_insurance_proof",["name"]="Failure to provide insurance proof",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.reckless_driving",["name"]="Reckless driving, basic offense",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.street_racing",["name"]="Street racing, driver participation",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.dui",["name"]="Driving under the influence, basic offense",["enforcement"]={"arrest"}},
        {["id"]="lfr.offense.no_license",["name"]="Driving without valid license, basic offense",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.suspended_license",["name"]="Knowingly driving with suspended license",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.hit_run_property",["name"]="Leaving crash involving attended property damage",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.hit_run_injury",["name"]="Leaving crash involving nonfatal injury",["enforcement"]={"arrest"}},
        {["id"]="lfr.offense.fleeing",["name"]="Fleeing or attempting to elude police",["enforcement"]={"arrest"}},
        {["id"]="lfr.offense.assault",["name"]="Simple assault",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.battery",["name"]="Simple battery",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.aggravated_battery",["name"]="Aggravated battery involving serious injury",["enforcement"]={"arrest"}},
        {["id"]="lfr.offense.petit_theft",["name"]="Petit theft, low-value first offense",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.vehicle_theft",["name"]="Motor vehicle theft",["enforcement"]={"arrest"}},
        {["id"]="lfr.offense.burglary",["name"]="Burglary of unoccupied structure, basic offense",["enforcement"]={"arrest"}},
        {["id"]="lfr.offense.trespass",["name"]="Trespass on property other than structure or conveyance, basic offense",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.criminal_mischief",["name"]="Criminal mischief, low-value damage",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.resist_nonviolent",["name"]="Resisting officer without violence",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.resist_violent",["name"]="Resisting officer with violence",["enforcement"]={"arrest"}},
        {["id"]="lfr.offense.disorderly",["name"]="Disorderly conduct, basic offense",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.drug_possession",["name"]="Drug possession",["enforcement"]={"arrest"}},
        {["id"]="lfr.offense.unlawful_concealed_firearm",["name"]="Unlawfully carrying a concealed firearm",["enforcement"]={"arrest"}},
        {["id"]="lfr.offense.false_name",["name"]="Giving police a false name",["enforcement"]={"citation","arrest"}},
        {["id"]="lfr.offense.no_insurance_coverage",["name"]="Driving without insurance coverage",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.suspended_license_unaware",["name"]="Driving on a suspended license without knowing it",["enforcement"]={"warning","citation"}},
        {["id"]="lfr.offense.armed_robbery",["name"]="Armed robbery",["enforcement"]={"arrest"}},
        {["id"]="lfr.offense.reckless_discharge",["name"]="Reckless discharge of a firearm",["enforcement"]={"arrest"}},
        {["id"]="lfr.offense.unlawful_restraint",["name"]="Unlawful restraint",["enforcement"]={"arrest"}},
    },
    personalities={
        {["id"]="lfr.personality.friendly"},
        {["id"]="lfr.personality.nervous"},
        {["id"]="lfr.personality.hostile"},
        {["id"]="lfr.personality.reserved"},
        {["id"]="lfr.personality.hurried"},
        {["id"]="lfr.personality.confused"},
        {["id"]="lfr.personality.charming"},
        {["id"]="lfr.personality.by_the_book"},
    },
}
-- END GENERATED FIXTURE

local function fake(seed)
    local disk=seed
    local writes=0
    local fault={}
    local store={
        get=function(key) T.equal(key,Dispatch.KEY); if fault.read then error("read failed") end; return disk end,
        set=function(key,value) T.equal(key,Dispatch.KEY); if fault.reject then return false end
            disk=value; writes=writes+1; if fault.after then error("ambiguous") end end,
    }
    return {store=store,raw=function() return disk end,writes=function() return writes end,fault=fault}
end
-- Pick explicit IDs for small scheduler pools. A location can now host
-- several calls, including a priority call and an ordinary one.
local function firstN(n)
    local ids = {}
    for i=1,n do ids[DATA.callouts[i].id] = true end
    return function(id) return ids[id] == true end
end
local function load(store,clock,random,data,allowed)
    local d=Dispatch.new(store,clock,random,data or DATA,allowed)
    local n=0
    while d.status()=="loading" do
        n=n+1; T.truthy(n<200,"bounded loader")
        T.wait(0); d.loadStep()
    end
    T.wait(0)
    return d
end
local function rig(seed,random,allowed)
    local f=fake(seed)
    local time=100
    local roll=0
    local d=load(f.store,function() return time end,random or function() return roll end,nil,allowed)
    T.equal(d.status(),"ready")
    return d,f,function(n) time=n end,function(n) roll=n end
end
local function ctx(types)
    local possible={}
    for _,c in ipairs(DATA.callouts) do possible[c.location_type]=true end
    return {on_duty=true,available=true,location_types=types or possible}
end
local function start(d,c)
    local e,err=d.startById(c.id,ctx())
    T.truthy(e,err); T.equal(e.state,"offered"); T.equal(e.definition,c)
    return e.token
end
local function arrive(d,id)
    local e=d.accept(id); T.truthy(e); T.equal(e.state,"accepted"); T.equal(e.radio_situation,"callout_accept")
    T.equal(d.advance(id,"en_route").state,"en_route")
    T.equal(d.advance(id,"on_scene").state,"on_scene")
end
local function bind(d,id,c)
    local people={}
    for i,p in ipairs(c.people_involved) do
        local pid=string.format("p-%09d",i)
        T.truthy(d.bindPerson(id,p.id,pid)); people[p.id]=pid
    end
    return people
end

T.test("callouts: all 30 actual scenarios and 66 explicit outcomes",function()
    local rngCalls=0
    local d,f=rig(nil,function() rngCalls=rngCalls+1; return 0 end)
    local n=0
    T.equal(#DATA.callouts,30)
    for _,c in ipairs(DATA.callouts) do
        for _,o in ipairs(c.outcomes) do
            local id=start(d,c); arrive(d,id)
            local people=bind(d,id,c)
            local e,err=d.resolve(id,o.id)
            T.truthy(e,err); T.equal(e.state,"resolved"); T.equal(e.outcome_id,o.id)
            T.equal(e.save_error,nil); T.equal(d.current(),nil); T.equal(#e.record_updates,#o.record_updates)
            for j,u in ipairs(o.record_updates) do
                local expected=Content.copy(u)
                expected.slot_id=u.person_id; expected.person_id=people[u.person_id]
                T.equal(e.record_updates[j],expected)
                T.equal(e.record_updates[j].conviction,false)
            end
            if o.later_encounter then
                local expected=Content.copy(o.later_encounter)
                expected.slot_id=expected.person_id; expected.person_id=people[expected.person_id]
                T.equal(e.later_encounter,expected)
            else T.equal(e.later_encounter,nil) end
            T.equal(d.resolve(id,o.id),nil); T.equal(d.recent(1)[1].outcome_id,o.id)
            T.truthy(History.encodedSize(f.raw())<=History.MAX_BYTES)
            n=n+1; T.wait(0)
        end
    end
    T.equal(n,66); T.equal(rngCalls,0,"explicit outcomes must never use chance")
end)

T.test("callouts: invalid transitions, stale token, bindings and detached copies",function()
    local d=rig()
    local c=DATA.callouts[1]
    local id=start(d,c)
    T.equal(d.startById(c.id,ctx()),nil)
    T.equal(d.advance(id,"en_route"),nil); T.equal(d.resolve(id,c.outcomes[1].id),nil)
    T.equal(d.bindPerson(id,c.people_involved[1].id,"p-000000001"),false)
    local snap=d.current(); snap.definition.title="changed"; snap.people.driver="wrong"
    T.equal(d.current().definition.title,c.title); T.equal(d.current().people.driver,nil)
    T.equal(d.accept(id+1),nil); T.truthy(d.accept(id))
    T.equal(d.accept(id),nil); T.equal(d.decline(id),nil); T.equal(d.advance(id,"on_scene"),nil)
    T.equal(d.bindPerson(id,"bad","p-000000001"),false)
    T.equal(d.bindPerson(id,"driver",123),false); T.equal(d.bindPerson(id,"driver","p-000000000"),false)
    T.truthy(d.bindPerson(id,"driver","p-000000001"))
    T.truthy(d.bindPerson(id,"driver","p-000000001"))
    T.equal(d.bindPerson(id,"driver","p-000000002"),false)
    T.equal(d.bindPerson(id,"caller","p-000000001"),false)
    T.truthy(d.advance(id,"en_route")); T.equal(d.advance(id,"en_route"),nil)
    T.truthy(d.advance(id,"on_scene"))
    T.equal(d.resolve(id,"missing"),nil)
    T.equal(d.resolve(id,DATA.callouts[2].outcomes[1].id),nil)
    T.truthy(d.resolve(id,c.outcomes[1].id)); T.equal(d.current(),nil)
    local nextId=start(d,c); T.truthy(nextId~=id)
    T.equal(d.cancel(id,"player_cancelled"),nil); T.equal(d.current().token,nextId)
    local e=d.cancel(nextId,"player_cancelled"); T.equal(e.state,"cancelled")
    T.equal(d.cancel(nextId,"player_cancelled"),nil)
end)

T.test("callouts: unbound update refused without closing, no adverse update to witnesses",function()
    local d=rig()
    local c=DATA.callouts[1]; local id=start(d,c); arrive(d,id)
    local e,err=d.resolve(id,c.outcomes[2].id)
    T.equal(e,nil); T.equal(err,"unbound_person:driver"); T.equal(d.current().state,"on_scene")
    bind(d,id,c); local done=d.resolve(id,c.outcomes[2].id)
    T.equal(#done.record_updates,1); T.equal(done.record_updates[1].slot_id,"driver")
end)

T.test("callouts: decline, expiry, availability and clock failures close cleanly",function()
    local d,f,time=rig()
    local c=DATA.callouts[1]
    local id=start(d,c); local e=d.decline(id); T.equal(e.state,"declined"); T.equal(e.radio_situation,"callout_decline")
    id=start(d,c); time(130); e=d.tick(ctx()); T.equal(e.state,"expired"); T.equal(d.accept(id),nil)
    id=start(d,c); time(160); local late,why=d.accept(id); T.equal(late.state,"expired"); T.equal(why,"offer_expired")
    id=start(d,c); local unavailable=ctx(); unavailable.available=false
    T.equal(d.tick(unavailable).state,"cancelled")
    id=start(d,c); local missing=ctx({}); T.equal(d.tick(missing).reason,"scene_unavailable")
    id=start(d,c); time(0/0); local invalid,why2=d.accept(id); T.equal(invalid.state,"cancelled"); T.equal(why2,"invalid_clock")
    time(170); id=start(d,c); time(169); T.equal(d.tick(ctx()).reason,"clock_reset")
    T.equal(d.current(),nil); T.truthy(f.writes()>0)
end)

T.test("callouts: lifecycle cleanup at every live state and only once",function()
    local d=rig()
    local c=DATA.callouts[1]
    for _,reason in ipairs({"off_duty","death","reload","unload"}) do
        for stage=1,4 do
            local id=start(d,c)
            if stage>=2 then T.truthy(d.accept(id)) end
            if stage>=3 then T.truthy(d.advance(id,"en_route")) end
            if stage>=4 then T.truthy(d.advance(id,"on_scene")) end
            local e
            if reason=="off_duty" then e=d.tick({on_duty=false,available=false,location_types={}})
            else e=d.shutdown(reason) end
            T.equal(e.state,"cancelled"); T.equal(e.reason,reason); T.equal(e.token,id)
            T.equal(e.record_updates,nil); T.equal(d.current(),nil); T.equal(d.shutdown(reason),nil)
            T.wait(0)
        end
    end
end)

T.test("callouts: scheduler gates on duty, priority weight, gap and locations; no repeat",function()
    local d,f,time,roll=rig(nil,nil,firstN(4))
    local all=ctx()
    all.on_duty=false
    T.equal(d.tick(all),nil); T.equal(f.writes(),0)
    all.on_duty=true; all.available=false
    T.equal(d.tick(all),nil); T.equal(d.startById(DATA.callouts[1].id,all),nil)
    all.available=true
    roll(0); T.equal(d.tick(all),nil)
    time(144.9); T.equal(d.tick(all),nil)
    time(145); local first=d.tick(all); T.equal(first.callout_id,DATA.callouts[1].id)
    T.truthy(d.decline(first.token))
    -- Only last call's type possible: cooldown, not permanent exclusion.
    local single=ctx({[DATA.callouts[1].location_type]=true})
    T.equal(d.tick(single),nil); time(190)
    local e,err=d.tick(single); T.equal(e,nil); T.equal(err,"repeat_cooldown")
    time(205); roll(0); local second=d.tick(all); T.truthy(second.callout_id~=first.callout_id)
    T.truthy(d.decline(second.token))
    T.equal(d.tick(all),nil); time(250); local third=d.tick(all)
    T.truthy(third.callout_id~=first.callout_id and third.callout_id~=second.callout_id)
    T.truthy(d.decline(third.token))
    -- Same candidate pair, low weighted 1 vs high weighted 5.
    local low=DATA.callouts[1]; local high=DATA.callouts[4]
    local a,_,set,r=rig(nil,nil,firstN(4))
    local pair=ctx({[low.location_type]=true,[high.location_type]=true})
    a.tick(pair); set(145); r(0.2); T.equal(a.tick(pair).callout_id,high.id)
    local b,_,set2,r2=rig(nil,nil,firstN(4)); r2(0.99); b.tick(pair); set2(219); T.equal(b.tick(pair),nil)
    set2(220); r2(0.1); T.equal(b.tick(pair).callout_id,low.id)
    local unsupported=ctx({}); T.equal(b.startById(low.id,unsupported),nil)
    local idle=rig(); local no,reason=idle.startById(low.id,unsupported); T.equal(no,nil); T.equal(reason,"location_unavailable")
end)

T.test("callouts: reload cancels provisional offer, excludes recent and keeps only ID/outcome history",function()
    local d,f=rig()
    local c=DATA.callouts[1]
    local id=start(d,c); arrive(d,id); bind(d,id,c)
    T.truthy(d.resolve(id,c.outcomes[1].id))
    local next=start(d,DATA.callouts[2]); T.truthy(d.accept(next))
    local reopened,_,time=rig(f.raw())
    T.equal(reopened.current(),nil); local recent=reopened.recent(2)
    T.equal(recent[1].state,"cancelled"); T.equal(recent[2].outcome_id,c.outcomes[1].id)
    T.equal(string.find(f.raw(),"p-000000001",1,true),nil)
    recent[1].state="tampered"; T.equal(reopened.recent(1)[1].state,"cancelled")
    reopened.tick(ctx()); time(145)
    local e=reopened.tick(ctx()); T.truthy(e.callout_id~=c.id and e.callout_id~=DATA.callouts[2].id)
end)

T.test("callouts: invalid random and read/write faults fail closed; terminal cleanup survives store failure",function()
    local d,f,time,roll=rig()
    local c=DATA.callouts[1]
    roll(1); local e,why=d.tick(ctx()); T.equal(e,nil); T.equal(why,"invalid_random")
    roll(0); d.tick(ctx()); time(145); roll(-1); e,why=d.tick(ctx()); T.equal(e,nil); T.equal(why,"invalid_random")
    f.fault.reject=true; e,why=d.startById(c.id,ctx()); T.equal(e,nil); T.equal(why,"history_write_uncertain")
    T.equal(d.current(),nil); T.equal(d.status(),"history_write_uncertain")
    local a,g=rig(); local id=start(a,c); arrive(a,id); bind(a,id,c)
    g.fault.after=true
    e=a.resolve(id,c.outcomes[1].id); T.equal(e.state,"resolved"); T.equal(e.save_error,"history_write_uncertain")
    T.equal(#e.record_updates,1); T.equal(a.current(),nil); T.equal(a.resolve(id,c.outcomes[1].id),nil)
    local bad=fake("1\nmalformed"); local r=load(bad.store,function() return 0 end,function() return 0 end)
    T.equal(r.status(),"ready"); T.equal(r.historyStatus(),"damaged_history"); T.equal(bad.writes(),0)
    for _,raw in ipairs({"2","1\n"..string.rep("X",2001),"1\n"..c.id.."\tresolved\twrong"}) do
        local h=fake(raw); local loaded=load(h.store,function() return 0 end,function() return 0 end)
        T.equal(loaded.status(),"ready")
        T.truthy(loaded.historyStatus()=="damaged_history" or loaded.historyStatus()=="unsupported_history_version")
        T.equal(h.raw(),raw); T.equal(h.writes(),0)
    end
    local read=fake(); read.fault.read=true
    local failed=load(read.store,function() return 0 end,function() return 0 end)
    T.equal(failed.status(),"ready"); T.equal(failed.historyStatus(),"history_read_failed"); T.equal(read.writes(),0)
end)

T.test("callouts: incremental loader accepts generated reference rows and publishes only on completion",function()
    local data=Content.copy(DATA)
    for _,o in ipairs(data.offenses) do
        o.warning=false; o.citation=false; o.arrest=false
        for _,action in ipairs(o.enforcement) do o[action]=true end
        o.enforcement=nil
    end
    local f=fake(); local d=Dispatch.new(f.store,function() return 0 end,function() return 0 end,data)
    T.equal(d.status(),"loading")
    local steps=0
    while d.status()=="loading" do
        T.equal(d.getDefinition(DATA.callouts[1].id),nil)
        T.equal(d.startById(DATA.callouts[1].id,ctx()),nil)
        T.equal(d.radio("officer","on_duty",{unit="X"}),nil)
        T.wait(0); d.loadStep(); steps=steps+1; T.truthy(steps<200)
    end
    T.equal(d.status(),"ready"); T.truthy(steps>30)
    T.equal(d.getDefinition(DATA.callouts[1].id),DATA.callouts[1])
    data.callouts[1].title="external mutation"
    T.equal(d.getDefinition(DATA.callouts[1].id),DATA.callouts[1]); T.equal(f.writes(),0)
end)

T.test("callouts: malformed content reports specific path and never publishes partial data",function()
    local mutations={
        {function(x) x.callouts[1].priority="urgent" end,"callouts[1]"},
        {function(x) x.callouts[2].id=x.callouts[1].id end,"callouts[2]"},
        {function(x) x.callouts[1].people_involved[1].personality_id="lfr.personality.missing" end,"people_involved"},
        {function(x) x.callouts[1].outcomes[1].record_updates[1].person_id="nobody" end,"record_updates"},
        {function(x) x.callouts[1].outcomes[1].record_updates[1].conviction=true end,"conviction"},
        {function(x) x.callouts[1].outcomes[2].record_updates[1].offense_ids={"lfr.offense.dui"} end,"disallowed"},
        {function(x) x.callouts[1].outcomes[1].later_encounter.require_same_persistent_person=false end,"later_encounter"},
        {function(x) x.radio_lines[1].text_en="Copy {unit" end,"radio_lines[1]"},
        {function(x) x.radio_lines[1].text_en="Copy {unknown}" end,"radio_lines[1]"},
        {function(x) x.radio_lines[2].id=x.radio_lines[1].id end,"radio_lines[2]"},
        {function(x) x.radio_lines[1].speaker="driver" end,"radio_lines[1]"},
        {function(x) x.callouts[2]=nil end,"callouts"},
    }
    for _,m in ipairs(mutations) do
        local data=Content.copy(DATA); m[1](data)
        local f=fake()
        local d=load(f.store,function() return 0 end,function() return 0 end,data)
        T.truthy(string.find(d.status(),m[2],1,true),d.status())
        T.equal(d.getDefinition(DATA.callouts[1].id),nil)
        T.equal(d.startById(DATA.callouts[1].id,ctx()),nil); T.equal(f.writes(),0)
        T.wait(0)
    end
end)

T.test("callouts: radio substitutes only available safe values, no repeats, both speakers and ordering",function()
    local d=rig()
    local values={unit="LFR-12",plate="ABC123",location="Beach Road",offense="speeding"}
    local groups={}
    for _,r in ipairs(DATA.radio_lines) do groups[r.speaker.."/"..r.situation]=r end
    for _,r in pairs(groups) do
        local a,err=d.radio(r.speaker,r.situation,values); T.truthy(a,err)
        local b=d.radio(r.speaker,r.situation,values); T.truthy(b)
        T.truthy(a.id~=b.id); T.truthy(a.text~=b.text)
        T.equal(a.speaker,r.speaker); T.equal(a.situation,r.situation)
        T.equal(string.find(a.text,"[{}]"),nil); T.equal(string.find(b.text,"[{}]"),nil)
        T.wait(0)
    end
    T.equal(d.radio("officer","on_duty",{unit="{plate}"}),nil)
    T.equal(d.radio("officer","on_duty",{unit="X",other="Y"}),nil)
    T.equal(d.radio("officer","not_a_situation",values),nil)
    local m,reason=d.radio("officer","on_duty",{})
    T.equal(m,nil); T.equal(reason,"missing_radio_values")
    local no,why=d.radio("officer","plate_check_request",{unit="LFR-12"})
    T.equal(no,nil); T.equal(why,"missing_radio_values")
    -- Only .03 has no unit placeholder, so repeat is better than silence.
    local single=d.radio("officer","plate_check_request",{plate="ABC123"})
    T.truthy(single); T.equal(single.id,"lfr.radio.officer.plate_check_request.03")
    local duplicate,why2=d.radio("officer","plate_check_request",{plate="ABC123"})
    T.equal(duplicate,single); T.equal(why2,nil)
    local onlyUnit=d.radio("dispatcher","plate_clear",{unit="LFR-12"})
    T.truthy(onlyUnit); T.equal(d.radio("dispatcher","plate_clear",{unit="LFR-12"}),onlyUnit)
    T.equal(Radio.first("plate_clear"),"dispatcher"); T.equal(Radio.first("plate_check_request"),"officer")
    T.equal(Radio.first("backup_arrived"),"officer"); T.equal(Radio.first("warrant_confirmed"),"dispatcher")
end)

T.test("callouts: 1, 2 and 3 feasible locations rotate for 60000 seconds and after reload",function()
    for pool=1,3 do
        local f=fake()
        local t=100
        local function reopen() return load(f.store,function() return t end,function() return 0 end,nil,firstN(pool)) end
        local d=reopen()
        local types,allowed,counts={}, {}, {}
        for k=1,pool do
            local c=DATA.callouts[k]
            types[c.location_type]=true; allowed[c.id]=true; counts[c.id]=0
        end
        local current=ctx(types)
        local lastId,lastTime=nil,nil
        local offers=0
        local afterReload=0
        for n=0,4000 do
            t=100+n*15
            if n==2000 then
                d=reopen()
                T.equal(d.recent(1)[1].callout_id,lastId)
                T.equal(d.current(),nil)
            end
            local e,why=d.tick(current)
            if e then
                T.truthy(allowed[e.callout_id])
                if lastId then
                    if pool==1 then T.truthy(t-lastTime>=Dispatch.REPEAT_GAP)
                    else T.truthy(e.callout_id~=lastId) end
                end
                if n>=2000 then
                    if afterReload==0 and pool==1 then T.truthy(t>=30100+Dispatch.REPEAT_GAP) end
                    afterReload=afterReload+1
                end
                lastId,lastTime=e.callout_id,t
                counts[e.callout_id]=counts[e.callout_id]+1
                offers=offers+1
                T.truthy(d.decline(e.token))
                -- Keep the runner under its 300-second per-file time limit.
                -- At most two bounded offer/decline pairs between yields.
                if offers%2==0 then T.wait(0) end
            else
                T.truthy(why==nil or why=="repeat_cooldown",why)
            end
            if n%16==0 then T.wait(0) end
        end
        local minimum=150; if pool>1 then minimum=900 end
        T.truthy(offers>=minimum and afterReload>minimum/3,"scheduler starved")
        for _,count in pairs(counts) do T.truthy(math.abs(count-offers/pool)<=1) end
        T.equal(offers,pool==1 and 200 or 1000)
        T.equal(afterReload,pool==1 and 100 or 500)
        T.wait(0)
    end
end)

T.test("callouts: oldest recent fallback uses newest occurrence and empty location retry",function()
    local a,b,c=DATA.callouts[1],DATA.callouts[2],DATA.callouts[3]
    local raw="1\n"..b.id.."\tdeclined\t\n"..a.id.."\tdeclined\t\n"..b.id.."\tdeclined\t"
    local d,_,time=rig(raw,nil,firstN(3))
    local pair=ctx({[a.location_type]=true,[b.location_type]=true})
    d.tick(pair); time(145); T.equal(d.tick(pair).callout_id,a.id)
    local reset,_,resetTime=rig(nil,nil,firstN(3))
    resetTime(60000); local first=start(reset,a)
    resetTime(1); local terminal,clockError=reset.accept(first)
    T.equal(terminal.state,"cancelled"); T.equal(clockError,"clock_reset")
    local single=ctx({[a.location_type]=true})
    reset.tick(single); resetTime(46); T.equal(reset.tick(single),nil)
    resetTime(301); T.equal(reset.tick(single).callout_id,a.id)
    local idle,_,set=rig(nil,nil,firstN(3))
    idle.tick(ctx({})); set(145); local e,err=idle.tick(ctx({}))
    T.equal(e,nil); T.equal(err,"no_eligible_callout")
    set(160); T.equal(idle.tick(ctx({[c.location_type]=true})).callout_id,c.id)
end)

T.test("callouts: busy periods preserve planned gap and enforce ten-second grace",function()
    local d,_,time=rig()
    local free=ctx()
    local busy=ctx(); busy.available=false
    d.tick(free) -- due at 145
    for _,n in ipairs({110,120,130}) do
        time(n); T.equal(d.tick(busy),nil)
        time(n+1); T.equal(d.tick(free),nil)
    end
    time(144); T.equal(d.tick(free),nil)
    time(145); T.truthy(d.tick(free)) -- gap was not reset
    d.decline(d.current().token)
    d.tick(free) -- due at 190
    time(180); T.equal(d.tick(busy),nil)
    time(200); T.equal(d.tick(busy),nil)
    T.equal(d.tick(free),nil) -- overdue, still ten seconds after returning free
    time(209); T.equal(d.tick(free),nil)
    time(210); T.truthy(d.tick(free))
    d.decline(d.current().token)
    d.tick(free)
    time(220); T.equal(d.tick({on_duty=false,available=false,location_types={}}),nil)
    time(400); T.equal(d.tick(free),nil)
    time(444); T.equal(d.tick(free),nil)
    time(445); T.truthy(d.tick(free))
end)

T.test("callouts: damaged, future and unreadable saves keep memory-only history",function()
    for _,scenario in ipairs({
        {raw="1\nmalformed",diagnostic="damaged_history"},
        {raw="2",diagnostic="unsupported_history_version"},
        {raw="1",read=true,diagnostic="history_read_failed"},
    }) do
        local f=fake(scenario.raw); f.fault.read=scenario.read
        local t=100
        local d=load(f.store,function() return t end,function() return 0 end)
        T.equal(d.status(),"ready"); T.equal(d.historyStatus(),scenario.diagnostic)
        d.tick(ctx()); t=145; local offered=d.tick(ctx()); T.truthy(offered)
        local id=offered.token; arrive(d,id); bind(d,id,offered.definition)
        local done=d.resolve(id,offered.definition.outcomes[1].id)
        T.equal(done.state,"resolved"); T.equal(done.save_error,nil)
        T.equal(d.recent(1)[1].outcome_id,done.outcome_id)
        for k=1,30 do
            local next=start(d,DATA.callouts[(k-1)%#DATA.callouts+1])
            T.truthy(d.decline(next)); T.wait(0)
        end
        T.truthy(#d.recent(100)<=History.MAX_ROWS)
        T.equal(d.historyStatus(),scenario.diagnostic)
        T.equal(f.raw(),scenario.raw); T.equal(f.writes(),0)
        local reload=load(f.store,function() return t end,function() return 0 end)
        T.equal(reload.status(),"ready"); T.equal(reload.historyStatus(),scenario.diagnostic)
        T.equal(#reload.recent(100),0); T.equal(f.writes(),0)
    end
end)

T.test("callouts: every offense name renders in every offense template; overflow chooses another line",function()
    local combinations=0
    local longest=0
    local d=rig()
    for _,offense in ipairs(DATA.offenses) do
        longest=math.max(longest,#offense.name)
        local values={unit="LFR-12",plate="ABC123",location="Beach Road",offense=offense.name}
        for _,line in ipairs(DATA.radio_lines) do
            if string.find(line.text_en,"{offense}",1,true) then
                local key=Content.group(line.speaker,line.situation)
                local picker=Radio.new({calls={},byId={},radio={[key]={line}}},function() return 0 end)
                local m,err=picker.pick(line.speaker,line.situation,values)
                T.truthy(m,err); T.equal(m.id,line.id)
                T.truthy(string.find(m.text,offense.name,1,true)); T.truthy(#m.text<=160)
                T.equal(picker.pick(line.speaker,line.situation,values),m)
                combinations=combinations+1
            end
        end
        T.truthy(d.radio("dispatcher","on_duty",values)) -- unused long offense cannot silence a line
        T.wait(0)
    end
    T.equal(combinations,2*#DATA.offenses); T.truthy(longest>=70)
    local group="officer/arrest"
    local lines={
        {id="long",speaker="officer",situation="arrest",text_en="Dispatch, {unit}: {offense}"},
        {id="short",speaker="officer",situation="arrest",text_en="Copy {unit}."},
    }
    local picker=Radio.new({calls={},byId={},radio={[group]=lines}},function() return 0 end)
    local values={unit="LFR-12",offense=string.rep("x",160)}
    T.equal(picker.pick("officer","arrest",values).id,"short")
    T.equal(picker.pick("officer","arrest",values).id,"short")
end)

T.test("callouts: real VISE storage stress peaks at 1971 bytes with shared settings",function()
    local keys={Dispatch.KEY,"callouts.test.padding1","callouts.test.padding2","callouts.test.padding3","callouts.test.padding4"}
    local old={}
    for _,key in ipairs(keys) do old[key]=vise.storage.get(key) end
    if old[Dispatch.KEY]~=nil then T.truthy(vise.storage.remove(Dispatch.KEY)) end
    for i=2,#keys do
        local bytes=16000; if i==5 then bytes=15000 end
        T.truthy(vise.storage.set(keys[i],string.rep("x",bytes)))
        T.wait(0)
    end
    local function adapter()
        return Store.new({get=vise.storage.get,set=vise.storage.set,remove=vise.storage.remove},function() return 0 end,function() end)
    end
    local store=adapter()
    local d=load(store,function() return 100 end,function() return 0 end)
    local c=DATA.callouts[6]; local o=c.outcomes[2]
    local high,highOffer=0,0
    for i=1,60 do
        local id=start(d,c); T.wait(0)
        T.truthy(store.flush()); T.equal(store.pending_count(),0)
        local pending=vise.storage.get(Dispatch.KEY)
        local offerBytes=History.encodedSize(pending)
        T.truthy(offerBytes<=History.MAX_BYTES)
        highOffer=math.max(highOffer,offerBytes)
        if i==1 then
            local recovered=load(adapter(),function() return 100 end,function() return 0 end)
            T.equal(recovered.current(),nil); T.equal(recovered.recent(1)[1].state,"cancelled")
        end
        T.wait(0); arrive(d,id); bind(d,id,c)
        local e=d.resolve(id,o.id); T.truthy(e); T.equal(e.save_error,nil); T.wait(0)
        T.truthy(store.flush()); T.equal(store.pending_count(),0)
        local persisted=vise.storage.get(Dispatch.KEY)
        T.equal(type(persisted),"string")
        T.equal(store.get(Dispatch.KEY),persisted)
        local bytes=History.encodedSize(persisted)
        T.truthy(bytes<=History.MAX_BYTES); high=math.max(high,bytes)
        T.wait(0)
    end
    T.equal(highOffer,1971); T.equal(high,1929); T.equal(#d.recent(100),23) -- byte cap, not just 24-row cap
    local reopened=load(adapter(),function() return 100 end,function() return 0 end)
    T.equal(reopened.status(),"ready"); T.equal(reopened.current(),nil)
    T.equal(reopened.recent(100),d.recent(100))
    for i=2,#keys do
        local bytes=16000; if i==5 then bytes=15000 end
        T.equal(vise.storage.get(keys[i]),string.rep("x",bytes))
    end
    for _,key in ipairs(keys) do
        if old[key]~=nil then T.truthy(vise.storage.set(key,old[key]))
        else T.truthy(vise.storage.remove(key)) end
        T.wait(0)
    end
end)
