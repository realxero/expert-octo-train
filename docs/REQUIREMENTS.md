# Leonida First Responder — requirements baseline

Status: owner-approved discovery decisions; implementation remains subject to feasibility and acceptance tests. Baseline version: LFR 0.6.0. These requirements describe the desired product, not a list of shipped features.

## Product
- Free, donation-supported, single-player police simulation for GTA VI on Windows first; future platforms and authorized multiplayer are possibilities, not current promises.
- Balanced realism and entertainment, with guidance rather than excessive procedural restrictions. One balanced experience.
- Free patrol and structured shifts; persistent career or unrestricted sandbox modes.
- English initially, with translation support. Full keyboard, mouse and controller support.
- Real and lore-friendly configurable agency packs; agency jurisdictions and mutual aid. Police first; other services may become playable later.
- Original user interface and assets; use other projects as technical references, retain attribution, and verify permissions before reuse.
- Existing repositories display GPL-3.0. Any licensing changes and rules for paid/free third-party extensions remain undecided; preserve existing notices.

## Functional requirements

| ID | Area | Requirements |
| --- | --- | --- |
| LFR-01 | Duty and agencies | On/off duty, stations, uniforms, equipment, agency assignment, shifts, patrol, jurisdictions, mutual aid and clean restoration |
| LFR-02 | Traffic | Traffic stops, speed enforcement, parking fines, warnings, citations, vehicle and driver identification |
| LFR-03 | Interactions | Context menus and shortcuts; questioning, detention, frisk, vehicle searches, arrest, suspect compliance/resistance, dynamic personalities |
| LFR-04 | Records | Persistent encountered people, relevant criminal entities, vehicles, identity, licenses, registration, warrants, history, BOLOs and incidents; avoid tracking the whole world |
| LFR-05 | Evidence and justice | Persistent physical evidence, offense records, case files, Florida-inspired charges, transport, booking, court outcomes simulated from evidence and charges |
| LFR-06 | Dispatch | Voice audio, subtitles, interactive radio menus, availability/status, assignments, incident history and coordination |
| LFR-07 | CAD | In-car computer and fullscreen interface, linked person/vehicle records, cases and actions; coherent original realistic/game-friendly HUD |
| LFR-08 | Callouts | Handcrafted and procedural events; traffic incidents, crimes and investigations including drug and solicitation offenses; deterministic reproduction where possible |
| LFR-09 | Response | Player-directed backup, optional AI partners with assignable tasks, pursuits, roadblocks, spike strips, helicopter assistance and traffic control |
| LFR-10 | Support services | EMS, fire, towing, coroners and prisoner transport, initially as AI services |
| LFR-11 | Vehicle framework | Native LFR lighting and siren profiles, configurable tones, light patterns, amber sequential directionals, controls/status HUD, vehicle/agency packs |
| LFR-12 | Careers | Persistent ranks, career history and statistics; separate career and sandbox profiles |
| LFR-13 | Extensibility | Documented, versioned SDK for plugins, callouts, vehicles and agencies; built-in plugin manager and manual installation |
| LFR-14 | Settings | In-game settings plus editable files; localization-ready text and accessible UI/input |
| LFR-15 | Distribution | Standalone installer and manual ZIP; stable and beta channels; optional updater, compatibility checks and rollback |
| LFR-16 | Persistence | Automatic saves, backups and manual save controls; migration, recovery and data integrity |
| LFR-17 | Diagnostics | Local diagnostic logs, optional anonymous reports (opt-in, inspectable before export), automated CI and in-game tools |
| LFR-18 | Performance | Wide range of PCs; measured frame time, memory, entity usage and native-call load; avoid unbounded work |
| LFR-19 | Future multiplayer | Separate domain logic from local host/game APIs; no networking implementation until authorized supported environment and requirements are verified |

## Acceptance and traceability
Each implemented requirement needs a linked issue or task, acceptance criteria, evidence of compatible game APIs, tests, diagnostics, review, and known limitations. Mark features proposed, in development, offline-tested, in-game validated, or shipped. A green build alone is not in-game validation. See [engineering standards](ENGINEERING.md) and [audit roadmap](AUDIT-ROADMAP.md).

## Deferred decisions
Storage engine for large persistent records; SDK API version and license; distribution/updater implementation; actual multiplayer feasibility; hardware performance budgets after benchmarks. Do not commit to an unverified runtime, library or native call.
