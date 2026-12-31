# LFR department and fleet SDK v1

A fleet pack sets a preferred vehicle list, radio number and call preference for existing departments. Authors share one UTF-8 JSON file. You can reuse any vehicle preset already in LFR. Creating new models, station locations, paint, uniforms or executable plugins falls outside this format.

## Try Coast Patrol

The [example](examples/coast-patrol.json) gives Vice Beach Police a Buffalo and a Lowline, unit 42 and coastal calls. Key Lento Police gets a Granger and a Bison, unit 21 and road calls. Vehicle paint and equipment come from the existing presets. Verify how each vehicle looks and operates in the game before sharing a configuration.

Use Python 3.12 or newer from the repository root. Start with a clean source checkout, save any local edits and stop other writers. Validation and previews leave the checkout unchanged.

```sh
python -I tools/fleet-pack.py validate sdk/examples/coast-patrol.json
python -I tools/fleet-pack.py install sdk/examples/coast-patrol.json --dry-run
python -I tools/fleet-pack.py install sdk/examples/coast-patrol.json
python -I tools/fleet-pack.py list
python -I tools/fleet-pack.py check
python -I tests/fleet-pack.py
```

Run the normal project tests and rebuild LFR before testing offline. The tool edits only [the fleet registry](fleets.json) and [its generated Luau module](../scripts/lib/lfr/data/fleet_packs.luau). The player build includes the compiled data. A JSON file copied into the game folder has no effect.

## Use an installed fleet

Open **Settings → Community packs** while off duty to switch an entire fleet on or off. A newly installed pack starts enabled unless a saved preference disables that ID. LFR remembers fleet and callout switches separately. When space for saved switches runs out, LFR can forget preferences for packs missing from the current build.

- A valid saved patrol car takes priority. Otherwise a copied vehicle takes priority, followed by the pack's first preset. You can still cycle through the built-in choices available to that department.
- The radio number and preferred calls apply to a department with no saved assignment. Changing either in **Duty** saves both choices together. Turning the pack off preserves personal choices.
- The call preference affects manual requests. A suitable call still needs a reachable location. Automatic offers use the full eligible pool.

## Author a pack

Copy the example and keep exactly its fields. Use a unique file name and pack ID. The file limit is 16 KiB. Duplicate JSON keys and extra fields are rejected. A build accepts up to eight fleet packs and a department can appear in only one installed pack, even when that pack is disabled.

| Field | Accepted values |
| --- | --- |
| `sdk_version` | Integer `1` |
| `id` | A lowercase letter followed by up to 23 lowercase letters, digits or underscores |
| `name` | 1–28 ASCII characters starting with a letter or digit. Letters, digits, spaces, periods, ampersands, apostrophes, underscores and hyphens are allowed. No trailing spaces. |
| `version` | Three numbers separated by dots, each up to six digits without leading zeros, such as `1.0.0` |
| `agencies` | One to eight department entries |
| Agency `id` | Department ID from the [agency list](../scripts/lib/lfr/data/agencies.luau), such as `vbpd` |
| Agency `cars` | Ordered array of one to eight distinct [preset IDs](../scripts/lib/lfr/data/cars.luau), such as `buffalo_2` |
| Agency `number` | String containing `12`, `14`, `21`, `24`, `31`, `36`, `42`, `51`, `72` or `81` |
| Agency `beat` | `every`, `shops`, `homes`, `coast` or `road` |

## Remove, update or recover

```sh
python -I tools/fleet-pack.py remove coast_patrol --dry-run
python -I tools/fleet-pack.py remove coast_patrol
```

Use the pack ID for removal. To update, remove the installed version and install its replacement. Keep the original pack file in case you want to roll back. Rebuild after changing the catalog.

The tool checks both outputs before replacing either and attempts rollback if a write fails. If it detects stale data, a write is interrupted or rollback fails, preserve your changes separately and restore both outputs together from the same backup. Run `check` again before installing another pack. These consistency checks cannot verify who published a pack.
