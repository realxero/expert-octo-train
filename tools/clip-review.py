"""Review only LFR choreography. Reconstruct rounded VISE inputs as in clip-view.py.

Run via tests/owned-clips.py with an output HTML path. Only synthetic scenes
created in its temporary directory are read. No game or recorder is needed.
"""
import importlib.util
import json
import math
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("scene_clips", HERE / "scene-clips.py")
rig = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rig)

# Joint order is shared with clip-review.html. The last five points show the
# head direction, middle of each palm and the two shoes.
JOINTS = ("pelvis", "spine3", "neck0", "head", "l_upperarm", "l_forearm", "l_hand",
          "r_upperarm", "r_forearm", "r_hand", "l_thigh", "l_calf", "l_foot",
          "r_thigh", "r_calf", "r_foot")
TIPS = (("head", 1, 0.105), ("l_hand", 0, 0.105), ("r_hand", 0, 0.105),
        ("l_foot", 0, 0.165), ("r_foot", 0, 0.165))
# One of the officer clips is shared between the eye tests. A cuffed
# prisoner stays in the authored reference pose while the officer acts.
SCENES = (
    ("breath", "Breath test", "breath", "breath", (1.4, 4.3, 7.5, 10)),
    ("eye", "Eye test", "eye", "eye", (1, 4, 8, 12)),
    ("eye_drunk", "Eye test with signs", "eye", "eye_drunk", (3, 5, 9, 12)),
    ("patdown", "Pat-down", "patdown", "patdown", (2, 6, 11, 16)),
    ("frisk", "Prisoner search", "frisk", None, (2, 6, 10, 13)),
    ("front", "Front seat / left", "front", None, (0.9, 3.7, 7.3, 13)),
    ("front_right", "Front seat / right", "front_right", None, (0.9, 3.7, 7.3, 13)),
    ("trunk", "Trunk", "trunk", None, (1.6, 3, 6, 9)),
)


def mm(p):
    return [round(v * 1000) for v in p]


def poses(clip, origin, scale):
    _, x, y, turn = origin
    cos, sin = math.cos(turn), math.sin(turn)
    level = ((cos, sin, 0), (-sin, cos, 0), (0, 0, 1))
    data = {(t["bone"][5:], t["kind"]): t["keyframes"] for t in clip["tracks"]}
    joints = list(rig.PARENT.items())
    offsets = {name: tuple(scale * v for v in rig.place_of(name)) for name, _ in joints}
    result = []
    for i, p in enumerate(data["root", "boneTranslation"]):
        def orientation(bone):
            k = data[bone, "boneRotation"]
            return rig.matrix(rig.unit(k[0 if len(k) == 1 else i]))
        at = {"root": rig.add((x, y, scale - 1), rig.out_of(level, p))}
        axes = {"root": rig.times(level, orientation("root"))}
        for name, parent in joints:
            at[name] = rig.add(at[parent], rig.out_of(axes[parent], offsets[name]))
            axes[name] = rig.times(axes[parent], orientation(name))
        row = [mm(at[name]) for name in JOINTS]
        row.extend(mm(rig.add(at[name], axes[name][axis], length * scale)) for name, axis, length in TIPS)
        result.append(row)
    assert len(result) == clip["frames"]
    return result


def measurements(name, frames):
    # Detect a collapsed back, exploding joint, mirrored door or discontinuity
    # after *composing* the whole body, including the separate spine root.
    heights = [row[3][2] - row[0][2] for row in frames]
    step = max(math.dist(a[j], b[j]) for a, b in zip(frames, frames[1:]) for j in (0, 3, 6, 9, 12, 15))
    assert min(heights) > 0, (name, "head below hips", min(heights))
    assert step < 300, (name, "joint jump in mm", step)
    for row in frames:
        for a, b, low, high in ((4, 5, 288, 318), (5, 6, 250, 276), (10, 11, 432, 469), (11, 12, 413, 448)):
            assert low < math.dist(row[a], row[b]) < high, (name, "bone length", a, b)
            assert low < math.dist(row[a + 3], row[b + 3]) < high, (name, "bone length", a + 3, b + 3)
    print(f"LFR pose {name} {len(frames)} frames, minimum head above hips {min(heights)} mm, peak joint step {step:.1f} mm")
    return round(step)


