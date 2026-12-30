# Leonida First Responder

A free police mod for **GTA VI on PC**, in the spirit of LSPDFR, built on [VISE](https://github.com/letilav0/VISE). This is the rewrite: English throughout, small modules, and an in-car computer at its centre.

It is built step by step. **Here so far:** going on and off duty, at the station door or anywhere, with a uniform, duty weapons and a patrol car. The traffic stop is here as a first version: pull over, talk, papers, warnings, citations and arrests. **It has not been tried in the game yet.**

| Step | What it brings |
| --- | --- |
| 1. Skeleton | On and off duty, settings, keys, tests |
| 1b. Station | Stations on the map, duty at the door, uniform, weapons, patrol car |
| 2. Traffic stop | Pull over, computer, ID card, questions, tests, search, tickets |
| 3. Arrest | Cuffs, transport, booking, impound, report |
| 4. On foot | Stop anyone, gunpoint stops, ambient events |
| 5. Callouts | Calls from dispatch, and callout packs |
| 6. Backup and services | Agencies, tow, coroner, helicopter, spike strips |
| 7. Pursuits | Tactics, lost suspects, BOLOs |
| 8. Career | XP, ranks, reputation, HUD |

## Install

You need game build 1.0.2.1 and VISE 0.9.0 or newer.

1. Remove the old mod first: move `leonida_responder.luau` out of the `scripts` folder. Both use the same keys.
2. Unpack the zip into the folder that holds `vise.ini`, so that `lfr.luau` ends up in its `scripts` folder and `lfr_lamps.asi`, `lfr_voice.asi` and the folder `lfr_voice` in `plugins`. A new plugin needs a restart of the game. With Larp More Better that is `%LOCALAPPDATA%\larp-more-better\bin`, not the folder with the game's own files.
3. For spoken lines, start `plugins\lfr_voice\get-voices.cmd` once. It downloads about 460 MB. Without it you read the lines, as before.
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

## Traffic stop

1. On duty and at the wheel, get right behind a car, closer than 150 feet, and press Alt+R. A blue marker shows which car it is. It drives to the right and stops. In a crossing, in a turn, at a red light or where the side of the road is taken it first drives on to the next place at the side of the road (new, not tried in the game yet).
2. Get out, walk up to the driver, who lowers the window, and press TALK. On a truck the button is outside the driver's door, within reach from the road (new, not tried in the game yet). In the list you ask for the papers, ask what happened, pick the reason for the stop, such as speeding or reckless driving, give a warning, write a citation for that reason or for anything you found, open the sobriety tests and searches, and choose your tone.
3. *Let the driver go* ends the stop. Alt+R does so at any moment, and so do the end of your shift and driving far away.

**Arrest.** *Arrest the driver* in the same list opens once you know of something they can be arrested for, such as a suspended license, once you ran it, or reckless driving. The driver gets out. Step up close and press CUFF: you turn to each other and play the arrest of the game's own officers, at arm's length and in about four seconds, or the cuffs are simply on when the game does not play it or *Play the cuffing* in the settings is off. They follow you. Go to a back door of your patrol car and press PUT IN CAR. Behind the driver's side you seat them like the game's officers do: you walk them to the door, open it, keep a hand on their head as they get in, and shut it. At the other door, or when that does not work, you step aside, the door opens, and they climb in with their arms held back. When you sit at the wheel instead, the door opens by itself for them. The marker then shows the nearest station, but any will do: stop there, get out, step up to them and press BOOK: the door opens, they step out and walk toward the station. Only then is the arrest on their record. Alt+R, pressed twice, sets them free; so do the end of your shift, your death and leaving them far behind. Their own car stays where it is and goes back to the game. Tried in the game on 2026-12-27 and 28, all but the cuffing, the way into your car and the walk into the station as they are now.

**Drivers who run or resist.** Most drivers do as you say. By the numbers in `content/pursuits.json` about 1 stop in 30 goes wrong; in this test build it is about 1 in 4 (`Chase.odds` in `stop/chase.luau`, 1 is normal). It can happen as you pull them over, at the window, as they get out, at the cuffs or on the way to your car. Impaired drivers, those with a suspended license and those with something illegal are more likely to try. Now and then you notice a sign first; *Calm the driver down* in the list can then keep them there. In a chase the marker shows where you saw them last, and you tell dispatch where they go. They slow down and give up after half a minute or more, or jump out and run, also when their car is stuck or wrecked: get out too and get right up to them. Whoever gives up or is caught is under arrest, with what you saw added to the charges, and the arrest goes on from the cuffs. Alt+R, pressed twice, calls the chase off. Somebody far away whom you have not seen for some seconds has got away. Whoever only resists stops by themselves after a few seconds; CALM DOWN over them can end it sooner. *Drivers may run or resist* in the settings turns all of this off. Not tried in the game yet.

**Sobriety tests and searches.** At the window you are told what you notice, such as a smell of alcohol or an opened can in the car. *Sobriety tests and searches* in the same list has the rest. For all of them and for the searches, ask the driver to step out first, and press TALK again once they stand there. A search needs a reason: their yes, an open can in sight, signs of drinking or drugs that hold up, or something illegal you already found. A gun in sight allows a pat down. Rows you cannot use say why. A driver can refuse, and that alone proves nothing. For driving under the influence you need a breath number from 0.080, or something you noticed plus two failed tests. Whatever is found is checked at once; what is illegal can be cited or is in the arrest list. After the cuffs a SEARCH prompt lets you search your prisoner, and what they carry is added to the charges. Search the car before you arrest: afterwards it goes back to the game. You and the driver act the tests and searches out: the breath test, the walk and turn and the stand on one leg are scenes the game has for its own roadside stops. For a search the driver turns away with the hands up while you go through the pockets. The car you search from the side you stand on, then at its trunk. The result comes at the end; walk to cut it short. For the eye test you do what the game's own officers do: about 1.3 m away, a pencil upright in the left hand moves from side to side, and a driver who shows signs sways along. For the walk and turn the driver walks the way that is free of cars. *Act out tests and searches* in the settings turns this off, and without the animation the result is there at once. A stolen item has no offense yet. The same driver stopped again has the same things. In the game on 2026-12-28 the eye test and the breath test next to the car looked right, except that the tester sat a little too far back. At the window the hand went over the roof, so the tests are only outside now. You did not walk to the car, to the trunk or to your place for the walk and turn, because the order used for it does nothing here. Another one is used now, and that is not tried in the game yet.

**At gunpoint.** With your gun drawn, up to 50 feet from the stopped car, Alt+T orders the driver out. Close by, the button says GET OUT instead of TALK. They get out and keep their hands up until you put the gun away. If they stand there already, the same key makes them raise their hands. In the game on 2026-12-27 they got out but kept their hands down, because the buttons had also put the gun away. That is changed, not tried in the game yet.

**Plates and names.** The papers only show what the driver hands you. Whether the license is suspended or the car is insured comes from a check, and there are two ways. In your patrol car, while it stands, Alt+I opens the police computer: *PLATE* runs the car you stopped, or the car right ahead of yours before you stop it, *PERSON* runs the license you were handed, also at a call. Anywhere else ask dispatch, with *Radio dispatch* in the driver's list or on the *Radio* page of the LFR menu: dispatch answers over the radio after a few seconds. On foot with empty hands you hold your radio meanwhile; *Take the radio in your hand* in the settings turns that off. A plate that comes back expired or uninsured is a reason for the stop. A warrant from the court (see *Court*) shows here too. No car is reported stolen yet. Not tried in the game yet.

**Court.** Every citation, also one from a call, and every booking goes to court. The hearing is 2 to 7 days later, in days of the game's clock; you are told when the case is filed and how it ends. What counts is how you know of the offense: a speeder your radar measured is a stronger case than one you only saw, and a breath number, a paper or something found in a search is stronger than a guess. *COURT* on the police computer lists the open cases with their day and how good the evidence for each charge is, and the last 20 verdicts with the fine, points, days in jail and what the court made of your work. It has consequences: whoever is in jail is not on the road, a suspended license shows at the next check and comes back when the time is over, convictions make the next sentence harder, and somebody who does not come to the hearing can get a warrant. Meet them again and run their name: *Active warrant* is then in the arrest list, and the booking serves it. Verdicts wait while you are busy with a stop or at a call. The numbers are in `content/court.json` and are made up for the game, not real law. Not tried in the game yet.

**Records.** Once you have talked to a driver, they, their car and what you did stay on record, also after the game closes: up to 32 drivers with their last 5 stops. Now and then one of them is at the wheel again. They remember how the last stop went, and a check of the name tells how often they were stopped, warned, cited and arrested. *CONTACTS* on the police computer lists them, newest first, with their license, convictions, court cases, car and past stops. The plate on record is the one on the car (new, not tried in the game yet); when it cannot be read, LFR makes one up. The game decides what the driver looks like, so somebody you meet again after a restart can have another face.

**At the window.** A driver who stands lets go of the driving: the steering wheel stays still. While you are within 12 m they look at you, in the car and outside, except during the tests and searches. Not tried in the game yet.

**Making way.** With lights and siren on, cars ahead of you slow down, pull to the right, stand there and drive on once you are past. Cars waiting at a red light, oncoming traffic and cars well to your left are left to the game. *Traffic makes way for the siren* in the settings turns this off. Not tried in the game yet.

**Radar.** In your patrol car on duty the HUD shows the speed limit of the street, and how fast the car in front of you and the one behind you drive, up to 150 feet away. The limit comes from the speed limit signs you drive past: *SIGN* under the number. Until you have passed one on a street it is an estimate, *EST.*: what signs mostly say where the game sets its traffic to such a speed. A sign you have seen is remembered until the game closes. The game's traffic does not go by the signs: 30 to 40 mph is normal where they say 25. So where a sign says less than 40, a car turns yellow only when it is faster than the traffic there too, mostly above 40 mph, and red from 5 mph more. On highways, where traffic goes past the sign as well, it is measured the same way against the game's number there. Elsewhere it is yellow above the limit and red from 5 mph above it. The number with the plus counts from the limit; only red with SPD counts as speeding. In front it reads the car that Alt+R would stop. `--` means no car, or no limit known there. In the game on 2026-12-27 the limit followed the signs. Not tried yet: that it stays when you get out and in again, and on short pieces of road without a name.

**Backup.** On duty, press Alt+B or take *Request backup* on the Radio page of the LFR menu, during a stop, an arrest, a call or anywhere else. A patrol car with one officer comes from the department whose station is closest, with lights and siren, and is on your map while it drives. It stops behind your patrol car if that stands at the road near you, else at the side of the road. The siren goes off, the light bar stays on, and the officer gets out, stands by you and watches whoever you deal with. Ask again for a second unit, from another department; two is the most. *Send backup away* on the same page lets them all go back on patrol, and so do the end of your shift, your death and driving off without them. When the stop, arrest or call is over and you sit in a car again, they leave by themselves, also when they are still on their way. Where a car cannot reach you, such as a pedestrian area, the officer walks the last part and is on your map. When a driver runs from you, units join in: they go after the car, get back into theirs for it, or run after somebody on foot and hold them for you. The arrest stays yours: they do not cuff anyone or take your prisoner yet. Tried in the game on 2026-12-27; leaving by themselves and walking the last part came after that and are not tried yet, and neither is joining a chase.

**Services.** LFR menu, page *Services*, on duty. *Tow truck*: a flatbed takes the closest empty car within 15 m, also the car of a driver under arrest, but not yours, a police car or one of a stop that is not over. *Ambulance*: two medics treat the closest person who is badly hurt, and take them along when that does not help. *Fire engine*: for a fire within 30 m. *Coroner*: for somebody the game says is dead. Medics wait for the fire crew, the coroner for the medics. *Police helicopter*: follows whoever runs from you, else it circles over you, for up to three minutes. *Roadblock* and *Tire strip*: only in a chase by car, on a straight, level piece of road 120 to 210 m ahead of the driver; the strip bursts only that driver's tires. *Send all of them away* does that. Further than 450 m from where you asked they go by themselves, except in a chase. The rules and the lines are in `content/services.json`. None of this was tried in the game yet.

Police cars, ambulances and fire trucks are never picked. Most drivers stop, see *Drivers who run or resist*. What somebody did and who they are is made up when you stop them. A car your radar had in red in the last two minutes is stopped for speeding, and you can cite it. Where the radar knows no limit, speeding counts from 85 mph. The offenses, the kinds of drivers and what they say are in [content](content/README.md).

## Callouts

On duty and free, dispatch offers you a call every one to two minutes, or when you use *Ask for a call* on the *Radio* page of the LFR menu.

1. The radio says what happened, where, and how far it is. You have half a minute for your answer.
2. Taken, the place is on your map with a route. The people are there once you are close, and so is what the call is about: the alligator, two cars that bumped, a bag or another object. The bags are tried in the game; the alligator, and the cars since their fix, are not. It stays until you are far away. Where two crashed cars have no room, only the one that was hit is there.
3. Get out, walk up to everybody and press TALK. What really happened is drawn anew for each call. A citation opens only when you have heard everybody and there is an offense; otherwise settle it without one. It goes on record under the name on their license.

Eight calls so far: an alligator in a drive-through line, a mixed-up beach bag, a bump in a parking lot, a giant flamingo on the road, a broken sprinkler, gas that was not paid for, a singer who will not stop, and a customer with a mannequin. The last five are new and not tried in the game. They are played at 109 real places. You get no calls during a traffic stop, during an arrest or with a prisoner. Death, the end of your shift, driving off and shots near the people close the call. *Calls from dispatch* on the *Radio* page turns them off. There is no arrest at a call yet. Where there is no free ground for the alligator or the cars, the call goes on without them.

## Your shift

- **Stations.** Every department is on the map, and the closest one shows a badge over its door. Use the prompt there to go on or off duty. *Go to the station at my waypoint* takes you to the door. A marker that is off can be moved with *Put the station marker here*.
- **Uniform.** You wear the clothes of that department's officers and keep your own head and hair. Your own clothes come back after the shift. If you die in uniform, it goes on again when you are back. End your shift before you save and quit.
- **Weapons.** Baton and pistol, only into free places; with a handgun of your own you get no second one. Only what you were handed is taken back. The game gives a taser to officers but not to Jason and Lucia.
- **Play as an officer** (locked in this version: the row in the menu says so, and you keep your own body also when it was switched on before). For the shift you get the body of one of the department's officers, and with it the taser. Your own character waits unseen and you are back in it at the end. Never save the game during such a shift.
- **Patrol car.** When you start at a station, one of the cars parked there becomes yours. *Bring my patrol car* brings it to you wherever you are. Where none like it is parked, a copy is made: on the nearest street, or on open ground where there is only a motorway or nothing. It is open and the key is in it. Departments only drive certain models, so you choose among the cars known to be theirs; the same livery on white and on black counts as two. A new choice comes by itself while you are on duty. *Choose from every police car* opens the whole list. The mod learns more from officers at the wheel and from cars parked at the stations; *Copy the police car next to me* does it by hand. A police car that has no light bar in the game gets one.
- **Career.** What you do on duty counts: stops, arrests, calls, chases and what the court makes of your cases. Going off duty shows a short report with your experience, new commendations and a promotion if there is one. A fair warning is worth as much as a ticket, calling off a chase is never held against you, mistakes cost little, and your rank never goes down or locks anything. *Career* in the LFR menu shows your rank, the last report and all 20 commendations. Switch *Career* off there for a sandbox with reports but without ranks; both keep their own book. **Not tried in the game yet.**
- **Gates.** The gates in the yard of a police station open for you on duty and close behind you. Needs the plugin.
- **Respect.** On duty nobody pulls you out of your car, and after a shot people run instead of fighting you.
- **Lights.** On duty L3 works the light bar of a police car instead of the horn, and the bar works without the siren. It colours the road and the houses around (*Glow around the car*, on the lights page). The Coast Guard's Granger has no lights in the game at all.
- **Voices.** On duty dispatch, you and the people you talk to are heard, not only read. **Not tried in the game yet.** All of it is AI speech, made on your PC while you play by a helper program, `lfr_voice.exe`; nothing you do is sent anywhere. Dispatch comes over the radio, in one of two voices for each shift. People are heard from where they stand, a man with a man's voice and a woman with a woman's, and keep their voice. A new line takes about a second or two to make, one you have heard before is there at once. The helper runs on duty only, on two processor threads at low priority, and needs about 700 MB of memory. *Spoken lines* in the settings turns it off. While they speak their mouths move, with the game's own talking faces, not word by word; yours does not. **Not tried in the game yet.**
- **Patrol HUD.** The call sign matches dispatch and the computer. The status line shows the current stop stage. In the patrol car, R/B, siren and the amber Advisor show selected commands. LEFT and RIGHT are steady direction symbols. BOTH includes the game's two-sided fallback and does not confirm a moving pattern. When all three are off they share a short row. The radar marks speeding with SPD and shows F and R limits separately when the targets differ. Speech stays visible under the LFR menu and computer.
- **HUD layout.** Under *Settings*, *Patrol HUD*, move, resize or hide any of the six parts. The default stack adjusts to their sizes. Moving a part gives it a free position. Old saved positions are kept. Use *Put the HUD back* to reset to the new stack. The layout editor shows sample data and keeps live captions below it. Offline tests only so far.
- **LFR menu.** Arrows, Enter and Backspace, or the D-pad, A and B. While it is open the game does not get those buttons; gas, brake and steering stay yours.

**Light bar Advisor.** With the emergency lights off the whole bar, front and back, fills up in yellow towards the side of the blinker, and outwards with the hazard lights. With the emergency lights on there is no yellow while you drive; below 5 mph the blinker makes an arrow at the back and the front flashes red and blue, to direct traffic. *Manual Advisor* in the F4 menu does it without a blinker. If it runs the wrong way on a car, *Swap left and right on this light bar* in the F4 menu or the LFR menu turns it round for every car of that model. This needs the plugin `lfr_lamps.asi`.
- **Siren sounds.** Four other sirens instead of the game's, from *Siren sound* on the lights page, once the sound files are in `scripts/lfr/sirens` (see the note there). Heard from where the car is.

Uniform, weapons, the car at the station and the map badges can be switched off in the F4 page. `[*]` in front of a row means on, `[ ]` means off, `[-]` locked in this version. The row changes up to about a second after your click; clicking again in that second changes nothing.

## Working on it

- `scripts/lfr.luau` loads the modules in `scripts/lib/lfr/` and runs them. `core/types.luau` lists the shared state and who owns each part; `core/events.luau` lists the events.
- Every line the player reads is in `text/en.luau`, every key in `data/keys.luau`.
- `plugins-source/lfr_voice` holds the plugin and the helper that speak; who has which voice is in `data/voices.luau`. After a change to what dispatch says, run `tools/voice-words.py`.
- `tools/scene-clips.py` turns our own scenes (`tools/own-scenes.py`, `tools/own-arrest-scenes.py`) into the clips in `mods/stream/addon`, and `tools/clip-view.py` draws them in Blender as the game would play them. Nothing in them comes from the game's files.
- `tools/scene-preview.py vise.log --draw DIR` draws the test scenes that the recorder (F4 menu, a test) wrote to the log, and says how far to stand.
- `tools/blender-scenes.py vise.log --out DIR` builds the same scenes in Blender to scale, with pictures from the front, side and top, and checks the way the driver walks against a car. `--movie` makes videos too.
- `tools/own-scenes.py DIR` and `tools/own-arrest-scenes.py DIR` write our own sobriety tests, arrest and searches, made from scratch, for `blender-scenes.py` to draw. The second one also says where bodies go into each other or into the car. They are drafts with ordinary body sizes, not clips for the game yet.
- `tools/check.sh <VISE folder> <luau-lsp program>` runs the type check and the other offline checks.
- `vise-mod-test scripts --lib <VISE>/scripts/lib --natives <VISE>/profiles/natives.1.0.2.1.json --tests tests --seconds 300` runs the tests without the game.

## Licence and credits

GPL-3.0, see [LICENSE](LICENSE). The mod builds on Leonida Patrol by Zockernext and Leonida Dispatch by Fritix; see [NOTICE.md](NOTICE.md).
