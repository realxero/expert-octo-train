#!/usr/bin/env python3
"""Generate/check the test-only fixture from actual content. No production generation."""
import json
from pathlib import Path
import sys

def read(file):
    return json.loads(Path("content", file).read_text(encoding="utf-8"))

def lua(value):
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, list):
        return "{" + ",".join(lua(v) for v in value) + "}"
    if isinstance(value, dict):
        return "{" + ",".join("[" + lua(k) + "]=" + lua(v) for k, v in value.items()) + "}"
    raise ValueError(value)

data = read("evidence.json")
offenses = [{"id": o["id"]} for o in read("offenses.json")["offenses"]]
personalities = [{"id": p["id"]} for p in read("driver-personalities.json")["personalities"]]
path = Path("tests/evidence.test.luau")
start = "-- BEGIN GENERATED FIXTURE (tests/evidence-content.py)\n"
end = "-- END GENERATED FIXTURE\n"
prefix, rest = path.read_text(encoding="utf-8").split(start, 1)
_, suffix = rest.split(end, 1)
# One line per row, rather than a megastring.
body = "local DATA={\n"
for key, value in data.items():
    if isinstance(value, list):
        body += "    " + key + "={\n" + "".join("        " + lua(row) + ",\n" for row in value) + "    },\n"
    else:
        body += "    " + key + "=" + lua(value) + ",\n"
body += "}\nlocal OFFENSES=" + lua(offenses) + "\nlocal PERSONALITIES=" + lua(personalities) + "\n"
updated = prefix + start + body + end + suffix
if "--check" in sys.argv:
    if updated != path.read_text(encoding="utf-8"):
        raise SystemExit("stale evidence fixture; run tests/evidence-content.py")
else:
    path.write_text(updated, encoding="utf-8", newline="\n")
print(f"fixture: {len(data['profiles'])} profiles, {len(data['items'])} items, {len(data['lines'])} lines")
