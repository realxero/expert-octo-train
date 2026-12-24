#!/usr/bin/env python3
"""Builds build/LeonidaFirstResponder.zip from the files in mods.json, and from the plugins in build/plugins when they are
there (the Windows build makes them). Run from the repository's top folder."""
import json
import pathlib
import zipfile

mods = json.load(open("mods.json", encoding="utf-8"))
plugins = sorted(pathlib.Path("build/plugins").glob("*.asi"))
files = mods["files"]
target = pathlib.Path("build/LeonidaFirstResponder.zip")
target.parent.mkdir(exist_ok=True)
with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as z:
    for f in [*files, "README.md", "LICENSE", "NOTICE.md"]:
        z.write(f)
    for p in plugins:
        z.write(p, f"plugins/{p.name}")
    mods["files"] = files + [f"plugins/{p.name}" for p in plugins]
    z.writestr("mods.json", json.dumps(mods, indent=2, ensure_ascii=False) + "\n")
print(target, len(files), "mod files,", len(plugins), "plugins")
