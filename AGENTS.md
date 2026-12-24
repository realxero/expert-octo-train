# LFR agent instructions

Leonida First Responder is a single-player-first GTA VI police simulation; its current rewrite uses Luau, C++ and VISE. The owner has authorized collaboration through GitHub. Preserve existing working implementation and third-party notices.

Read before changing code:
- [Requirements](docs/REQUIREMENTS.md) — confirmed product direction.
- [Engineering standards](docs/ENGINEERING.md) — workflow, architecture, diagnostics, quality gates.
- [Audit and roadmap](docs/AUDIT-ROADMAP.md) — baseline, codemap summary, risks and priorities.
- [Game integration evidence](docs/how-gta6-modding-works.md) — distinguish observed, external and unverified behavior.
- README, NOTICE.md, and relevant module/test code.

Work on a scoped branch from the current head; check existing work before changing files. Do not directly push to main, merge, publish releases, force-push or perform destructive changes without owner approval. Coordinate with other coding agents before editing overlapping modules. Keep changes small, strict-typed and testable; update docs/credits and tests as needed. Do not guess native behavior, offsets, entity lifetime or game-version compatibility. Verify capability and fail safely. Never claim an in-game result from a simulated or CI test.

Prioritize reproducible defects, persistence integrity, safe cleanup and diagnostics before new features. Add regression tests, run the existing CI pipeline, and explicitly note untested in-game scenarios. Do not execute untrusted binaries or operate on live online sessions. Report the exact commit, files, checks, limitations and rollback path.
