# Leonida First Responder

A free police mod for **GTA VI on PC**, in the spirit of LSPDFR, built on [VISE](https://github.com/letilav0/VISE). This is the rewrite: English throughout, small modules, and an in-car computer at its centre.

**Patrol expansion preview.** This branch brings patrol, service requests, interviews and follow-up investigations together for offline testing. Use a separate test save. The preview still needs in-game validation. See [the test update guide](docs/TEST-UPDATE.md) for backup, verification and rollback.

## Try a shift

1. Go on duty. Under **Duty**, choose a radio number and the calls you prefer for this department. The number follows you across the HUD, computer and radio. **Ask for a call** favors a new nearby scene of that kind, with other calls available when none fit. Automatic dispatch keeps its full range.
2. On free patrol, walk up to a pedestrian and select **Talk to a pedestrian** from the main menu. Ask about their welfare, request a first name or offer directions. People can decline or walk away. Voluntary contacts create no police record.
3. Open the LFR menu for up to two shortcuts for the current scene. Actions stay in place until you reopen it. Follow the dispatch prompts and check **Calls** in the computer. On a routine incident, make the scene safe and inspect the relevant object or activity before taking statements. Career is under **Duty**.
4. Open **Radio → Request six units** to fill the available patrol slots, or use **Alt+B** for a single unit. Choose **Select backup unit** to hold, regroup or dismiss one car. Open **Services** for specialist crews.
5. Run an observed plate. In **PLATE** on the computer, ask for a follow-up on a clear result. Return next shift and read the response. A theft report is a lead. Confirm the plate, vehicle model and papers during a stop to send a sighting with an incident number, or refer an unresolved report to detectives on a later shift. A match alone never authorizes an arrest. The board keeps up to six leads and replaces closed ones first.

**Choose one build.** For an existing Test install, use the **LeonidaFirstResponder** artifact with the Test page and higher pursuit odds. Each green run contains a full update. You can skip intermediate builds. The **Offline** ZIP is a separate patrol configuration with standard pursuit odds and the Test page disabled. **LFR-Animation-Review** is a standalone HTML viewer. It needs no installation.

**Community packs.** In Settings, open Community packs while off duty. Switch installed fleets or calls on and off. Existing records remain intact. Your saved radio number and call preference override fleet defaults until you choose Restore assignment defaults on the Duty page. Captured cars remain available. Adding new packs requires a source rebuild. See [fleet packs](sdk/FLEET.md) and [callouts](sdk/README.md).

**Patrol test.** Enable 60-minute patrol test in Settings for local timing and cleanup summaries. Switch it off to finish early. No report is uploaded. See [the test procedure](docs/PATROL-TEST.md).

Source checkouts include an English data-pack SDK in `sdk/README.md` and the offline test plan in `docs/PATROL-TEST.md`.

## Install

**Existing Test build on Windows.** Close GTA VI. Extract the outer **LeonidaFirstResponder** artifact into a new folder outside the game. Leave the inner ZIP closed beside the two installer files. Run `Install-LFR.cmd` once with Python 3.9 or newer. The updater verifies the package, creates a local backup, updates LFR files and checks the result. See [test update and restore](docs/TEST-UPDATE.md) for a custom VISE location or a read-only check. Use the next steps only for a manual installation.

The target is game build 1.0.2.1. The automated simulations use VISE 0.9.0. VISE 1.2.2 is the intended in-game test version.

1. Remove the old mod first: move `leonida_responder.luau` out of the `scripts` folder. Both use the same keys.
2. Unpack the zip into the folder that holds `vise.ini`, so that `lfr.luau` ends up in its `scripts` folder and `lfr_lamps.asi`, `lfr_voice.asi` and the folder `lfr_voice` in `plugins`. A new plugin needs a restart of the game. With Larp More Better that is `%LOCALAPPDATA%\larp-more-better\bin`, not the folder with the game's own files.
3. For officer, dispatch and local voices, start `plugins\lfr_voice\get-voices.cmd` once. It downloads about 460 MB. Game replies and captions work without it.
4. Start the game. A small message says the mod is ready.

## Controls

| | Keyboard | Controller |
| --- | --- | --- |
| Go on or off duty | F3 | LB + D-pad Down |
| Pull over the car ahead, or let it go | Alt+R | LB + D-pad Up |
| Light bar on or off (no siren) | Q | tap L3 |
| Light bar and siren together, on or off | F4 page | hold L3 |
| Siren chirp | Shift+G | tap L3 twice |
| Siren on or off, the light bar stays | G | F4 page |
| Next siren sound, while the siren is on | F1 | |
| Turn signal left or right | the game's own | D-pad Left or Right, the game's own |
| Hazard lights, the light bar runs outwards | | tap D-pad Down twice |
| Next light bar pattern | Shift+Q | F4 page |
| With your gun drawn: order the driver out, hands up | Alt+T | RB + D-pad Up |
| Take a call | Alt+Y | LB + D-pad Right |
| Turn down a call, or give it up (press twice) | Alt+N | LB + D-pad Left |
| Request backup | Alt+B | LFR menu → Radio |
| LFR menu: all of this and the settings | Alt+O | RB + D-pad Down |
| Police computer, in your patrol car while it stands | Alt+I | LFR menu |
| Show or hide the HUD | Alt+U | LFR menu |
| The same rows in VISE's menu, as a backup | F4 → Extensions & Custom Menus → LFR 1 to 4 | the same menu |

## Test page (test builds only)

LFR menu, page *Test*, on duty: start any playable call a few steps ahead of you, let the next driver you pull over drive off, or put an injured person, a dead person, an empty car or a burning car close by for the services. *Mark this moment in the log* writes a line with `test: MARK` when something looks wrong. Test calls and arrests go on your record like any other. `Stage.shown` in `scripts/lib/lfr/test/stage.luau` turns the page off; it must be `false` in a release. Not tried in the game yet.

## Police prompts while aiming

In **Settings**, switch on **Police prompts while aiming** for a test. On foot and on duty, hold the game's focus or aim control on a civilian within 3 m. Select **Ask name**, **Check welfare** or **Give directions**. If they introduce themselves you can ask for ID. Release focus to end a voluntary conversation. The original pedestrian menu is still available. At a traffic stop, focus on that driver for the current window action.

This uses VISE's native prompt groups. Their exact placement beside the game's own interaction choices, key conflicts and behavior on controllers need in-game testing. Turn the setting off to go back to the ordinary prompts. It defaults to off.

## Traffic stop

1. On duty and at the wheel, follow within 150 feet and press **Alt+R**. A blue marker identifies the car. Leave room for the driver to change lanes. LFR checks the right curb, the approach and the length of the vehicle. A driver already stopped for your siren can stay there if the spot still checks out. At a junction or an obstruction the driver may have to continue to another spot. If the same moving vehicle blocks two approaches, the driver can briefly slow to let it pull ahead. A stopped queue or a pedestrian still blocks the maneuver.
2. Get out, walk up to the driver, who lowers the window, and press TALK. On a truck the button is outside the driver's door, within reach from the road (new, not tried in the game yet). In the list you ask for the papers, ask what happened, pick the reason for the stop, such as speeding or reckless driving, give a warning, write a citation for that reason or for anything you found, open the sobriety tests and searches, and choose your tone.
3. *Let the driver go* ends the stop. Alt+R does so at any moment, and so do the end of your shift and driving far away.

Police cars, ambulances and fire trucks are never picked. Most drivers stop, see *Drivers who run or resist*. What somebody did and who they are is made up when you stop them. A car your radar had in red in the last two minutes is stopped for speeding, and you can cite it. Where the radar knows no limit, speeding counts from 85 mph. The offenses, the kinds of drivers and what they say are in [content](content/README.md).

**Arrest.** Once you have grounds for an arrest, choose *Arrest the driver*, select the charge and walk up to the driver. Press **CUFF** on foot, at the same level and within two metres. The officer and driver turn towards each other and use a paired arrest scene. If they lose contact, get close again and retry. When the clips are unavailable or *Play the cuffing* is off, the game can apply cuffs directly.

A cuffed person follows you. Walk alongside them at a normal pace with your weapon holstered for the escort gesture. Press **SEARCH** to check a prisoner or request **Prisoner pickup**. For your own transport, stand by a rear door of the patrol car and press **PUT IN CAR**. The paired seating scene uses the door behind the driver. The other side uses ordinary entry. The seat must be confirmed before you drive off. Stop at any station, get out and press **BOOK** beside the prisoner. Booking adds the arrest to the record. Press **Alt+R** twice to release them.

**Drivers who run or resist.** Most drivers do as you say. By the numbers in `content/pursuits.json` about 1 stop in 30 goes wrong. In the development ZIP only it is about 1 in 4 (`Chase.odds` in `stop/chase.luau`, 1 is normal). It can happen as you pull them over, at the window, as they get out, at the cuffs or on the way to your car. Impaired drivers, those with a suspended license and those with something illegal are more likely to try. Now and then you notice a sign first; *Calm the driver down* in the list can then keep them there. In a chase the marker shows where you saw them last, and you tell dispatch where they go. A moving, driveable car has a planned pursuit of 3–8 minutes before the driver slows to surrender. A disabled car or a full minute stuck at 1 m/s or less can send the driver running on foot earlier. Getting back behind the wheel resumes the original timer. Catching someone or accepting a surrender ends the chase. If you observed an arrestable offense, the arrest goes on from the cuffs. An earlier arrest resumes with its original grounds. Otherwise you can talk to the driver again or end the stop. Alt+R, pressed twice, calls the chase off. Somebody far away whom you have not seen for some seconds has got away. Whoever only resists stops by themselves after a few seconds; CALM DOWN over them can end it sooner. *Drivers may run or resist* in the settings turns all of this off. Not tried in the game yet.

**Sobriety tests and searches.** Ask the driver to step out, then press **TALK** again. Open *Sobriety tests and searches* to see the grounds for each action. Consent, visible contraband or corroborated signs of impairment can open different checks. A refusal by itself proves nothing. LFR uses a breath result of at least 0.080 or an observed sign plus two failed tests for its DUI charge.

The eye and breath tests, pat-down, prisoner search, front-seat searches and trunk search use LFR's own clips. The draft changes how the officer plants their feet, turns their forearms and grips the test equipment. You can [review the hands and poses offline](docs/ENGINEERING.md) before playing. The walk-and-turn and one-leg stand use game scenes. Leave room on level ground. Walk away to interrupt a check. An interrupted check gives no result. If a door jams, try a usable opening. Search the car before arresting the driver, since custody releases their vehicle.

**At gunpoint.** With your gun drawn, up to 50 feet from the stopped car, Alt+T orders the driver out. Close by, the button says GET OUT instead of TALK. They get out and keep their hands up until you put the gun away. If they stand there already, the same key makes them raise their hands. In the game on 2026-12-27 they got out but kept their hands down, because the buttons had also put the gun away. That is changed, not tried in the game yet.

**Plates and names.** The papers only show what the driver hands you. Whether the license is suspended or the car is insured comes from a check, and there are two ways. In your patrol car, while it stands, Alt+I opens the police computer: *PLATE* runs the car you stopped, or the car right ahead of yours before you stop it, *PERSON* runs the license you were handed, also at a call. Anywhere else ask dispatch, with *Radio dispatch* in the driver's list or on the *Radio* page of the LFR menu: dispatch answers over the radio after a few seconds. On foot with empty hands you hold your radio meanwhile; *Take the radio in your hand* in the settings turns that off. A plate that comes back expired or uninsured is a reason for the stop. A warrant from the court (see *Court*) shows here too. Some checked plates now return theft reports. Open PLATE to review them. Not tried in the game yet.

**Court.** Citations and bookings go to court separately. The court has 40 places and four waiting slots. A waiting case gets its date when a place opens. The filing notice identifies any part that did not go through. The hearing is 2 to 7 days later, in days of the game's clock; you are told when the case is filed and how it ends. What counts is how you know of the offense: a speeder your radar measured is a stronger case than one you only saw, and a breath number, a paper or something found in a search is stronger than a guess. *COURT* on the police computer lists the open cases with their day and how good the evidence for each charge is, and the last 20 verdicts with the fine, points, days in jail and what the court made of your work. It has consequences: whoever is in jail is not on the road, a suspended license shows at the next check and comes back when the time is over, convictions make the next sentence harder, and somebody who does not come to the hearing can get a warrant. Run their name to confirm the warrant. A possible match alone does not unlock an arrest. A booking serves the confirmed warrant for that person. Verdicts wait while you are busy with a stop or at a call. The numbers are in `content/court.json` and are made up for the game, not real law. Not tried in the game yet.

**Records.** Once you have talked to a driver, they, their car and what you did stay on record, also after the game closes: up to 32 drivers with their last 5 stops. LFR keeps people with pending cases in preference to other eligible records. If their record must be archived, the verdict notice says so. A save warning means a write failed and LFR is still retrying. Wait for recovery before quitting. Now and then one of them is at the wheel again. They remember how the last stop went, and a check of the name tells how often they were stopped, warned, cited and arrested. *CONTACTS* on the police computer lists them, newest first, with their license, convictions, court cases, car and past stops. The plate on record is the one on the car (new, not tried in the game yet); when it cannot be read, LFR makes one up. The game decides what the driver looks like, so somebody you meet again after a restart can have another face.

**At the window.** A driver who stands lets go of the driving: the steering wheel stays still. While you are within 12 m they look at you, in the car and outside, except during the tests and searches. Not tried in the game yet.

**Making way.** With lights and siren on, cars ahead of you slow down, pull to the right, stand there and drive on once you are past. Cars waiting at a red light, oncoming traffic and cars well to your left are left to the game. *Traffic makes way for the siren* in the settings turns this off. Not tried in the game yet.

**Radar.** In your patrol car on duty the HUD shows the speed limit of the street, and how fast the car in front of you and the one behind you drive, up to 150 feet away. The limit comes from the speed limit signs you drive past: *SIGN* under the number. Until you have passed one on a street it is an estimate, *EST.*: what signs mostly say where the game sets its traffic to such a speed. A sign you have seen is remembered until the game closes. The game's traffic does not go by the signs: 30 to 40 mph is normal where they say 25. So where a sign says less than 40, a car turns yellow only when it is faster than the traffic there too, mostly above 40 mph, and red from 5 mph more. On highways, where traffic goes past the sign as well, it is measured the same way against the game's number there. Elsewhere it is yellow above the limit and red from 5 mph above it. The number with the plus counts from the limit; only red with SPD counts as speeding. In front it reads the car that Alt+R would stop. `--` means no car, or no limit known there. In the game on 2026-12-27 the limit followed the signs. Not tried yet: that it stays when you get out and in again, and on short pieces of road without a name.

**Backup.** Press **Alt+B** to add one unit. **Radio → Request six units** fills the remaining slots up to six. Dispatch assigns a number first, then sends cars one at a time. The Radio page shows the number assigned, including requests still being prepared. Each responding car gets a matching numbered shield on the map. A failed request frees its slot. Parked patrol and service vehicles share a list of planned stops so two responding cars can choose different spaces on the same street.

Use **Radio → Select backup unit** to choose a number. **Hold here** keeps an officer on foot at their post. **Regroup** brings them back into the response. **Send selected unit away** releases that unit. **Send backup away** dismisses the whole group, including pending requests. New occupants of a vacant slot get fresh orders. Officers who are free to follow join a pursuit with different following distances. They can leave their cars to cover the last stretch on foot.

**Field actions.** The officer puts the radio away to examine evidence. Move close enough to reach the object. LFR checks that the prop reaches the officer's hand before counting a pickup in diagnostics. A visual inspection can still finish with the item on the ground. If the officer falls or a gesture breaks off early, return to the prompt and retry. On a traffic stop, an interrupted prisoner search keeps the cuffs on and restores the search prompt. You can use manual results with animations off. When a clip is unavailable before playback starts, some non-balance checks can fall back to a manual result.

**Silent Alarm at the Bank.** The Test menu can stage the call. LFR asks the game to suppress duplicate witness reports about the responding officer and the identified suspect on scene, whoever fires first. It intervenes when identified bank security targets the officer. It checks for newly arrived guards at the first shot of a burst. Guards engaging the suspect keep their orders. If a shot ends the encounter, existing guards and the officer stay covered for at most another 3.5 seconds from the shot. Cancelling, leaving, going off duty or taking the prisoner into custody ends the protection immediately. The bank's own scripts can still intervene. The first shot is the key check in play.

### Services

On duty, open **LFR menu → Services**. Choose **Ambulance** or **Coroner** for the nearest eligible person within 40 m. To pick someone yourself, choose **Find casualties**. Select a result below it within 20 seconds. Directions are relative to where you faced during the search. If a person is gone or their condition changes, search again. The search checks nearby people, the ground, stopped vehicles and the most recent driver. Crowds, slopes and unreported entities can still hide people.

Ground crews look for an approach on the street serving the scene before trying nearby roads. Tow, fire, EMS, coroner and transport wait for progress toward a stopping place before saying they are on their way. A unit already there can report arrival directly. The optional [route comparison](docs/DIAGNOSTICS.md) records a second possible start for comparison without redirecting the unit.

**Tow truck** takes an eligible empty car or motorcycle within 25 m. The crew checks the model’s seat count, including a passenger behind the rider. A delayed seat, size or speed reading gets up to 1.5 seconds to resolve. LFR checks the same vehicle again before calling the truck. Bicycles are excluded. Your car, police vehicles and unreleased evidence are protected. **Fire engine** checks for fires within 30 m. Medics wait for fire crews. A coroner request waits for a dispatched ambulance. An unrelated injury alone cannot hold up collection. **Police helicopter** follows the pursuit or searches above you. **Send all of them away** also cancels any pending casualty search. Patrol backup is separate on Radio. During a vehicle chase, each patrol unit checks the distance to the suspect, uses a moving road target if it falls behind and resumes pursuit with space for the other units.

**Prisoner pickup** sends a transport crew for a cuffed person. Remain close, confirm the handover and wait for the car to leave. If pickup fails, continue with the original arrest. **K-9 unit** can check the outside of a stopped car or track a fleeing driver on foot. A dog alert provides grounds to search. A charge requires evidence.

**Settings → Vehicle search items** shows physical items in car searches when the models load. A packet, weapon or drink stays in the car until an actual hand comes within reach. A missed reach leaves it there for inspection. Objects are temporary and inert. **Local ID photos** optionally captures a small portrait from the screen on this computer. Poor camera angles can crop the wrong area. Leave this off if you do not want local images.

**Settings → Service animations** controls role-specific crew actions. Medics can check the casualty and prepare a kit from separate positions. The coroner photographs and examines the body. For an ambulance or coroner transfer, both responders must reach the person, lift together and walk to the rear doors. The tow operator works at the vehicle before using the winch controls. A cable and ramp guides are projected into view. The vehicle rolls onto the deck one axle at a time. The operator pauses for blocked space and checks that the vehicle actually reaches the bed. Firefighters attempt a water effect from an attached nozzle. With animations on, missing hand contact or an inaccessible rear door stops a transfer. Turning animations off keeps the approach and handoff checks.

For someone seated in a parked car, medics approach the door and keep the patient in place. The coroner verifies the original seat has cleared before lifting a body. Tow operators walk around both the load and the truck to reach the lever. A blocked approach to the bumper or lever can interrupt a tow. After loading, crews check the seats again and look for both the vehicle and its load moving before reporting a departure.

During a vehicle pursuit in the Test build, choose **Roadblock** or **Spike strip**. Dispatch stages the equipment and checks the road ahead for up to 45 seconds once it is ready. Continue following the vehicle. The marker appears only after placement checks succeed. A roadblock can use one car on a narrow street or two on a wider street, with space left to pass. A spike strip targets the original pursued car. Bridges, junctions, crowds or unavailable ground can still prevent deployment. The offline package hides both options.

**Map key.** Each symbol follows a responding unit or marks deployed equipment. If custom sprites are unavailable, VISE can show a standard marker instead.

| Symbol | Unit | Symbol | Unit |
| --- | --- | --- | --- |
| <img src="scripts/lfr/icons/ems.png" width="32" alt=""> | Ambulance | <img src="scripts/lfr/icons/coroner.png" width="32" alt=""> | Coroner |
| <img src="scripts/lfr/icons/tow.png" width="32" alt=""> | Tow truck | <img src="scripts/lfr/icons/fire.png" width="32" alt=""> | Fire engine |
| <img src="scripts/lfr/icons/helicopter.png" width="32" alt=""> | Police helicopter | <img src="scripts/lfr/icons/k9.png" width="32" alt=""> | K-9 |
| <img src="scripts/lfr/icons/spike_strip.png" width="32" alt=""> | Spike strip | <img src="scripts/lfr/icons/roadblock.png" width="32" alt=""> | Roadblock |
| <img src="scripts/lfr/icons/transport.png" width="32" alt=""> | Prisoner pickup | <img src="scripts/lfr/icons/unit_1.png" width="32" alt=""> | Backup units 1–6 |

In the last played Test build (`79f60ad`), some drivers failed to find a curb, bank security targeted the officer after shots, service actions were hard to see and dispatch rejected road equipment. The revised behavior has simulation coverage. It still needs a single-player patrol on the installed game.


## Callouts

On your first shift, open the LFR menu and choose **Patrol car** to bring a car, or continue on foot. On the **Radio** page choose **Available** to receive offers every minute or two while free. **Busy** pauses new offers. Dispatch remembers your choice. **Ask for a call** works in either mode while calls are enabled.

Reopen **Calls** in the police computer for the location, dispatch message, time left to answer and interviews still needed. If ending duty would cancel a stop, pursuit or accepted call, or release a prisoner, repeat the command within six seconds to confirm.

The radio offers a location and gives you 30 seconds to answer. Accept with Alt+Y or decline with Alt+N. After accepting, drive to the marker. You can also use **Test** to stage a particular scene. Staged stops and arrests use the same records as patrol.

- The 18 routine calls require a scene action. Keep people away from a live alligator, inspect impact points on damaged cars or identify the correct bag before returning it. If an essential actor or object cannot be created, the call can end without a finding.
- **Settings → Priority incidents** adds 12 experimental calls to ordinary patrol. Its default is off. Test can stage these calls independently. Store, bank and ATM robberies, shots fired, a drive-by, a knife threat and a hostage scene include live suspects. Bank and ATM scenes use exterior locations. Talk, check witnesses and handle evidence when it is safe. A report by itself cannot prove a charge.
- The other five cover a missing sedan, a store alarm, a boat ramp dispute, a warrant check and Lane Trouble. For Lane Trouble follow the marked driver until prompted and use the usual stop key. A medical complaint, witnessed bad driving and a test result lead to different outcomes. A warrant offer on patrol requires an eligible active warrant.

At a missing sedan, store alarm or boat ramp dispute, someone falling down can pause the interview. Wait for them to get back up. If they are hurt, request EMS and stay close for treatment. A different patient being treated cannot advance the interview.

The draft connects 30 calls to game actions. Each new route through a scene still needs game testing.

## Your shift

- **Stations.** Every department is on the map, and the closest one shows a badge over its door. Use the prompt there to go on or off duty. *Go to the station at my waypoint* takes you to the door. A marker that is off can be moved with *Put the station marker here*.
- **Uniform.** You wear the clothes of that department's officers and keep your own head and hair. Your own clothes come back after the shift. If you die in uniform, it goes on again when you are back. End your shift before you save and quit.
- **Weapons.** Baton and pistol, only into free places; with a handgun of your own you get no second one. Only what you were handed is taken back. The game gives a taser to officers but not to Jason and Lucia.
- **Play as an officer** (locked in this version: the row in the menu says so, and you keep your own body also when it was switched on before). For the shift you get the body of one of the department's officers, and with it the taser. Your own character waits unseen and you are back in it at the end. Never save the game during such a shift.
- **Patrol car.** When you start at a station, one of the cars parked there becomes yours. *Bring my patrol car* brings it to you wherever you are. Where none like it is parked, a copy is made: on the nearest street, or on open ground where there is only a motorway or nothing. It is open and the key is in it. Departments only drive certain models, so you choose among the cars known to be theirs; the same livery on white and on black counts as two. A new choice comes by itself while you are on duty. *Choose from every police car* opens the whole list. The mod learns more from officers at the wheel and from cars parked at the stations; *Copy the police car next to me* does it by hand. A police car that has no light bar in the game gets one.
- **Career.** What you do on duty counts: stops, arrests, calls, chases and what the court makes of your cases. Going off duty shows a short report with your experience, new commendations and a promotion if there is one. A fair warning is worth as much as a ticket, calling off a chase is never held against you, mistakes cost little, and your rank never goes down or locks anything. *Career* in the LFR menu shows your rank, the last report and all 20 commendations. Switch *Career* off there for a sandbox with reports but without ranks; each keeps its own progress and last report. Contacts, pending cases and verdicts show a shared incident number. A delayed verdict counts toward the profile used when the contact closed. Older cases without a recorded profile are left out of career credit. **Not tried in the game yet.**
- **Gates.** The gates in the yard of a police station open for you on duty and close behind you. Needs the plugin.
- **Respect.** On duty nobody pulls you out of your car, and after a shot people run instead of fighting you.
- **Lights.** On duty L3 works the light bar of a police car instead of the horn, and the bar works without the siren. It colours the road and the houses around (*Glow around the car*, on the lights page). The Coast Guard's Granger has no lights in the game at all.
- **Voices.** Enable **Spoken lines** with positive volume and choose **LFR menu → Settings → NPC voice → Game only** for the live person's own reactions. This is the new profile default. Saved choices stay as they were. Try a window greeting, directions on foot or an interview at a call. Details the game cannot say stay in captions. **Game + assigned** can speak custom lines with a permitted local performance you select for one person. **Game + local** fills gaps with the standard local cast. **Local speech** uses it for all dialogue. Officer and radio voices stay local. See [NPC voice setup](docs/LOCAL-SPEECH.md).
- **Patrol HUD.** The call sign matches dispatch and the computer. The status line shows the current stop stage. In the patrol car, R/B, siren and the amber Advisor show selected commands. LEFT and RIGHT are steady direction symbols. BOTH includes the game's two-sided fallback and does not confirm a moving pattern. When all three are off they share a short row. The radar marks speeding with SPD and shows F and R limits separately when the targets differ. Speech stays visible under the LFR menu and computer.
- **HUD layout.** Under *Settings*, *Patrol HUD*, move, resize or hide any of the six parts. The default stack adjusts to their sizes. Moving a part gives it a free position. Old saved positions are kept. Use *Put the HUD back* to reset to the new stack. The layout editor shows sample data and keeps live captions below it. Offline tests only so far.
- **LFR menu.** Arrows, Enter and Backspace, or the D-pad, A and B. While it is open the game does not get those buttons; gas, brake and steering stay yours.

**Light bar Advisor.** With the emergency lights off the whole bar, front and back, fills up in yellow towards the side of the blinker, and outwards with the hazard lights. With the emergency lights on there is no yellow while you drive; below 5 mph the blinker makes an arrow at the back and the front flashes red and blue, to direct traffic. *Manual Advisor* in the F4 menu does it without a blinker. If it runs the wrong way on a car, *Swap left and right on this light bar* in the F4 menu or the LFR menu turns it round for every car of that model. This needs the plugin `lfr_lamps.asi`.
- **Siren sounds.** Four other sirens instead of the game's, from *Siren sound* on the lights page, once the sound files are in `scripts/lfr/sirens` (see the note there). Heard from where the car is. With a custom tone playing, LFR can ask traffic to use a clear roadside space. When there is no safe bay, a moving driver in your lane can slow briefly to give you room. Switching the siren off or passing the driver releases that request.

Uniform, weapons, the car at the station and the map badges can be switched off in the F4 page. `[*]` in front of a row means on, `[ ]` means off, `[-]` locked in this version. The row changes up to about a second after your click; clicking again in that second changes nothing.

## Working on it

See [private log diagnostics and MCP](docs/DIAGNOSTICS.md), [the LSPDFR comparison](docs/PATROL-COVERAGE.md) and [the patrol procedure](docs/PATROL-TEST.md).

- `scripts/lfr.luau` loads the modules in `scripts/lib/lfr/` and runs them. `core/types.luau` lists the shared state and who owns each part; `core/events.luau` lists the events.
- Every line the player reads is in `text/en.luau`, every key in `data/keys.luau`.
- `plugins-source/lfr_voice` holds the plugin and the helper that speak; who has which voice is in `data/voices.luau`. After a change to what dispatch says, run `tools/voice-words.py`.
- The **LFR-Animation-Review** artifact opens in a browser without a network connection. Use the scene selector to inspect the hands, turn the view and scrub by frame. See [offline choreography checks](docs/ENGINEERING.md#offline-choreography-checks).
- `tools/scene-clips.py` turns our own scenes (`tools/own-scenes.py`, `tools/own-arrest-scenes.py`) into the clips in `mods/stream/addon`, and `tools/clip-view.py` draws their authored poses in Blender. Nothing in them comes from the game's files.
- `tools/clip-check.py CLIPS vise.log` plays clips on the joints measured in the game and compares them with a recording. The joints match the recording of 2026-12-31.
- `tools/scene-preview.py vise.log --draw DIR` draws scenes from a log of the old recorder (in the builds up to b9db2c4), and says how far to stand.
- `tools/blender-scenes.py vise.log --out DIR` builds the same scenes in Blender to scale, with pictures from the front, side and top, and checks the way the driver walks against a car. `--movie` makes videos too.
- `tools/own-scenes.py DIR` and `tools/own-arrest-scenes.py DIR` write our own sobriety tests, arrest and searches, made from scratch, for `blender-scenes.py` to draw. The second one also says where bodies go into each other or into the car. 
- `tools/check.sh <VISE folder> <luau-lsp program>` runs the type check and the other offline checks.
- `vise-mod-test scripts --lib <VISE>/scripts/lib --natives <VISE>/profiles/natives.1.0.2.1.json --tests tests --seconds 900` runs the tests without the game.

## Licence and credits

GPL-3.0, see [LICENSE](LICENSE). The mod builds on Leonida Patrol by Zockernext and Leonida Dispatch by Fritix; see [NOTICE.md](NOTICE.md).
