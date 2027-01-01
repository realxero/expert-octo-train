#!/usr/bin/env python3
"""Turns our own scenes into clips for the game: joint places become turns of the game's joints.

    python3 tools/scene-clips.py DIR --vise VISE --out STREAM   writes STREAM/addon/lfr_own_*.zcd and prints how far hands and feet miss
                                                                --luau writes the paths for the scripts too
    python3 tools/scene-clips.py DIR --check OUT                writes the same movements back as recorder lines, for blender-scenes.py

The skeleton below is measured in the game (the recorder's lines of 2026-12-30), nothing is taken from the game's files.
A joint's x points along the bone. Elbows bend from x to y, knees the other way. The palm is on -z on the right, +z on the left.
How somebody moves over the ground is in the clip too, in the root joint. In the game on 2026-12-31 every clip broke off as soon as
the script put somebody somewhere else while it played. So the game keeps them where they began, and a clip should end there too.
The second recording (2026-12-31) showed what hangs on what: the back does not hang on the hips but on SKEL_Spine_Root next to them.
tools/clip-check.py plays the clips on this skeleton and compares them with that recording.
"""
import argparse
import importlib.util
import json
import math
import os
import subprocess
import sys

FPS = 30
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT_UP = 0.048  # the root joint over the middle of the body, for both
SCALE = {"y": 1.0, "t": 0.973}
NAMES = {"l_arm": "l_upperarm", "l_elbow": "l_forearm", "l_hand": "l_hand", "l_leg": "l_thigh", "l_knee": "l_calf", "l_foot": "l_foot"}


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, file))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def add(a, b, k=1.0):
    return tuple(x + k * y for x, y in zip(a, b))


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def unit(a):
    long = math.sqrt(dot(a, a)) or 1.0
    return tuple(v / long for v in a)


def frame(x, y):
    """Three axes, the second as close to y as it can be. A turn is kept as its three axes."""
    x = unit(x)
    y = unit(add(y, x, -dot(x, y)))
    return (x, y, cross(x, y))


def out_of(f, v):  # from the joint's own axes to the world
    return tuple(sum(f[i][k] * v[i] for i in range(3)) for k in range(3))


def times(f, g):  # g is seen by f
    return tuple(out_of(f, a) for a in g)


def seen(f, g):  # g as f sees it
    return tuple(tuple(dot(axis, a) for axis in f) for a in g)


def quat(f):
    m = [[f[c][r] for c in range(3)] for r in range(3)]
    t = m[0][0] + m[1][1] + m[2][2]
    if t > 0:
        s = math.sqrt(t + 1) * 2
        return [(m[2][1] - m[1][2]) / s, (m[0][2] - m[2][0]) / s, (m[1][0] - m[0][1]) / s, s / 4]
    i = max(range(3), key=lambda n: m[n][n])
    j, k = (i + 1) % 3, (i + 2) % 3
    s = math.sqrt(1 + m[i][i] - m[j][j] - m[k][k]) * 2
    q = [0.0] * 4
    q[i], q[j], q[k], q[3] = s / 4, (m[j][i] + m[i][j]) / s, (m[k][i] + m[i][k]) / s, (m[k][j] - m[j][k]) / s
    return q


def matrix(q):
    x, y, z, w = q
    return ((1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w)),
            (2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w)),
            (2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y)))


def blend(f, g, p):
    a, b = quat(f), quat(g)
    if dot(a, b) < 0:
        b = [-v for v in b]
    return matrix(unit([u + (v - u) * p for u, v in zip(a, b)]))


def pitched(deg):  # a joint of the back: x up, leaning ahead by deg, y ahead
    a = math.radians(deg)
    return ((0, math.sin(a), math.cos(a)), (0, math.cos(a), -math.sin(a)), (-1, 0, 0))


BODY = ((1, 0, 0), (0, 1, 0), (0, 0, 1))  # right, ahead, up
# How each joint is turned in somebody who stands, seen by the body. The two sides mirror each other.
STAND = {"pelvis": ((0, 0, -1), (0, 1, 0), (1, 0, 0)), "spine0": pitched(5), "spine1": pitched(-7), "spine2": pitched(-11),
         "spine3": pitched(-14), "spine4": pitched(-1), "spine5": pitched(20), "spine6": pitched(33), "neck0": pitched(31),
         "neck1": pitched(21), "neck2": pitched(14), "head": pitched(0), "spine_root": pitched(0)}
SHARE = {"spine_root": 0.0, "spine0": 0.2, "spine1": 0.45, "spine2": 0.7, "spine3": 0.9, "spine4": 1.0, "spine5": 1.0, "spine6": 1.0}  # of a lean, how much each has
NOD = {"neck0": 0.1, "neck1": 0.3, "neck2": 0.55}  # and of the way the head turns
RIGHT = {"clavicle": frame((0.98, -0.18, -0.03), (0.18, 0.98, -0.05)), "foot": frame((0.2, 0.86, -0.43), (0.1, 0.42, 0.9))}
# Where a joint sits, seen by the one before it: (right side; the left has the other z)
PLACE = {"pelvis": (0, 0, 0), "spine_root": (0, 0, 0), "spine0": (0.003, -0.012, 0), "spine1": (0.060, 0, 0), "spine2": (0.065, 0, 0), "spine3": (0.069, 0, 0),
         "spine4": (0.081, 0, 0), "spine5": (0.102, 0, 0), "spine6": (0.112, 0, 0), "neck0": (0, 0, 0), "neck1": (0.047, 0, 0),
         "neck2": (0.045, 0, 0), "head": (0.048, 0, 0), "clavicle": (-0.037, 0.064, -0.026), "upperarm": (0.172, 0, 0), "forearm": (0.308, 0, 0),
         "hand": (0.266, 0, 0), "thigh": (0.101, 0.022, 0.096), "calf": (0.458, 0, 0), "foot": (0.436, 0, 0)}
