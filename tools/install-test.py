"""Offline LFR update. Only the CI-stamped copy beside its matching ZIP can install."""
import argparse
import csv
from hashlib import sha256
import io
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile
from zipfile import BadZipFile, ZipFile

COMMIT = ""
DIGEST = ""
ARCHIVE = "LeonidaFirstResponder.zip"
SAVE = "scripts/.data/lfr.json"
LOADER = "scripts/lfr.luau"
DOCS = {"NOTICE.md", "README.md", "LICENSE", "mods.json"}
PLUGINS = {"plugins/lfr_lamps.asi", "plugins/lfr_voice.asi"} | {
    "plugins/lfr_voice/" + f for f in ("lfr_voice.exe", "get-voices.ps1", "get-voices.cmd", "tokens.txt", "words.txt")
}
LIMIT = 32 * 1024 * 1024


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def digest(data):
    return None if data is None else sha256(data).hexdigest()


def owned(name):
    return (name == LOADER or name in PLUGINS or name in DOCS or
            re.fullmatch(r"scripts/lib/lfr/(?:[a-z0-9_]+/)*[a-z0-9_]+\.luau", name) or
            re.fullmatch(r"mods/stream/addon/lfr_own_[a-z0-9_]+\.zcd", name) or
            re.fullmatch(r"scripts/lfr/(?:icons/(?:car|sheriff|police|coroner|ems|fire|helicopter|k9|roadblock|spike_strip|tow|transport|unit_[1-6])\.png|(?:sirens|voices)/README\.md)", name))


def payload(path):
    require(re.fullmatch("[0-9a-f]{40}", COMMIT) and re.fullmatch("[0-9a-f]{64}", DIGEST),
            "Use the tested Install-LFR.py shipped with this build.")
    require(path.stat().st_size < LIMIT, "Archive exceeds size limit.")
    data = path.read_bytes()
    require(digest(data) == DIGEST, "Wrong or damaged ZIP. Keep the matching files together.")
    with ZipFile(io.BytesIO(data)) as z:
        names = z.namelist()
        require(len(names) < 600 and sum(i.file_size for i in z.infolist()) < LIMIT, "Unexpected archive size.")
        require(len(names) == len({n.casefold() for n in names}) and all(owned(n) for n in names),
                "Unexpected or duplicate archive entry.")
        required = DOCS | PLUGINS | {LOADER, "scripts/lib/lfr/test/stage.luau", "scripts/lib/lfr/core/state.luau"}
        require(required <= set(names), "Incomplete build.")
        meta = json.loads(z.read("mods.json"))
        require(meta.get("id") == "leonida-first-responder" and meta.get("target_build") == "1.0.2.1"
                and sorted(meta["files"]) == sorted(set(names) - DOCS), "Wrong LFR package.")
        require(b"shown = true" in z.read("scripts/lib/lfr/test/stage.luau"), "Expected the Test build.")
        # Never overwrite another mod's root-level manifest or credits.
        return {("scripts/lfr/docs/" + n if n in DOCS else n): z.read(n) for n in names}


def closed():
    require(sys.platform == "win32", "This test build targets Windows.")
    program = Path(os.environ["SystemRoot"]) / "System32" / "tasklist.exe"
    lines = subprocess.check_output([str(program), "/fo", "csv", "/nh"], timeout=20)
    names = [row[0].lower() for row in csv.reader(io.StringIO(lines.decode("mbcs", "replace"))) if len(row) >= 5]
    require(names and "tasklist.exe" in names, "Could not verify that GTA VI is closed.")
    for name in names:
        if name.startswith(("game_scarlett", "gta6", "gtavi", "gta_vi", "playgtavi", "lfr_voice")):
            raise ValueError("Close GTA VI and wait for the LFR voice helper to exit before updating.")


def safe(path):
    # Do not follow symlinks, junctions, cloud reparse points or redirected directories.
    for p in [*reversed(path.parents), path]:
        try:
            info = p.lstat()
        except FileNotFoundError:
            break
        require(not stat.S_ISLNK(info.st_mode) and not getattr(info, "st_file_attributes", 0) & 0x400,
                "Refusing a redirected path. Use a regular, local VISE folder.")


def read(path):
    safe(path)
    if not path.exists():
        return None
    require(path.is_file() and path.stat().st_size <= LIMIT, "Unexpected destination file.")
    return path.read_bytes()


def target(root):
    require(root.is_absolute() and ".." not in root.parts and not str(root).startswith("\\\\"),
            "Select an absolute local VISE folder.")
    require(read(root / "vise.ini") is not None, "No vise.ini found. Select the folder that contains it with --root.")
    old = read(root / LOADER)
    require(old and b"lfr/core/" in old, "This updater requires an existing LFR install.")
    require(read(root / "scripts/leonida_responder.luau") is None, "Conflicting legacy entry point found.")


