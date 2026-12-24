# Leonida First Responder

A free police mod for **GTA VI on PC**, in the spirit of LSPDFR, built on [VISE](https://github.com/letilav0/VISE). This is the rewrite: English throughout, small modules, and an in-car computer at its centre.

It is built step by step. **Step 1 is here:** the mod loads and you can go on and off duty. Next is the traffic stop.

| Step | What it brings |
| --- | --- |
| 1. Skeleton | On and off duty, settings, keys, tests |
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
| Duty and settings | F4 → Extensions & Custom Menus | the same menu |

## Working on it

- `scripts/lfr.luau` loads the modules in `scripts/lib/lfr/` and runs them. `core/types.luau` lists the shared state and who owns each part; `core/events.luau` lists the events.
- Every line the player reads is in `text/en.luau`, every key in `data/keys.luau`.
- `tools/check.sh <VISE folder> <luau-lsp program>` runs the type check and the other offline checks.
- `vise-mod-test scripts --lib <VISE>/scripts/lib --natives <VISE>/profiles/natives.1.0.2.1.json --tests tests --seconds 300` runs the tests without the game.

## Licence and credits

GPL-3.0, see [LICENSE](LICENSE). The mod builds on Leonida Patrol by Zockernext and Leonida Dispatch by Fritix; see [NOTICE.md](NOTICE.md).
