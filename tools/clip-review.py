"""Review LFR choreography using the joint tracks supplied by tests/owned-clips.py.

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

# Joint order is shared with clip-review.html. After the 16 main joints we
# include head, palms, shoes, 40 finger points and any attached instrument.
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


def hands(row, orientation, at, axes, scale):
    # Two hands, five digits, four points each. Mirrors the local z offset
    # on the left. All axes here are composed from the exported joints.
    for side, sign in (("l", -1), ("r", 1)):
        wrist = side + "_hand"
        for f, finger in enumerate(rig.FINGER):
            pivot, parent = at[wrist], axes[wrist]
            for k, (x, y, z) in enumerate(finger):
                pivot = rig.add(pivot, rig.out_of(parent, (x, y, sign * z)), scale)
                parent = rig.times(parent, orientation(f"{side}_finger{f}{k}"))
                row.append(mm(pivot))
            row.append(mm(rig.add(pivot, parent[0], scale * rig.TIP)))


def held(name, row, at, axes):
    # PH_R_Hand sits 76 mm forward of SKEL_R_Hand on this preview rig.
    # Same attachments and dimensions as the Blender view and data/scenes.
    def point(x, y, z):
        return mm(rig.add(at["r_hand"], rig.out_of(axes["r_hand"], (x, y, z))))
    if name == "own_eye_you":
        row.extend((point(0.115, 0.020, -0.015), point(0.115, 0.170, -0.015)))
    elif name == "own_breath_you":
        row.extend((point(0.085, -0.012, -0.045), point(0.085, 0.113, -0.045),
                    point(0.115, 0.050, -0.045), point(0.159, 0.050, -0.045)))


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
        hands(row, orientation, at, axes, scale)
        held(clip["name"], row, at, axes)
        result.append(row)
    assert len(result) == clip["frames"]
    return result


def check_hands(clip):
    """Use the rig's animation limits in degrees, not a clinical range."""
    name = clip["name"]
    rotations = {t["bone"][5:]: t["keyframes"] for t in clip["tracks"] if t["kind"] == "boneRotation"}
    for side in "lr":
        for i, q in enumerate(rotations[side + "_hand"]):
            x, y, z = rig.matrix(q)
            # A Z/Y wrist has no axial roll. The forearm carries that turn.
            deviation = math.degrees(math.asin(max(-1, min(1, -y[0]))))
            bend = math.degrees(math.atan2(z[0], x[0]))
            assert abs(y[2]) < 0.005 and y[1] > 0, (name, side, i, "wrist roll")
            assert -29.5 <= deviation <= 16.5 and abs(bend) <= 44.5, (name, side, i, "wrist", deviation, bend)
        for i, (x, y, z, w) in enumerate(rotations[side + "_forearm"]):
            roll = math.degrees(2 * math.atan2(x, w))
            assert abs(roll) < 77, (name, side, i, "forearm roll", roll)
        moving = 0
        for f in range(5):
            for k in range(3):
                joint = f"{side}_finger{f}{k}"
                keys = rotations[joint]
                moving += int(any(math.dist(q, keys[0]) > 0.002 for q in keys))
                for i, (x, y, z, w) in enumerate(keys):
                    if k == 0:
                        # Preserve the measured orientation of the long bones
                        # inside the palm. Thumb opposition is a separate motion.
                        q = rig.unit(rig.LOOSE[f][k])
                        sign = -1 if side == "l" else 1
                        cosine = abs(rig.dot(q, (x * sign, y * sign, z, w)))
                        angle = 2 * math.degrees(math.acos(min(1, cosine)))
                        assert angle <= (32 if f == 0 else 12), (name, joint, i, "palm", angle)
                    else:
                        curl = -2 * math.degrees(math.atan2(z, w))
                        assert 0 <= curl < 88 and math.hypot(x, y) < 0.19, (name, joint, i, "curl", curl)
        holding = side == "r" and name in ("own_eye_you", "own_breath_you")
        assert (moving == 0 if holding else moving >= 6), (name, side, "moving finger joints", moving)


def check_contact(key, rows, tools):
    if key not in ("eye", "eye_drunk", "breath"):
        return
    # Compare the attached tool with the intended tip in our synthetic scene.
    # Its 100 mm direction marker starts at the grip or the tube midpoint.
    breath = key == "breath"
    start, end = (4.2, 8.0) if breath else (1.6, 14.6)
    errors = []
    for n in range(round(start * 30), round(end * 30) + 1):
        row = rows[n]
        grip, forward, _ = tools[n]
        target = rig.add(grip, rig.add(forward, grip, -1), 0.9 if breath else 1.15)
        errors.append(math.dist(row[-1], target))
        if not breath:
            # The shaft must pass between thumb pad and index, never through
            # two coincident fingertips. Project the index onto the shaft.
            a, b, thumb = row[61], row[62], row[44]
            axis = rig.unit(rig.add(b, a, -1))
            p = rig.add(a, axis, rig.dot(rig.add(thumb, a, -1), axis))
            offset = rig.add(thumb, p, -1)
            index = rig.add(row[46], rig.add(row[47], row[46], -1), 2/3)
            assert 7 <= math.dist(thumb, p) <= 15 and rig.dot(offset, rig.add(index, p, -1)) < 0, (key, n, "pinch")
    print(f"LFR {key} peak tip error during use {max(errors):.1f} mm")
    assert max(errors) <= (3 if breath else 9), (key, "tip error", max(errors))


