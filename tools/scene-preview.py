#!/usr/bin/env python3
"""Shows the scenes that LFR's recorder wrote to vise.log, without the game.

    python3 tools/scene-preview.py vise.log                      the numbers of every take
    python3 tools/scene-preview.py vise.log --draw DIR           and pictures, from the side and from above
    python3 tools/scene-preview.py vise.log --draw DIR --near breath=0.75   as if you had stood 0.75 m away

The recorder is a test in the F4 menu (scripts/lib/lfr/stop/recorder.luau, which also explains the lines). Every number here is
measured in the game or worked out from that. --near only moves you, it knows nothing of how the game would play it then.
Pictures need Pillow.
"""
import argparse
import math
import os
import re
import sys

BONES = ["pelvis", "spine", "neck", "head", "l_arm", "l_elbow", "l_hand", "r_arm", "r_elbow", "r_hand",
         "l_leg", "l_knee", "l_foot", "r_leg", "r_knee", "r_foot"]
LINKS = [("pelvis", "spine"), ("spine", "neck"), ("neck", "head"), ("neck", "l_arm"), ("l_arm", "l_elbow"), ("l_elbow", "l_hand"),
         ("neck", "r_arm"), ("r_arm", "r_elbow"), ("r_elbow", "r_hand"), ("pelvis", "l_leg"), ("l_leg", "l_knee"),
         ("l_knee", "l_foot"), ("pelvis", "r_leg"), ("r_leg", "r_knee"), ("r_knee", "r_foot")]
# Ahead of and above the head joint. In our own scenes that joint is the middle of the head and the log says where the mouth is.
# In the game's it is not known yet where in the head the joint sits, so this is a guess, as in the recorder.
MOUTH = [0.10, -0.02]
FEET = 1.0  # how far below a body's middle the pictures end


def numbers(text):
    return [int(v) / 1000 for v in text.split()]


def read(path):
    """The takes of the last recording in this log."""
    takes = []
    with open(path, encoding="utf-8", errors="replace") as log:
        for line in log:
            at = line.find("rec: ")
            if at < 0:
                continue
            text = line[at + 5:].strip()
            own = re.match(r"mouth (-?\d+) (-?\d+)", text)
            if own:
                MOUTH[:] = int(own[1]) / 1000, int(own[2]) / 1000
                continue
            if text.startswith("held ") and takes:
                takes[-1]["held"] = text[5:]  # how the right hand holds the thing, in our own scenes
                continue
            if text.startswith("view ") and takes:
                takes[-1]["view"] = numbers(text[5:])  # where the camera looks from, how wide, and at what
                continue
            solid = re.match(r"s (\S+) (\w+) (\w+) (\d+) \| (.*)", text)
            if solid and takes:  # cars, doors, handcuffs in our own scenes: place, size, ahead, up
                things = takes[-1].setdefault("solids", {}).setdefault((solid[1], solid[2], solid[3]), [])
                things.append((int(solid[4]), [numbers(p) for p in solid[5].split(" | ")]))
                continue
            head = re.match(r"take (\S+) near (\d+) seconds ([\d.]+)", text)
            if head:
                if any(t["name"] == head[1] for t in takes):
                    takes = []
                takes.append({"name": head[1], "near": int(head[2]) / 1000, "frames": {}})
                continue
            body = re.match(r"([yt])([12]) (\d+) (-?\d+) \| ([-\d ]+) \| (.*)", text)
            thing = re.match(r"p (\d+) \| (.*)", text)
            if not takes or not (body or thing):
                continue
            frame = takes[-1]["frames"].setdefault(int((body or thing)[3 if body else 1]), {})
            if thing:
                frame["thing"] = [numbers(p) for p in thing[2].split(" | ")]
                continue
            who = frame.setdefault(body[1], {"bones": {}})
            x, y, z, turn = numbers(body[5])
            who["at"], who["turn"], who["phase"] = (x, y, z), turn, int(body[4]) / 1000
            words, i = body[6].split(), 0
            for name in BONES[:8] if body[2] == "1" else BONES[8:]:
                if i < len(words) and words[i] != "-":
                    if i + 3 > len(words):
                        break  # the line was cut
                    who["bones"][name] = tuple(int(v) / 1000 for v in words[i:i + 3])
                    i += 3
                else:
                    i += 1
    return takes


def ahead(turn):
    return -math.sin(turn), math.cos(turn)


def mouth(who):
    head = who["bones"].get("head")
    if head is None:
        return None
    fx, fy = ahead(who["turn"])
    return head[0] + fx * MOUTH[0], head[1] + fy * MOUTH[0], head[2] + MOUTH[1]


