# Credits and licences

Leonida First Responder is distributed under the GNU General Public License v3.0 (see LICENSE).

It is a rewrite of [realxero/Leonida-First-Responder](https://github.com/realxero/Leonida-First-Responder), which is a modified version of [Leonida Dispatch](https://github.com/Fritix8477/leonida-dispatch) v1.1.12-fr.3.38 by Fritix, itself a modified version of Leonida Patrol by Zockernext and its contributors. All three are GPL-3.0.

Taken over from them so far, changed and translated in December 2026:

- the way saved data is written one value at a time (`core/store.luau`)
- the agencies and the coordinates of stations and impound lots (`data/agencies.luau`)
- the list of uniformed officer models (`data/officer_models.luau`) and the idea of keeping officers calm (`duty/officers.luau`)
- reading and fitting car parts (`world/car_parts.luau`)
- the station and car badges (`scripts/lfr/icons`)
- the way a uniform is put on the player's own body and its list of clothing names (`duty/uniform.luau`, `data/clothes.luau`)
- the police protection on duty and the story pause (`duty/duty.luau`)
- the key and controller layout (`data/keys.luau`)

The list of police car versions (`data/cars.luau`) is from VISE's trainer, which has it from Kerosene by ACDevkit (MIT).

Added in 0.3.0:

- the looks of the departments' cars (`data/department_looks.luau`), the civilian versions (`data/cars.luau`) and the method of dressing a car from them (`duty/car.luau`) are from [Sorry Officer!](https://github.com/keiranross/SorryOfficer) by keiranross (GPL-3.0)
- asking the game for the speed limit of one car (`world/street.luau`) is from [Sorry Officer!](https://github.com/keiranross/SorryOfficer) by keiranross (GPL-3.0)
- the names and hashes of the speed limit signs (`world/signs.luau`) are from the object list of [Kerosene](https://github.com/ACDevkit/Kerosene) (MIT), as VISE ships it
- going through nearby objects with the game's own item set (`world/signs.luau` and the bounded callout prop check in `calls/things.luau`) follows Florinida FR 1.0.0 by ItsMK1 and contributors (GPL-3.0)
- the names of the flash patterns and the check which ones a car has (`duty/lights.luau`) are from [ViceNativeELS](https://github.com/paulohenriquekavasouza/vicenativeels), Copyright (c) 2026 paulohenriquekavasouza (MIT)
- the glow around the car (`duty/glow.luau`) follows [VIbrant](https://github.com/properrrr/VIbrant) by Proper (GPL-3.0)
- filling a weapon's magazine (`duty/gear.luau`) and restoring a car's parts follow VISE's trainer by letilav0 (MIT)

Added in 0.4.0:

- the plugin `plugins-source/lfr_lamps`: how the table of a light bar is found, checked and refreshed, and the names of its yellow lamps, are from [VIbrant](https://github.com/properrrr/VIbrant) 0.15.5 by Proper (GPL-3.0)

Added in 0.5.0 and 0.6.0:

- which of the game's controls are switched off while the LFR menu is open (`ui/panel_input.luau`) is the list in VISE's UI kit by letilav0 (MIT)
- how the game's doors are listed, unlocked and opened (`plugins-source/lfr_lamps/src/doors.hpp`, `duty/gates.luau`) is from [VISE](https://github.com/letilav0/VISE)'s notes on world doors, Copyright (c) letilav0 and contributors (MIT)

Added with the traffic stop:

- how a car's number plate is read (`plugins-source/lfr_lamps/src/plates.hpp`) is from [VISE](https://github.com/letilav0/VISE)'s notes and its trainer, Copyright (c) letilav0 and contributors (MIT)
- how a car is found ahead, sent to the side, held there and brought back into the traffic, with its numbers and game functions (`stop/target.luau`, `stop/driving.luau`), the prompt over the driver and the marker (`stop/stop.luau`) are from Leonida Dispatch by Fritix, changed and translated
- how a prisoner gets out, is cuffed, follows and is seated, with its numbers and game functions (`stop/custody.luau`), is from Leonida First Responder (realxero), after Leonida Dispatch by Fritix, changed and translated; putting them straight into the seat at the door, the doors' names and places, the hand on the prisoner's arm and how the arms stay behind the back (`stop/cuffing.luau`) are from Florinida FR by ItsMK1 and contributors (GPL-3.0)
- the animations of the arrest (`stop/cuffing.luau`, `stop/arrest_clips.luau`, `stop/seating.luau`): the clip for the hand on the arm, how clips are started and checked, and the controls that are off meanwhile are from Leonida First Responder (realxero) and [Florinida FR](https://github.com/ItsMK1/florinida-fr) by ItsMK1 and contributors (GPL-3.0), rewritten in Luau
- the hands up (`stop/hands.luau`), the breath tester and how it is held (`world/in_hand.luau`), the officer's part of the breath test and the hands that search (`data/scenes.luau`), and that walking ends an animation (`stop/acting.luau`) are from Florinida FR 1.0.0 by ItsMK1 and contributors (GPL-3.0), rewritten in Luau
- the offline checks for LFR's original choreography use the [VISE animation writer and inspector](https://github.com/letilav0/VISE/tree/v1.2.2/scripts/stream-anim) by letilav0 and contributors (MIT). The tools operate only on LFR's own files
- the names and lengths of the other animations (`data/scenes.luau`) are from [vi-data](https://github.com/ragetools/vi-data) by ragetools; what the fields of a scripted animation mean (`world/clips.luau`) is from VISE by letilav0 (MIT)

Added with the callouts:

- how a person is made, found again and kept (`calls/people.luau`) and the list of their models (`data/people_models.luau`) are from Leonida First Responder (realxero), after Leonida Dispatch by Fritix, changed and translated
- the places of the callouts (`data/callout_places.luau`) are from the place catalog of [VISE](https://github.com/letilav0/VISE) by letilav0 (MIT), which has them from [gta6-runtime-hashes](https://github.com/shyncf-source/gta6-runtime-hashes) by shyncf-source
- the cars and bags of the callouts (`data/callout_things.luau`) are from VISE's catalogs, the names of the animals from [vi-data](https://github.com/ragetools/vi-data) by ragetools, and how an object is made and found again (`calls/things.luau`) follows its [body_prop library](https://github.com/letilav0/VISE/blob/v1.2.2/scripts/lib/body_prop.luau), including how to handle a busy spawn queue, by letilav0 (MIT)
- how the game is asked where somebody can stand (`calls/ground.luau`) is from Leonida Voices 1.10.0 (`acts_life.inc`, GPL-3.0), and that rooms are left out from Florinida FR 1.0.0 (GPL-3.0)
- the route on the map (`calls/calls.luau`) follows VISE's notes on routes, by letilav0 and contributors (MIT)

Added with the police computer:

- the radio in your hand (`duty/handheld.luau`): the clips, their data block, the object, its place in the hand and the check whether the clip keeps you from walking are from Florinida FR 1.0.0 by ItsMK1 and contributors (GPL-3.0), rewritten in Luau

Added with the voices:

- `plugins-source/lfr_voice/src/sherpa_tts.h` is a part of the C header of [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) 2.0.4 by the k2-fsa authors (Apache-2.0)
- how the words of dispatch sound (`plugins-source/lfr_voice/words.txt`) comes from the word lists and rules of [misaki](https://github.com/hexgrad/misaki) by hexgrad (Apache-2.0), by way of [misaki-js](https://www.npmjs.com/package/misaki-js) 0.2.0 (Apache-2.0); `tokens.txt` is the symbol table of Kokoro-82M (Apache-2.0)

Not in this repository and not in the zip. `get-voices.ps1` downloads it from the npm registry to the player's PC, in fixed versions that are checked by SHA-256:

- sherpa-onnx 2.0.4 for Windows (Apache-2.0), with ONNX Runtime by Microsoft (MIT)
- the voices of dispatch: [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) v1.0 by hexgrad (Apache-2.0), in ONNX format by the onnx-community. The script adds a description of the model to the end of the file, which the library reads
- the voices of everybody else: [Supertonic 3](https://huggingface.co/Supertone/supertonic-3), Copyright (c) 2026 Supertone Inc., converted for sherpa-onnx. Its [licence, OpenRAIL-M](https://huggingface.co/Supertone/supertonic-3/blob/main/LICENSE), allows free use but forbids certain uses, for example to deceive or to harm people. Whoever changes or passes on the voices has to keep to it. LFR says openly that its voices are AI speech

Service animation identifiers and durations in `services/motion.luau` and the nozzle model name were checked against [vi-data](https://github.com/ragetools/vi-data) by ragetools, build 1.0.2.1. LFR requests these by name at runtime. No game animations, models or database files are included. The existing clip and hand-prop helpers retain the VISE and Florinida FR credits above.

Added with the services (tow truck, ambulance, fire engine, coroner, helicopter, roadblock, tire strip):

- the models, their versions and parts (`data/service_units.luau`), the winch and the place on the flatbed, how medics revive and heal, how a fire is put out, how a body is carried and laid into the van (`services/work.luau`, `services/winch.luau` and `services/carry.luau`), how the helicopter follows and when it sees somebody (`services/air.luau`), how a place on the road ahead is looked for (`services/route.luau`), how people who lie on the ground are found (`services/lying.luau`) and that the script bursts the tires where they cross the strip (`services/roadwork.luau`) follow Florinida FR 1.0.0 by ItsMK1 and contributors (GPL-3.0), rewritten in Luau; the simpler steps, the numbers not named there and all else are new

The target read, lock-on controls and UI group lifecycle used in `contacts/focus.luau` follow the [VISE target read](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-deep/ambient-speech-1.0.2.1.md), [UI kit controls](https://github.com/letilav0/VISE/blob/v1.2.2/scripts/lib/ui_kit_game.luau) and [prompt reference](https://github.com/letilav0/VISE/blob/v1.2.2/docs/ui/prompts.md) by letilav0 and contributors (MIT, see above).

The car, motorcycle, bicycle and seat-count queries in `services/towable.luau` follow the [VISE vehicle reference for 1.0.2.1](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-shards/vehicles-customization-1.0.2.1.md) by letilav0 and contributors (MIT, see above).

Added with the backup:

- how a unit looks for a start on roads out of your sight (`backup/roads.luau`), the orders to its driver, how an arriving car is braked, and lights without the siren at the scene (`backup/unit.luau`) follow Florinida FR by ItsMK1 and contributors (GPL-3.0), rewritten in Luau

Added with the chases:

- how a driver flees by car and on foot, when they are told again (`stop/driving.luau`, `stop/chase.luau`) and how a unit of the backup chases a car (`backup/unit.luau`) follow Florinida FR by ItsMK1 and contributors (GPL-3.0), rewritten in Luau

Added with the drivers' faces:

- the order that keeps a stopped driver still at the wheel (`stop/driving.luau`) is from [viDuty](https://github.com/kunaiss/viDuty) by kunaiss (GPL-3.0)
- how somebody is made to look at somebody, with its numbers (`world/faces.luau`), is from [ViceNET](https://github.com/trevaun23/ViceNET), Copyright (c) 2026 the ViceNet contributors (MIT)
- how a face moves while our own voice plays (`world/faces.luau`) is from [Leonida Voices](https://github.com/ssyst3mfr/leonida-voices) (GPL-3.0), rewritten in Luau; the names and lengths of the talking clips are from [vi-data](https://github.com/ragetools/vi-data) by ragetools

The siren recordings that VIbrant ships are not included, see `scripts/lfr/sirens/README.md`.

Some station positions are from the GTA VI Landmarks Data by [gtadb.org](https://map.gtadb.org) and contributors (CC BY 4.0), by way of Kerosene.

The mod runs on [VISE](https://github.com/letilav0/VISE) by letilav0 (MIT) and uses its Luau libraries. They come with VISE and are not part of this repository.

### Appearance and ID

Model IDs in `data/age_bands.luau` come from [the VISE trainer](https://github.com/letilav0/VISE/blob/v1.2.2/plugins/vise-menu/src/ped_catalog_data.hpp), using [Kerosene](https://github.com/ACDevkit/Kerosene). LFR interprets the age markers and uses single age tags checked against [vi-data](https://github.com/ragetools/vi-data). The age intervals are LFR choices. The models themselves are not included.

MIT License

Copyright (c) 2026 ACDevkit and the Kerosene contributors (https://github.com/ACDevkit/Kerosene, https://kerosene.gg)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

MIT License

Copyright (c) 2026 letilav0

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

The seat and trunk prop references in `stop/exhibits.luau` were checked by name against [vi-data](https://github.com/ragetools/vi-data) by ragetools. The object placement uses the original hand attachment helper credited above. No model files are included.

The K-9 service is original LFR logic. Breed identifiers use the VISE / Kerosene trainer catalog under the MIT notices above. The sniff, sit and bark identifiers were checked in ragetools' [vi-data](https://github.com/ragetools/vi-data). The marker style follows the existing Leonida Dispatch convention. No third-party K-9 plugin code, holster code or animal assets are included.

The script request layout, context IDs and readback used in `voice/ambient.luau` follow the [ambient speech notes for build 1.0.2.1](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-deep/ambient-speech-1.0.2.1.md) in VISE by letilav0 and contributors (MIT, see the license above). No speech banks or original performances are distributed.

For the extra reply identifiers in `voice/ambient.luau`, we consulted [RydeME Partner](https://github.com/diskondire/RydeME-Partner/blob/f096c6365c3654957f4aedd95ae0219e909c6ef7/rydeme-partner/scripts/rydeme/lib/passengers/voice.luau#L9-L29) (MIT, copyright 2026 armaku and RydeME Partner contributors) and [OberDriver](https://github.com/armaku-mods/OberDriver/blob/fcbe7d5528e39ee97d429ea1008747ef0a25048d/scripts/lib/ober_voice.luau#L9-L29) (MIT, copyright 2026 armaku). The Greet and Provoke checks follow the [VISE interaction reference](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-shards/sweep-ped-entity-player-1.0.2.1.md#L598-L600) by letilav0 and contributors (MIT). All dialogue, request handling and tests are LFR's own. No audio or source from those driving mods is included.

An optional user-supplied model for synthetic civilian dialogue is [Pocket TTS](https://huggingface.co/kyutai/pocket-tts) by Kyutai, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). LFR accepts the int8 ONNX conversion documented by [sherpa-onnx](https://k2-fsa.github.io/sherpa/onnx/tts/pocket.html). We used the public [2.0.4 C API example](https://github.com/k2-fsa/sherpa-onnx/blob/v2.0.4/c-api-examples/pocket-tts-en-c-api.c) by Xiaoyingtao Corporation (Apache-2.0) for the configuration fields. LFR does not ship or download Pocket TTS, any reference recordings or any cloned voices. Use requires explicit lawful permission from each speaker. See [Local speech](docs/LOCAL-SPEECH.md).

The on-scene work in `calls/field.luau` and `calls/performance.luau` uses the game's own clips by name. Alligator, green iguana, civilian gesture, ground inspection, right-hand pickup and object names were checked against [vi-data](https://github.com/ragetools/vi-data) by ragetools and the VISE / Kerosene catalog credited above. LFR distributes no game assets. The movement and prop helpers retain the credits above.

Bank and ATM exterior candidates use the names and coordinates in [VISE 1.2.2's POI catalog](https://github.com/letilav0/VISE/blob/v1.2.2/plugins/vise-menu/src/world_poi_catalog.hpp) by letilav0 (MIT), derived from shyncf-source's catalog as credited above. Additional dispatch pronunciations in `content/dispatch-pronunciation.json` are original LFR spellings for the local model. The existing misaki-js and Kokoro notices still apply.

The priority call host uses original LFR game logic. The inventory sequence in `armed/kit.luau` follows LFR's duty gear, the [VISE trainer](https://github.com/letilav0/VISE) and the [VISE 1.2.2 item request contract](https://github.com/letilav0/VISE/blob/v1.2.2/core/include/vise/item_give.hpp) by letilav0 under the MIT notice above. The AI aiming, cash bags, wallet and firework box identifiers were checked in [vi-data](https://github.com/ragetools/vi-data) by ragetools. The hand surrender routine in `stop/hands.luau` keeps the Florinida FR credit. No clips, models, audio or other game files are included from those sources.

Bank guard model identifiers in `armed/bank.luau` were checked against the [VISE 1.2.2 trainer catalog](https://github.com/letilav0/VISE/blob/v1.2.2/plugins/vise-menu/src/ped_catalog_data.hpp) by letilav0 and Kerosene contributors (MIT notices above). The per-actor crime and witness report requests use [VISE's law documentation](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-deep/law-peds-world-1.0.2.1.md) and [ragetools' native reference](https://github.com/ragetools/vi-natives/blob/main/natives/LAW/_SetAllPedsIgnorePedCrimes.md). The witness suppression call signature is also documented in the [VISE 1.2.2 SDK](https://github.com/letilav0/VISE/blob/v1.2.2/sdk/include/vise_game.hpp). The guard response is original LFR code.

Pull-over geometry in `stop/roadside.luau` and the driving flags in `stop/driving.luau`, `stop/yield.luau` and `backup/unit.luau` follow [VISE's pathfinding reference](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-deep/zones-pathfind-scripts-1.0.2.1.md) and [driving task reference](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-deep/ped-flags-anims-tasks-1.0.2.1.md) by letilav0 (MIT).

The escort in `services/pickup.luau` reuses the arm pose and door references from LFR’s `stop/cuffing.luau` and `stop/custody.luau`, credited above to Florinida FR by ItsMK1 and contributors (GPL-3.0).

The added work clips, medical pouch, camera, and nozzle effect in `services/motion.luau` use identifiers checked against [vi-data](https://github.com/ragetools/vi-data), build 1.0.2.1. The arms-only carrying action uses LFR’s cuffing layout after Florinida FR by ItsMK1 (GPL-3.0). The named effect request, playback and cleanup follow the [VISE 1.2.2 trainer](https://github.com/letilav0/VISE/tree/v1.2.2/plugins/vise-menu/src) and verified script signatures by letilav0 (MIT, see above).

The 15 responder and numbered patrol map symbols were drawn for LFR. Source is in `tools/service-icons.mjs` under GPL-3.0.

The optional service route comparison in `services/route_probe.luau` is original LFR code. We studied simulated route use in [OberDriver](https://github.com/armaku-mods/OberDriver/blob/fcbe7d5528e39ee97d429ea1008747ef0a25048d/scripts/lib/ober_pick.luau#L342-L434) (MIT, copyright 2026 armaku) and [RydeME Partner](https://github.com/diskondire/RydeME-Partner/blob/f096c6365c3654957f4aedd95ae0219e909c6ef7/rydeme-partner/scripts/rydeme/lib/locations/pick.luau#L759-L819) (MIT, copyright 2026 RydeME Partner contributors), including its [route diagnostic](https://github.com/diskondire/RydeME-Partner/blob/f096c6365c3654957f4aedd95ae0219e909c6ef7/developer/diagnostics/taxi_route.luau#L48-L82). No source or assets were copied. Argument layouts come from the [VISE 1.2.2 notes for game build 1.0.2.1](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-shards/streaming-physics-ai-1.0.2.1.md#L492-L548).

The animation timing readback in `world/own_clip.luau` and fire control in `services/work.luau` use the documented native argument layouts in [VISE 1.2.2's animation reference](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-deep/ped-flags-anims-tasks-1.0.2.1.md) and [world reference](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-shards/ped-camera-world-1.0.2.1.md) by letilav0 (MIT).