BACK = ["spine_root", "spine0", "spine1", "spine2", "spine3", "spine4", "spine5", "spine6"]
NECK = ["spine6", "neck0", "neck1", "neck2"]
PARENT = {"pelvis": "root", "spine_root": "root", **dict(zip(BACK[1:], BACK)), **dict(zip(NECK[1:], NECK)), "head": "neck2"}
for _s in "lr":
    PARENT |= {f"{_s}_clavicle": "spine6", f"{_s}_upperarm": f"{_s}_clavicle", f"{_s}_forearm": f"{_s}_upperarm", f"{_s}_hand": f"{_s}_forearm",
               f"{_s}_thigh": "pelvis", f"{_s}_calf": f"{_s}_thigh", f"{_s}_foot": f"{_s}_calf"}
# How a joint is turned when a clip says nothing about it, seen by the one before it: measured
REST = {"spine_root": (0, -0.7071, 0, 0.7071), "spine4": (0, 0, 0.1168, 0.9932), "spine5": (0, 0, 0.2015, 0.9795), "spine6": (0, 0, 0.1122, 0.9937),
        "neck0": (0, 0, 0, 1), "neck1": (0, 0, -0.0906, 0.9959), "neck2": (0, 0, -0.0737, 0.9973)}
# The fingers of the right hand while it hangs loose, measured: thumb first, three joints each
LOOSE = [[(-0.01, 0.17, 0.24, 0.95), (0.02, 0, -0.15, 0.99), (0, 0, -0.15, 0.99)],
         [(0.68, 0.08, 0.06, 0.73), (0.12, -0.12, -0.23, 0.96), (0, -0.02, -0.2, 0.98)],
         [(0.71, 0.01, -0.01, 0.71), (0.09, -0.01, -0.31, 0.95), (0, -0.01, -0.24, 0.97)],
         [(0.77, -0.01, -0.1, 0.63), (-0.01, 0.03, -0.25, 0.97), (0.01, 0.01, -0.3, 0.95)],
         [(0.84, -0.07, -0.14, 0.51), (-0.06, 0.01, -0.26, 0.96), (-0.01, 0.02, -0.3, 0.95)]]


# The hand axes point along the fingers (x), to the thumb (y) and out of
# the back of the right hand (z). Offsets are the LFR preview rig in metres.
PEN = (0.115, 0.055, -0.015)
FINGER = [[(0.010, 0.040, -0.017), (0.055, 0, 0), (0.034, 0, 0)], [(0.013, 0.029, -0.006), (0.073, 0, 0), (0.048, 0, 0)],
          [(0.016, 0.006, -0.009), (0.070, 0, 0), (0.050, 0, 0)], [(0.014, -0.015, -0.009), (0.065, 0, 0), (0.048, 0, 0)],
          [(0.011, -0.036, -0.015), (0.062, 0, 0), (0.038, 0, 0)]]
TIP = 0.024


def rx(a):
    c, s = math.cos(a), math.sin(a)
    return ((1, 0, 0), (0, c, s), (0, -s, c))


def ry(a):
    c, s = math.cos(a), math.sin(a)
    return ((c, 0, -s), (0, 1, 0), (s, 0, c))


def rz(a):
    c, s = math.cos(a), math.sin(a)
    return ((c, s, 0), (-s, c, 0), (0, 0, 1))


# Deltas from the measured relaxed right hand in degrees. Keep the long
# bones in the palm nearly still. The two outer joints hinge on one axis.
# The thumb pad opposes the side of the index across the pencil shaft.
PENCIL = ((-16, -1, -11, -4), (3.5, 7.5, 16, -48), (0, -2, -17, -22),
          (0, -3, -23, -27), (1, -4, -27, -29))
TESTER = ((30, 2, -30, -35), (-3, 5, -3, -48), (0, 10, -5, -38),
          (-0.5, 1, -8, -48), (4, 5.5, -28, -48))


def holding(f, offsets):
    a, b, c, d = map(math.radians, offsets)
    rotations = (times(ry(a), rz(b)), rz(c), rz(d))
    return [quat(times(matrix(unit(q)), delta)) for q, delta in zip(LOOSE[f], rotations)]


def working(name, t):
    # Open the hand just before touching a surface, relax between passes.
    windows = {
        "own_patdown": ((1.2, 6.65), (8.0, 11.0), (13.2, 16.25)),
        "own_frisk": ((1.1, 4.35), (5.35, 7.9), (9.6, 12.15)),
        "own_front": ((2.65, 10.8),),
        "own_trunk": ((2.1, 4.65), (5.12, 10.1)),
    }
    return max((soft((t - a) / 0.52) * soft((b - t) / 0.42) for a, b in windows.get(name, ())), default=0)


