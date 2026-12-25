# LFR baseline audit and next milestones

## Evidence and scope
Targeted review of rewrite commit [e0a38c3](https://github.com/realxero/expert-octo-train/commit/e0a38c3909ca7e3b0b6699eee639545490a97b3c) (manifest 0.6.0) and original project commit [dad29bc](https://github.com/realxero/Leonida-First-Responder/commit/dad29bc13829fc86df540b3fc608e1cd6af47830). The GitHub [build run](https://github.com/realxero/expert-octo-train/actions/runs/51684529805) reported 139 Luau tests passing, zero failing, across 14 files; 2 CTest tests passing; strict checking, exact packaged plugin host loading, and ZIP packaging successful. CI pins VISE 0.9.0; modding notes describe VISE 0.9.9. No independent live-game run or complete code coverage claim.

### Codemap supplement
Map of main at commit [240abfa](https://github.com/realxero/expert-octo-train/commit/240abfa20bdb5f4d1c219a4f7ab84f4c35ea6b28) (manifest 0.6.0), made on 2026-12-25 with Graphify 0.9.133 (PyPI package `graphifyy`) and darklua 0.19.0. It covers 75 files: every Luau file in `scripts` and the C++ sources in `plugins-source/lfr_lamps/src`, shown as `plugin/*`. Tests, tools and docs are left out. The map files are not committed here.

The earlier map was an HTML snapshot supplied by the owner, titled *Leonida First Responder 0.6.0 - code map*, with no commit recorded. The steps below, run on e0a38c3, give the same counts and hub degrees as that snapshot, so the two columns can be compared.

| Count | Earlier map (matches e0a38c3) | 240abfa |
| --- | ---: | ---: |
| Files | 54 | 75 |
| Nodes (code / concept) | 522 (488 / 34) | 763 (725 / 38) |
| Relationships (extracted / inferred) | 1,536 (1,128 / 408) | 2,228 (1,647 / 581) |
| Communities | 21 | 24 |

| Hub | Degree before | Degree at 240abfa | Review implications |
| --- | ---: | ---: | --- |
| Native.call() | 106 | 124 | Wide game interaction impact; test error handling and native call budgets |
| Log.info() | 57 | 73 | Logging changes may affect many modules; preserve bounds |
| lights.luau | 44 | 50 | Lighting, glow, siren, arrow and plugin integration |
| Lamps (C++) | 43 | 50 | Native lamp table and fallback behavior |
| car.luau | 45 | 45 | Vehicle ownership, duty transitions and restoration |
| Events.emit() | 28 | 40 | Event subscriptions and dependent features |
| Native.exists() | 33 | 37 | Entity lifecycle and stale references |
| panel.luau | new | 30 | Own menu: input, pages and HUD |
| stop.luau | new | 26 | Traffic stop states, cancel and cleanup |

Graph degree measures graph connectivity, not runtime frequency, performance or code quality. Verify inferred edges in source. The map links `scripts/lfr.luau` only to `version.luau`, not to the other modules it loads, and it does not show the messages between the scripts and the light plugin. Use the map to select impacted tests, not as evidence they pass.

Regenerate after material changes and record the commit and tool versions here:
1. In an empty folder outside the repository, copy the Luau files from `scripts` to `scripts` and the files from `plugins-source/lfr_lamps/src` to `plugin`.
2. Graphify reads Luau with a Lua parser, so rewrite the copied scripts as plain Lua first. Run `darklua process --config darklua.json5 scripts scripts` with this `darklua.json5`, which also keeps line numbers:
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
