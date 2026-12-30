# How GTA VI modding works (game 1.0.2.1, VISE 0.9.9)

Read this before changing anything that touches the game. Every line says how it is known: **seen** = seen in the running
game (by us or by the mod named), **read** = from the game's code or files by the VISE project, **claimed** = somebody
says so. Do not build on a guess: look for a mod that already does it, and copy the method with credit.

## The ways to change the game

| What you want | How | Where it goes | Risk |
| --- | --- | --- | --- |
| Behaviour, missions, menus, our mod | Luau script for VISE | `scripts/` | low, reloads while the game runs |
| What scripts cannot do: write memory, hook game code | C++ plugin (`.asi`) for VISE | `plugins/` | a mistake crashes the game; needs a restart |
| Change values in the game's text settings (`.meta`, `.xml`) | patch file `*.vpatch.json` | `mods/patches/<mod>/` | low; several mods can change the same file |
| Replace a whole settings file | same path as in the game | `mods/common/...`, `mods/platform/...` | clashes with other mods |
| Replace or add a model, map piece, collision | single game resource (`.zft`, `.zdr`, `.ztd`, `.zbn`, `.ztyp` ...) | `mods/stream/` | medium |
| Your own picture on a thing | PNG made into `.dgtex` | `mods/textures/` | medium |
| A new weapon | `vise.weapon.register`, starting from an existing one | script | low |
| A new car | 3D model through Vehicle Forge | its own add-on package | high effort |
| Sounds | `.wav` or `.opus` from a script; `.awc` + `.dat151` for the game's own banks | `scripts/`, `mods/stream/` | low for scripts |

The game's own archives (`.rpf`, version 9, encrypted) are never touched. VISE answers when the game asks for a file and
hands over the loose one. A path longer than 250 letters is ignored. A model that is loaded already is swapped after the
next start. (read)

Limits of a script: 262,144 bytes a file, 120,000 steps in one go, game functions only from a tick, memory can be read but
not written.

## Cars

- A car is a model plus about 150 **parts**; paint, livery, light bar and siren are parts too. (seen)
- The parts it accepts depend on its **kit**, and the version (preset) put on it decides the kit. **The police versions sit
  on the police kit, which takes no paint: the car stays black.** On the civilian version every part of the real police
  car goes on, paint and light bar included, and the lights work. (seen, Sorry Officer!, 2026-12-18)
- Adding and removing is a request; the game does it some time later and now and then drops one. Read the list back and ask
  again. (seen: VISE's garage, Sorry Officer!, VISE's notes)
- A part replaces what is in its place. One that hangs on another needs that one first: keep the order of the real car.
- `SET_VEHICLE_FIXED` can put a car back to its factory look. Repair with the three health functions, 0 to 1. (VISE's trainer)
- **Do not repeat the lock and key functions** (`SET_VEHICLE_DOORS_LOCKED`, `SET_VEHICLE_NEEDS_TO_BE_HOTWIRED` and the others)
  on a car somebody stands at: an open trunk, hood or door slams shut. Once is enough, after that only look at the lock.
  (seen, 2026-12-24: every half second, only on the patrol car; the same car was fine before and after it was ours)
- Delete a car of ours with `_DELETE_ENTITY_DEFERRED`, once. Never touch a deleted one again: the handle leads to freed
  memory. Never delete one of the game's own cars, give it back. (VISE's trainer)
- Best of all is a real one: a parked police car can simply be taken over. (seen, 0.2.5)

## Traffic and the siren

- With the siren on, the cars ahead stop at once, in their lane: **the game does that.** With the lights alone a truck ahead drove on;
  its brake lights came on within about a second of the siren, it stood some 1.5 s later, and so did the van in the next lane, 15 s
  before LFR touched it. That build had no code of ours for traffic. (video and log, 2026-12-25) Which function does it is not known.
- `stop/yield` gives each driver ahead an order of their own instead: drive to a point at the side, slower and slower. Whether the
  game's reaction lets that order through is not known until it is tried. The log says for each car how fast it was, where it was
  sent, and how far to the right it was when it was let go (`yield:`).
- `_SET_VEHICLE_CAN_PULL_OVER` exists, but its name is a guess by VISE. Not used.

## Speed limits

- Every point of the road net has a speed limit in m/s: `GET_NTH_CLOSEST_VEHICLE_NODE_ID_WITH_HEADING`, then
  `_GET_ROAD_NODE_SPEED_LIMIT(id, false)`, -1 for a wrong id. (read by VISE; seen once: 18 m/s, 40 mph, in the log of 2026-12-25)
- **That is no speed limit by the signs.** It said 40 mph on nearly every city street, where the signs said 25, 30, 25, 30 and once
  40; 50 to 55 on a trunk road. So it is for the game's traffic, which mostly drove 20 to 38 there, 41 at
  most, and no faster where the number was 50. So `stop/radar` lets up to 40 pass as normal traffic under a lower sign. (video, 2026-12-25)