def finger_tracks(name, who, moments):
    for side, sign in (("r", 1), ("l", -1)):
        grip = {"own_eye": PENCIL, "own_breath": TESTER}.get(name) if who == "y" and side == "r" else None
        for f, loose in enumerate(LOOSE):
            joints = holding(f, grip[f]) if grip else loose
            for k, q in enumerate(joints):
                x, y, z, w = unit(q)
                base = (x * sign, y * sign, z, w)
                keys = [base]
                if not grip and f and k:
                    # The little finger follows the index. Share the curl
                    # across both hinges. Keep the measured knuckle axes.
                    keys = []
                    for t, _, _, _ in moments:
                        delay = 0.036 * (f - 1) + (0.065 if side == "l" else 0)
                        contact = working(name, t - delay) if who == "y" else 0
                        drift = soft(t / 0.8) * soft((moments[-1][0] - t) / 0.8) * wander(t, f * 0.37 + sign)
                        bend = 1 - (0.82 - 0.025 * f) * contact + 0.10 * drift
                        # Keep the smaller sideways components, change the
                        # hinge angle only. Write unit quaternions even for
                        # a nearly straight finger.
                        a = math.atan2(z, w) * bend
                        r = math.sqrt(max(0, 1 - x*x - y*y))
                        keys.append((base[0], base[1], r * math.sin(a), r * math.cos(a)))
                yield {"bone": f"skel_{side}_finger{f}{k}", "kind": "boneRotation",
                       "keyframes": [[round(v, 6) for v in p] for p in keys]}


def place_of(name):
    off = PLACE[name if name in PLACE else name.split("_")[-1]]
    return (off[0], off[1], -off[2]) if name.startswith("l_") else off


def mirror(f):  # the same joint on the other side
    m = lambda v: (-v[0], v[1], v[2])
    return (m(f[0]), m(f[1]), tuple(-v for v in m(f[2])))


def limb(root, end, one, two, near, flip):
    """Two bones from root to end, the middle joint on the side of near. Their axes, and where the end really gets."""
    way = add(end, root, -1)
    far = max(min(math.sqrt(dot(way, way)), (one + two) * 0.999), abs(one - two) + 0.02)
    ahead = unit(way)
    along = (one ** 2 - two ** 2 + far ** 2) / (2 * far)
    off = math.sqrt(max(one ** 2 - along ** 2, 0))
    pole = add(near, root, -1)
    side = unit(add(pole, ahead, -dot(pole, ahead)))
    middle = add(add(root, ahead, along), side, off)
    got = add(root, ahead, far)
    y = side if flip else tuple(-v for v in side)  # a knee is on the side of y, an elbow on the other
    return frame(add(middle, root, -1), y), frame(add(got, middle, -1), y), middle, got


def angle(a, b):
    return (a - b + math.pi) % (2 * math.pi) - math.pi


def hand_angles(fore, palm, sign):
    """Resolve the intended palm into forearm roll, deviation and wrist bend.

    Mirror the movement into right-hand coordinates. Decompose around X, Z,
    then Y so pronation happens on the forearm, never as a spinning wrist.
    These are deliberately conservative animation limits for the LFR rig.
    """
    if not palm:
        return -12.0, -6.0, 6.0
    if isinstance(palm[0], tuple):
        # A prop defines a complete frame. Preserve its orientation whenever
        # the grip allows it, especially while the mouthpiece is in use.
        want = frame(palm[1], cross(tuple(-sign * v for v in palm[0]), palm[1]))
        x, y, z = seen(fore, want)
        roll = math.atan2(sign * y[2], y[1])
        dev = math.asin(max(-1, min(1, -y[0])))
        flex = math.atan2(sign * z[0], x[0])
    else:
        # At full reach a tiny change in the closest surface used to turn
        # the hand inside out. Prefer a neutral roll when that surface is
        # directly in front of the wrist, or behind the back of the hand.
        x, y, z = (dot(palm, axis) for axis in fore)
        roll = math.atan2(y - 0.05, max(0.24, -sign * z))
        dev = -0.08
        flex = -math.atan2(x, max(0.55, math.hypot(y, z)))
    return (max(-76.0, min(68.0, math.degrees(roll))),
            max(-29.0, min(16.0, math.degrees(dev))),
            max(-44.0, min(36.0, math.degrees(flex))))


def settle_hands(bodies, moments):
    """Work in angle space *before* composing and rounding joint tracks."""
    for side, sign in (("l", -1), ("r", 1)):
        arm, hand = f"{side}_forearm", f"{side}_hand"
        angles = []
        for body, (t, _, _, _) in zip(bodies, moments):
            roll, dev, flex = body.angles[side]
            if not body.palms.get(side):
                idle = soft(t) * soft(moments[-1][0] - t)
                roll += 4 * idle * wander(t, 2.3 * sign)
                dev += 2 * idle * wander(t, sign)
                flex += 3 * idle * wander(t, 1.4 * sign)
            angles.append((roll, dev, flex))
        # A search crosses from sleeve to torso to leg. Give the forearm
        # time to turn before contact without averaging opposite quaternions.
        curves = [smooth(smooth(col, n), n) for col, n in zip(zip(*angles), (7, 5, 5))]
        for body, values in zip(bodies, zip(*curves)):
            roll, dev, flex = map(math.radians, values)
            fore = times(body.turned[arm], rx(sign * roll))
            body.put(arm, body.parent[arm], fore)
            body.put(hand, arm, times(fore, times(rz(dev), ry(sign * flex))))


