#!/usr/bin/env python3
"""plugins-source/lfr_voice/words.txt: how each word sounds that dispatch says, for the voice model that needs it. The people at
a scene speak with another model, which reads plain text. Run from the repository's top folder.

    python3 -I tools/voice-words.py --check         does it know every word? Needs nothing else, CI runs this
    python3 -I tools/voice-words.py --make <folder> make it again. The folder holds the npm package misaki-js 0.2.0
                                                    (Apache-2.0), and Node.js has to be there

    python3 -I tools/voice-words.py --make --offline <output>   reuse the existing dictionary with reviewed pronunciations

A word that is missing is spelled letter by letter, like a plate.
"""
import collections
import json
import pathlib
import re
import subprocess
import sys

LIST = pathlib.Path("plugins-source/lfr_voice/words.txt")
WORD = re.compile(r"[A-Za-z0-9]+(?:['&][A-Za-z]+[A-Za-z0-9]*)*")  # as Words::sentence in words.hpp
# what is read differently than it is written
SAY = {"247": "twenty-four seven", "A&L": "ay and L", "Peewees": "Pee-wees"}
NUMBERS = ("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen "
           "nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred thousand").split()


def read(name):
    return json.loads(pathlib.Path("content", name).read_text(encoding="utf-8"))


def luau(name):
    return pathlib.Path("scripts/lib/lfr", name).read_text(encoding="utf-8")


def spoken():
    """What dispatch says word for word, and what is put into its lines."""
    english = dict(re.findall(r'\["([\w.]+)"\] = "((?:[^"\\]|\\.)*)"', luau("text/en.luau")))
    lines = [x["text_en"] for x in read("radio-lines.json")["lines"] if x["speaker"] == "dispatcher"]
    lines += [c["dispatch_line"] for c in read("callouts.json")["callouts"]] + [english["call.where"], english["call.code4"]]
    lines += [text for name, text in english.items() if name.startswith("lookup.say.")]
    services = read("services.json")
    lines += [x["text_en"] for x in [*services["lines"], *services["messages"].values()] if x["speaker"] in ("dispatcher", "crew")]
    fill = re.findall(r'kind = "\w+", name = "([^"]+)"', luau("data/callout_places.luau"))
    fill += ["LFR", *re.findall(r'short = "([^"]+)"', luau("data/agencies.luau"))]
    names = luau("data/names.luau")
    fill += [n for part in re.findall(r"\{((?:\s*\"[^{}]*?)*)\}", names) for n in re.findall(r'"(\w+)"', part)]
    if len(fill) < 40 or len(lines) < 60:
        sys.exit("tools/voice-words.py no longer finds the lines, units and places")
    sentences = [s for line in lines for s in re.findall(r"[^.!?]+[.!?]+", line)]
    return [re.sub(r"\s+", " ", s).strip() for s in sentences], fill


def key(word):
    """Under which name words.txt has it: small letters, but for what is spelled out or has digits."""
    return word if word.upper() == word and len(word) > 1 or word in SAY else word.lower()


def wanted():
    sentences, fill = spoken()
    text = " ".join([re.sub(r"\{\w+\}", " ", s) for s in sentences] + fill)
    return {key(w) for w in WORD.findall(text) if not w.isdigit() or w in SAY} | set(NUMBERS) | {chr(c) for c in range(65, 91)}


def have():
    rows = [r.split("\t") for r in LIST.read_text(encoding="utf-8").splitlines() if r and not r.startswith("#")]
    return {r[0]: r[1] for r in rows if len(r) == 2}


def make(folder):
    entry = (pathlib.Path(folder).resolve() / "src/node.js").as_uri()
    code = (f"import {{ fromDir }} from {json.dumps(entry)};\n"
            "import fs from 'fs';\nconst say = await fromDir()('us');\n"
            "console.log(JSON.stringify(JSON.parse(fs.readFileSync(0, 'utf8')).map((s) => say(s))));\n")

    def say(texts):
        out = subprocess.run(["node", "--input-type=module", "-e", code], input=json.dumps(texts), capture_output=True, text=True, check=True)
        return json.loads(out.stdout)

    sentences, _ = spoken()
    fixed = sorted({s for s in sentences if "{" not in s})
    want = sorted(wanted())
    alone = dict(zip(want, say([SAY.get(w, w) for w in want])))
    # a word in a sentence often has less weight than on its own: take what is most common
    votes = collections.defaultdict(collections.Counter)
    whole = dict(zip(fixed, say(fixed)))
    for text, sound in whole.items():
        words, sounds = text.split(" "), sound.split(" ")
        if len(words) == len(sounds):
            for w, s in zip(words, sounds):
                if WORD.fullmatch(w.strip(".,!?")):
                    votes[key(w.strip(".,!?"))][s.strip(".,!?")] += 1
    rows = {w: votes[w].most_common(1)[0][0] if votes[w] and len(w) > 1 else alone[w].strip(".,!? ") for w in want}
    rows["A"] = alone["A&L"].split(" ")[0]  # the letter, misaki takes it for the word

    def by_words(text):
        return WORD.sub(lambda m: rows.get(key(m.group(0)), "?"), text)

    rows |= {text: sound for text, sound in whole.items() if by_words(text) != sound}
    write(rows, LIST)


def write(rows, target):
    # Preserve existing pronunciation choices, including whole-sentence exceptions.
    local = read("dispatch-pronunciation.json")
    tokens = {line[0] for line in LIST.with_name("tokens.txt").read_text(encoding="utf-8").splitlines() if line}
    for word, sound in local.items():
        if not WORD.fullmatch(word) or not sound or not set(sound) <= tokens:
            sys.exit(f"dispatch: unsupported pronunciation for {word}")
    rows.update(local)
    missing = sorted(word for word in wanted() if not rows.get(word))
    if missing:
        sys.exit(f"dispatch: missing {', '.join(missing)}")
    target.write_text("# Made by tools/voice-words.py with misaki-js (Apache-2.0, see NOTICE.md) and local pronunciations. A word or sentence, a tab, its sound.\n"
                    + "".join(f"{w}\t{s}\n" for w, s in sorted(rows.items())), encoding="utf-8", newline="\n")
    print("dispatch:", len(rows), "pronunciations")


def main():
    if sys.argv[1:3] == ["--make", "--offline"] and len(sys.argv) == 4:
        write(have(), pathlib.Path(sys.argv[3]))
        return
    if sys.argv[1:2] == ["--make"] and len(sys.argv) == 3:
        make(sys.argv[2])
    elif sys.argv[1:] != ["--check"]:
        sys.exit(__doc__)
    known = have()
    missing = sorted(w for w in wanted() if not known.get(w))
    print(f"{LIST} does not know: {', '.join(missing)}. Run tools/voice-words.py --make" if missing else f"voice: {len(known)} words and sentences")
    sys.exit(1 if missing else 0)


main()
