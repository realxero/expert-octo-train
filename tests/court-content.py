#!/usr/bin/env python3
"""Generate/check the shipped court table from the canonical JSON (repo root)."""
import json
from pathlib import Path
import sys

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

data = json.loads(Path("content/court.json").read_text(encoding="utf-8"))
offenses = json.loads(Path("content/offenses.json").read_text(encoding="utf-8"))["offenses"]
assert {r["id"] for r in data["offenses"]} == {r["id"] for r in offenses}
assert len({r["code"] for r in data["offenses"]}) == len(offenses)
body = "--!strict\n-- Made from content/court.json by tests/court-content.py. Change the JSON, not this file.\n"\
    + """type Range = {min: number, max: number}
type OffenseRow = {id: string, code: number, lesser: string?, weights: {[string]: number}?, advice: string}
type Line = {id: string, situation: string, text_en: string}
type Data = {
    schema_version: number, rules_version: number, notes: {string}, court_delay_days: Range,
    conviction_chance: {number}, evidence_weights: {[string]: number}, disposition: {[string]: number},
    miss_chance: number, warrant_chance: number, repeat_fraction: number, repeat_source_fraction: number,
    strong_score: number, suspension_chance: {[string]: number}, sentences: {[string]: {[string]: Range}},
    offenses: {OffenseRow}, lines: {Line},
}
local data: Data = {
"""
for key, value in data.items():
    if isinstance(value, list):
        body += "    [" + lua(key) + "] = {\n" + "".join("        " + lua(row) + ",\n" for row in value) + "    },\n"
    else:
        body += "    [" + lua(key) + "] = " + lua(value) + ",\n"
body += "}\nreturn data\n"
target = Path("scripts/lib/lfr/court/data.luau")
if "--check" in sys.argv:
    if target.read_text(encoding="utf-8") != body:
        raise SystemExit("stale court content: run tests/court-content.py")
else:
    target.write_text(body, encoding="utf-8", newline="\n")
print(f"court: {len(offenses)} stable offense codes, {len(data['lines'])} lines")
