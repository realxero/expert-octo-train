# Leonida First Responder

A free police mod for **GTA VI on PC**, in the spirit of LSPDFR, built on [VISE](https://github.com/letilav0/VISE). This is the rewrite: English throughout, small modules, and an in-car computer at its centre.

It is built step by step. **Here so far:** going on and off duty, at the station door or anywhere, with a uniform, duty weapons and a patrol car. Next is the traffic stop.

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
2. Unpack the zip into the folder that holds `vise.ini`, so that `lfr.luau` ends up in its `scripts` folder. With Larp More Better that is `%LOCALAPPDATA%\larp-more-better\bin`, not the folder with the game's own files.
3. Start the game. A small message says the mod is ready.

## Controls

| | Keyboard | Controller |
| --- | --- | --- |
| Go on or off duty | Alt+P | LB + D-pad Down |
| Light bar on or off (no siren) | Q | tap R3 |
| Light bar and siren together, on or off | F4 page | hold R3 |
| Siren chirp | Shift+G | tap R3 twice |
| Siren on or off, the light bar stays | G | F4 page |
| Next light bar pattern | Shift+Q | F4 page |
| Duty and settings | F4 → Extensions & Custom Menus → LFR 1 to 4 | the same menu |

## Your shift

- **Stations.** Every department is on the map, and the closest one shows a badge over its door. Use the prompt there to go on or off duty. *Go to the station at my waypoint* takes you to the door. A marker that is off can be moved with *Put the station marker here*.
- **Uniform.** You wear the clothes of that department's officers and keep your own head and hair. Your own clothes come back after the shift. End your shift before you save and quit.
- **Weapons.** Baton, pistol and taser, only into free places. You can carry two handguns and the taser counts as one, so with a gun of your own you get no second pistol. The game sometimes keeps the taser back; the mod then asks again during the shift. Only what you were handed is taken back.
- **Patrol car.** Parked close by when you start at a station, or from *Bring my patrol car*: on the nearest street, or on open ground where there is only a motorway or nothing. It is open and the key is in it. Departments only drive certain models, so you choose among the cars known to be theirs; the same livery on white and on black counts as two. A new choice comes by itself while you are on duty. *Choose from every police car* opens the whole list. The mod learns more from officers at the wheel and from cars parked at the stations; *Copy the police car next to me* does it by hand. A police car that has no light bar in the game gets one.
- **Lights.** The light bar works without the siren. With the blinker on, yellow lamps run along it to that side; *Yellow arrow* in the F4 page keeps them on one way or switches them off. The game's bars have no such lamps, so they are drawn on top. The Coast Guard's Granger has no lights in the game at all.

Uniform, weapons, the car at the station and the map badges can be switched off in the F4 page.

## Working on it

- `scripts/lfr.luau` loads the modules in `scripts/lib/lfr/` and runs them. `core/types.luau` lists the shared state and who owns each part; `core/events.luau` lists the events.
- Every line the player reads is in `text/en.luau`, every key in `data/keys.luau`.
- `tools/check.sh <VISE folder> <luau-lsp program>` runs the type check and the other offline checks.
- `vise-mod-test scripts --lib <VISE>/scripts/lib --natives <VISE>/profiles/natives.1.0.2.1.json --tests tests --seconds 300` runs the tests without the game.

## Licence and credits

GPL-3.0, see [LICENSE](LICENSE). The mod builds on Leonida Patrol by Zockernext and Leonida Dispatch by Fritix; see [NOTICE.md](NOTICE.md).