class Body:
    """Joint places of one moment (seen by the place on the ground somebody stands at) to turned joints."""

    def __init__(self, who, j, turn, gaze, palms):
        k = SCALE[who]
        self.k = k
        c, s = math.cos(turn), math.sin(turn)
        level = ((c, s, 0), (-s, c, 0), (0, 0, 1))
        right = unit(add(j["r_leg"], j["l_leg"], -1))
        mid = tuple((a + b) / 2 for a, b in zip(j["l_arm"], j["r_arm"]))
        up = unit(add(mid, j["pelvis"], -1))
        across = unit(add(j["r_arm"], j["l_arm"], -1))
        up = unit(add(up, across, -dot(up, across)))
        ahead = cross(up, across)
        tilt = math.radians(2.7)  # somebody who stands straight has the shoulders a little behind the hips
        ahead, up = (add(tuple(v * math.cos(tilt) for v in ahead), up, -math.sin(tilt)),
                     add(tuple(v * math.cos(tilt) for v in up), ahead, math.sin(tilt)))
        chest = (across, ahead, up)
        hips = (right, unit(cross((0, 0, 1), right)), (0, 0, 1))
        hips = blend(hips, chest, 0.35)  # in a deep bend the hips lean too
        self.turned, self.at, self.parent = {}, {}, {}
        self.palms, self.angles = palms, {}
        self.put("pelvis", None, times(hips, STAND["pelvis"]), j["pelvis"])
        self.put("spine_root", None, times(level, STAND["spine_root"]), j["pelvis"])
        for before, name in zip(BACK, BACK[1:]):
            self.put(name, before, times(blend(hips, chest, SHARE[name]), STAND[name]))
        for side, sign in (("l", -1), ("r", 1)):
            own = (lambda f: f) if sign > 0 else mirror
            clavicle = f"{side}_clavicle"
            wrist, elbow = j[f"{side}_hand"], j[f"{side}_elbow"]
            calm = times(chest, own(RIGHT["clavicle"]))
            self.put(clavicle, "spine6", calm)
            # a far reach takes the shoulder along: the more the arm is stretched, the more the collarbone turns to the hand
            far = math.dist(self.reach(clavicle, f"{side}_upperarm"), wrist) / ((0.308 + 0.266) * k)
            along = SHOULDER * soft((far - 0.75) / 0.35)
            self.put(clavicle, "spine6", frame(add(calm[0], unit(add(wrist, self.at[clavicle], -1)), along), calm[1]))
            root = self.reach(clavicle, f"{side}_upperarm")
            upper, fore, middle, got = limb(root, wrist, 0.308 * k, 0.266 * k, elbow, False)
            self.put(f"{side}_upperarm", clavicle, upper)
            self.put(f"{side}_forearm", f"{side}_upperarm", fore)
            self.angles[side] = hand_angles(fore, palms.get(side), sign)
            self.put(f"{side}_hand", f"{side}_forearm", fore)
            self.miss = max(getattr(self, "miss", 0), math.dist(got, wrist))
            root = self.reach("pelvis", f"{side}_thigh")
            thigh, calf, _, got = limb(root, j[f"{side}_foot"], 0.458 * k, 0.436 * k, j[f"{side}_knee"], True)
            self.put(f"{side}_thigh", "pelvis", thigh)
            self.put(f"{side}_calf", f"{side}_thigh", calf)
            heel = max(0.0, 0.5 - max(0.0, -calf[0][2])) * 1.2  # on a knee: the heel comes up
            flat = times(level, own(RIGHT["foot"]))
            foot = frame(add(flat[0], (0, 0, 1), -heel), add(flat[1], level[1], heel))
            self.put(f"{side}_foot", f"{side}_calf", foot)
            self.slip = max(getattr(self, "slip", 0), math.dist(got, j[f"{side}_foot"]))
        head = j["head"]
        look = unit(add(gaze, head, -1)) if gaze else unit(add(chest[1], level[1]))
        turn_, nod = math.atan2(dot(look, chest[0]), dot(look, chest[1])), math.asin(max(-1, min(1, dot(look, chest[2]))))
        turn_, nod = max(-0.9, min(0.9, turn_)), max(-0.7, min(0.7, nod))
        way = out_of(chest, (math.sin(turn_) * math.cos(nod), math.cos(turn_) * math.cos(nod), math.sin(nod)))
        side = unit(cross(way, chest[2]))
        look = (cross(side, way), way, tuple(-v for v in side))
        for before, name in zip(NECK, NECK[1:]):
            still = times(chest, STAND[name])
            self.put(name, before, blend(still, times((side, way, cross(side, way)), STAND[name]), NOD[name]))
        self.put("head", "neck2", look)

    def reach(self, parent, name):
        return add(self.at[parent], out_of(self.turned[parent], tuple(v * self.k for v in place_of(name))))

    def put(self, name, parent, turned, at=None):
        self.parent[name] = parent
        self.turned[name] = turned
        self.at[name] = at or self.reach(parent, name)

    def local(self, name):
        parent = self.parent[name]
        return quat(seen(self.turned[parent] if parent else BODY, self.turned[name]))