# Conservative radii in millimetres for the simple body in the viewer.
# All pairs use the same point order as JOINTS and TIPS.
BODY = ((0, 1, 120), (1, 2, 85), (3, 16, 96),
        (4, 5, 50), (5, 6, 35), (6, 17, 16), (7, 8, 50), (8, 9, 35), (9, 18, 16),
        (10, 11, 75), (11, 12, 42), (12, 19, 40), (13, 14, 75), (14, 15, 42), (15, 20, 40))


def intersects(a, b, half, radius):
    """Distance from a bone segment to a box, in the box's local frame."""
    if any(min(x, y) >= h + radius or max(x, y) <= -h - radius for x, y, h in zip(a, b, half)):
        return False
    # Between crossings of face planes, squared distance to the box is
    # quadratic. Check its minimum on each interval, including end caps.
    cuts = [0.0, 1.0]
    spans = [(x, y - x, h) for x, y, h in zip(a, b, half)]
    for x, d, h in spans:
        if abs(d) > 1e-8:
            cuts.extend(t for t in ((-h-x)/d, (h-x)/d) if 0 < t < 1)
    cuts.sort()
    for lo, hi in zip(cuts, cuts[1:]):
        mid = (lo + hi) * 0.5
        outer = [(x - math.copysign(h, x + d * mid), d) for x, d, h in spans if abs(x + d * mid) > h]
        den = sum(d * d for x, d in outer)
        t = max(lo, min(hi, -sum(x*d for x, d in outer) / den)) if den else lo
        if sum((x + d*t)**2 for x, d in outer) < radius**2:
            return True
    return False


def check_surfaces(key, rows, boxes):
    # Check bone spans, wrists and palms against each frame of the moving
    # door, seat, trunk and bag. The articulated fingers add 30 more spans.
    if key not in ("front", "front_right", "trunk"):
        return
    for n, row in enumerate(rows):
        for box in boxes:
            if box["shape"] != "box":
                continue
            at, size, front, up = box["frames"][min(n, len(box["frames"]) - 1)]
            front, up = (rig.unit(v) for v in (front, up))
            axes = rig.unit(rig.cross(front, up)), front, up
            half = [s / 2 for s in size]

            def local(p):
                delta = rig.add(p, at, -1)
                return [rig.dot(delta, axis) for axis in axes]

            points = [local(p) for p in row[:21]]
            for i, j, radius in BODY:
                if intersects(points[i], points[j], half, radius):
                    raise AssertionError((key, n, i, j, "body in reference object", box["color"], at))
            for side, wrist in enumerate((6, 9)):
                if any(abs(x) > h + 205 for x, h in zip(points[wrist], half)):
                    continue
                start = 21 + side * 20
                for i in range(start, start + 20, 4):
                    hand = [local(p) for p in row[i:i + 4]]
                    for a, b in zip(hand, hand[1:]):
                        if intersects(a, b, half, 2):
                            raise AssertionError((key, n, side, i, "finger in reference object", box["color"], at))


def measurements(name, frames):
    # Detect a collapsed back, exploding joint, mirrored door or discontinuity
    # after *composing* the whole body, including the separate spine root.
    heights = [row[3][2] - row[0][2] for row in frames]
    step = max(math.dist(a[j], b[j]) for a, b in zip(frames, frames[1:]) for j in (0, 3, 6, 9, 12, 15))
    assert min(heights) >= 150, (name, "collapsed torso", min(heights))
    assert step < 120, (name, "joint jump in mm", step)
    for row in frames:
        if name.endswith("_you"):
            # In these eight scenes the officer walks or stands. Feet must
            # stay on their own side even at the mirrored passenger door.
            right = rig.unit(rig.add(row[13][:2], row[10][:2], -1))
            spacing = rig.dot(right, rig.add(row[15][:2], row[12][:2], -1))
            low_ankle, high_ankle = sorted((row[12][2], row[15][2]))
            assert spacing >= 180 and abs(low_ankle + 930) <= 6, (name, "step", spacing, low_ankle)
            assert high_ankle - low_ankle < 54, (name, "high step", high_ankle)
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
        check_hands(clip)
        tracks[name] = poses(clip, path[0], rig.SCALE["y" if name.endswith("_you") else "t"])
        maximum[name] = measurements(name, tracks[name])
    left, right = tracks["own_front_you"], tracks["own_front_right_you"]
    assert len(left) == len(right)
    gap = max(math.dist((-a[j][0], *a[j][1:]), b[k])
              for a, b in zip(left, right) for j, k in ((0, 0), (6, 9), (9, 6), (12, 15), (15, 12)))
    print(f"LFR front-door reflection, peak difference {gap:.1f} mm")
    assert gap <= 30, ("left/right search", gap)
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
        check_contact(key, tracks[mine], tools)
        check_surfaces(key, tracks[mine], boxes)
        assert all(len(b["frames"]) in (1, count) for b in boxes), (key, "prop timing")
        rows.append(dict(id=key, label=label, me=mine, other=other, samples=samples, boxes=boxes, tools=tools))
        assert all(0 <= round(sec * 30) < count for sec in samples)
    assert used == set(paths)
    payload = json.dumps(dict(tracks=tracks, peak=maximum, scenes=rows), separators=(",", ":"))
    template = (HERE / "clip-review.html").read_text(encoding="utf-8")
    assert template.count("__LFR_DATA__") == 1 and "<" not in payload
    out.parent.mkdir(exist_ok=True, parents=True)
    out.write_text(template.replace("__LFR_DATA__", payload), encoding="utf-8")
    print(f"LFR preview covers {len(rows)} scenes, {len(used)} clips, {sum(len(tracks[k]) for k in used)} frames")


if __name__ == "__main__":
    review(*(Path(arg) for arg in sys.argv[1:]))
