#!/usr/bin/env python3
"""Stage an offline test ZIP without changing the development sources or ZIP."""
from hashlib import sha256
import json
from pathlib import Path
import re
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile

BUILD = Path("build")
SOURCE = BUILD / "LeonidaFirstResponder.zip"
OUTPUT = BUILD / "LeonidaFirstResponder-Offline.zip"
RECORDER = "scripts/lib/lfr/stop/recorder.luau"
CHASE = "scripts/lib/lfr/stop/chase.luau"
MENU = "scripts/lib/lfr/ui/f4_menu.luau"
LOADER = "scripts/lfr.luau"
META = {"mods.json", "README.md", "LICENSE", "NOTICE.md"}
PLUGINS = {"plugins/lfr_lamps.asi", "plugins/lfr_voice.asi"} | {
    "plugins/lfr_voice/" + name for name in ("lfr_voice.exe", "words.txt", "tokens.txt", "get-voices.cmd", "get-voices.ps1")
}
REMOVE = {
    LOADER: 'Runner.add(require("lfr/stop/recorder"))',
    MENU: '    action(options, "recorder", text("menu.recorder"), t("menu.recorder.help"), "recorder.toggle")',
}


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def offline(name, data):
    if not name.endswith(".luau"):
        return data
    source = data.decode("utf-8")
    lines = source.splitlines(keepends=True)
    if name in REMOVE:
        match = [line for line in lines if line.rstrip("\r\n") == REMOVE[name]]
        require(len(match) == 1, f"review development recorder wiring in {name}")
        lines.remove(match[0])
        source = "".join(lines)
    if name == CHASE:
        require(sum(line.strip() == "Chase.odds = 6" for line in lines) == 1,
                "review the pursuit multiplier before packaging")
        source = "".join(line for line in lines if not line.startswith("-- TEST BUILD ONLY,"))
        source = source.replace("Chase.odds = 6", "Chase.odds = 1")
    require("lfr/stop/recorder" not in source and "recorder.toggle" not in source, f"unexpected recorder wiring in {name}")
    if name != "scripts/lib/lfr/text/en.luau":
        require("menu.recorder" not in source, f"unexpected recorder control in {name}")
    assignments = re.findall(r"\bChase\s*\.\s*odds\s*=(?!=)[^\n\r]*", source)
    require(assignments == (["Chase.odds = 1"] if name == CHASE else []), f"unexpected pursuit multiplier in {name}")
    return source.encode("utf-8")


def build():
    with TemporaryDirectory(dir=BUILD) as scratch:
        path = Path(scratch) / OUTPUT.name
        with ZipFile(SOURCE) as src, ZipFile(path, "w", ZIP_DEFLATED) as out:
            meta = json.loads(src.read("mods.json"))
            manifest = json.loads(Path("mods.json").read_bytes())
            require(meta["files"] == manifest["files"] + sorted(PLUGINS, key=Path), "expected the complete tested plugin set")
            require(set(src.namelist()) == set(meta["files"]) | META and len(src.namelist()) == len(meta["files"]) + len(META)
                    and len(set(meta["files"])) == len(meta["files"]), "manifest and ZIP entries differ")
            require({RECORDER, CHASE, MENU, LOADER} <= set(meta["files"]), "review the development build layout")
            meta["files"].remove(RECORDER)
            for name in sorted(set(meta["files"]) | (META - {"mods.json"})):
                data = src.read(name)
                local = BUILD / name if name in PLUGINS else Path(name)
                require(data == local.read_bytes(), f"stale source package for {name}")
                out.writestr(name, offline(name, data))
            out.writestr("mods.json", json.dumps(meta, indent=2, ensure_ascii=False) + "\n")
        with ZipFile(path) as z:
            require(z.testzip() is None and set(z.namelist()) == set(meta["files"]) | META, "archive verification failed")
        digest = sha256(path.read_bytes()).hexdigest()
        path.replace(OUTPUT)
        OUTPUT.with_suffix(".zip.sha256").write_text(f"{digest}  {OUTPUT.name}\n", encoding="ascii", newline="\n")
        print(f"{OUTPUT} {len(meta['files']) - len(PLUGINS)} mod files, {len(PLUGINS)} plugin files")
        print("Offline ZIP SHA256", digest)


if __name__ == "__main__":
    build()
