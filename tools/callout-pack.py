#!/usr/bin/env python3
"""Build data-only LFR callout packs in an isolated copy of the content inputs."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CALLS = "content/callouts.json"
SCENES = "content/callout-scenes.json"
FIXTURE = "tests/callouts.test.luau"
LEDGER = "sdk/installed.json"
DATA = "scripts/lib/lfr/data/"
MODULES = (DATA + "callouts.luau", DATA + "callout_scenes.luau")
OUTPUTS = (CALLS, SCENES, *MODULES, FIXTURE, LEDGER)
INPUTS = (
    *OUTPUTS, "content/services.json", "content/offenses.json", "content/driver-personalities.json",
    "content/traffic-stop-dialogue.json", "content/evidence.json", "content/pursuits.json",
    "content/radio-lines.json", DATA + "callout_places.luau", DATA + "agencies.luau",
    DATA + "names.luau", "scripts/lib/lfr/text/en.luau", "plugins-source/lfr_voice/words.txt",
)
GENERATORS = ("tools/content.py", "tests/callouts-content.py")
VOICE = "tools/voice-words.py"
# Keep the three single-scenario locations used by dispatcher rotation tests unchanged.
LOCATIONS = {"beach_parking", "gas_station", "residential", "bar", "clothing_store"}
MAX_CALLS = 32  # Content.MAX_CALLS, including definitions without scenes
MAX_BYTES = 65536


def require(ok, message):
    if not ok:
        raise ValueError(message)


def unique(pairs):
    obj = {}
    for key, value in pairs:
        require(key not in obj, f"duplicate JSON key {key!r}")
        obj[key] = value
    return obj


def read(path):
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)


def write(path, data):
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")


def fields(row, names, label):
    require(isinstance(row, dict) and set(row) == set(names.split()), f"{label} expects exactly {names}")


def slug(value):
    require(isinstance(value, str) and re.fullmatch("[a-z][a-z0-9_]{0,23}", value),
            "expected a lowercase ID of 1-24 characters starting with a letter")
    return value


def version(value):
    require(isinstance(value, str) and re.fullmatch(r"(?:0|[1-9][0-9]{0,5})(?:\.(?:0|[1-9][0-9]{0,5})){2}", value),
            "expected a numeric pack version such as 1.0.0")
    return value


def line(row, key, limit=160):
    value = row[key]
    require(isinstance(value, str) and 0 < len(value) <= limit and value.strip()
            and value.isascii() and value.isprintable() and not re.search(r"[:{}]", value),
            f"{key} needs 1-{limit} printable ASCII characters without colons or braces")
    return value


def build_call(prefix, item, offenses):
    fields(item, "id title priority location_type dispatch_line setup subject witness contact citation", "call")
    identity = prefix + slug(item["id"])
    require(item["priority"] in ("low", "medium", "high"), "unknown priority")
    require(isinstance(item["location_type"], str) and item["location_type"] in LOCATIONS, "unsupported location_type")
    dispatch = line(item, "dispatch_line")
    require(dispatch[-1] in ".?!" and re.search("[A-Za-z]", dispatch), "dispatch_line needs a sentence ending")
    call = dict(id=identity, title=line(item, "title", 100), priority=item["priority"],
                location_type=item["location_type"], dispatch_line=dispatch, setup=line(item, "setup", 600),
                people_involved=[], outcomes=[])
    scene = dict(id=identity, subject="subject", titles={}, inquiry={}, statements=[], summary={})
    for slot in ("subject", "witness"):
        person = item[slot]
        fields(person, "title personality_id opening topic question", slot)
        call["people_involved"].append(dict(id=slot, role=slot, personality_id=line(person, "personality_id", 112)))
        scene["titles"][slot] = line(person, "title", 28)
        scene["inquiry"][slot] = dict(opening=line(person, "opening", 112), topic=line(person, "topic", 25),
                                      question=line(person, "question", 60))
        require(person["question"].endswith("?"), "question must end with ?")
    require(scene["titles"]["subject"].strip().lower() != scene["titles"]["witness"].strip().lower(),
            "subject and witness need distinct titles")
    for number, action in enumerate(("contact", "citation"), 1):
        branch = item[action]
        fields(branch, "subject witness summary" + (" offense_id" if action == "citation" else ""), action)
        outcome = f"{identity}.outcome.{number:02d}"
        summary = line(branch, "summary")
        ids = []
        if action == "citation":
            offense = line(branch, "offense_id", 112)
            require(offense in offenses, f"offense does not allow citation: {offense}")
            ids.append(offense)
        update = dict(person_id="subject", disposition=action, offense_ids=ids, note=summary, conviction=False)
        call["outcomes"].append(dict(id=outcome, description=summary, record_updates=[update]))
        scene["summary"][outcome] = summary
        for slot in ("subject", "witness"):
            scene["statements"].append(dict(person_id=slot, outcome_id=outcome, text_en=[line(branch, slot)]))
    return call, scene


def digest(rows):
    encoded = json.dumps(rows, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(encoded).hexdigest()


def namespace(name):
    return f"lfr.callout.community.{slug(name)}."


def ledger(stage, calls, scenes):
    registry = read(stage / LEDGER)
    fields(registry, "sdk_version packs", LEDGER)
    packs = registry["packs"]
    require(type(registry["sdk_version"]) is int and registry["sdk_version"] == 1 and isinstance(packs, dict),
            "unsupported SDK registry")
    for name, record in packs.items():
        prefix = namespace(name)
        fields(record, "version count sha256", name)
        version(record["version"])
        rows = [[r for r in group if r["id"].startswith(prefix)] for group in (calls, scenes)]
        require(type(record["count"]) is int and 0 < record["count"] == len(rows[0]) == len(rows[1])
                and record["sha256"] == digest(rows), f"{name} has missing or edited rows, restore before proceeding")
    return registry


def add(stage, path, packs, calls, scenes):
    require(path.is_file() and path.stat().st_size <= MAX_BYTES, "expected a pack file up to 64 KiB")
    pack = read(path)
    fields(pack, "sdk_version id version calls", "pack")
    require(type(pack["sdk_version"]) is int and pack["sdk_version"] == 1, "unsupported sdk_version, expected 1")
    name = slug(pack["id"])
    prefix = namespace(name)
    require(name not in packs and not any(row["id"].startswith(prefix) for row in calls + scenes),
            f"{name} already installed or namespace in use")
    items = pack["calls"]
    require(isinstance(items, list) and items and len(items) + len(calls) <= MAX_CALLS,
            f"expected at least one call, at most {MAX_CALLS} total including built-ins")
    offenses = {o["id"] for o in read(stage / "content/offenses.json")["offenses"] if "citation" in o["enforcement"]}
    new_calls, new_scenes = [], []
    for item in items:
        call, scene = build_call(prefix, item, offenses)
        require(all(c["id"] != call["id"] for c in new_calls), f"duplicate call {call['id']}")
        require(all(c["location_type"] != call["location_type"] or c["title"].strip().lower() != call["title"].strip().lower()
                    for c in calls + new_calls), "duplicate title at the same location type")
        new_calls.append(call)
        new_scenes.append(scene)
    packs[name] = dict(version=version(pack["version"]), count=len(items), sha256=digest([new_calls, new_scenes]))
    calls.extend(new_calls)
    scenes.extend(new_scenes)
    return name


def counts(calls):
    return len(calls), sum(len(c["outcomes"]) for c in calls)


def update_counts(path, before, after):
    # The fixture generator preserves these explicit assertions outside its generated block.
    source = path.read_text(encoding="utf-8")
    for pattern in ('T.test("callouts: all {} actual scenarios and {} explicit outcomes",function()',
                    '    T.equal(#DATA.callouts,{0})', '    T.equal(n,{1}); T.equal(rngCalls,0,'):
        anchor = pattern.format(*before)
        require(source.count(anchor) == 1, "fixture assertions changed, update SDK support first")
        source = source.replace(anchor, pattern.format(*after))
    path.write_text(source, encoding="utf-8", newline="\n")


def generate(root, stage):
    for tool in (*GENERATORS, VOICE):
        command = [sys.executable, "-I", str(root / tool)]
        result = subprocess.run(command + (["--check"] if tool == VOICE else []), cwd=stage,
                                capture_output=True, text=True)
        if result.returncode:
            raise ValueError(f"{tool} failed: {(result.stderr or result.stdout).strip()}")


def replace(path, data):
    temporary = tempfile.NamedTemporaryFile(dir=path.parent, delete=False)
    try:
        with temporary:
            temporary.write(data)
        os.chmod(temporary.name, stat.S_IMODE(path.stat().st_mode))
        os.replace(temporary.name, path)
    finally:
        Path(temporary.name).unlink(missing_ok=True)


def publish(root, originals, changes):
    committed = []
    try:
        for name, raw in originals.items():
            require((root / name).read_bytes() == raw, f"{name} changed during validation")
        for name, data in changes.items():
            path = root / name
            require(path.read_bytes() == originals[name], f"{name} changed during installation")
            replace(path, data)
            committed.append(name)
    except BaseException as exc:
        failed = []
        for name in reversed(committed):
            try:
                replace(root / name, originals[name])
            except OSError:
                failed.append(name)
        if failed:
            raise OSError(f"rollback incomplete, restore these files from backup: {', '.join(failed)}") from exc
        raise


def run(root, action, target=None, dry_run=False):
    with tempfile.TemporaryDirectory(prefix="lfr-pack-") as folder:
        stage = Path(folder)
        originals = {}
        for name in INPUTS:
            source = root / name
            require(source.resolve() == source and source.is_file(), f"missing or linked input {name}")
            originals[name] = source.read_bytes()
            (stage / name).parent.mkdir(parents=True, exist_ok=True)
            (stage / name).write_bytes(originals[name])
        (stage / "scripts/lib/lfr/records").mkdir()
        catalog, dialogue = read(stage / CALLS), read(stage / SCENES)
        require(catalog["schema_version"] == dialogue["schema_version"] == "1.0.0"
                and dialogue["language"] == "en", "incompatible content schema")
        calls, scenes = catalog["callouts"], dialogue["scenes"]
        registry = ledger(stage, calls, scenes)
        packs = registry["packs"]
        if action == "list":
            for name, row in sorted(packs.items()):
                print(f"{name} {row['version']} ({row['count']} calls)")
            if not packs:
                print("No community packs installed.")
            return

        before = counts(calls)
        if action == "remove":
            name = slug(target)
            require(name in packs, f"{name} is not installed")
            prefix = namespace(name)
            for group in (calls, scenes):
                group[:] = [row for row in group if not row["id"].startswith(prefix)]
            del packs[name]
        else:
            name = add(stage, Path(target), packs, calls, scenes)

        # Refuse to overwrite local changes to generated regions.
        generate(root, stage)
        for file in (*MODULES, FIXTURE):
            require((stage / file).read_text(encoding="utf-8") == (root / file).read_text(encoding="utf-8"),
                    f"{file} stale, reconcile generated files first")
        update_counts(stage / FIXTURE, before, counts(calls))
        write(stage / CALLS, catalog)
        write(stage / SCENES, dialogue)
        write(stage / LEDGER, registry)
        generate(root, stage)
        changes = {}
        for file in OUTPUTS:
            data = (stage / file).read_bytes()
            if b"\r\n" in originals[file]:
                data = data.replace(b"\n", b"\r\n")
            if data != originals[file]:
                changes[file] = data
        report = "validated"
        if action != "validate" and not dry_run:
            publish(root, originals, changes)
            report = "removed" if action == "remove" else "installed"
        print(f"{name} {report} ({len(calls)} total calls, {len(scenes)} playable scenes)")
        for file in changes:
            print(f"  {file}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    for action in ("validate", "install", "remove"):
        command = commands.add_parser(action)
        command.add_argument("target", metavar="ID" if action == "remove" else "PACK.json")
        if action != "validate":
            command.add_argument("--dry-run", action="store_true")
    commands.add_parser("list")
    try:
        run(ROOT, **vars(parser.parse_args()))
    except (OSError, ValueError, KeyError, TypeError, RecursionError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
