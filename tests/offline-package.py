#!/usr/bin/env python3
"""Exercise both packages in a disposable checkout with inert plugin stand-ins."""
from hashlib import sha256
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
CHASE = "scripts/lib/lfr/stop/chase.luau"
ENTRY = "scripts/lfr.luau"
MENU = "scripts/lib/lfr/ui/f4_menu.luau"
STAGE = "scripts/lib/lfr/test/stage.luau"


def run(tool, expect=True):
    p = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / tool)], cwd=work, capture_output=True, text=True)
    if (p.returncode == 0) != expect:
        raise AssertionError(f"{tool}: {p.stdout} {p.stderr}")


with TemporaryDirectory() as tmp:
    work = Path(tmp)
    build = work / "build"
    files = json.loads((ROOT / "mods.json").read_bytes())["files"]
    for name in files + ["mods.json", "README.md", "LICENSE", "NOTICE.md"]:
        (work / name).parent.mkdir(exist_ok=True, parents=True)
        shutil.copyfile(ROOT / name, work / name)
    plugins = ["lfr_lamps.asi", "lfr_voice.asi", "lfr_voice/lfr_voice.exe", "lfr_voice/words.txt",
               "lfr_voice/tokens.txt", "lfr_voice/get-voices.cmd", "lfr_voice/get-voices.ps1"]
    for name in plugins:
        path = build / "plugins" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"test fixture " + name.encode("ascii"))
    run("package.py")
    source = build / "LeonidaFirstResponder.zip"
    before = source.read_bytes()
    run("offline-package.py")
    assert source.read_bytes() == before
    target = build / "LeonidaFirstResponder-Offline.zip"
    valid = target.read_bytes()
    assert target.with_suffix(".zip.sha256").read_text().split()[0] == sha256(valid).hexdigest()
    with ZipFile(source) as original, ZipFile(target) as z:
        assert z.testzip() is None
        assert set(original.namelist()) == set(z.namelist())
        assert b"shown = false," in z.read(STAGE) and b"shown = true," in original.read(STAGE)
        assert b"Chase.odds = 1\n" in z.read(CHASE).replace(b"\r\n", b"\n")
        assert b"Chase.odds = 6" in original.read(CHASE)
        assert b"recorder" not in z.read(ENTRY) and b"recorder" not in z.read(MENU)
        for name in z.namelist():
            if name not in ("mods.json", STAGE, CHASE):
                assert z.read(name) == original.read(name), name
    for name, extra in ((STAGE, b"\nStage.shown = true\n"), (CHASE, b"\nChase.odds = 3\n"), (ENTRY, b'\nrequire("lfr/stop/recorder")\n'),
                        (MENU, b'\nlocal x = "recorder.toggle"\n')):
        path = work / name
        initial = path.read_bytes()
        path.write_bytes(initial + extra)
        run("package.py")
        run("offline-package.py", expect=False)
        assert target.read_bytes() == valid
        path.write_bytes(initial)
    run("package.py")
    (build / "plugins/lfr_voice/words.txt").write_bytes(b"changed")
    run("offline-package.py", expect=False)
    (build / "plugins/extra.asi").write_bytes(b"unexpected")
    run("package.py")
    run("offline-package.py", expect=False)
    (build / "plugins/lfr_voice.asi").unlink()
    (build / "plugins/extra.asi").unlink()
    run("package.py")
    run("offline-package.py", expect=False)
    assert target.read_bytes() == valid
    print("Offline package: both manifests, unchanged assets, digest and seven rejection cases passed.")
