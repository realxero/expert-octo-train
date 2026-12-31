#!/usr/bin/env python3
"""Validate and generate service content from the repository root."""
import json
import re
import sys
from pathlib import Path

SERVICES = {"police", "supervisor", "k9", "helicopter", "tow", "ems",
            "fire", "coroner", "roadblock", "spike_strip"}
GROUPS = {"request", "en_route", "arrived", "finished", "delayed", "cancelled", "unavailable", "crew"}
HEADER = """--!strict
-- Made from content/services.json by tests/services-content.py. Change the JSON, not this file.
export type Service = {label: string, priority: number, vehicles: number, people: number, work_s: number?}
export type Speaker = "officer" | "dispatcher" | "crew"
export type Message = {speaker: Speaker, text_en: string}
export type Line = {id: string, service: string, situation: string, speaker: Speaker, text_en: string}
export type Data = {
    schema_version: number, limits: {[string]: number}, timeouts: {[string]: number},
    road: {[string]: number}, services: {[string]: Service}, lines: {Line}, messages: {[string]: Message},
    suggestions: {[string]: string},
}
local data: Data = {
"""

def lua(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, str):
        return json.dumps(v, ensure_ascii=False)
    if isinstance(v, (int, float)):
        return str(v)
    if isinstance(v, list):
        return "{" + ",".join(lua(x) for x in v) + "}"
    if isinstance(v, dict):
        return "{" + ",".join("[" + lua(k) + "]=" + lua(x) for k, x in v.items()) + "}"
    raise ValueError(v)

def check_speech(line):
    assert line["speaker"] in {"officer", "dispatcher", "crew"}
    text = line["text_en"]
    assert re.fullmatch(r"[A-Z][ -~]{1,158}[.!?]", text) and ":" not in text
    assert not re.search(r"\b(?:service slot|approved|assigned)\b", text, re.I)

def validate(d):
    assert d["schema_version"] == 1
    assert set(d["messages"]) == {
        "wait_vehicle_care", "wait_vehicle_fire", "wait_scene_fire", "wait_medical", "wait_fire",
        "wait_person", "wait_capacity", "need_fire", "strip_hit", "air_fuel", "air_sighting", "air_lost", "air_clear",
    }
    for message in d["messages"].values():
        check_speech(message)
        assert not any(c in message["text_en"] for c in "{}")
    assert set(d["suggestions"]) == (SERVICES - {"roadblock", "spike_strip"}) | {"road"}
    assert all(re.fullmatch(r"[A-Z][ -~]{1,158}[.!?]", t) and not any(c in t for c in ":{}")
               for t in d["suggestions"].values())
    assert set(d["services"]) == SERVICES
    assert set(d["timeouts"]) == {"requested", "en_route", "on_scene", "queue_idle",
                                 "done", "leaving", "setting_up", "ready", "passed"}
    assert set(d["limits"]) == {"active", "queue", "vehicles", "people", "attempts",
                               "patrol_units", "road_cooldown_s", "max_scene_items"}
    assert set(d["road"]) == {"setup_s", "safety_margin_s", "min_width", "min_lanes",
                             "max_traffic", "fuel_s"}
    for section in ("limits", "timeouts", "road"):
        assert all(type(n) is int and 0 < n <= 1000 for n in d[section].values())
    assert d["limits"]["active"] == 3 and d["limits"]["attempts"] == 3
    assert d["timeouts"]["setting_up"] == d["road"]["setup_s"]
    assert d["limits"]["patrol_units"] == 6 and d["limits"]["queue"] <= len(SERVICES)
    for s, row in d["services"].items():
        fields = {"label", "priority", "vehicles", "people"}
        if s not in {"roadblock", "spike_strip"}:
            fields.add("work_s")
            seconds = row["work_s"]
            assert type(seconds) is int and 0 <= seconds <= 1000
            assert (seconds == 0) == (s in {"police", "supervisor"})
        assert set(row) == fields
        assert isinstance(row["label"], str) and row["label"]
        assert all(type(row[k]) is int and row[k] >= 0 for k in ("priority", "vehicles", "people"))
        assert row["vehicles"] <= d["limits"]["vehicles"] and row["people"] <= d["limits"]["people"]
        assert (row["vehicles"] == 0 and row["people"] == 0) == (s == "police")
    assert d["services"]["fire"]["priority"] < d["services"]["ems"]["priority"]
    assert all(d["services"]["ems"]["priority"] < d["services"][s]["priority"] for s in SERVICES - {"fire", "ems"})
    ids = set()
    groups = {(s, g): set() for s in SERVICES for g in GROUPS}
    for line in d["lines"]:
        s, g, ident, text = (line[k] for k in ("service", "situation", "id", "text_en"))
        assert s in SERVICES and g in GROUPS
        assert re.fullmatch(r"lfr\.services\." + s + r"\." + g + r"\.[1-9][0-9]*", ident)
        assert ident not in ids and text not in groups[s, g]
        ids.add(ident)
        groups[s, g].add(text)
        check_speech(line)
        remainder = re.sub(r"\{(?:unit|area|plate)\}", "", text)
        assert "{" not in remainder and "}" not in remainder
    assert all(len(lines) >= (3 if group == "crew" else 4) for (_, group), lines in groups.items())

def generate(d):
    body = HEADER
    for key, value in d.items():
        if isinstance(value, list):
            body += "    [" + lua(key) + "] = {\n"
            body += "".join("        " + lua(row) + ",\n" for row in value)
            body += "    },\n"
        else:
            body += "    [" + lua(key) + "] = " + lua(value) + ",\n"
    return body + "}\nreturn data\n"

if __name__ == "__main__":
    data = json.loads(Path("content/services.json").read_text(encoding="utf-8"))
    validate(data)
    body = generate(data)
    target = Path("scripts/lib/lfr/services/data.luau")
    if "--check" in sys.argv:
        if target.read_text(encoding="utf-8") != body:
            raise SystemExit("stale services content: run tests/services-content.py")
    else:
        target.write_text(body, encoding="utf-8", newline="\n")
    print(f"services: {len(data['services'])} stable services, {len(data['lines'])} lines")
