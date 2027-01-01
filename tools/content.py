#!/usr/bin/env python3
"""Makes the Luau data in scripts/lib/lfr/data, and what drivers remember in records/memory, from the JSON in content/. Run from the repository's top folder.

    python3 -I tools/content.py          write the files
    python3 -I tools/content.py --check  only look: is the content sound, are the files up to date?
"""
import json
import pathlib
import re
import sys

ID = re.compile(r"lfr\.[a-z_]+(\.[a-z0-9_]+)+")
ENFORCEMENT = {"warning", "citation", "arrest"}
SEVERITY = {"infraction", "misdemeanor", "felony"}
TRAITS = ("cooperation", "honesty", "patience", "flee_chance", "resist_chance")
MAX_LINE = 160  # what fits in the game's tip box next to a second line
PLACEHOLDERS = {"offense"}
RADIO_PLACEHOLDERS = {"unit", "plate", "location", "offense"}
TOPICS = {"general", "paperwork", "payment", "presence", "property", "vehicle"}  # what a lie is about
PLAIN = str.maketrans({"\u2019": "'", "\u2018": "'", "\u201c": '"', "\u201d": '"', "\u2013": "-", "\u2014": "-", "\u2026": "...", "\u00a0": " "})
errors = []


def load(name, key):
    rows = json.loads(pathlib.Path("content", name).read_text(encoding="utf-8"))[key]
    seen = set()
    for row in rows:
        i = row.get("id")
        if not isinstance(i, str) or not ID.fullmatch(i):
            errors.append(f"content/{name}: bad id {i!r}")
        elif i in seen:
            errors.append(f"content/{name}: {i} is there twice")
        seen.add(i)
    return rows


def need(ok, row, what):
    if not ok:
        errors.append(f"{row.get('id')}: {what}")


def number(v, low, high):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and low <= v <= high


def text(v):
    return isinstance(v, str) and v.strip() != "" and "\n" not in v