def props(source, mirror):
    # Simple boxes and tester reference lines from the synthetic LFR scenes.
    boxes, tips = {}, []
    for line in source.read_text(encoding="utf-8").splitlines():
        if line.startswith("rec: s "):
            head, *parts = line.split("|")
            _, _, name, kind, color, when = head.split()
            item = [list(map(int, p.split())) for p in parts]
            if mirror:
                for i in (0, 2, 3):
                    item[i][0] *= -1
            boxes.setdefault(name, {"color": color, "shape": kind, "frames": []})["frames"].append(item)
        elif line.startswith("rec: p "):
            tips.append([list(map(int, p.split())) for p in line.split("|")[1:]])
    return list(boxes.values()), tips


def review(stream, scenes, out):
    paths = json.loads((stream / "paths.json").read_text(encoding="utf-8"))
    tracks, maximum = {}, {}
    for name, path in paths.items():
        spec = json.loads((stream / ("lfr_" + name + ".vanim.json")).read_text(encoding="utf-8"))
        clip, = spec["clips"]
        assert name == clip["name"] and len(path) == clip["frames"] and clip["fps"] == 30
        tracks[name] = poses(clip, path[0], rig.SCALE["y" if name.endswith("_you") else "t"])
        maximum[name] = measurements(name, tracks[name])
    left, right = tracks["own_front_you"], tracks["own_front_right_you"]
    assert len(left) == len(right)
    gap = max(math.dist((-a[j][0], *a[j][1:]), b[k])
              for a, b in zip(left, right) for j, k in ((0, 0), (6, 9), (9, 6), (12, 15), (15, 12)))
    print(f"LFR front-door reflection, peak difference {gap:.1f} mm")
    assert gap < 60, ("left/right search", gap)
    used, rows = set(), []
    for key, label, you, them, samples in SCENES:
        mine = "own_" + you + "_you"
        other = "own_" + them + "_them" if them else None
        source = scenes / ("own_" + key.removesuffix("_right") + ".log")
        boxes, tools = props(source, key == "front_right")
        count = len(tracks[mine])
        used.add(mine)
        if other:
            used.add(other)
            assert len(tracks[other]) == count
        if key == "frisk":
            other = "cuffed_reference"
            tracks[other] = [[mm(joint) for joint in joints.values()]
                             for _, joints, _, _ in rig.read(source)["t"]]
            assert len(tracks[other]) == count and all(len(row) == 16 for row in tracks[other])
        assert len(tools) in (0, count)
        assert all(len(b["frames"]) in (1, count) for b in boxes), (key, "prop timing")
        rows.append(dict(id=key, label=label, me=mine, other=other, samples=samples, boxes=boxes, tools=tools))
        for sec in samples:
            idx = round(sec * 30)
            sample = [key, sec, tracks[mine][idx], tracks[other][idx] if other else []]
            print("LFR pose sample", json.dumps(sample, separators=(",", ":")))
    assert used == set(paths)
    payload = json.dumps(dict(tracks=tracks, peak=maximum, scenes=rows), separators=(",", ":"))
    template = (HERE / "clip-review.html").read_text(encoding="utf-8")
    assert template.count("__LFR_DATA__") == 1 and "<" not in payload
    out.parent.mkdir(exist_ok=True, parents=True)
    out.write_text(template.replace("__LFR_DATA__", payload), encoding="utf-8")
    print(f"LFR preview covers {len(rows)} scenes, {len(used)} clips, {sum(len(tracks[k]) for k in used)} frames")


if __name__ == "__main__":
    review(*(Path(arg) for arg in sys.argv[1:]))
