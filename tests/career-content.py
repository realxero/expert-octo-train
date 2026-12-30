#!/usr/bin/env python3
"""Validate canonical career content and generate its strict Luau table (repo root)."""
import json
from pathlib import Path
import re
import sys

def lua(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, str):
        return json.dumps(v, ensure_ascii=True)
    if isinstance(v, int):
        return str(v)
    if isinstance(v, list):
        return "{" + ",".join(lua(x) for x in v) + "}"
    if isinstance(v, dict):
        return "{" + ",".join("[" + lua(k) + "]=" + lua(x) for k, x in v.items()) + "}"
    raise ValueError(v)

data = json.loads(Path("content/career.json").read_text(encoding="utf-8"))
metrics = data["metrics"]
assert data["schema_version"] == 3
for key in ("reward_window_seconds", "commendation_min_seconds"):
    assert type(data[key]) is int and 0 < data[key] <= 999999999
assert len(metrics) == 43 and metrics[-1] == "qualified_shifts" and len(set(metrics)) == len(metrics)
assert all(re.fullmatch(r"[a-z_]+", m) for m in metrics)
ranks = data["ranks"]
assert len(ranks) == 8 and ranks[0]["xp"] == 0
assert all(a["xp"] < b["xp"] for a, b in zip(ranks, ranks[1:]))
awards = data["commendations"]
assert len(awards) == 20 and len({a["id"] for a in awards}) == len(awards)
def line(s):
    assert isinstance(s, str) and 0 < len(s) <= 160 and s.isascii() and s.isprintable()

for a in awards:
    assert re.fullmatch(r"lfr\.career\.[a-z_]+", a["id"])
    assert a["scope"] in ("shift", "lifetime") and type(a["clean"]) is bool
    assert a["minimum"] and all(k in metrics and type(v) is int and 0 < v <= 999999999 for k, v in a["minimum"].items())
    line(a["title"])
    line(a["text_en"])
for key in ("tips", "praise"):
    for m in data[key]:
        assert m["metric"] in metrics
        line(m["text"])
for key in ("stop", "arrest", "call", "chase", "verdict"):
    values = data["rewards"][key]
    assert values and all(type(v) is int and v > 0 for v in values)
    assert all(a >= b for a, b in zip(values, values[1:]))
    line(data["reasons"][key])
assert data["rewards"]["verdict"][0] > data["rewards"]["arrest"][0]
assert 0 < data["rewards"]["mistake"] <= data["rewards"]["penalty_cap"] <= 100
for r in ranks:
    line(r["police"])
    line(r["sheriff"])
for key in ("neutral_note", "empty_note"):
    line(data[key])
line(data["reasons"]["penalty"])
body = "--!strict\n-- Made from content/career.json by tests/career-content.py. Change the JSON, not this file.\nexport type Rank = {police: string, sheriff: string, xp: number}\nexport type Commendation = {id: string, title: string, text_en: string, scope: string, minimum: {[string]: number}, clean: boolean}\ntype Message = {metric: string, text: string}\ntype Data = {\n    schema_version: number, notes: {string}, normal_shift: {[string]: number}, metrics: {string}, ranks: {Rank},\n    reward_window_seconds: number, commendation_min_seconds: number,\n    rewards: {stop: {number}, arrest: {number}, call: {number}, chase: {number}, verdict: {number}, mistake: number, penalty_cap: number},\n    reasons: {[string]: string}, praise: {Message}, tips: {Message}, neutral_note: string, empty_note: string, commendations: {Commendation},\n}\nlocal data: Data = {\n"
for key, value in data.items():
    if isinstance(value, list):
        body += "    [" + lua(key) + "] = {\n" + "".join("        " + lua(row) + ",\n" for row in value) + "    },\n"
    else:
        body += "    [" + lua(key) + "] = " + lua(value) + ",\n"
body += "}\nreturn data\n"
target = Path("scripts/lib/lfr/career/data.luau")
if "--check" in sys.argv:
    if target.read_text(encoding="utf-8") != body:
        raise SystemExit("stale career content: run tests/career-content.py")
else:
    target.write_text(body, encoding="utf-8", newline="\n")
print(f"career: {len(ranks)} ranks, {len(awards)} permanent commendations")