def read(path):
    """The moments of a scene: {"y": [(seconds, joints, place, turn)], "t": ...}"""
    order = ["pelvis", "spine", "neck", "head", "l_arm", "l_elbow", "l_hand", "r_arm", "r_elbow", "r_hand", "l_leg", "l_knee",
             "l_foot", "r_leg", "r_knee", "r_foot"]
    out = {"y": [], "t": []}
    for line in open(path, encoding="utf-8"):
        if line[:6] in ("rec: y", "rec: t") and line[6] in "12":
            head, place, joints = line[5:].split("|")
            v = [float(n) / 1000 for n in joints.split()]
            put = [tuple(v[i:i + 3]) for i in range(0, 24, 3)]
            if line[6] == "1":
                p = [float(n) / 1000 for n in place.split()]
                out[line[5]].append([float(head.split()[1]) / 1000, dict(zip(order, put)), tuple(p[:2]), p[3]])
            else:
                out[line[5]][-1][1].update(zip(order[8:], put))
        elif line.startswith("rec: p"):
            middle, ahead, left = (tuple(float(n) / 1000 for n in part.split()) for part in line.split("|")[1:])
            out["y"][-1][1]["thing"] = unit(add(ahead, middle, -1)), unit(add(left, middle, -1))
    return out


def smooth(values, reach):
    """Each one the mean of its neighbours, so that nothing jerks."""
    out = []
    for n in range(len(values)):
        w = min(reach, n, len(values) - 1 - n)
        part = values[n - w:n + w + 1]
        out.append(sum(part) / len(part))
    return out


FREE = {"own_patdown", "own_eye", "own_eye_drunk", "own_breath"}  # here the driver's hands touch nothing
SHOULDER = 0.35  # how far a collarbone follows a stretched arm
# How much of the small movements below each scene takes: (you, them). Little where a hand has to stay on somebody or at a mouth.
LIFE = {"own_patdown": (1.0, 0.35), "own_frisk": (0.7, 0.25), "own_front": (0.6, 0), "own_trunk": (0.9, 0), "own_eye": (0.6, 0.5),
        "own_eye_drunk": (0.6, 0.3), "own_breath": (0.35, 0.15), "own_cuff": (0.4, 0.2)}


def soft(p):
    p = max(0.0, min(1.0, p))
    return p * p * (3 - 2 * p)


def wander(t, seed):
    """Slow and never quite the same twice, between -1 and 1."""
    return 0.5 * math.sin(t * 0.83 + seed) + 0.3 * math.sin(t * 1.37 + 2.1 * seed) + 0.2 * math.sin(t * 2.23 + 3.7 * seed)


def alive(name, who, moments):
    """What nobody who stands and works leaves out: the weight goes over the foot that stays down, the shoulders turn and sink
    towards the hand that reaches, a little ahead of it, and nobody is ever quite still. Hands and feet stay where they are,
    arms and legs are worked out again later. It begins and ends with nothing, so the place somebody stands at is the same."""
    much = LIFE.get(name, (0, 0))["yt".index(who)]
    if not much or len(moments) < 2 * FPS:
        return moments
    seed, end, k = 1.3 if who == "y" else 4.1, moments[-1][0], SCALE[who]
    lifts, reach, dips = [], [], []
    for _, j, _, turn in moments:
        c, s = math.cos(turn), math.sin(turn)
        lifts.append(max(-1.0, min(1.0, (j["r_foot"][2] - j["l_foot"][2]) / 0.05)))
        off = {h: add(j[f"{h}_hand"], j[f"{h}_arm"], -1) for h in "lr"}
        ahead = {h: -s * v[0] + c * v[1] for h, v in off.items()}
        reach.append(max(-1.0, min(1.0, (ahead["r"] - ahead["l"]) / 0.4)))
        dips.append(max(-1.0, min(1.0, (off["l"][2] - off["r"][2]) / 0.4)))
    for _ in range(2):
        lifts, reach, dips = smooth(lifts, 5), smooth(reach, 7), smooth(dips, 7)
    out = []
    for n, (t, j, at, turn) in enumerate(moments):
        on = much * soft(t / 1.2) * soft((end - t) / 1.2)
        c, s = math.cos(turn), math.sin(turn)
        soon = min(n + 3, len(moments) - 1)
        side = on * (-0.028 * lifts[soon] + 0.009 * wander(t, seed))
        ahead = on * 0.006 * wander(t, seed + 1.7)
        j = dict(j)
        move = [c * side - s * ahead, s * side + c * ahead, -0.004 * on]
        for h in "lr":  # not further from a foot than the leg is long
            hip, foot = add(j[f"{h}_leg"], move), j[f"{h}_foot"]
            flat, leg = math.hypot(hip[0] - foot[0], hip[1] - foot[1]), (0.458 + 0.436) * k * 0.995
            if flat < leg:
                move[2] = min(move[2], move[2] + foot[2] + math.sqrt(leg ** 2 - flat ** 2) - hip[2])
        move[2] = max(move[2], -0.03)
        for part in ("pelvis", "spine", "neck", "head", "l_arm", "r_arm", "l_leg", "r_leg"):
            j[part] = add(j[part], move)
        for h, sign in (("l", -1), ("r", 1)):  # a hand that hangs, or is held out in the air, goes along with the body
            off = add(j[f"{h}_hand"], j["pelvis"], -1)
            own = (c * off[0] + s * off[1] - sign * 0.26, c * off[1] - s * off[0] - 0.05, off[2] + 0.15)
            free = 1.0 if name in FREE and who == "t" else soft(1.5 - math.hypot(*own) / 0.12)
            sag = 0.012 * wander(t * 0.7, seed + sign) - 0.018 * (0.5 - 0.5 * math.cos(t * math.tau / 7)) * (name == "own_patdown" and who == "t")
            j[f"{h}_hand"] = add(j[f"{h}_hand"], (move[0] + free * on * 0.012 * wander(t, seed + 4 + sign), move[1] + on * 0.010 * wander(t, seed + 6 + sign), on * sag / max(much, 0.3)), free)
        breath = on * 0.005 * math.sin(t * math.tau * 0.27 + seed)
        yaw = on * (0.16 * reach[soon] + 0.03 * wander(t, seed + 0.6))
        roll = on * (0.09 * dips[soon] + 0.012 * wander(t, seed + 2.9))
        middle = tuple((a + b) / 2 for a, b in zip(j["l_arm"], j["r_arm"]))
        up = unit(add(middle, j["pelvis"], -1))
        across = unit(add(j["r_arm"], j["l_arm"], -1))
        front = cross(up, across)
        half = math.dist(j["l_arm"], j["r_arm"]) / 2
        turned = unit(add(add(across, front, math.tan(yaw)), up, -math.tan(roll)))
        middle = add(middle, front, breath)
        j["l_arm"], j["r_arm"] = add(middle, turned, -half), add(middle, turned, half)
        out.append((t, j, at, turn))
    return out


