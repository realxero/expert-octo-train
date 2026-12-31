#!/usr/bin/env python3
"""Validate the armed call catalog and generate the strict Luau data module."""
import argparse
import json
import math
import re
from pathlib import Path

SOURCE = Path("content/armed-calls.json")
TARGET = Path("scripts/lib/lfr/armed/data.luau")
MODES = {
    "lfr.armed.shots_fired": {"fireworks", "dispute", "gunfire"},
    "lfr.armed.store_robbery": {"inside", "foot", "car"},
    "lfr.armed.knife": {"knife"},
    "lfr.armed.hostage": {"hostage"},
}
STORES = {"shopping_center", "gas_station", "clothing_store"}
PLACES = STORES | {"arterial", "drive_through", "beach_parking", "residential", "bar"}
CHOICES = {"order_drop_weapon", "order_hands_up", "talk", "calm", "offer_deal", "ask_witness",
           "wait_for_backup", "order_assault"}
BEHAVIORS = {"give_up", "run", "hide", "threaten", "attack"}
LIMITS = {"case_s", "sign_min_s", "sign_max_s", "decision_s", "aim_s", "burst_s", "pause_s",
          "max_bursts", "max_fire_s", "run_s", "hide_s", "comply_s", "down_s", "report_s", "wait_s", "patience_s"}
HEADER = """--!strict
-- Made from content/armed-calls.json by tests/armed-content.py. Change the JSON, not this file.
type Lines = { [string]: { string } }
export type Person = { role: string, weapon: string, temper: string }
export type Version = { id: string, mode: string, people: { Person }, patience_s: number? }
export type Definition = { places: { string }, versions: { Version }, lines: Lines }
export type Temper = {
    give_up: number, run: number, hide: number, threaten: number, attack: number, relapse: number, lines: Lines,
}
export type Data = {
    schema_version: number, limits: { [string]: number }, calls: { [string]: Definition },
    tempers: { [string]: Temper }, officer: Lines, civilians: Lines, signs: Lines,
    witness_facts: Lines, directions: { string },
}
local data: Data = """


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, f"duplicate key {key!r}")
        result[key] = value
    return result


def fields(row, expected, path):
    require(isinstance(row, dict), f"{path} must be an object")
    changed = set(row) ^ expected
    require(not changed, f"{path} missing or unexpected fields {sorted(changed)}")


def number(value):
    return type(value) in (int, float) and math.isfinite(value)


def slug(value):
    return isinstance(value, str) and re.fullmatch(r"[a-z][a-z0-9_]{0,47}", value)


def lines(row, names, minimum, path):
    fields(row, names, path)
    for name, group in row.items():
        key = f"{path}.{name}"
        require(isinstance(group, list) and len(group) >= minimum, f"{key} needs {minimum} lines")
        seen = set()
        for text in group:
            require(isinstance(text, str) and re.fullmatch(r"[ -~]{1,159}[.!?]", text)
                    and text == text.strip() and ":" not in text and re.search("[a-zA-Z]", text),
                    f"{key} invalid line {text!r}")
            words = " ".join(text.lower().split()).rstrip("!?.")
            require(words not in seen, f"{key} repeats {text!r}")
            seen.add(words)
            if name in {"count", "direction"}:
                token = "{" + name + "}"
                require(text.count(token) == 1, f"{key} needs one {token}")
                text = text.replace(token, "")
            require("{" not in text and "}" not in text, f"{key} unknown placeholder in {text!r}")


def scene(call, version, tempers, limits):
    is_hostage = call == "lfr.armed.hostage"
    fields(version, {"id", "mode", "people"} | ({"patience_s"} if is_hostage else set()), call)
    require(slug(version["id"]), f"{call} invalid version id")
    path = f"{call}.{version['id']}"
    mode, people = version["mode"], version["people"]
    require(isinstance(mode, str) and mode in MODES[call], f"{path} invalid mode")
    require(isinstance(people, list) and 1 <= len(people) <= 7, f"{path} invalid cast size")
    for i, p in enumerate(people, 1):
        fields(p, {"role", "weapon", "temper"}, f"{path} person {i}")
        require(p["role"] in ("suspect", "victim", "witness", "clerk", "hostage"), f"{path} invalid role")
        require(p["weapon"] in ("none", "knife", "handgun", "long_gun"), f"{path} invalid weapon")
        require(p["role"] == "suspect" or p["weapon"] == "none", f"{path} armed civilian")
        require(slug(p["temper"]) and p["temper"] in tempers, f"{path} unknown temper")
    roles = [p["role"] for p in people]
    suspects = roles.count("suspect")
    require(suspects <= 4 and len(people) - suspects <= 3, f"{path} exceeds scene limits")
    # The case can keep just the first one or two people when the host has less space.
    if mode == "fireworks":
        require(set(roles) == {"witness"}, f"{path} harmless explanation requires only witnesses")
    else:
        require(roles[0] == "suspect", f"{path} missing lead suspect")
    if call == "lfr.armed.shots_fired":
        require(len(people) <= 4 and set(roles) <= {"suspect", "victim", "witness"}, f"{path} invalid cast")
        if mode == "gunfire":
            require(people[0]["weapon"] in ("handgun", "long_gun"), f"{path} missing firearm")
    elif call == "lfr.armed.store_robbery":
        require(1 <= suspects <= 3 and roles == ["suspect", "clerk"] + ["suspect"] * (suspects - 1),
                f"{path} needs one to three suspects with the clerk in slot two")
    elif call == "lfr.armed.knife":
        require(people[0]["weapon"] == "knife" and len(people) <= 3 and set(roles[1:]) <= {"victim", "witness"},
                f"{path} needs one knife and up to two bystanders")
    else:
        require(roles == ["suspect", "hostage"] and people[0]["weapon"] != "none", f"{path} invalid hostage pair")
        seconds = version["patience_s"]
        require(number(seconds) and limits["sign_max_s"] < seconds < limits["case_s"], f"{path} invalid patience")


