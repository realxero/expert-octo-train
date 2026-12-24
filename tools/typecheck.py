#!/usr/bin/env python3
"""Type-checks the mod with luau-lsp, across modules.

VISE's require("lfr/core/state") is a path under scripts/lib, which luau-lsp cannot follow. This works on a copy where
those requires use an alias luau-lsp does understand, so a wrong field in another module is an error here and not in game.

    python3 -I tools/typecheck.py <VISE folder> <luau-lsp program> <empty work folder>
"""
import json
import pathlib
import re
import shutil
import subprocess
import sys

vise, lsp, work = (pathlib.Path(a) for a in sys.argv[1:4])
work.mkdir(parents=True)
shutil.copytree("scripts", work / "scripts", ignore=shutil.ignore_patterns(".data"))
for path in (work / "scripts").rglob("*.luau"):
    source = path.read_text(encoding="utf-8")
    if not source.startswith("--!strict"):
        sys.exit(f"{path.relative_to(work)}: the first line must be --!strict")
    path.write_text(re.sub(r'require\("(lfr/[^"]+)"\)', r'require("@\1")', source)
                    # VISE's own libraries are not strict: take them as untyped
                    .replace('require("game_ui")', "(nil :: any)").replace('require("menu_bridge")', "(nil :: any)"),
                    encoding="utf-8")
(work / ".luaurc").write_text(json.dumps({"languageMode": "strict", "aliases": {"lfr": "./scripts/lib/lfr"}}))
types = (vise / "sdk/luau/vise.d.luau").read_text(encoding="utf-8")
# luau-lsp's own require understands the alias; VISE's declaration would turn every module into "any"
types, count = re.subn(r"(?m)^declare function require\(.*$", "", types)
if count != 1:
    sys.exit("vise.d.luau no longer declares require the way this script expects")
(work / "vise.d.luau").write_text(types, encoding="utf-8")
result = subprocess.run([str(lsp), "analyze", "--platform=standard", "--definitions=vise.d.luau",
                         "--base-luaurc=.luaurc", "scripts"], cwd=work, capture_output=True, text=True)
report = "\n".join(l for l in (result.stdout + result.stderr).splitlines() if l.strip() and not l.startswith("[INFO]"))
if report:
    print(report)
sys.exit(1 if result.returncode != 0 else 0)