# Which way a palm faces while the hand is at work, and where the fingers point if that matters.
def palms_of(name, who, t, j, other):
    if (name == "own_patdown" and 1.4 < t < 17 or name == "own_frisk" and 1.2 < t < 13) and who == "y" and other:
        out = {}
        for side in "lr":
            at = j[f"{side}_hand"]
            near = min((add(add(other[a], (0, 0, 0)), add(other[b], other[a], -1), n / 8) for a, b in
                        (("pelvis", "neck"), ("l_arm", "l_elbow"), ("l_elbow", "l_hand"), ("r_arm", "r_elbow"), ("r_elbow", "r_hand"),
                         ("l_leg", "l_knee"), ("l_knee", "l_foot"), ("r_leg", "r_knee"), ("r_knee", "r_foot")) for n in range(9)),
                       key=lambda p: math.dist(p, at))
            out[side] = unit(add(near, at, -1))
        return out
    if name == "own_front" and who == "y" and 3.1 < t < 10.6 or name == "own_trunk" and who == "y" and 5.0 < t < 10.0:
        return {"l": (0, 0, -1), "r": (0, 0, -1)}
    if name.startswith("own_eye") and who == "y":
        # Follow the authored lateral sweep with the forearm. The pencil
        # remains between the same two fingers when the arm drops.
        up, left = j["thing"]
        return {"r": (left, cross(left, up))}
    if name == "own_breath" and who == "y":
        return {"r": (j["thing"][1], j["thing"][0])}  # the palm to the left, the hand along the tube
    if name == "own_trunk" and who == "y" and 2.4 < t <= 5.0:
        return {"l": (1, 0, 0), "r": (-1, 0, 0)}
    return {}


def gaze_of(name, who, t, j, other):
    if who == "t" and name in ("own_patdown", "own_frisk") and other:
        # they look ahead, and now and then a little to the side on which somebody is busy
        busy = max(-1.0, min(1.0, (other["head"][0] - j["head"][0]) / 0.3))
        return add(j["head"], (0.55 * busy + 0.16 * wander(t, 5.3), 2.0, -0.12 + 0.10 * wander(t, 0.4)))
    if who == "t":
        return add(other["head"], (0, 0, 0)) if name in ("own_eye", "own_eye_drunk", "own_breath") and other else None
    if name in ("own_eye", "own_eye_drunk", "own_breath", "own_one_leg", "own_walk"):
        return other["head"]
    hands = tuple((a + b) / 2 for a, b in zip(j["l_hand"], j["r_hand"]))
    return hands if 1.5 < t else (other["head"] if other else hands)


