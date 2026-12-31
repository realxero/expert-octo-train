#!/usr/bin/env python3
"""Checks that need no Luau: text ids, file sizes, mods.json. Run from the repository's top folder."""
import json
import os
import pathlib
import re
import sys

ENTRY_LIMIT, MODULE_LIMIT, CONTENT_LIMIT = 30_000, 60_000, 200_000
errors = []
scripts = sorted(pathlib.Path("scripts").rglob("*.luau"))
english = pathlib.Path("scripts/lib/lfr/text/en.luau")

catalogs = {english, english.with_name("en_calls.luau")}

# every t("id") exists, and every line is used by something
lines = re.findall(r'(?m)^\s*\["([^"]+)"\]\s*=', "\n".join(p.read_text(encoding="utf-8") for p in sorted(catalogs)))
errors += [f"{english}: {i} is there twice" for i in sorted({i for i in lines if lines.count(i) > 1})]
code = "\n".join(p.read_text(encoding="utf-8") for p in scripts if p not in catalogs)
errors += [f'text id "{i}" has no line in {english}'
           for i in sorted(set(re.findall(r'\bt\("([^"]+)"\s*[,)]', code)) - set(lines))]
for data, prefix, parts in (("keys", "key.", ("",)), ("settings", "setting.", ("", ".help"))):
    source = pathlib.Path(f"scripts/lib/lfr/data/{data}.luau").read_text(encoding="utf-8")
    for i in re.findall(r'\{ id = "(\w+)"', source):
        errors += [f"data/{data}: {i} has no line {prefix}{i}{p}" for p in parts if prefix + i + p not in lines]
# The action index and true outcome choose individual lines at runtime.
work = pathlib.Path("scripts/lib/lfr/data/fieldwork.luau").read_text(encoding="utf-8")
dynamic = {"field.gator_queue.other"}
for key, actions in re.findall(r'key = "(field\.\w+)".*?actions = \{(.*?)\} \},', work, re.S):
    dynamic.update(key + "." + part for part in ("goal", "a", "b", "close"))
    dynamic.update(f"{key}.{i + 1}" for i in range(actions.count("op = ")))
incidents = pathlib.Path("scripts/lib/lfr/data/incidents.luau").read_text(encoding="utf-8")
cases = set(re.findall(r'key = "(\w+)"', incidents))
for key in cases:
    dynamic.add("incident.start." + key)
for key in (cases - {"drive_by"}) | {"fireworks"}:
    dynamic.update({"incident.ask." + key, "incident.witness." + key})
for key in re.findall(r'key = "(\w+)", inquiry = true', incidents):
    dynamic.update("incident." + part + "." + key for part in ("clear", "interview", "admit", "explain"))
for key in ("store_robbery", "bank_robbery", "atm_robbery", "fireworks"):
    dynamic.update({"incident.item." + key, "incident.found." + key})
for key in ("knife_threat", "atm_robbery", "shots_fired"):
    dynamic.add("incident.conflict." + key)
for key in ("order_drop_weapon", "order_hands_up", "talk", "calm", "offer_deal", "wait_for_backup",
            "order_assault", "arrest", "release", "refer", "serve"):
    dynamic.add("incident.order." + key)
errors += [f'{english}: missing dynamic text "{i}"' for i in sorted(dynamic - set(lines))]
errors += [f'{english}: nothing uses "{i}"' for i in lines
           if i not in dynamic and f'"{i}"' not in code and not i.startswith(("key.", "setting."))]

# room under VISE's limit of 262144 bytes per script
for p in scripts:
    limit = ENTRY_LIMIT if p.parent.name == "scripts" else MODULE_LIMIT
    if p.read_text(encoding="utf-8").startswith("--!strict\n-- Made from content/"):
        limit = CONTENT_LIMIT
    if p.stat().st_size > limit:
        errors.append(f"{p} is {p.stat().st_size} bytes, the limit is {limit}: split it")

# VISE takes drawing handlers only while a script loads, so they stand at the start of a line, not in a function
for p in scripts:
    if re.search(r"(?m)^[ \t]+vise\.ui\.on_\w+\(", p.read_text(encoding="utf-8")):
        errors.append(f"{p}: vise.ui.on_... inside a function, VISE refuses that after loading")

# the package list
mods = json.load(open("mods.json", encoding="utf-8"))
shipped = {os.path.join(r, n).replace(os.sep, "/") for top in ("scripts", "mods") for r, _, names in os.walk(top) for n in names if ".data" not in r}
listed = set(mods["files"])
errors += [f"mods.json lists {f}, which is not there" for f in sorted(listed - shipped)]
errors += [f"{f} is not in mods.json" for f in sorted(shipped - listed)]
version = re.search(r'return "([^"]+)"', pathlib.Path("scripts/lib/lfr/version.luau").read_text()).group(1)
if version != mods["version"]:
    errors.append(f'version.luau says {version}, mods.json says {mods["version"]}')

print("\n".join(errors) if errors else f"{len(scripts)} scripts, {len(lines)} lines of text")
sys.exit(1 if errors else 0)
