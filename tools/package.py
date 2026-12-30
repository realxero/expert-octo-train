#!/usr/bin/env python3
"""Builds build/LeonidaFirstResponder.zip from the files in mods.json, and from what is in build/plugins when it is
there (the Windows build makes them). Run from the repository's top folder."""
import json
import pathlib
import re
import zipfile

mods = json.load(open("mods.json", encoding="utf-8"))
plugins = sorted(p for pattern in ("*.asi", "lfr_voice/*.*") for p in pathlib.Path("build/plugins").glob(pattern))  # not the voice models
# The recorder is useful in the simulation suite. Leave it out of the player archive.
files = [name for name in mods["files"] if name != "scripts/lib/lfr/stop/recorder.luau"]
chase = "scripts/lib/lfr/stop/chase.luau"
if chase not in files:
    raise SystemExit("Missing pursuit settings")
for name in files:
    if not name.endswith(".luau"):
        continue
    source = pathlib.Path(name).read_text(encoding="utf-8")
    if name == chase and re.findall(r"(?m)^\s*Chase\.odds\s*=(?!=)[ \t]*([^\n]*)", source) != ["1"]:
        raise SystemExit("Player builds require Chase.odds = 1")
    if "lfr/stop/recorder" in source or "recorder.toggle" in source or "menu.recorder" in source:
        raise SystemExit(f"Animation recorder enabled in {name}")
target = pathlib.Path("build/LeonidaFirstResponder.zip")
target.parent.mkdir(exist_ok=True)
with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as z:
    for f in [*files, "README.md", "LICENSE", "NOTICE.md"]:
        z.write(f)
    for p in plugins:
        z.write(p, p.relative_to("build").as_posix())
    mods["files"] = files + [p.relative_to("build").as_posix() for p in plugins]
    z.writestr("mods.json", json.dumps(mods, indent=2, ensure_ascii=False) + "\n")
print(target, len(files), "mod files,", len(plugins), "plugins")