def convert(name, moments, others, who):
    """Tracks for one of the two, and how they move over the ground."""
    moments = alive(name, who, [tuple(m) for m in moments])
    others = alive(name, "t" if who == "y" else "y", [tuple(m) for m in others]) if others else others
    turns = [moments[0][3]]
    for m in moments[1:]:
        turns.append(turns[-1] + angle(m[3], turns[-1]))
    moments = [(t, dict(j), at, turn) for t, j, at, turn in moments]
    for bent, one, two in (("l_elbow", "l_arm", "l_hand"), ("r_elbow", "r_arm", "r_hand"), ("l_knee", "l_leg", "l_foot"), ("r_knee", "r_leg", "r_foot")):
        # where an elbow points changes slowly, also when the arm is nearly straight for a moment
        out = []
        for _, j, _, turn in moments:
            way = unit(add(j[two], j[one], -1))
            off = add(j[bent], j[one], -1)
            out.append(unit(add(off, way, -dot(off, way))))
        for _ in range(3):
            out = [unit(q) for q in zip(*(smooth([v[i] for v in out], 10) for i in range(3)))]
        for (_, j, _, _), v in zip(moments, out):
            j[bent] = add(tuple((a + b) / 2 for a, b in zip(j[one], j[two])), v, 0.3)
    if who == "y" and name in ("own_breath", "own_eye", "own_eye_drunk"):
        # Let the working elbow come away from the ribs as a tool rises.
        # Swivel the pole around the shoulder-to-wrist axis, preserving the
        # hand target and both bone lengths. Lead the reach on the way up.
        eye = name != "own_breath"
        for t, j, _, _ in moments:
            weight = (soft((t - 0.55) / 0.92) * soft((15.65 - t) / 1.0) if eye else
                      soft((t - 2.1) / 0.94) * soft((9.37 - t) / 1.0))
            a = math.radians(-38 if eye else -20) * weight
            arm = j["r_arm"]
            axis = unit(add(j["r_hand"], arm, -1))
            v = add(j["r_elbow"], arm, -1)
            side = add(v, axis, -dot(v, axis))
            j["r_elbow"] = add(add(j["r_elbow"], side, math.cos(a) - 1), cross(axis, side), math.sin(a))
    bodies = []
    ground = []
    gazes = []
    for n, (t, j, at, _) in enumerate(moments):
        other = others[n][1] if others else None
        gazes.append(gaze_of(name, who, t, j, other))
    if gazes[0] and all(gazes):
        gazes = list(zip(*(smooth([g[i] for g in gazes], 12) for i in range(3))))
    for n, (t, j, at, _) in enumerate(moments):
        other = others[n][1] if others else None
        turn = turns[n]
        bodies.append(Body(who, j, turn, gazes[n], palms_of(name, who, t, j, other)))
        ground.append((t, j["pelvis"][0], j["pelvis"][1], turn))
    settle_hands(bodies, moments)
    tracks = {}
    for n, b in enumerate(bodies):
        c, s = math.cos(turns[n]), math.sin(turns[n])
        level = ((c, s, 0), (-s, c, 0), (0, 0, 1))
        for part in b.turned:
            q = quat(seen(level, b.turned[part])) if b.parent[part] is None else b.local(part)
            keys = tracks.setdefault(part, [])
            if keys and dot(keys[-1], q) < 0:
                q = [-v for v in q]
            keys.append([round(v, 5) for v in q])
    # The head leads the gaze gradually.
    for part, reach in (("head", 10), ("neck0", 10), ("neck1", 10), ("neck2", 10)):
        for _ in range(2):
            parts = [smooth([q[i] for q in tracks[part]], reach) for i in range(4)]
            tracks[part] = [[round(v, 5) for v in unit(q)] for q in zip(*parts)]
    up = [m[1]["pelvis"][2] + 1.0 * (1 - SCALE[who]) for m in moments]  # over the middle of their own body
    for m, z in zip(moments, up):
        assert -1 < z < 1, (name, who, m[0], z)
    x, y, turn = ground[0][1:]
    c, s = math.cos(turn), math.sin(turn)
    way = [((g[1] - x) * c + (g[2] - y) * s, (g[2] - y) * c - (g[1] - x) * s) for g in ground]
    out = [{"bone": "skel_root", "kind": "boneTranslation", "keyframes": [[round(a, 4), round(b, 4), round(z, 4)] for (a, b), z in zip(way, up)]},
           {"bone": "skel_root", "kind": "boneRotation", "keyframes": [[0, 0, round(math.sin((g[3] - turn) / 2), 5), round(math.cos((g[3] - turn) / 2), 5)] for g in ground]}]
    out += [{"bone": "skel_" + part, "kind": "boneRotation", "keyframes": keys} for part, keys in sorted(tracks.items())]
    out.extend(finger_tracks(name, who, moments))
    return out, ground, bodies


def text(p):
    return " ".join(str(round(v * 1000)) for v in p)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("folder", help="own_*.log written at 30 moments a second (LFR_HERTZ=30)")
    p.add_argument("--only", nargs="*")
    p.add_argument("--clips", nargs="*", help="only these clips, such as own_eye_you")
    p.add_argument("--vise")
    p.add_argument("--out")
    p.add_argument("--luau")
    p.add_argument("--check")
    a = p.parse_args()
    clips, paths, looks = [], {}, {}
    for file in sorted(os.listdir(a.folder)):
        name = file[:-4]
        if not file.startswith("own_") or not file.endswith(".log") or a.only and name not in a.only:
            continue
        path = os.path.join(a.folder, file)
        both = read(path)
        made = {}
        if name == "own_front":  # the driver's side; the other one is its mirror image
            jobs = [(name + "_you", "y", both["y"], []), (name + "_right_you", "y", swapped(both["y"]), [])]
        else:
            jobs = [(f"{name}_{'you' if who == 'y' else 'them'}", who, both[who], both[other]) for who, other in (("y", "t"), ("t", "y")) if both[who]]
        for title, who, mine, others in jobs:
            if not a.clips or title in a.clips:
                tracks, ground, bodies = convert(name, mine, others, who)
                made.setdefault(who, bodies)
                # Save room for moving finger joints within the VISE limit.
                # The offline tests decode every track and bound precision loss.
                bits = 9 if len(mine) > 500 else 10 if len(mine) > 410 else 12
                clips.append({"name": title, "fps": FPS, "frames": len(mine), "tracks": tracks, "bits": bits})
                paths[title], looks[title] = ground, looks_of(ground, bodies, who)
                hand, foot = max(b.miss for b in bodies), max(b.slip for b in bodies)
                print(f"{clips[-1]['name']}: {len(bodies) / FPS:.1f} s, hands miss at most {hand * 100:.1f} cm, feet {foot * 100:.1f} cm")
        if a.check:
            write_check(path, os.path.join(a.check, file), both, made)
    if a.luau:
        write_luau(a.luau, clips, paths, looks)
    if a.out:  # a dictionary for each clip: VISE writes them up to 64 KB
        os.makedirs(a.out, exist_ok=True)
        tools = os.path.join(a.vise, "scripts", "stream-anim")
        for clip in clips:
            spec = os.path.join(a.out, f"lfr_{clip['name']}.vanim.json")
            with open(spec, "w", encoding="utf-8") as f:
                json.dump({"dict": "lfr_" + clip["name"], "fps": FPS, "clips": [{**clip, "root_space": "native"}]}, f)
            subprocess.run([sys.executable, "-I", os.path.join(tools, "zcd_write.py"), "--spec", spec, "--out", a.out], check=True)
        with open(os.path.join(a.out, "paths.json"), "w", encoding="utf-8") as f:
            json.dump(paths, f)


