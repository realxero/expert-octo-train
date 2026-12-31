#!/usr/bin/env python3
"""Validate department presets and generate a data-only LFR fleet catalog in a source checkout."""
import argparse
import importlib.util
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
# Share the callout SDK's ID rules, strict JSON reader and staged write/rollback code.
SPEC = importlib.util.spec_from_file_location("callout_pack", ROOT / "tools/callout-pack.py")
sdk = importlib.util.module_from_spec(SPEC)
sys.dont_write_bytecode = True
SPEC.loader.exec_module(sdk)
require = sdk.require

DATA = "scripts/lib/lfr/data/"
REGISTRY, MODULE = "sdk/fleets.json", DATA + "fleet_packs.luau"
AGENCIES, CARS = DATA + "agencies.luau", DATA + "cars.luau"
OUTPUTS = (MODULE, REGISTRY)
MAX_BYTES = 16 * 1024
MAX_PACKS = 8
NUMBERS = ("12", "14", "21", "24", "31", "36", "42", "51", "72", "81")
BEATS = ("every", "shops", "homes", "coast", "road")


def catalog(data, kind):
    # Only read the typed catalog. Station and civilian model IDs do not identify presets.
    block = re.search(r"(?ms)^local list: \{ Types\." + kind + r" \} = \{\n(.*?)^\}", data)
    require(block, f"missing {kind} list, review the SDK's catalog reader")
    rows = [s.strip() for s in block[1].splitlines() if s.strip() and not s.strip().startswith("--")]
    ids = set()
    for row in rows:
        match = re.match(r'\{ id = "([a-z][a-z0-9_]*)", name = "', row)
        require(match and match[1] not in ids, f"bad or duplicate {kind} catalog entry")
        ids.add(match[1])
    require(ids, f"empty {kind} catalog")
    return ids


def schema(data):
    require(type(data["sdk_version"]) is int and data["sdk_version"] == 1, "expected sdk_version 1")


def validate(packs, agencies, cars):
    require(isinstance(packs, list) and len(packs) <= MAX_PACKS, f"expected up to {MAX_PACKS} fleet packs")
    used, owners = set(), {}
    for pack in packs:
        sdk.fields(pack, "sdk_version id name version agencies", "fleet pack")
        schema(pack)
        pid = sdk.slug(pack["id"])
        require(pid not in used, f"{pid} already installed")
        used.add(pid)
        sdk.version(pack["version"])
        name = pack["name"]
        require(isinstance(name, str) and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9 .&'_-]{0,27}", name)
                and name == name.strip(), "expected a short fleet name of 1-28 characters")
        rows = pack["agencies"]
        require(isinstance(rows, list) and 1 <= len(rows) <= 8, f"{pid} needs 1-8 agencies")
        for row in rows:
            sdk.fields(row, "id cars number beat", "agency")
            agency = sdk.slug(row["id"])
            require(agency in agencies, f"unknown agency {agency}")
            require(agency not in owners, f"agency {agency} already assigned by {owners.get(agency)}")
            owners[agency] = pid
            require(row["number"] in NUMBERS, f"{agency} needs a supported radio number")
            require(row["beat"] in BEATS, f"{agency} needs a supported beat")
            fleet = row["cars"]
            require(isinstance(fleet, list) and 1 <= len(fleet) <= 8, f"{agency} needs 1-8 cars")
            for car in fleet:
                require(sdk.slug(car) in cars, f"unknown car for {agency}")
            require(len(set(fleet)) == len(fleet), f"duplicate car for {agency}")


def module(packs):
    # All strings are limited to printable ASCII subsets before generation.
    text = [
        "--!strict",
        "-- Generated from sdk/fleets.json by tools/fleet-pack.py.",
        "export type Agency = { id: string, cars: { string }, number: string, beat: string }",
        "export type Pack = { id: string, name: string, version: string, agencies: { Agency } }",
        "",
        "local packs: { Pack } = {",
    ]
    for pack in packs:
        text.append('    { id = "%s", name = "%s", version = "%s", agencies = {' %
                    (pack["id"], pack["name"], pack["version"]))
        for row in pack["agencies"]:
            models = ", ".join(json.dumps(c) for c in row["cars"])
            text.append('        { id = "%s", cars = { %s }, number = "%s", beat = "%s" },' %
                        (row["id"], models, row["number"], row["beat"]))
        text.append("    } },")
    return "\n".join(text + ["}", "", "return packs", ""])


def render(packs):
    packs = sorted(packs, key=lambda p: p["id"])
    data = {"sdk_version": 1, "packs": packs}
    return {MODULE: module(packs), REGISTRY: json.dumps(data, indent=2) + "\n"}


def run(root, action, target=None, dry_run=False):
    originals = {}
    for name in (*OUTPUTS, AGENCIES, CARS):
        path = root / name
        require(path.resolve() == path and path.is_file(), f"missing or linked input {name}")
        originals[name] = path.read_bytes()
    sources = {k: v.decode("utf-8").replace("\r\n", "\n") for k, v in originals.items()}
    agencies = catalog(sources[AGENCIES], "Agency")
    cars = catalog(sources[CARS], "Car")
    registry = json.loads(sources[REGISTRY], object_pairs_hook=sdk.unique)
    sdk.fields(registry, "sdk_version packs", REGISTRY)
    schema(registry)
    packs = registry["packs"]
    validate(packs, agencies, cars)
    for name, data in render(packs).items():
        require(sources[name] == data, f"{name} has local edits or is stale, restore the matching pair first")

    if action == "check":
        print(f"Fleets checked {len(packs)} packs, {len(agencies)} agencies and {len(cars)} vehicle presets")
        return
    if action == "list":
        for pack in packs:
            ids = ", ".join(row["id"] for row in pack["agencies"])
            print(f"{pack['id']} {pack['version']} {pack['name']} ({ids})")
        if not packs:
            print("No community fleets installed.")
        return
    if action == "remove":
        pid = sdk.slug(target)
        require(any(p["id"] == pid for p in packs), f"{pid} is not installed")
        packs = [p for p in packs if p["id"] != pid]
    else:
        require(action in ("validate", "install"), "unknown action")
        path = Path(target)
        require(path.is_file() and path.stat().st_size <= MAX_BYTES, "expected a fleet pack up to 16 KiB")
        pack = sdk.read(path)
        packs.append(pack)
        validate(packs, agencies, cars)
        pid = pack["id"]

    changes = {}
    for name, data in render(packs).items():
        if b"\r\n" in originals[name]:
            data = data.replace("\n", "\r\n")
        changes[name] = data.encode("utf-8")
    result = "validated"
    if action != "validate" and not dry_run:
        sdk.publish(root, originals, changes)
        result = "removed" if action == "remove" else "installed"
    print(f"{pid} {result} ({len(packs)} fleet packs after change)")
    for name in changes:
        print(f"  {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    for action in ("validate", "install", "remove"):
        command = commands.add_parser(action)
        command.add_argument("target", metavar="ID" if action == "remove" else "PACK.json")
        if action != "validate":
            command.add_argument("--dry-run", action="store_true")
    commands.add_parser("list")
    commands.add_parser("check")
    try:
        run(ROOT, **vars(parser.parse_args()))
    except (OSError, ValueError, KeyError, TypeError, RecursionError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
