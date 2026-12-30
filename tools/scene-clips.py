#!/usr/bin/env python3
"""Turns our own scenes into clips for the game: joint places become turns of the game's joints.

    python3 tools/scene-clips.py DIR --vise VISE --out STREAM   writes STREAM/addon/lfr_own_*.zcd and prints how far hands and feet miss
                                                                --luau writes the paths for the scripts too
    python3 tools/scene-clips.py DIR --check OUT                writes the same movements back as recorder lines, for blender-scenes.py

The skeleton below is measured in the game (the recorder's lines of 2026-12-30), nothing is taken from the game's files.
A joint's x points along the bone. Elbows bend from x to y, knees the other way. The palm is on -z on the right, +z on the left.
Clips stay on the spot: how somebody moves over the ground is printed as a path, for the script to move them along.
Not known from the recording: what is between the upper back and the head and shoulders. Those are taken as one piece here.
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
         "spine3": pitched(-14), "head": pitched(0)}
SHARE = {"spine0": 0.2, "spine1": 0.45, "spine2": 0.7, "spine3": 1.0}  # of a lean, how much each has
RIGHT = {"clavicle": frame((0.98, -0.18, -0.03), (0.18, 0.98, -0.05)), "foot": frame((0.2, 0.86, -0.43), (0.1, 0.42, 0.9))}
# Where a joint sits, seen by the one before it: (right side; the left has the other z)
PLACE = {"spine0": (-0.003, -0.011, 0), "spine1": (0.060, 0, 0), "spine2": (0.065, 0, 0), "spine3": (0.069, 0, 0),
         "head": (0.387, 0.166, 0), "clavicle": (0.201, 0.103, -0.033), "upperarm": (0.172, 0, 0), "forearm": (0.308, 0, 0),
         "hand": (0.266, 0, 0), "thigh": (0.101, 0.022, 0.096), "calf": (0.458, 0, 0), "foot": (0.436, 0, 0)}
BACK = ["pelvis", "spine0", "spine1", "spine2", "spine3"]
# The fingers of the right hand while it hangs loose, measured: thumb first, three joints each
LOOSE = [[(-0.01, 0.17, 0.24, 0.95), (0.02, 0, -0.15, 0.99), (0, 0, -0.15, 0.99)],
         [(0.68, 0.08, 0.06, 0.73), (0.12, -0.12, -0.23, 0.96), (0, -0.02, -0.2, 0.98)],
         [(0.71, 0.01, -0.01, 0.71), (0.09, -0.01, -0.31, 0.95), (0, -0.01, -0.24, 0.97)],
         [(0.77, -0.01, -0.1, 0.63), (-0.01, 0.03, -0.25, 0.97), (0.01, 0.01, -0.3, 0.95)],
         [(0.84, -0.07, -0.14, 0.51), (-0.06, 0.01, -0.26, 0.96), (-0.01, 0.02, -0.3, 0.95)]]


PEN = (0.115, 0.055, -0.015)  # where the thumb and the first finger hold it, seen by the hand
FINGER = [[(0.010, 0.040, -0.017), (0.055, 0, 0), (0.034, 0, 0)], [(0.013, 0.029, -0.006), (0.073, 0, 0), (0.048, 0, 0)]]
TIP = 0.024


def pinched():
    """The thumb and the first finger bent until their ends meet at the pen, the others curled out of the way."""
    def bent(q, rx, ry, rz):
        f = matrix(unit(q))
        for axis, a in ((0, rx), (1, ry), (2, rz)):
            c, s = math.cos(a), math.sin(a)
            f = times(f, (((1, 0, 0), (0, c, s), (0, -s, c)), ((c, 0, -s), (0, 1, 0), (s, 0, c)), ((c, s, 0), (-s, c, 0), (0, 0, 1)))[axis])
        return f

    out = [None, None] + [[quat(bent(q, 0, 0, -a)) for q, a in zip(LOOSE[f], (0.7, 0.7, 0.5))] for f in (2, 3, 4)]
    for f, side in ((0, 0.005), (1, -0.005)):
        goal = add(PEN, (0, 0, side if f else -side))

        def chain(v):
            return [bent(LOOSE[f][0], 0, v[0], v[1]), bent(LOOSE[f][1], 0, 0, v[2]), bent(LOOSE[f][2], 0, 0, v[3])]

        def cost(v):
            at, turned = (0, 0, 0), BODY
            for q, place in zip(chain(v), FINGER[f]):
                at = add(at, out_of(turned, place))
                turned = times(turned, q)
            return math.dist(add(at, out_of(turned, (TIP, 0, 0))), goal) + 0.002 * sum(a * a for a in v)

        v, step = [0.0] * 4, 0.4
        while step > 0.003:
            better = min(([a + d * (i == n) for n, a in enumerate(v)] for i in range(4) for d in (step, -step)), key=cost)
            better = [max(-1.2, min(0.9, a)) for a in better]
            if cost(better) < cost(v) - 1e-9:
                v = better
            else:
                step /= 2
        out[f] = [quat(q) for q in chain(v)]
        print(f"  finger {f} holds the pen, {cost(v) * 1000:.0f} mm off")
    return out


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
        self.put("pelvis", None, times(hips, STAND["pelvis"]), j["pelvis"])
        for before, name in zip(BACK, BACK[1:]):
            self.put(name, before, times(blend(hips, chest, SHARE[name]), STAND[name]))
        for side, sign in (("l", -1), ("r", 1)):
            own = (lambda f: f) if sign > 0 else mirror
            clavicle = f"{side}_clavicle"
            self.put(clavicle, "spine3", times(chest, own(RIGHT["clavicle"])))
            root = self.reach(clavicle, f"{side}_upperarm")
            wrist, elbow = j[f"{side}_hand"], j[f"{side}_elbow"]
            upper, fore, middle, got = limb(root, wrist, 0.308 * k, 0.266 * k, elbow, False)
            self.put(f"{side}_upperarm", clavicle, upper)
            self.put(f"{side}_forearm", f"{side}_upperarm", fore)
            palm = palms.get(side)
            loose = frame(add(fore[0], fore[1], -0.1), fore[1])
            if palm and isinstance(palm[0], tuple):  # as far as a wrist bends
                want = frame(palm[1], cross(tuple(-sign * v for v in palm[0]), palm[1]))
                off = math.acos(max(-1, min(1, dot(want[0], fore[0]))))
                loose = blend(want, frame(fore[0], want[1]), max(0.0, 1 - 1.1 / off) if off > 0 else 0)
            elif palm:  # the hand lies on something: the palm towards it, bent back as far as a wrist goes
                want = unit(add(palm, unit(add(got, middle, -1)), -dot(palm, fore[0])))
                z = tuple(-sign * v for v in want)
                flat = frame(fore[0], cross(z, fore[0]))
                push = max(-0.7, min(0.9, dot(palm, fore[0])))  # palm ahead of the forearm: fingers go up
                loose = frame(add(flat[0], want, -push), flat[1])
            self.put(f"{side}_hand", f"{side}_forearm", loose)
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
        head = self.reach("spine3", "head")
        look = unit(add(gaze, head, -1)) if gaze else unit(add(chest[1], level[1]))
        turn_, nod = math.atan2(dot(look, chest[0]), dot(look, chest[1])), math.asin(max(-1, min(1, dot(look, chest[2]))))
        turn_, nod = max(-0.9, min(0.9, turn_)), max(-0.7, min(0.7, nod))
        way = out_of(chest, (math.sin(turn_) * math.cos(nod), math.cos(turn_) * math.cos(nod), math.sin(nod)))
        side = unit(cross(way, chest[2]))
        self.put("head", "spine3", (cross(side, way), way, tuple(-v for v in side)))

    def reach(self, parent, name):
        off = PLACE[name.split("_")[-1]]
        if name.startswith("l_"):
            off = (off[0], off[1], -off[2])
        return add(self.at[parent], out_of(self.turned[parent], tuple(v * self.k for v in off)))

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
    return out


def smooth(values, reach):
    """Each one the mean of its neighbours, so that nothing jerks."""
    out = []
    for n in range(len(values)):
        w = min(reach, n, len(values) - 1 - n)
        part = values[n - w:n + w + 1]
        out.append(sum(part) / len(part))
    return out


# Which way a palm faces while the hand is at work, and where the fingers point if that matters.
def palms_of(name, who, t, j, other):
    if name == "own_patdown" and who == "y" and other and 1.4 < t < 17:
        out = {}
        for side in "lr":
            at = j[f"{side}_hand"]
            near = min((add(add(other[a], (0, 0, 0)), add(other[b], other[a], -1), n / 8) for a, b in
                        (("pelvis", "neck"), ("l_arm", "l_elbow"), ("l_elbow", "l_hand"), ("r_arm", "r_elbow"), ("r_elbow", "r_hand"),
                         ("l_leg", "l_knee"), ("l_knee", "l_foot"), ("r_leg", "r_knee"), ("r_knee", "r_foot")) for n in range(9)),
                       key=lambda p: math.dist(p, at))
            out[side] = unit(add(near, at, -1))
        return out
    if name == "own_front" and who == "y" and 2.2 < t < 11.6 or name == "own_trunk" and who == "y" and 5.0 < t < 10.0:
        return {"l": (0, 0, -1), "r": (0, 0, -1)}
    if name == "own_eye" and who == "y" and 0.9 < t < 15.3:
        return {"r": ((-1, 0, 0), (0, 1, 0))}  # the pen upright, the fingers towards the driver
    if name == "own_trunk" and who == "y" and 2.4 < t <= 5.0:
        return {"l": (1, 0, 0), "r": (-1, 0, 0)}
    return {}


def gaze_of(name, who, t, j, other):
    if who == "t":
        return add(other["head"], (0, 0, 0)) if name in ("own_eye", "own_breath") and other else None
    if name in ("own_eye", "own_breath", "own_one_leg", "own_walk"):
        return other["head"]
    hands = tuple((a + b) / 2 for a, b in zip(j["l_hand"], j["r_hand"]))
    return hands if 1.5 < t else (other["head"] if other else hands)


def convert(name, moments, others, who):
    """Tracks for one of the two, and how they move over the ground."""
    turns = [moments[0][3]]
    for m in moments[1:]:
        turns.append(turns[-1] + angle(m[3], turns[-1]))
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
    tracks = {}
    for n, b in enumerate(bodies):
        c, s = math.cos(turns[n]), math.sin(turns[n])
        level = ((c, s, 0), (-s, c, 0), (0, 0, 1))
        for part in b.turned:
            q = quat(seen(level, b.turned[part])) if part == "pelvis" else b.local(part)
            keys = tracks.setdefault(part, [])
            if keys and dot(keys[-1], q) < 0:
                q = [-v for v in q]
            keys.append([round(v, 5) for v in q])
    up = [m[1]["pelvis"][2] + 1.0 * (1 - SCALE[who]) for m in moments]  # over the middle of their own body
    for m, z in zip(moments, up):
        assert -1 < z < 1, (name, who, m[0], z)
    out = [{"bone": "skel_root", "kind": "boneTranslation", "keyframes": [[0, 0, round(z, 4)] for z in up]}]
    out += [{"bone": "skel_" + part, "kind": "boneRotation", "keyframes": keys} for part, keys in sorted(tracks.items())]
    for side, sign in (("r", 1), ("l", -1)):
        for f, joints in enumerate(pinched() if name == "own_eye" and who == "y" and side == "r" else LOOSE):
            for k, (x, y, z, w) in enumerate(joints):
                q = unit((x * sign, y * sign, z, w))
                out.append({"bone": f"skel_{side}_finger{f}{k}", "kind": "boneRotation", "keyframes": [[round(v, 5) for v in q]]})
    return out, ground, bodies


def text(p):
    return " ".join(str(round(v * 1000)) for v in p)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("folder", help="own_*.log written at 30 moments a second (LFR_HERTZ=30)")
    p.add_argument("--only", nargs="*")
    p.add_argument("--vise")
    p.add_argument("--out")
    p.add_argument("--luau")
    p.add_argument("--check")
    a = p.parse_args()
    clips, paths = [], {}
    for file in sorted(os.listdir(a.folder)):
        name = file[:-4]
        if not file.startswith("own_") or not file.endswith(".log") or a.only and name not in a.only:
            continue
        path = os.path.join(a.folder, file)
        both = read(path)
        made = {}
        for who, other in (("y", "t"), ("t", "y")):
            if both[who]:
                tracks, ground, bodies = convert(name, both[who], both[other], who)
                made[who] = bodies
                clips.append({"name": f"{name}_{'you' if who == 'y' else 'them'}", "fps": FPS, "frames": len(both[who]), "tracks": tracks})
                paths[clips[-1]["name"]] = ground
                hand, foot = max(b.miss for b in bodies), max(b.slip for b in bodies)
                print(f"{clips[-1]['name']}: {len(bodies) / FPS:.1f} s, hands miss at most {hand * 100:.1f} cm, feet {foot * 100:.1f} cm")
        if a.check:
            write_check(path, os.path.join(a.check, file), both, made)
    still = next((c for c in clips if c["name"] == "own_patdown_you"), None)
    if still:  # one moment of it, held, the root moved: to measure in the game how a clip's turns and places come out
        tracks = [{**t, "keyframes": [t["keyframes"][min(int(8.6 * FPS), len(t["keyframes"]) - 1)]]} for t in still["tracks"]]
        tracks[0]["keyframes"] = [[0.1, 0.2, tracks[0]["keyframes"][0][2]]]
        clips.append({"name": "own_pose", "fps": FPS, "frames": 60, "tracks": tracks})
    if a.luau:
        write_luau(a.luau, clips, paths)
    if a.out:  # a dictionary for each clip: VISE writes them up to 64 KB
        os.makedirs(a.out, exist_ok=True)
        tools = os.path.join(a.vise, "scripts", "stream-anim")
        for clip in clips:
            spec = os.path.join(a.out, f"lfr_{clip['name']}.vanim.json")
            with open(spec, "w", encoding="utf-8") as f:
                json.dump({"dict": "lfr_" + clip["name"], "fps": FPS, "clips": [clip]}, f)
            subprocess.run([sys.executable, "-I", os.path.join(tools, "zcd_write.py"), "--spec", spec, "--out", a.out], check=True)
        with open(os.path.join(a.out, "paths.json"), "w", encoding="utf-8") as f:
            json.dump(paths, f)


def write_luau(target, clips, paths):
    lines = ["--!strict", "-- Made by tools/scene-clips.py, do not change by hand. Our own clips: how long they are, and how somebody moves over the ground",
             "-- meanwhile, five times a second: right, ahead (metres) and the turn to the left (radians), seen from the scene's start.",
             "export type Own = { seconds: number, path: { { number } } }", "", "local clips: { [string]: Own } = {"]
    for c in clips:
        way = [[round(v, 3) + 0.0 for v in g[1:]] for g in paths.get(c["name"], [(0, 0, 0, 0)])[::FPS // 5]]
        if all(max(abs(a - b) for a, b in zip(g, way[0])) < 0.012 for g in way):
            way = way[:1]  # stays there
        lines.append(f"    {c['name']} = {{ seconds = {round((c['frames'] - 1) / FPS, 3):g}, path = {{")
        row = ""
        for g in way:
            one = "{ " + ", ".join(f"{v:g}" for v in g) + " }, "
            if len(row) + len(one) > 120:
                lines.append("        " + row.rstrip())
                row = ""
            row += one
        lines += ["        " + row.rstrip(), "    } },"]
    with open(target, "w", encoding="utf-8") as f:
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
