#!/usr/bin/env python3
"""Generate/check only the test fixture from actual content JSON.
Run from repo root: python3 -I tests/callouts-content.py [--check].
Production content generation belongs to tools/content.py (not changed here).
"""
import json
import pathlib
import sys

path = pathlib.Path("tests/callouts.test.luau")
start = "-- BEGIN GENERATED FIXTURE (tests/callouts-content.py)\n"
end = "-- END GENERATED FIXTURE\n"

def read(filename, field):
    return json.loads(pathlib.Path("content", filename).read_text(encoding="utf-8"))[field]

def lua(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, str):
        return json.dumps(v, ensure_ascii=False)
    if isinstance(v, list):
        return "{" + ",".join(lua(x) for x in v) + "}"
    if isinstance(v, dict):
        return "{" + ",".join("[" + lua(k) + "]=" + lua(x) for k, x in v.items()) + "}"
    if isinstance(v, (int, float)):
        return str(v)
    raise ValueError(f"unexpected fixture value: {v!r}")

data = {
    "callouts": read("callouts.json", "callouts"),
    "radio_lines": read("radio-lines.json", "lines"),
    "offenses": [{"id": o["id"], "name": o["name"], "enforcement": o["enforcement"]} for o in read("offenses.json", "offenses")],
    "personalities": [{"id": p["id"]} for p in read("driver-personalities.json", "personalities")],
}
generated = "local DATA={\n" + "".join(
    f"    {key}={{\n" + "".join(f"        {lua(row)},\n" for row in rows) + "    },\n"
    for key, rows in data.items()
) + "}\n"
source = path.read_text(encoding="utf-8")
prefix, rest = source.split(start, 1)
_, suffix = rest.split(end, 1)
updated = prefix + start + generated + end + suffix
if "--check" in sys.argv:
    if updated != source:
        raise SystemExit("callouts test fixture stale; run tests/callouts-content.py")
else:
    path.write_text(updated, encoding="utf-8", newline="\n")
print(f"fixture: {len(data['callouts'])} callouts, {sum(len(c['outcomes']) for c in data['callouts'])} outcomes, {len(data['radio_lines'])} radio lines")
