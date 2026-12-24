# LFR baseline audit and next milestones

## Evidence and scope
Targeted review of rewrite commit [e0a38c3](https://github.com/realxero/expert-octo-train/commit/e0a38c3909ca7e3b0b6699eee639545490a97b3c) (manifest 0.6.0) and original project commit [dad29bc](https://github.com/realxero/Leonida-First-Responder/commit/dad29bc13829fc86df540b3fc608e1cd6af47830). The GitHub [build run](https://github.com/realxero/expert-octo-train/actions/runs/51684529805) reported 139 Luau tests passing, zero failing, across 14 files; 2 CTest tests passing; strict checking, exact packaged plugin host loading, and ZIP packaging successful. CI pins VISE 0.9.0; modding notes describe VISE 0.9.9. No independent live-game run or complete code coverage claim.

### Codemap supplement
The owner supplied a Graphify HTML snapshot titled *Leonida First Responder 0.6.0 - code map*. Its embedded graph contains 522 nodes (488 code, 34 concept), 1,536 relationships (1,128 marked extracted, 408 inferred), 21 numeric communities with 15 distinct display labels and 54 nonempty source-path labels. The version title matches the audited manifest, but the graph does not establish an exact commit or game behavior. Plugin paths are abbreviated as `plugin/*` rather than the repository's `plugins-source/lfr_lamps/src/*`. The source graph itself is not committed here.

| Hub | Graph degree | Review implications |
| --- | ---: | --- |
| Native.call() | 106 | Wide game interaction impact; test error handling and native call budgets |
| Log.info() | 57 | Logging changes may affect many modules; preserve bounds |
| car.luau | 45 | Vehicle ownership, duty transitions and restoration |
| lights.luau | 44 | Lighting, glow, siren, arrow and plugin integration |
| Lamps (C++) | 43 | Native lamp table and fallback behavior |
| Native.exists() | 33 | Entity lifecycle and stale references |
| Events.emit() | 28 | Event subscriptions and dependent features |

Graph degree measures graph connectivity, not runtime frequency, performance or code quality. Verify inferred edges in source. Regenerate after material changes and record the commit and extraction tool/version; use the map to select impacted tests, not as evidence they pass.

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
