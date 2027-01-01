# LFR engineering and delivery standards

## Architecture
Keep the existing strict Luau gameplay modules and C++ plugin boundary. `scripts/lfr.luau` initializes modules; `core/runner`, `core/events`, `core/types`, `core/state`, `core/store` and `core/log` support them. `world/native` is the game integration boundary; `plugins-source/lfr_lamps` handles native-only features. Prefer extending a small, cohesive module to rewriting working code. Keep game handles separate from durable identifiers; avoid serializing live handles across sessions. Separate UI, domain rules and host interactions.

- Luau: strict types for production modules; validate event/pack payloads at boundaries. Keep input, player-facing text, and settings in their existing centralized modules.
- C++: minimize native code, preserve build/profile checks, validate inputs and lifetime, test failure paths and keep memory/hook operations isolated. Disable unsupported features rather than guessing at compatibility.
- Python: isolated build and validation tools; validate inputs, keep outputs reproducible and avoid bundling incidental files.
- Use explicit ownership of mutable state, bounded queues and reversible game changes. Unsubscribe listeners and release only owned entities/resources when a feature stops.
- Treat calls into the game as requests that may fail, be delayed, or be refused. Read back the result when supported. Use game APIs only in their valid context. Prefer offline or explicitly authorized sessions and supported interfaces; never bypass multiplayer protections.
- Preserve existing credits and license notices. Do not include third-party recordings, textures or binaries without verified distribution rights.

## Feature lifecycle
1. Define the requirement, player flow, scope, acceptance criteria and failure cases.
2. Inspect the existing modules, codemap and evidence in [modding notes](how-gta6-modding-works.md). Record target build, VISE version and source. Check the actual code, not inferred graph edges alone.
3. Design state transitions, ownership, API contracts, restoration and persistence. Identify impact on inputs, UI and other modules.
4. Work in a scoped GitHub branch. Add regression tests first for reproduced bugs where practical.
5. Implement the minimum vertical slice; instrument key transitions and errors. Keep risky changes behind opt-in capability checks.
6. Run existing CI (Windows plugin build and host tests; Linux strict checks, simulated Luau tests and package). Add scenario-specific tests.
7. Validate on a known supported local game/runner version. Test failures, hot reload, cancellation, character death, despawn, unload and affected input types.
8. Profile baseline vs mod with the same scenario and settings. Review results and regressions; fix before expanding.
9. Review changes in a pull request; document tests, known limitations, compatibility, dependencies, migration and rollback.
10. Package, verify installation/uninstallation and publish only with owner approval. Maintain changelog and triage regressions.

## Diagnostics and testing
- Existing log limits are deliberate: preserve bounded queues and avoid per-tick log spam. Add structured severity, module, time, event/incident IDs, error classification and rate-limited counters where runtime permits.
- Collect game, runner, VISE and LFR versions, commit, enabled features, native failure counts, active entities, pending storage writes, module tick metrics and frame times. Record baseline without the mod and use comparable routes/scenes.
- Measure CPU/GPU frame time (p50/p95/p99 when available), FPS/1% lows, RAM/VRAM, entity cleanup and queue growth. Establish hardware-specific budgets from observed baselines, not invented numbers.
- Local logs first. Optional reports require user consent, documented fields, redaction of personal paths/identifiers, and an inspectable export. Never include game binaries or saves by default.
- Test unit and integration behavior, deterministic scenarios, fault injection, input, UI scaling, persistence, install/upgrade/rollback, game version compatibility, long patrols and cleanup. Native host simulation and compile success do not replace real-game validation.
- Export reproducible bug reports: expected/actual, exact steps, versions, build/commit, settings, logs, optional redacted crash dump, frequency, baseline behavior, and minimal repro. Capture evidence before changing code.

### Offline choreography checks

Use the **LFR-Animation-Review** artifact from the same build for a quick check before play. Extract the HTML file anywhere outside the game and open it in a browser. Its eight scenes use LFR's eleven authored clips. The eye tests share an officer clip. The cuffed pose in the prisoner search is a reference. The viewer has no network requests, telemetry, game models or game clips.

To reproduce the viewer in a checkout with the VISE v1.2.2 source available locally, use Python 3.10 or later.

```sh
python -I -B tests/owned-clips.py <VISE-1.2.2-checkout> build/LFR-Animation-Review.html
node tests/clip-review.mjs build/LFR-Animation-Review.html
```

The optional Node check uses only built-in modules. It runs the generated viewer script against a simulated canvas, checking playback, frame stepping and joint projections for every frame. It does not render browser pixels.

The Python test rebuilds the eleven LFR clips from the original choreography in a temporary directory. It checks the dictionaries and Luau pose samples against the checked-in files, then decodes the compressed joint tracks with VISE's `zcd_inspect.py` and `zcd_write.py`. The viewer shows those decoded poses at 30 frames per second. Use **Focus** to inspect a hand as it turns, closes and releases. The car, body and prop shapes are references. Streaming, different bodies and blending still need a check in play.

The test checks wrist flexion, sideways bends, forearm rotation, finger articulation and foot placement. It checks the limbs, head, torso, palms and individual finger segments against the reference geometry for both front doors and the trunk. Regenerate the eleven `lfr_own_*.zcd` files and `data/own_clips.luau` together. Restore them together when rolling back.

The CI writer is pinned to VISE `f7af7c8d46e415b46e5e8013a2dcfb96a3d71090`. Keep the VISE 0.9.0 simulation harness and plugin build separate. The older writer pads tracks differently and does not reproduce these binaries. The build checks finite tracks, paired frame counts, joint lengths, head height, the two front-door searches and sudden turns or jumps. Current tolerances include rounding and the slight asymmetry in the authored joint motion. Review a changed trajectory before changing a tolerance.

Use the [local diagnostics](DIAGNOSTICS.md) for playback, contact and fallback measurements during ordinary play. Do not commit or upload game logs.

## Release and collaboration
Use main as reviewed integration, with feature/fix/test/docs branches and stable or beta tags. No unsolicited direct pushes to main, release publication, force pushes, destructive operations, or wholesale rewrites. Check current head and existing work before changing files. Never run untrusted binaries. Keep dependencies minimal, document pinned versions/checksums, and test the exact packaged plugin. Stable artifacts should have checksums and a compatibility note; updater and signing design remain pending.

Definition of done: requirement and code reviewed; appropriate tests passed with evidence; actual game validation done or explicitly pending; logs and cleanup verified; no unresolved critical regression; documentation, release notes and rollback steps updated where relevant.