def numbers_of(take):
    print(f"{take['name']}: {len(take['frames'])} moments, {take['near']:.2f} m apart at the start")
    frames = sorted(take["frames"].items())
    best = None
    for ms, f in frames:
        you, them = f.get("y"), f.get("t")
        m = mouth(them) if them else None
        hold = f["thing"][0] if "thing" in f else (you["bones"].get("r_hand") if you else None)
        if m and hold:
            far = math.dist(hold, m)
            if best is None or far < best[0]:
                best = (far, ms, [m[i] - hold[i] for i in range(3)])
    if best:
        far, ms, off = best
        print(f"  the {'thing' if any('thing' in f for _, f in frames) else 'right hand'} is closest to the mouth at {ms / 1000:.1f} s: "
              f"{far:.2f} m away, {off[0]:+.2f} right, {off[1]:+.2f} ahead, {off[2]:+.2f} up")
        print(f"  to touch it, stand {take['near'] - off[1]:.2f} m away")
    for key, name in (("y", "you"), ("t", "they")):
        path = [f[key]["at"] for _, f in frames if key in f]
        if path:
            x, y = [p[0] - path[0][0] for p in path], [p[1] - path[0][1] for p in path]
            print(f"  {name} move {min(x):+.2f} to {max(x):+.2f} m right, {min(y):+.2f} to {max(y):+.2f} m ahead, "
                  f"and end {math.hypot(x[-1], y[-1]):.2f} m from the start")
        phases = [f[key]["phase"] for _, f in frames if key in f]
        if phases and max(phases) < 0:
            print(f"  {name}: no clip was playing")


def draw(take, folder, near):
    from PIL import Image, ImageDraw
    scale, wide, high = 130, 520, 330
    shift = 0 if near is None else take["near"] - near  # you, ahead
    frames = sorted(take["frames"].items())
    if not frames:
        return
    pick = [frames[round(i * (len(frames) - 1) / 11)] for i in range(12)]
    sheet = Image.new("RGB", (wide * 4, high * 2 * 3), "white")
    pen = ImageDraw.Draw(sheet)
    for n, (ms, f) in enumerate(pick):
        left, top = n % 4 * wide, n // 4 * high * 2
        pen.rectangle((left, top, left + wide - 1, top + high * 2 - 1), outline="#bbbbbb")
        pen.text((left + 6, top + 4), f"{take['name']} {ms / 1000:.1f} s, side view, from above below it", fill="black")
        middle = [f[k]["at"] for k in "yt" if k in f]
        cy = sum(p[1] for p in middle) / len(middle)
        cx = sum(p[0] for p in middle) / len(middle)

        def side(p):
            return left + wide / 2 + (p[1] - cy) * scale, top + high - 20 - (p[2] + FEET) * scale

        def above(p):
            return left + wide / 2 + (p[1] - cy) * scale, top + high * 1.5 + (p[0] - cx) * scale

        for key, color in (("y", "#1f4fbf"), ("t", "#c03030")):
            who = f.get(key)
            if who is None:
                continue
            move = shift if key == "y" else 0
            points = {name: (p[0], p[1] + move, p[2]) for name, p in who["bones"].items()}
            for view in (side, above):
                for a, b in LINKS:
                    if a in points and b in points:
                        pen.line((*view(points[a]), *view(points[b])), fill=color, width=4)
                if "head" in points:
                    x, y = view(points["head"])
                    pen.ellipse((x - 14, y - 14, x + 14, y + 14), outline=color, width=3)
            m = mouth(who)
            if m and key == "t":
                for view in (side, above):
                    x, y = view(m)
                    pen.ellipse((x - 3, y - 3, x + 3, y + 3), fill="black")
        if "thing" in f:
            ends = [(p[0], p[1] + shift, p[2]) for p in f["thing"]]
            for view in (side, above):
                for end in ends[1:]:
                    pen.line((*view(ends[0]), *view(end)), fill="#0a9a40", width=5)
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, take["name"] + ".png")
    sheet.save(path)
    print("  " + path)


def main():
    ask = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ask.add_argument("log")
    ask.add_argument("--draw", metavar="DIR")
    ask.add_argument("--near", action="append", default=[], metavar="TAKE=METRES")
    args = ask.parse_args()
    near = {k: float(v) for k, v in (n.split("=") for n in args.near)}
    takes = read(args.log)
    if not takes:
        sys.exit("no recording in this log")
    for take in takes:
        numbers_of(take)
        if args.draw:
            draw(take, args.draw, near.get(take["name"]))


if __name__ == "__main__":
    main()