- `_GET_SEGMENT_SPEED_LIMIT_FOR_VEHICLE(car, false)` gives m/s for a car; Sorry Officer! fines you by it. It is mostly the number of
  the road, 60 on ramps and 10 in car parks, but twice 10 in the middle of a highway of 65. (log, 2026-12-26)
- On that highway the signs say 55, and traffic drove up to 61. (video, 2026-12-26)
- The signs are objects, `prop_am_sign_reg_speed_25_01a` and so on: 5, 10, 15, 25, 30, 35, 40 (two) and 55 are in Kerosene's list.
- `GET_CLOSEST_OBJECT_OF_TYPE(at, 40 m, model, 0, flag)` found none of them in a whole session, though the car stood 3 m from one.
- Going through all objects does find them: `CREATE_ITEMSET`, `_GET_ENTITIES_NEAR_POINT(at, radius, set, 3)`,
  `GET_INDEXED_ITEM_IN_ITEMSET`, `_GET_ENTITY_FROM_ITEM`. 167 objects within 22 m in a car park; 26 signs for 30, 35 and 40 in a
  session. (log, 2026-12-27)
- A sign's forward vector seems to point the way of those it is for: in that log 18 of 26 pointed the car's way, also on the median.
  Of the 8 others 6 stood 7 to 17 m to the left, for the other direction; two on the right are not explained.
- `GET_STREET_NAME_AT_COORD` gives 0 on highways, ramps and in car parks. A sign for 30 was dropped for that. (log, 2026-12-27)
  Streets in town have short pieces with 0 too, so `stop/radar` lets the street before go on there for up to 300 m. (log, 2026-12-27)
- A model's number is the lower half of MurmurHash3 of its name (`vise.mm3_64`), so `world/signs` also knows names nobody has listed,
  like `prop_am_sign_reg_speed_45_01a`, if they exist.
- VISE cuts a line in its log at 256 letters.
- The PS5 trigger's "reasonable speed for the road": what it goes by is not known, no function for it is.

## Light bars

- `_SET_EMERGENCY_VEHICLE_SIREN_STATE` picks flash pattern 1 to 5; a car has only some of them.
  `_HAS_NAMED_VEHICLE_CONTROL_INPUT` (a wrong name for it) answers which. One it lacks counts as on and stays dark. (seen,
  ViceNativeELS)
- The game rebuilds the list of patterns each time a part goes on. (read, ViceNativeELS)
- Pattern 2 is white to the front and yellow to the back, always both sides. (seen)
- **Left and right alone:** every pattern is a table with one entry for each lamp. VIbrant writes into it, and the two
  yellow lamps have entries of their own. That needs a plugin, and the exact table of each car; its source has the ones of
  the Buffalo, Coquette, Stanier and Lowline. (seen, VIbrant 0.15.5, GPL-3.0)
- `plugins-source/lfr_lamps` does that for our mod, by the lamps' names instead of by car model. Worked in the Montagne,
  Lowline, Buffalo, Stanier, Bison and Landstalker. (seen, 2026-12-24)
- The lamps are called `roof_siren1` to `roof_siren12`, and the numbers run round the bar: 1 to 4 front from the car's right to
  its left, 5 and 6 left end, 7 to 10 back from left to right, 11 and 12 right end. Read from before the car 1 to 4 go from left to
  right, which is how we had both sides wrong first. Their numbers in the table are the usual name hash. (seen on the
  Montagne from behind and from the front, 2026-12-25)
- **On other cars the same names are the other way round**, left and right, with the same bar on the roof (part `B7EC0DD7`). It
  goes by the single car, not by the model: of two Montagnes one had `roof_siren6` 0.67 m left and one 0.67 m right. The lamps are
  bones, so `duty/bar_side` measures it, and both Montagnes, measured, ran the right way. (log and video, 2026-12-25) The Buffalo and
  the Bison measured had it at the right. The list by model is only for a car that cannot be measured.
- Between 8 and 9 at the back, and 2 and 3 at the front, there are two more lamps each: `C4F8D32C` left and `9FC888CC` right at the
  back, `0D756428` left and `3DCFBEAD` right at the front. (sides seen on the Montagne; that they are the inner ones is worked out)
