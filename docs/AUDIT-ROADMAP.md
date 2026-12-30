# LFR baseline audit and next milestones

## Evidence and scope
Targeted review of rewrite commit [e0a38c3](https://github.com/realxero/expert-octo-train/commit/e0a38c3909ca7e3b0b6699eee639545490a97b3c) (manifest 0.6.0) and original project commit [dad29bc](https://github.com/realxero/Leonida-First-Responder/commit/dad29bc13829fc86df540b3fc608e1cd6af47830). The GitHub [build run](https://github.com/realxero/expert-octo-train/actions/runs/51684529805) reported 139 Luau tests passing, zero failing, across 14 files; 2 CTest tests passing; strict checking, exact packaged plugin host loading, and ZIP packaging successful. CI pins VISE 0.9.0; modding notes describe VISE 0.9.9. No independent live-game run or complete code coverage claim.

### Codemap supplement
Map of feature/traffic-stop at commit [e757d00](https://github.com/realxero/expert-octo-train/commit/e757d000172c929588f10e8b54bd538f6123d8c2) (manifest 0.6.0), made on 2026-12-30 with Graphify 0.9.133 (PyPI package `graphifyy`) and darklua 0.19.0. The map files are not committed here. It has two layers.

**Code layer.** 159 files: every Luau file in `scripts` and the C++ sources of both plugins, shown as `plugin/*` (lights) and `voice/*`. Made the same way as the earlier maps, so the columns can be compared.

| Count | e0a38c3 | 240abfa | e757d00 |
| --- | ---: | ---: | ---: |
| Files | 54 | 75 | 159 |
| Nodes (code / concept) | 522 (488 / 34) | 763 (725 / 38) | 1,936 (1,873 / 63) |
| Relationships (extracted / inferred) | 1,536 (1,128 / 408) | 2,228 (1,647 / 581) | 6,008 (4,270 / 1,738) |

| Hub | 240abfa | e757d00 | Review implications |
| --- | ---: | ---: | --- |
| Native.call() | 124 | 334 | Wide game interaction impact; test error handling and native call budgets |
| Log.info() | 73 | 182 | Logging changes may affect many modules; preserve bounds |
| Native.position() | 29 | 92 | Used wherever people, cars and places are compared |
| Native.exists() | 37 | 79 | Entity lifecycle and stale references |
| Events.emit() | 40 | 72 | Event subscriptions and dependent features |
| stop.luau | 26 | 63 | Traffic stop states, cancel and cleanup |
| driving.luau | 23 | 52 | Shared by the stop, chases, making way and backup |
| calls.luau | new | 52 | Callout life cycle and cleanup |
| lights.luau | 50 | 50 | Lighting, glow, siren, arrow and plugin integration |
| Lamps (C++) | 50 | 50 | Native lamp table and fallback behavior |
| custody.luau | new | 48 | Arrest, prisoner and booking |

**Deep layer.** Links the parser cannot see, 2,402 nodes and 7,898 relationships together with the code layer:
- Read from the source with fixed rules: the modules `scripts/lfr.luau` starts, each event with who sends and handles it, each part of `State.now` with its owner, readers and writers, the messages between the scripts and both plugins, the saved values, 239 game functions with their callers, the content files with the data made from them, and which test loads which module.
- Read from the documents by an AI agent, each tied to a line: requirements, HARD items, README features and whether they were tried in the game, game facts, and where code was adapted from (NOTICE.md). Which module implements a requirement or relies on a fact is that agent's judgment and marked inferred.

What the deep layer showed at e757d00:
- Shared state follows its rule: only the owner writes each part, except `State.now.call`, where `calls/interview` also writes, as `core/types` says.
- Every event that is handled is also sent. `bar.changed`, `backup.stage`, `stop.booked` and `stop.ended` are sent, but no module listens.
- `car.copied`, `lights.yellow`, `siren.next`, `siren.changed` and `recorder.toggle` are missing from the list in `core/events`.

Graph degree measures graph connectivity, not runtime frequency, performance or code quality. Verify inferred edges in source. The code layer alone links `scripts/lfr.luau` only to `version.luau` and does not show messages, events or shared state; the deep layer does. Use the map to select impacted tests, not as evidence they pass.

Regenerate after material changes and record the commit and tool versions here. These steps make the code layer; the scripts of the deep layer are not in the repository.
1. In an empty folder outside the repository, copy the Luau files from `scripts` to `scripts`, the files from `plugins-source/lfr_lamps/src` to `plugin` and those from `plugins-source/lfr_voice/src` to `voice`.
2. Graphify reads Luau with a Lua parser, so rewrite the copied scripts as plain Lua first. Run `darklua process --config darklua.json5 scripts scripts` with this `darklua.json5`, which keeps line numbers to within a few lines:
   `{ generator: "retain_lines", rules: ["remove_types", "remove_compound_assignment", "remove_if_expression", "remove_continue", "remove_interpolated_string", "remove_floor_division"] }`
3. Run `graphify update .` in that folder. It works locally, without an AI model or a network service, and writes `graph.html`, `graph.json` and `GRAPH_REPORT.md` to `graphify-out`.
4. Optional: name the communities in `graphify-out/.graphify_labels.json`, then run `graphify cluster-only . --no-label`.

## Foundation hardening backlog
Priorities below are initial recommendations. Findings are static-review hypotheses until reproduced.

| ID | Priority | Evidence | Action / acceptance |
| --- | --- | --- | --- |
| HARD-01 | P0 | core/store.luau removes a pending value before knowing a write succeeds | Fault-inject failed writes; keep newest pending revision, retry with bounded backoff, report unsaved state; test no silent loss, remove semantics and shutdown |
| HARD-02 | P0 | README warns not to save during officer-body mode | Validate save/restore on backed-up test saves; define safe behavior or keep mode explicitly restricted; test restoration, death and removal |
| HARD-03 | P0 | Native plugin relies on build-specific code/layout checks | Verify fail-closed behavior for unsupported builds; test plugin absence, stale objects, cleanup and fallback; no guessed layouts |
| HARD-04 | P1 | runner disables a failed module; events listeners lack per-module unsubscribe | Design lifecycle-owned subscriptions and dependency-aware cleanup; prove disabled module cannot still perform actions |
| HARD-05 | P1 | Shared state ownership documented but not enforced | Introduce focused state interfaces as new features require them; test ownership and migration |
| HARD-06 | P1 | world/native.luau retains deleted handle markers | Test long-session growth, stale references and handle reuse; release tracking only when safe and distinguish durable IDs |
| HARD-07 | P1 | Hot reload skips old Store.flush; queue handoff not evident | Verify pending updates across reload; implement safe transfer or flush policy and test writes survive |
| HARD-08 | P1 | core/log.luau queues bounded text lines | Add structured diagnostics and counters while preserving log limits; test error storms, export and privacy |
| HARD-09 | P2 | CI profile and documented versions differ | Record tested versions and incompatibilities; validate supported combinations |
| HARD-10 | P2 | CI runtime deprecation warnings | Evaluate supported action versions, run CI and document dependency pins |
| HARD-11 | P2 | Optional siren recordings not bundled due to unclear rights | Keep fallback; inventory permission and provenance before bundling |

## Ordered roadmap (no automatic version bump)
1. v0.6.x: foundation hardening, in-game baseline, test evidence, capability register. Existing duty/vehicle/light features remain intact.
2. Traffic-stop vertical slice: safe initiate/cancel/complete, driver and vehicle identification, warnings/citations, cleanup and persistence. Add explicit encounter state machine.
3. Arrest/evidence/justice: searches, evidence, custody, transportation, booking and case disposition.
4. Dispatch/CAD: shared record and action interfaces, status/BOLOs, radio and fullscreen/in-car views.
5. Dynamic calls, pursuit and response, backup/partners, EMS/fire/tow/coroner; agency jurisdictions and mutual aid.
6. Career modes, richer investigations, localization, SDK, packs, plugin manager.
7. Beta/stable distribution, updater, accessibility, performance and compatibility gates.

Original project's traffic interactions, in-car computer and public callout API provide implementation references, not automatic ports. Keep licensing/credits and isolate features into current boundaries. Each phase requires a verified compatibility gate before more game integration.

## Local validation checklist
Use an authorized offline test environment, separate test saves, and a known build. Compare no-mod and mod baselines. Perform 10 duty cycles, agency changes, lighting/siren and amber patterns, hood/trunk and vehicle changes, input modes, hot reload, death/respawn, save/restart/recovery and a 60-minute patrol. Capture VISE/runner logs, failure steps, metrics and known limitations. Avoid saving in officer-body mode until safety is verified.
