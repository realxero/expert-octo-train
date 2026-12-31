#!/usr/bin/env python3
"""Plays a clip on the skeleton measured in the game and compares it with a recording from the game.

    python3 tools/clip-check.py CLIPS vise.log      CLIPS: the lfr_own_*.vanim.json files the recording was made with

This is the proof that tools/scene-clips.py knows how the game's joints hang together: which joint each one hangs on, and what the
joints do that a clip says nothing about. Prints for each clip how far the joints are from where the game had them.
"""
import importlib.util
import json
import math
import os
import sys

spec = importlib.util.spec_from_file_location("scene_clips", os.path.join(os.path.dirname(os.path.abspath(__file__)), "scene-clips.py"))
sc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sc)

PARTS = ["pelvis", "spine3", None, "head", "l_upperarm", "l_forearm", "l_hand", "r_upperarm", "r_forearm", "r_hand",
         "l_thigh", "l_calf", "l_foot", "r_thigh", "r_calf", "r_foot"]


def posed(clip, seconds, k):
    """The joints at a moment, seen from the middle of the body."""
    tracks = {t["bone"][5:] + (" turn" if t["bone"] == "skel_root" and t["kind"] == "boneRotation" else ""): t["keyframes"] for t in clip["tracks"]}
    n = seconds * clip["fps"]

    def key(name):
        keys = tracks[name]
        return keys[min(round(n), len(keys) - 1)]

    at, turned = {"root": tuple(key("root"))}, {"root": sc.matrix(key("root turn")) if "root turn" in tracks else ((-1, 0, 0), (0, -1, 0), (0, 0, 1))}
    for name, parent in sc.PARENT.items():
        turn = sc.matrix(key(name)) if name in tracks else sc.matrix(sc.unit(sc.REST[name]))
        at[name] = sc.add(at[parent], sc.out_of(turned[parent], tuple(v * k for v in sc.place_of(name))))
        turned[name] = sc.times(turned[parent], turn)
    return at


def main():
    folder, log = sys.argv[1:3]
    clips = {}
    for f in sorted(os.listdir(folder)):
        if f.endswith(".vanim.json"):
            for c in json.load(open(os.path.join(folder, f), encoding="utf-8"))["clips"]:
                clips[c["name"]] = c
    take, off = None, {}
    for line in open(log, encoding="utf-8", errors="replace"):
        line = line.split("lfr: ")[-1]
        if line.startswith("rec: take"):
            take = line.split()[2]
        elif line[:7] in ("rec: y1", "rec: t1", "rec: y2", "rec: t2") and take:
            who = line[5]
            clip = clips.get(f"{take}_{'you' if who == 'y' else 'them'}")
            head, place, joints = line.split("|")
            t = float(head.split()[2]) / 1000
            if clip is None or t < 0.6 or t > (clip["frames"] - 1) / clip["fps"] - 0.5:
                continue
            x, y, z, turn = (float(v) / 1000 for v in place.split())
            c, s = math.cos(turn), math.sin(turn)
            v = [float(n) / 1000 if n != "-" else None for n in joints.replace(" - ", " - - - ").split()]
            here = posed(clip, t, sc.SCALE[who])
            half = (int(line[6]) - 1) * 8
            for name, p in zip(PARTS[half:half + 8], (v[i:i + 3] for i in range(0, 24, 3))):
                if name and p[0] is not None:
                    dx, dy = p[0] - x, p[1] - y
                    off.setdefault(clip["name"], {}).setdefault(name, []).append(math.dist((dx * c + dy * s, dy * c - dx * s, p[2] - z), here[name]))
    for name, joints in off.items():
        print(f"{name}: cm off, the middle one and the worst of {len(joints['pelvis'])} moments")
        print("   " + ", ".join(f"{j} {sorted(v)[len(v) // 2] * 100:.1f}/{max(v) * 100:.1f}" for j, v in joints.items()))


if __name__ == "__main__":
    main()