def swapped(moments):
    """The same moments, left and right changed: for the other side of a car."""
    side = {"l": "r", "r": "l"}
    return [(t, {(side[k[0]] + k[1:] if k[1] == "_" else k): (-p[0], p[1], p[2]) for k, p in j.items()}, (-at[0], at[1]), -turn)
            for t, j, at, turn in moments]


def looks_of(ground, bodies, who):
    """Where hands, head and hips are in a clip, seen from where they began, at up to eight moments in which they are calm.
    The scripts compare that with the game."""
    places = []
    x, y, turn = ground[0][1:]
    c, s = math.cos(turn), math.sin(turn)
    for (t, *_), b in zip(ground, bodies):
        row = []
        for joint in ("r_hand", "l_hand", "head", "pelvis"):
            p = b.at[joint]
            dx, dy = p[0] - x, p[1] - y
            row.append((dx * c + dy * s, dy * c - dx * s, p[2] + 1.0 * (1 - SCALE[who])))
        places.append((t, row))
    out, end = [], places[-1][0]
    pace = [max(math.dist(p, q) for p, q in zip(places[max(n - 3, 0)][1], places[min(n + 3, len(places) - 1)][1])) for n in range(len(places))]
    for k in range(8):
        a, b = 0.7 + (end - 1.4) * k / 8, 0.7 + (end - 1.4) * (k + 1) / 8
        n = min((n for n, (t, _) in enumerate(places) if a <= t < b), key=lambda n: pace[n])
        if pace[n] < 0.06 and (not out or places[n][0] - out[-1][0] > 0.5):
            out.append((places[n][0], places[n][1]))
    return out


def write_luau(target, clips, paths, looks):
    lines = ["--!strict", "-- Made by tools/scene-clips.py, do not change by hand. Our own clips: how long they are, and where somebody stands when one begins:",
             "-- right, ahead (metres) and the turn to the left (radians), seen from the scene's middle.",
             "-- looks: second, then right, ahead and up of the right hand, the left hand, the head and the hips, seen from where they began.",
             "export type Own = { seconds: number, start: { number }, looks: { { number } } }", "", "local clips: { [string]: Own } = {"]
    number = lambda v: f"{round(v, 2) + 0.0:g}"
    for c in clips:
        start = ", ".join(f"{round(v, 3) + 0.0:g}" for v in paths[c["name"]][0][1:])
        lines.append(f"    {c['name']} = {{ seconds = {round((c['frames'] - 1) / FPS, 3):g}, start = {{ {start} }}, looks = {{")
        for t, row in looks[c["name"]]:
            lines.append("        { " + ", ".join(number(v) for v in [t] + [v for p in row for v in p]) + " },")
        lines.append("    } },")
    with open(target, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines + ["}", "", "return clips"]) + "\n")


def write_check(source, target, both, made):
    """The scene again, with the joints as the clips have them."""
    names = ["pelvis", "spine3", None, "head", "l_upperarm", "l_forearm", "l_hand", "r_upperarm", "r_forearm", "r_hand",
             "l_thigh", "l_calf", "l_foot", "r_thigh", "r_calf", "r_foot"]
    os.makedirs(os.path.dirname(target), exist_ok=True)
    with open(target, "w", encoding="utf-8") as f:
        seen_ = {"y": 0, "t": 0}
        for line in open(source, encoding="utf-8"):
            if line[:6] in ("rec: y", "rec: t") and line[6] in "12":
                who, half = line[5], int(line[6]) - 1
                b, m = made[who][seen_[who]], both[who][seen_[who]]
                put = [text(b.at[n]) if n else text(m[1]["neck"]) for n in names]
                head, place, _ = line.rstrip("\n").split("|")
                line = f"{head}|{place}| " + " ".join(put[half * 8:half * 8 + 8]) + "\n"
                seen_[who] += half
            f.write(line)


if __name__ == "__main__":
    main()