def validate(d):
    fields(d, {"schema_version", "limits", "calls", "tempers", "officer", "civilians", "signs", "witness_facts",
               "directions"}, "catalog")
    require(type(d["schema_version"]) is int and d["schema_version"] == 1, "expected schema version 1")
    limits = d["limits"]
    fields(limits, LIMITS, "limits")
    for name, value in limits.items():
        require(number(value) and 0 < value <= 3600, f"invalid limit {name}")
        if name.endswith("_s") and name != "case_s":
            require(value < limits["case_s"], f"{name} must fit within case_s")
    require(type(limits["max_bursts"]) is int, "max_bursts must be an integer")
    require(limits["burst_s"] <= limits["max_fire_s"], "a burst exceeds the shooting limit")
    require(2 <= limits["sign_min_s"] <= limits["sign_max_s"] <= 5, "signs must allow two to five seconds")
    tempers = d["tempers"]
    require(isinstance(tempers, dict) and len(tempers) >= 3, "expected at least three tempers")
    for name, t in tempers.items():
        require(slug(name), f"invalid temper id {name}")
        fields(t, BEHAVIORS | {"relapse", "lines"}, name)
        for k in BEHAVIORS | {"relapse"}:
            require(number(t[k]) and 0 <= t[k] <= 1, f"{name} invalid probability {k}")
        require(math.isclose(sum(t[k] for k in BEHAVIORS), 1.0, abs_tol=1e-6), f"{name} weights must sum to one")
        require(t["relapse"] <= 0.35, f"{name} invalid relapse probability")
        lines(t["lines"], {"threatening", "refusing", "wavering", "giving_up", "running"}, 5, name)
    fields(d["calls"], set(MODES), "calls")
    for call, item in d["calls"].items():
        fields(item, {"places", "versions", "lines"}, call)
        lines(item["lines"], {"dispatch", "update", "arrival", "ending"}, 4, call)
        places = item["places"]
        allowed = STORES if call == "lfr.armed.store_robbery" else PLACES
        require(isinstance(places, list) and places and all(isinstance(p, str) and p in allowed for p in places)
                and len(set(places)) == len(places), f"{call} invalid or duplicate place")
        versions = item["versions"]
        require(isinstance(versions, list) and len(versions) >= 3, f"{call} needs three versions")
        for v in versions:
            scene(call, v, tempers, limits)
        require(len({v["id"] for v in versions}) == len(versions), f"{call} duplicate version id")
        require({v["mode"] for v in versions} == MODES[call], f"{call} missing mode")
        variants = {json.dumps([v["mode"], v["people"], v.get("patience_s")], sort_keys=True) for v in versions}
        require(len(variants) == len(versions), f"{call} identical versions")
    lines(d["officer"], CHOICES, 4, "officer")
    lines(d["civilians"], {"witness", "clerk", "hostage"}, 3, "civilians")
    lines(d["signs"], BEHAVIORS | {"relapse"}, 2, "signs")
    lines(d["witness_facts"], {"count", "armed", "unarmed", "direction", "harmless"}, 3, "witness_facts")
    ways = d["directions"]
    require(isinstance(ways, list) and ways and all(isinstance(s, str) and re.fullmatch(r"[a-z][a-z -]{0,39}", s)
            for s in ways) and len(ways) == len(set(ways)), "invalid directions")


def lua(value, indent=""):
    if isinstance(value, list):
        rows = [lua(v, indent + "    ") for v in value]
    elif isinstance(value, dict):
        rows = [f"[{json.dumps(k)}] = " + lua(v, indent + "    ") for k, v in value.items()]
    else:
        return json.dumps(value, allow_nan=False)
    inline = "{ " + ", ".join(rows) + " }"
    if "\n" not in inline and len(indent) + len(inline) <= 110:
        return inline
    return "{\n" + "".join(indent + "    " + row + ",\n" for row in rows) + indent + "}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    try:
        d = json.loads(SOURCE.read_text(encoding="utf-8"), object_pairs_hook=unique)
        validate(d)
        body = HEADER + lua(d) + "\nreturn data\n"
        require(len(body.encode()) <= 200_000, "generated content exceeds the repository limit")
        if args.check:
            require(TARGET.is_file() and TARGET.read_text(encoding="utf-8") == body,
                    "stale armed calls content, run tests/armed-content.py")
        else:
            TARGET.parent.mkdir(exist_ok=True, parents=True)
            TARGET.write_text(body, encoding="utf-8", newline="\n")
    except (OSError, ValueError, TypeError, OverflowError, RecursionError) as error:
        parser.error(str(error))
    versions = sum(len(item["versions"]) for item in d["calls"].values())
    print(f"armed calls: {len(d['calls'])} stable calls, {versions} versions, {len(d['tempers'])} tempers")


if __name__ == "__main__":
    main()
