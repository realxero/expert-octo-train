# LFR community callout SDK v1

See also [department fleet packs](FLEET.md). After rebuilding, open **Settings > Community packs** while off duty. Toggle a callout pack by ID. Automatic offers and manual requests skip disabled packs. Your past incidents stay in the record. The same ID can be used for a fleet and a callout pack, with independent switches.

This SDK adds playable English callouts to a source checkout. Authors share a single UTF-8 JSON file. The tool accepts data only and uses the checkout's existing content, fixture and dispatch vocabulary tools. It does not load plugins, execute pack code, download assets or install anything into a live game.

## Try the example

Use Python 3.12 or newer from the repository root. Start with a clean checkout or back up your edits. Stop other processes writing to the checkout.

```sh
python -I tools/callout-pack.py validate sdk/examples/boardwalk.json
python -I tools/callout-pack.py install sdk/examples/boardwalk.json --dry-run
python -I tools/callout-pack.py install sdk/examples/boardwalk.json
python -I tools/callout-pack.py list
```

[The Last Beach Towel](examples/boardwalk.json) concerns a visitor looking for a lost bag at a beach stand. Ask the vendor and the visitor whether the visitor had permission to stay. In one account the vendor invited the visitor inside. In the other, both describe the visitor refusing to leave. Each account supports a different decision.

Validation and both dry runs use temporary copies. An install stages the JSON rows, regenerates the two Luau modules and callout test fixture, adjusts the test's exact scenario and outcome totals and checks dispatch vocabulary. It publishes the following six files only after those steps succeed.

- `content/callouts.json` and `content/callout-scenes.json`
- `scripts/lib/lfr/data/callouts.luau` and `scripts/lib/lfr/data/callout_scenes.luau`
- `tests/callouts.test.luau` and `sdk/installed.json`

Run normal project tests and rebuild the mod from the updated checkout. The existing dispatcher determines when a call can appear based on available locations and recent history. A successful build cannot confirm in-game behavior. Test both interview branches offline before distributing your pack.

## Author a pack

Copy the example under a new filename and change both IDs. Each object accepts exactly the fields in the example. Omit comments and duplicate keys. Limit the whole file to 64 KiB. Only distribute original material or content you have permission to share.

- `sdk_version` must be the integer `1`. Use three numeric components for `version`, each with at most six digits and no leading zero.
- The pack ID and each call ID must match `[a-z][a-z0-9_]{0,23}`. The full call ID is `lfr.callout.community.<pack>.<call>`. A pack must contain at least one unique call. The runtime allows 32 total definitions including built-ins and inactive calls.
- Choose `low`, `medium` or `high` priority. Supported location types are `beach_parking`, `gas_station`, `residential`, `bar` and `clothing_store`. These have existing placement data and leave the single-scenario dispatcher rotation tests intact.
- Use nonblank printable ASCII without colons or braces. Limit the call title to 100 characters and setup to 600. End `dispatch_line` with a period, question mark or exclamation mark. Give each call at the same location type a distinct title. Use words the dispatcher knows from `plugins-source/lfr_voice/words.txt`.
- Both `subject` and `witness` need a distinct title up to 28 characters, an existing `personality_id` from `content/driver-personalities.json`, an opening statement up to 112 characters, a topic up to 25 and a question up to 60 ending in `?`.
- Supply a statement from each person and a summary for both `contact` and `citation`. Each statement, summary and dispatch line can contain up to 160 characters. Include one `offense_id` from `content/offenses.json` allowing citation in the citation branch only. Both branches update the subject's record without creating a conviction.

## Remove or update

```sh
python -I tools/callout-pack.py remove boardwalk --dry-run
python -I tools/callout-pack.py remove boardwalk
```

Keep the original pack file for rollback. Remove its installed version before installing an update. Removal checks stored row counts and hashes to prevent accidental loss of edited scenarios. Keep the ledger with its matching sources. If edits are detected, save your changes separately and restore the matching files before retrying. The hashes detect edits and cannot establish publisher identity.

File replacements use temporary files and attempt rollback after a write error. A crash, power loss or a failed rollback can leave a partial change. Restore all six outputs together from the same backup if interrupted. Removal does not alter saved game history.

## Verify the tools

```sh
python -I tests/callout-pack.py
python -I tools/content.py --check
python -I tests/callouts-content.py --check
python -I tools/voice-words.py --check
```

The SDK tests work on temporary checkouts. Run them on the base content before filling the available call slots.