- Some bars, the Gauntlet's for one, have no extra yellow lamps: any lamp takes any colour. (seen, 2026-12-24)
- A table is read when its lamps come on. To change what is shown without a dark moment, write into the table of a group that
  is off and swap the two. (read in the game's code; ours not yet seen)
- The blinkers are light groups too, left `E91D4563`, right `F9C8D7FC`, and the hazard lights `45497C0D`. In the game's code
  the hazards and the blinkers switch each other off. (read)
- `_GET_LIGHTS_STATE` says whether a group is on. `_GET_LIGHTS_FLAG` only says that somebody switched it by hand, and stays on
  for both blinkers after the first use, long after they went off. The blinker flashes 0.4 s on, 0.4 s off. (seen, log and
  video of 2026-12-25)
- A group switched by hand no longer follows the flash patterns: after a turn signal the car said "lit" and the bar stayed dark.
  (seen, 2026-12-25) `_SET_LIGHTS_TO_CONTROL_INPUT_STATE` gives it back. (Nate's third test, 2026-12-25: red and blue come back)
- A lamp group switched on with `_SET_LIGHTS_STATE` stays lit when the pattern changes or ends. Switch it off yourself.
  Off and on again within one tick is not noticed. (seen, 2026-12-24)
- Light on the road: `DRAW_LIGHT_WITH_RANGE`, every tick. (seen, VIbrant)

## Gates and doors

- Gates are doors to the game, about 1,250 in one list, of which the ones around you have an object. There is no function for
  the list; a plugin can read it. A locked one: `_REQUEST_SET_DOOR_FLAGS(id, true, 1, 0, 0)`, then
  `_SET_DOOR_OPEN_RATIO(id, 1, false, 2)`, about 3 s. (seen by VISE, 2026-12-10; ours not yet)
- Never ask `_GET_DOOR_FROM_HASH` for many doors: that stopped all scripts. (VISE)

## People

- "The police ignore this one" and "the wanted system ignores this one" belong to one person, not to the player. After a change
  of body take them back from the old one as well, or the police will come and aim and do nothing. (read; seen, 2026-12-24)
- `_SET_PED_CAN_BE_PULLED_OUT_OF_VEHICLE` works for the player and for mission people only. (read in the game's code)
- `SET_ALL_NEUTRAL_RANDOM_PEDS_FLEE_THIS_FRAME`, every tick, makes the street run. (read)
- A crash at `0x62569D` while people react to a shot: one of them has no settings (`0x04EF6280` gives nothing) and the game reads
  them all the same. The plugin catches that. (seen once, 2026-12-24)

- A driver whose car was stopped by the brakes keeps the order to drive and goes on turning the wheel. (video, 2026-12-28) viDuty gives
  them `TASK_VEHICLE_TEMP_ACTION(driver, car, 1, -1)`; ours not yet seen. `stop/driving` logs how far they still steer.
- `TASK_LOOK_AT_ENTITY(who, at, ms, false, 2)` turns a head, also of people who sit. (claimed, ViceNET; ours, in a car, not yet seen)
- `PLAY_FACIAL_ANIM(who, clip, dictionary)` moves a face without a word from the game. (Leonida Voices; ours not yet seen) The dictionary
  `face@face_human@gen_male@moods@layering` has three talking mouths, `gm_talking_01_m` to `03_m`, 3.75, 3 and 1.33 s. (read, vi-data)
  There is no function to give the game lip movement for a sound of ours.

## The game's program

- `game_scarlett_master.exe` in the game's folder is not encrypted. An address from a crash report can be looked up in it, which
  says what really crashed. The archives next to it (`.rpf`, 170 GB) are encrypted and stay closed; names of models, parts and
  clothes come from VISE and Kerosene.
- Ask Windows about a page (`VirtualQuery`) rarely: 30 times in a row cost 17 ms. `ReadProcessMemory` on oneself is quick and
  never crashes. (seen)

- `vise.storage` holds 64 KiB for each script, all keys together (`max_storage_bytes`, VISE's modding guide); a value that would go
  over it is not saved. 25 learned police cars took 32 KB in full. `duty/saved_looks` keeps them in 8 KB and never writes more
  than 24 KB; the first cars of each department go in first.

## Weapons

- The game hands the taser to officers, almost never to Jason and Lucia. (seen)
- Ammunition: ask the kind of that one weapon by its id, buy the rounds with a reason, wait until they are there, then fill
  the magazine by the id. (VISE's trainer; its refill filled the taser in game)

## Other police mods, all for VISE

- [Leonida Patrol](https://github.com/vixco/leonida-patrol) (GPL-3.0): duty, dispatch, stops, arrests; uses plugins
- [viDuty](https://github.com/kunaiss/viDuty) (GPL-3.0): stops, arrests, calls
- [Sorry Officer!](https://github.com/keiranross/SorryOfficer) (GPL-3.0): patrols that stop you; car looks of 11 departments
- [Lightbar](https://github.com/keiranross/lightbar) (GPL-3.0), [ViceNativeELS](https://github.com/paulohenriquekavasouza/vicenativeels) (MIT),
  [VIbrant](https://github.com/properrrr/VIbrant) (GPL-3.0): lights and sirens

Two mods that work the same lights or buttons fight each other: run one.

## Before every change

1. Is it in the log? If not, log it first.
2. Has another mod solved it? Search its code for the game function.
3. Does a test behave like the game does, refusals and delays included?
4. After asking the game for something, read back whether it happened, and log what is missing.
