#!/usr/bin/env python3
"""Builds build/LeonidaFirstResponder.zip from the files in mods.json. Run from the repository's top folder."""
import json
import pathlib
import zipfile

files = json.load(open("mods.json", encoding="utf-8"))["files"]
target = pathlib.Path("build/LeonidaFirstResponder.zip")
target.parent.mkdir(exist_ok=True)
with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as z:
    for f in [*files, "mods.json", "README.md", "LICENSE", "NOTICE.md"]:
        z.write(f)
print(target, len(files), "mod files")
