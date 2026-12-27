#!/usr/bin/env python3
"""Builds build/LeonidaFirstResponder.zip from the files in mods.json, and from what is in build/plugins when it is
there (the Windows build makes them). Run from the repository's top folder."""
import json
import pathlib
import zipfile

mods = json.load(open("mods.json", encoding="utf-8"))
plugins = sorted(p for pattern in ("*.asi", "lfr_voice/*.*") for p in pathlib.Path("build/plugins").glob(pattern))  # not the voice models
files = mods["files"]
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
