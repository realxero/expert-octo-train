#!/usr/bin/env python3
"""Generate/check the native Luau test fixture from the real JSON (not a runner)."""
import json
from pathlib import Path
import sys

def read(name):
    return json.loads(Path("content", name).read_text(encoding="utf-8"))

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

d = read("pursuits.json")
offenses = [{"id": x["id"]} for x in read("offenses.json")["offenses"]]
personalities = [{"id": x["id"], "spawn_weight": x["spawn_weight"]} for x in read("driver-personalities.json")["personalities"]]
p = Path("tests/pursuit.test.luau")
start = "-- BEGIN GENERATED FIXTURE (tests/pursuit-content.py)\n"
end = "-- END GENERATED FIXTURE\n"
prefix, tail = p.read_text(encoding="utf-8").split(start)
_, suffix = tail.split(end)
body = "local DATA={\n"
for key, value in d.items():
    if isinstance(value, list):
        body += "    " + key + "={\n" + "".join("        " + lua(x) + ",\n" for x in value) + "    },\n"
    else:
        body += "    " + key + "=" + lua(value) + ",\n"
body += "}\nlocal OFFENSES=" + lua(offenses) + "\nlocal PERSONALITIES=" + lua(personalities) + "\n"
result = prefix + start + body + end + suffix
if "--check" in sys.argv:
    if result != p.read_text(encoding="utf-8"):
        raise SystemExit("stale pursuit fixture; run tests/pursuit-content.py")
else:
    p.write_text(result, encoding="utf-8", newline="\n")
print(f"fixture: {len(d['personalities'])} personalities, {len(d['moments'])} moments, {len(d['lines'])} lines")