def lua(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    return json.dumps(v.translate(PLAIN), ensure_ascii=False)


def fields(pairs):
    return "{ " + ", ".join(f"{k} = {v}" for k, v in pairs if v is not None) + " }"


def write_module(kind, source, rows):
    return (f"--!strict\n-- Made from content/{source} by tools/content.py. Change that file, not this one.\n"
            f'local Types = require("lfr/core/types")\n\nlocal list: {{ Types.{kind} }} = {{\n'
            + "".join(f"    {r},\n" for r in rows) + "}\n\nreturn list\n")


def offenses():
    out = []
    for o in load("offenses.json", "offenses"):
        fine, how = o.get("fine_range", {}), o.get("enforcement", [])
        need(text(o.get("name")), o, "no name")
        need(o.get("severity") in SEVERITY, o, f"severity {o.get('severity')!r}")
        need(text(o.get("category")), o, "no category")
        need(number(fine.get("min"), 0, 1e6) and number(fine.get("max"), fine.get("min") or 0, 1e6), o, "bad fine_range")
        need(how and set(how) <= ENFORCEMENT, o, f"enforcement {how!r}")
        need(o.get("arrest_allowed") == ("arrest" in how), o, "arrest_allowed and enforcement do not agree")
        if errors:
            continue
        out.append(fields([("id", lua(o["id"])), ("name", lua(o["name"])), ("severity", lua(o["severity"])),
                           ("category", lua(o["category"])), ("fine_min", lua(fine["min"])), ("fine_max", lua(fine["max"]))]
                          + [(k, "true" if k in how else "false") for k in ("warning", "citation", "arrest")]))
    return write_module("Offense", "offenses.json", out)


def personalities():
    out, ids = [], set()
    for p in load("driver-personalities.json", "personalities"):
        ids.add(p.get("id"))
        traits = p.get("traits", {})
        need(text(p.get("name")), p, "no name")
        need(number(p.get("spawn_weight"), 0, 1e6), p, "bad spawn_weight")
        for t in TRAITS:
            need(number(traits.get(t), 0, 1), p, f"trait {t} is not 0 to 1")
        if errors:
            continue
        out.append(fields([("id", lua(p["id"])), ("name", lua(p["name"])), ("weight", lua(p["spawn_weight"]))]
                          + [(t, lua(traits[t])) for t in TRAITS]))
    for m in load("driver-personalities.json", "situation_modifiers"):  # only looked at, nothing uses them yet
        need(text(m.get("condition")), m, "no condition")
        for k in ("flee_multiplier", "resist_multiplier"):
            need(number(m.get(k), 0, 100), m, f"bad {k}")
    return write_module("Personality", "driver-personalities.json", out), ids


def memory():
    """How a stop changes the way somebody meets the same officer again, for the records."""
    names = [("warning", "warning"), ("citation", "citation"), ("arrest", "arrest"),
             ("respectful", "respectful_stop"), ("rude", "rude_stop")]
    rows = []
    for p in load("driver-personalities.json", "personalities"):
        deltas = p.get("memory", {})
        for _, name in names:
            need(number(deltas.get(name), -1, 1), p, f"memory {name} is not -1 to 1")
        if not errors:
            rows.append(f"    [{lua(p['id'])}] = " + fields([("base", lua(p["traits"]["cooperation"]))]
                                                          + [(k, lua(deltas[name])) for k, name in names]) + ",\n")
    return ("--!strict\n-- Made from content/driver-personalities.json by tools/content.py. Change that file, not this one.\n"
            "-- base: how willing somebody is at first. The others are added to it after a stop.\n"
            "export type Rule = { base: number, warning: number, citation: number, arrest: number, respectful: number, rude: number }\n\n"
            "local rules: { [string]: Rule } = {\n" + "".join(rows) + "}\n\nreturn rules\n")


# Only non-evidentiary reactions can accompany a driver's answer. A clip
# never supplies a fact, consent or a response to an order.
DRIVER_REPLIES = {
    "approach": {"hello", "friendly", "greet_back", "whats_up", "disappointed"},
    "repeat_encounter": {"hello", "friendly", "greet_back", "disappointed"},
    "warning": {"thanks", "warm_thanks"},
    "citation": {"thanks", "disappointed"},
    "release": {"thanks", "bye", "farewell"},
}


def lines(known):
    out = []
    for x in load("traffic-stop-dialogue.json", "lines"):
        speaker, who, tone = x.get("speaker"), x.get("personality_id"), x.get("tone")
        need(speaker in ("driver", "officer"), x, f"speaker {speaker!r}")
        need(text(x.get("stage")), x, "no stage")
        need(who is None or who in known, x, f"no personality {who!r}")
        need(speaker != "officer" or text(tone), x, "an officer line needs a tone")
        need(x.get("repeat_context") in (None, "good", "bad"), x, "repeat_context")
        need(text(x.get("text_en")) and len(x["text_en"]) <= MAX_LINE, x, f"no text, or longer than {MAX_LINE}")
        odd = set(re.findall(r"\{(.*?)\}", x.get("text_en") or "")) - PLACEHOLDERS
        need(not odd, x, f"unknown placeholder {odd}")
        reply, fragment = x.get("reply"), x.get("fragment")
        if "reply" in x:
            need(speaker == "driver" and text(reply) and text(x.get("stage"))
                 and reply in DRIVER_REPLIES.get(x["stage"], set()), x, "unavailable NPC reply")
            if reply not in ("hello", "friendly", "thanks", "bye") or x.get("stage") in ("citation", "repeat_encounter"):
                need(fragment is True, x, "this reaction must leave the complete caption")
        if "fragment" in x:
            need(reply is not None and fragment is True, x, "fragment needs a matching NPC reply")
        topic = x.get("topic")
        need(topic in TOPICS if x.get("stage") == "lying" else topic is None or topic in TOPICS, x, f"topic {topic!r}")
        if errors:
            continue
        out.append(fields([("id", lua(x["id"])), ("speaker", lua(speaker)), ("stage", lua(x["stage"]))]
                          + [(k, lua(v) if v else None) for k, v in
                             (("personality", who), ("tone", tone), ("again", x.get("repeat_context")), ("topic", topic))]
                          + [("reply", lua(reply) if reply else None), ("fragment", "true" if fragment else None),
                               ("text", lua(x["text_en"]))]))
    return write_module("Line", "traffic-stop-dialogue.json", out)


def value(v):
    """Any JSON value as Luau, one row of a list per line."""
    if isinstance(v, dict):
        return "{ " + ", ".join(f"[{lua(k)}] = {value(x)}" if not re.fullmatch(r"[a-z_]+", k) else f"{k} = {value(x)}"
                                for k, x in v.items()) + " }"
    if isinstance(v, list):
        return "{ " + ", ".join(value(x) for x in v) + " }" if v else "{}"
    return lua(v)


def rows_module(kind, source, rows):
    return (f"--!strict\n-- Made from content/{source} by tools/content.py. Change that file, not this one.\n"
            f"local Content = require(\"lfr/callouts/content\")\n\nlocal list: {{ Content.{kind} }} = {{\n"
            + "".join(f"    {value(r)},\n" for r in rows) + "}\n\nreturn list\n")


def callouts(personality_ids):
    offense_ids = {o["id"] for o in load("offenses.json", "offenses")}
    rows = load("callouts.json", "callouts")
    for c in rows:
        people = {p.get("id") for p in c.get("people_involved", [])}
        for p in c.get("people_involved", []):
            need(p.get("personality_id") in personality_ids, c, f"no personality {p.get('personality_id')!r}")
        for o in c.get("outcomes", []):
            for r in o.get("record_updates", []):
                need(r.get("person_id") in people, c, f"no person {r.get('person_id')!r}")
                need(set(r.get("offense_ids", [])) <= offense_ids, c, "an offense that is not there")
    return ("" if errors else rows_module("Callout", "callouts.json", rows)), {c.get("id"): c for c in rows}


def scenes(calls):
    """What the people at a callout say. Every person needs something to say for every outcome."""
    rows = load("callout-scenes.json", "scenes")
    for s in rows:
        c = calls.get(s.get("id"))
        need(c is not None, s, "no such callout")
        if c is None:
            continue
        people, outcomes = {p["id"] for p in c["people_involved"]}, {o["id"]: o for o in c["outcomes"]}
        need(s.get("subject") in people, s, "subject is nobody in the callout")
        need(set(s.get("titles", {})) == people and all(map(text, s["titles"].values())), s, "titles do not name everybody")
        need(set(s.get("summary", {})) == set(outcomes) and all(text(x) and len(x) <= MAX_LINE for x in s["summary"].values()),
             s, "summary does not have every outcome, or is too long")
        if "greetings" in s:
            greetings = s["greetings"]
            need(isinstance(greetings, dict) and set(greetings) <= people, s, "unknown witness for a greeting")
            for slot, g in (greetings.items() if isinstance(greetings, dict) else []):
                need(isinstance(g, dict) and set(g) == {"reply", "text_en"} and text(g["reply"])
                     and g["reply"] in ("hello", "friendly", "greet_back", "whats_up", "disappointed", "thanks", "warm_thanks")
                     and text(g["text_en"]) and len(g["text_en"]) <= 60
                     and not re.search(r"[:{}\x00-\x1f\x7f]", g["text_en"]), s, f"bad greeting for {slot}")
        if "inquiry" in s:
            questions = s["inquiry"]
            need(isinstance(questions, dict) and set(questions) == people, s, "one follow-up required per person")
            for slot, q in (questions.items() if isinstance(questions, dict) else []):
                limits = {"opening": MAX_LINE, "topic": 30, "question": 60}
                need(isinstance(q, dict) and set(q) == set(limits)
                     and all(text(q[k]) and len(q[k]) <= limit and not re.search(r"[:{}\x00-\x1f\x7f]", q[k])
                             for k, limit in limits.items()) and q["question"].endswith("?"), s, f"bad follow-up for {slot}")
        kinds = []
        for o in outcomes.values():
            updates = o["record_updates"]
            need(len(updates) == 1 and updates[0]["person_id"] == s.get("subject"), s, f"{o['id']} is not about the subject alone")
            kinds.append(updates[0]["disposition"])
            need(kinds[-1] != "citation" or len(updates[0]["offense_ids"]) == 1, s, "a citation for more than one offense")
        if s.get("id") == "lfr.callout.gator_queue":
            need(kinds == ["contact", "contact"], s, "both wildlife hazards must be assistance only")
        else:
            need(sorted(kinds) == ["citation", "contact"], s, "a contact and a citation are required")
        said = {(x.get("person_id"), x.get("outcome_id")): x.get("text_en") for x in s.get("statements", [])}
        need(set(said) == {(p, o) for p in people for o in outcomes} and len(said) == len(s["statements"]), s,
             "not one statement for each person and outcome")
        for x in said.values():
            need(x and all(text(line) and len(line) <= MAX_LINE and ":" not in line and "{" not in line for line in x), s,
                 f"a statement is empty, has a colon or a brace, or is longer than {MAX_LINE}")
    return "" if errors else rows_module("Scene", "callout-scenes.json", rows)


def radio():
    said, rows = {}, load("radio-lines.json", "lines")
    for x in rows:
        need(x.get("speaker") in ("officer", "dispatcher"), x, f"speaker {x.get('speaker')!r}")
        need(text(x.get("situation")), x, "no situation")
        need(text(x.get("text_en")) and len(x["text_en"]) <= MAX_LINE, x, f"no text, or longer than {MAX_LINE}")
        odd = set(re.findall(r"\{(.*?)\}", x.get("text_en") or "")) - RADIO_PLACEHOLDERS
        need(not odd, x, f"unknown placeholder {odd}")
        said.setdefault(x.get("situation"), set()).add(x.get("speaker"))
    for situation, speakers in said.items():
        if len(speakers) < 2:
            errors.append(f"content/radio-lines.json: only one side speaks at {situation}")
    return "" if errors else rows_module("Line", "radio-lines.json", rows)


def evidence(personality_ids):
    """What drivers carry and how tests go. lfr/evidence/content looks at every number when the mod starts, and the tests run it."""
    data = json.loads(pathlib.Path("content", "evidence.json").read_text(encoding="utf-8"))
    offense_ids = {o["id"] for o in load("offenses.json", "offenses")}
    for name in ("profiles", "items", "clues", "lines"):
        load("evidence.json", name)
    for i in data["items"]:
        need(i.get("offense_id") is None or i["offense_id"] in offense_ids, i, f"no offense {i.get('offense_id')!r}")
    for x in data["lines"]:
        need(text(x.get("text_en")) and len(x["text_en"]) <= MAX_LINE, x, f"no text, or longer than {MAX_LINE}")
    if {p.get("personality_id") for p in data["personalities"]} != personality_ids:
        errors.append("content/evidence.json: personalities do not match driver-personalities.json")
    if errors:
        return ""
    body = "".join(f"    {k} = {{\n" + "".join(f"        {value(r)},\n" for r in v) + "    },\n" if isinstance(v, list)
                   else f"    {k} = {lua(v)},\n" for k, v in data.items() if k != "notes")
    return ("--!strict\n-- Made from content/evidence.json by tools/content.py. Change that file, not this one.\n"
            "local data: { [string]: any } = {\n" + body + "}\n\nreturn data\n")


def pursuits(personality_ids):
    """Who runs or resists. lfr/pursuit/content looks at every number when the mod starts, and the tests run it."""
    data = json.loads(pathlib.Path("content", "pursuits.json").read_text(encoding="utf-8"))
    for name in ("signs", "lines"):
        for x in load("pursuits.json", name):
            need(text(x.get("text_en")) and len(x["text_en"]) <= MAX_LINE, x, f"no text, or longer than {MAX_LINE}")
    if {p.get("personality_id") for p in data["personalities"]} != personality_ids:
        errors.append("content/pursuits.json: personalities do not match driver-personalities.json")
    if errors:
        return ""
    body = "".join(f"    {k} = {{\n" + "".join(f"        {value(r)},\n" for r in v) + "    },\n" if isinstance(v, list)
                   else f"    {k} = {value(v)},\n" for k, v in data.items() if k != "notes")
    return ("--!strict\n-- Made from content/pursuits.json by tools/content.py. Change that file, not this one.\n"
            "local data: { [string]: any } = {\n" + body + "}\n\nreturn data\n")


made = {"offenses": offenses()}
made["personalities"], known_ids = personalities()
made["stop_lines"] = lines(known_ids)
remembered = memory()
made["callouts"], calls = callouts(known_ids)
made["radio_lines"] = radio()
made["callout_scenes"] = scenes(calls)
made["evidence"] = evidence(known_ids)
made["pursuits"] = pursuits(known_ids)
if not errors:
    files = {f"scripts/lib/lfr/data/{name}.luau": body for name, body in made.items()}
    files["scripts/lib/lfr/records/memory.luau"] = remembered
    for file, body in files.items():
        path = pathlib.Path(file)
        if "--check" not in sys.argv[1:]:
            path.write_text(body, encoding="utf-8", newline="\n")
        elif not path.exists() or path.read_text(encoding="utf-8") != body:
            errors.append(f"{path} does not match content/: run python3 -I tools/content.py")
print("\n".join(errors) if errors else "content: " + ", ".join(f"{len(re.findall(r'(?m)^ +{ id = ', b))} {n}" for n, b in made.items()))
sys.exit(1 if errors else 0)