def replace(path, data):
    safe(path)
    if data is None:
        path.unlink()
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix="lfr-", suffix=".tmp", delete=False) as f:
        tmp = Path(f.name)
        try:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        except OSError:
            f.close()
            tmp.unlink()
            raise
    try:
        tmp.replace(path)
    finally:
        if tmp.exists():
            tmp.unlink()


def snapshot(root, files):
    return {name: read(root / name) for name in sorted(set(files) | {SAVE})}


def backup(root, before):
    parent = root.parent / "LFR-backups"
    safe(parent)
    parent.mkdir(exist_ok=True)
    folder = Path(tempfile.mkdtemp(prefix=COMMIT[:12] + "-", dir=parent))
    for name, data in before.items():
        if data is not None:
            replace(folder / name, data)
    index = {"commit": COMMIT, "archive": DIGEST, "folder": digest(os.fsencode(os.path.normcase(str(root)))),
             "originals": {k: digest(v) for k, v in before.items()}}
    replace(folder / "backup.json", json.dumps(index, indent=2).encode())
    require(verified(root, folder, before) == before, "Could not verify backup.")
    return folder


def verified(root, folder, files):
    require(folder.parent == root.parent / "LFR-backups" and folder.name.startswith(COMMIT[:12] + "-"),
            "Select the backup for this specific build and VISE folder.")
    index = json.loads(read(folder / "backup.json") or b"{}")
    require(index.get("commit") == COMMIT and index.get("archive") == DIGEST
            and index.get("folder") == digest(os.fsencode(os.path.normcase(str(root)))), "Backup does not match.")
    original = snapshot(folder, files)
    require(index.get("originals") == {k: digest(v) for k, v in original.items()}
            and original[LOADER] and b"lfr/core/" in original[LOADER], "Backup verification failed.")
    return original


def update(root, files, install=False, restore=None, restore_save=False):
    closed()
    target(root)
    before = snapshot(root, files)
    after = dict(files)
    require(not restore_save or restore, "Select a backup with --restore before using --restore-save.")
    if restore is not None:
        after = verified(root, restore, files)
        require(all(before[k] == files[k] or before[k] == after[k] for k in files),
                "Another build or manual changes are present. No files changed.")
        if not restore_save:
            del after[SAVE]
    changes = sorted((k for k in after if before[k] != after[k]), key=lambda k: (k == LOADER, k))
    print("LFR", COMMIT, "-", len(changes), "files would change.")
    if not changes or not (install or restore is not None):
        print("No changes made.")
        return None
    folder = backup(root, before)
    print("Verified local backup:", folder)
    closed()
    require(snapshot(root, files) == before, "Install changed during backup. No files updated.")
    done = []
    try:
        for k in changes:
            require(read(root / k) == before[k], "A destination changed while updating.")
            replace(root / k, after[k])
            done.append(k)
        require(snapshot(root, files) == {**before, **after}, "Final comparison failed.")
    except BaseException as error:
        failed = []
        for k in reversed(done):
            try:
                require(read(root / k) == after[k], "File changed externally.")
                replace(root / k, before[k])
                require(read(root / k) == before[k], "Rollback verification failed.")
            except (ValueError, OSError):
                failed.append(k)
        if failed:
            raise ValueError("Recovery incomplete. Keep the game closed. Use the printed backup for " + ", ".join(failed)) from error
        raise ValueError("Update interrupted. Restored all changed files. " + str(error)) from error
    print("Restored and verified." if restore is not None else "Installed and verified. Use offline play only.")
    return folder


def main():
    p = argparse.ArgumentParser(description="Back up and update an existing LFR test install. Default is a read-only check.")
    mode = p.add_mutually_exclusive_group()
    mode.add_argument("--install", action="store_true")
    mode.add_argument("--restore", type=Path, metavar="BACKUP_FOLDER")
    p.add_argument("--restore-save", action="store_true", help="also revert the LFR save after backing up current progress")
    p.add_argument("--root", type=Path, help="folder with vise.ini, defaults to the Larp More Better bin folder")
    args = p.parse_args()
    root = args.root or Path(os.environ["LOCALAPPDATA"]) / "larp-more-better" / "bin"
    update(root, payload(Path(__file__).with_name(ARCHIVE)), args.install, args.restore, args.restore_save)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, RuntimeError, KeyError, BadZipFile, subprocess.SubprocessError) as exc:
        sys.exit("Stopped: " + str(exc))
