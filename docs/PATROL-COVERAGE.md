# Patrol coverage compared with LSPDFR

Reviewed 2026-12-31 against all 17 pages in the [official 0.4 feature index](https://www.lcpdfr.com/wiki/lspdfr/04/features/), the [release highlights](https://www.lcpdfr.com/lspdfr/04/) and the [0.4.9 change history](https://www.lcpdfr.com/downloads/gta5mods/g17media/7792-lspd-first-response/). This compares published behavior, without importing code, text, game files or recordings. It does not attempt to inventory every community plugin.

**Seen in game** draws on the handoff and the last reported patrol on `79f60ad`. That patrol exposed trouble finding a curb, bank security targeting the officer, an apparent robbery report at the first shot, unconvincing service animations and rejected road equipment. The subsequent changes have only been simulated. **Partial** means there is a working path or source implementation with gaps. **Missing** means no equivalent player action was found. **Omitted** marks integrations deliberately left outside offline patrol. Source paths below are relative to `scripts/lib/lfr`.

## All 17 documented areas

| Feature guide | LFR coverage | What is present and what remains |
| --- | --- | --- |
| [Apartments](https://www.lcpdfr.com/wiki/lspdfr/04/features/apartment/) | Missing | No housing, interiors or home spawn selection. Station travel already starts a shift. Defer housing. |
| [Ballistic shield](https://www.lcpdfr.com/wiki/lspdfr/04/features/ballistic-shield/) | Missing | No deployable shield, protective hit checks or shield stance. Revisit after testing armed-call custody and civilian cover. |
| [Officer characters](https://www.lcpdfr.com/wiki/lspdfr/04/features/characters/) | Partial | Duty, uniform and patrol car were seen in game. LFR has saved looks, departments, career and shift reports. It lacks multiple independent officer saves and a character creator. Preserve the officer body. |
| [Discord status](https://www.lcpdfr.com/wiki/lspdfr/04/features/discord-rich-presence/) | Omitted | No external presence service. Keep offline patrol private. |
| [Dispatch and callouts](https://www.lcpdfr.com/wiki/lspdfr/04/features/callouts/) | Partial | Accept, decline, map guidance and seven completed call types were seen in game. The draft connects 30 incidents to game actions. The original 18 require field work. The other 12 share an opt-in setting and include seven high-risk scenes, three investigations, an ID check and a moving traffic stop. These connections need in-game verification. |
| [Evidence markers](https://www.lcpdfr.com/wiki/lspdfr/04/features/evidence-markers-r78/) | Missing | LFR tracks observed evidence and charges. There is no numbered marker that can be placed, photographed and collected. Tie a future marker to an actual exhibit. |
| [Interaction menu](https://www.lcpdfr.com/wiki/lspdfr/04/features/interaction-menu/) | Partial | LFR has its own menu, emergency lighting, siren, Advisor, service and radio controls, settings and station travel. The draft adds up to two situational actions on opening the menu. A quick destination list, vehicle doors, engine controls, inventory, badge and shield actions are gaps. Mood and walking-style selectors are lower priority. |
| [Online character sync](https://www.lcpdfr.com/wiki/lspdfr/04/features/lspdfr-sync/) | Omitted | Local records remain offline. No account linking or remote profile synchronization. |
| [Arrests](https://www.lcpdfr.com/wiki/lspdfr/04/features/making-arrests/) | Partial | Cuffs, searches, rear-seat transport, booking and court results were seen in game. This draft adds custody from calls and prisoner pickup with boarding and departure checks. An escort gesture now follows the walking officer. Physical restraint during the walk, seated roadside detention and multiple prisoners remain gaps. |
| [Pause menu](https://www.lcpdfr.com/wiki/lspdfr/04/features/pause-menu/) | Partial | LFR provides an independent controller menu, computer, travel, key controls and shift information. No dedicated pause tab, apartment or character manager. Keep the current HUD. |
| [Badge](https://www.lcpdfr.com/wiki/lspdfr/04/features/police-badge-r67/) | Missing | No animated badge presentation or agency-specific badge. Avoid automatic changes to global wanted state. |
| [Computer and radio](https://www.lcpdfr.com/wiki/lspdfr/04/features/police-computer/) | Partial | Real plate returns and name checks were seen in game. CAD also has history, court and lookout views. This draft adds opt-in local photos for the current ID. Missing a tray of multiple IDs, typed record search and a radio command to close nearby roads. |
| [Pursuits](https://www.lcpdfr.com/wiki/lspdfr/04/features/pursuits/) | Partial | Vehicle and foot chases, backup and surrender were seen in game. This branch adjusts the escape clock and re-entry. Missing player intervention in an existing NPC pursuit, shared last-seen searches across units, multiple targets and tactical pursuit control. |
| [Assistance](https://www.lcpdfr.com/wiki/lspdfr/04/features/requesting-assistance/) | Partial | Patrol backup was seen in game. LFR includes individual orders, tow, EMS, fire, coroner, air, roadblocks and strips. The draft adds six numbered patrol units, map icons, prisoner pickup and a K-9 for foot tracking and exterior checks. Ground response and deployment need game verification. Gaps include explicit quiet or urgent dispatch and additional specialties. |
| [Settings](https://www.lcpdfr.com/wiki/lspdfr/04/features/settings/) | Partial | Saved switches, volume, remapping and developer tools exist. LFR does not provide a general live console-variable system. Keep changes reversible and avoid a second configuration interface. |
| [Civilian stops and frisk](https://www.lcpdfr.com/wiki/lspdfr/04/features/stop-frisk/) | Partial | Voluntary street questions and driver searches exist. This draft adds optional ID presentation by willing pedestrians. Pedestrian detention, a frisk based on observed grounds, tickets, multi-person control and a safe release path remain separate work. Refusal alone should have no consequence. |
| [Vehicle stops](https://www.lcpdfr.com/wiki/lspdfr/04/features/traffic-stops/) | Partial | Plate before contact, driver dialogue, orders, tests, warnings, citations, arrest and driving on were seen in game. The draft checks for a safe approach, can open a following gap behind moving traffic, and displays search objects after a confirmed door opening. Gaps include marking a vehicle before signaling, requesting a different safe spot and speaking to every occupant separately. |

## What else changes patrols

- **Ambient crime** is a [separate part of the base game mod](https://www.lcpdfr.com/lspdfr/04/). LFR has a lookout board and a traffic target system. There is no general incident that begins when an officer sees a crime, radios it in and stays with those same people through arrest. This would give uneventful patrols a purpose.
- **Response and scene detail** include [animated detention and evidence markers](https://www.lcpdfr.com/forums/topic/107250-lspdfr-048-now-available/). Tie an officer's movement to seat, door and evidence state. If a task fails, let the officer recover and log the cause.
- **Customization** in the [release overview](https://www.lcpdfr.com/lspdfr/04/) includes agency, patrol geography, vehicles, uniforms and equipment. LFR has home stations, agency selection, gear, saved looks and fleet packs. Priority goes to verifying a department's equipment and response area. A full geography editor can wait.
- **Extensibility** includes the [LSPDFR developer API](https://www.lcpdfr.com/forums/topic/113995-lspdfr-049-api-update/). LFR has local content validation, scenario rules, an event bus and a fleet SDK. A public runtime API for arbitrary third-party callouts would need stable versioning, cleanup and event ownership.

## Popular extensions, evaluated separately

| Extension | LFR overlap and useful gap |
| --- | --- |
| [Stop The Ped](https://www.bejoijo.com/post/stop-the-ped) | Driver tests, search permissions, evidence, EMS and coroner overlap. Missing pedestrian escort, safe movement orders, officer-administered aid and body examination. |
| [Ultimate Backup](https://www.bejoijo.com/post/ultimate-backup) | LFR has patrol assistance and orders. Missing partners who ride with you, delegated tasks, specialty response and a panic request with honest arrival status. |
| [CompuLite](https://www.bejoijo.com/post/compulite) | LFR already links identity, history and court outcomes. Missing portable records and editable multi-charge paperwork. Avoid duplicating the court engine. |
| [ALPR+](https://www.lcpdfr.com/downloads/gta5mods/scripts/11929-alpr/page/2/) | Radar and plate checks overlap. A plate reader that scans traffic automatically with a viewing angle, range and repeat suppression is distinct from a manually selected plate. |
| [Traffic Policer](https://www.lcpdfr.com/downloads/gta5mods/scripts/8303-traffic-policer-breathalyzer-traffic-offences-speed-detection-more/) | LFR has roadside testing and speed checks. Lane Trouble links observed departures to a real stop. Witnessed traffic offenses outside dispatch remain a gap. |

## Build order and acceptance

1. **Get to the shoulder and get help.** Check `stop/driving`, `stop/roadside`, `backup/roads` and `services/ride` on a divided road, by a ramp, in traffic and near a pedestrian. The driver should stay in traffic until a clear shallow approach appears. The crew should reach the right road and stop before announcing arrival.
2. **Separate occupants.** Extend `stop/known`, `stop/lookup` and `cad/pages`. Keep each ID, photo, statement and charge with that person. A passenger leaving the car must never replace the driver.
3. **Finish custody.** Share `stop/custody`, `stop/case_file` and `court/office` between a stop, a street encounter and a call. Cancel a transport before boarding and return control. After confirmed pickup, deliver one case to court and release the scene.
4. **Make events playable without a waypoint.** In `calls`, `contacts` and `lookout`, let a witnessed event generate a dispatch report and a pursuit. Reuse actual entities. Require evidence, intervention and a distinct safe resolution. Do not draw guilt from a model, refusal or a dog alert alone.
5. **Direct a pursuit.** In `stop/chase`, `pursuit` and `backup`, share a last confirmed sighting, support containment and allow a clean call-off. Do not mark an unseen person using their live coordinates. Validate all changes during one ordinary patrol.

A feature earns a place when one normal patrol can use it, cancel it and continue through booking without an extra test session.
