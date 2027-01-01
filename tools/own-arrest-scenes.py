#!/usr/bin/env python3
"""LFR's own arrest and searches, made from scratch: cuffing, a seat in the patrol car, a pat-down, a car search.

    python3 tools/own-arrest-scenes.py DIR    writes own_cuff.log, own_seat.log, own_patdown.log, own_frisk.log, own_front.log and own_trunk.log
    python3 tools/blender-scenes.py DIR/own_seat.log --out DIR --movie

As in own-scenes.py nothing comes from the game's files, the bodies are as big as those measured in it, and the car has an ordinary size.
Each scene is checked while it is made: whether the hands and feet get where they should, and whether the bodies go into each
other or into the car. Hands and forearms are left out of that, because they are meant to touch.
"""
import importlib.util
import math
import os
import sys

spec = importlib.util.spec_from_file_location("own_scenes", os.path.join(os.path.dirname(os.path.abspath(__file__)), "own-scenes.py"))
own = importlib.util.module_from_spec(spec)
spec.loader.exec_module(own)
ease, mix, unit, bend, world, text = own.ease, own.mix, own.unit, own.bend, own.world, own.text

GROUND = -1.0
ANKLE = GROUND + 0.07
OFFICER, OTHER = 1.8, 1.75
DOOR = (0.8, 1.6, 12.6, 13.5)  # the front door of the search: seconds in which it opens and shuts, also in data/scenes
PALM = 0.05  # from the wrist's middle to what the hand lies on
# What can bump into things: two joints and how thick it is between them
PARTS = [("pelvis", "spine", 0.14), ("spine", "neck", 0.12), ("neck", "head", 0.09)] + [
    p for s in "lr" for p in ((f"{s}_arm", f"{s}_elbow", 0.045), (f"{s}_leg", f"{s}_knee", 0.075), (f"{s}_knee", f"{s}_foot", 0.05))]


def keyed(t, keys):
    """A place that goes from key to key: (time, place), and it stays before the first and after the last. It goes through the
    keys in between without a stop, only where it turns back or where two keys are the same it comes to rest."""
    if t <= keys[0][0]:
        return keys[0][1]
    for n, ((a, p), (b, q)) in enumerate(zip(keys, keys[1:])):
        if t < b:
            long, u = b - a, (t - a) / (b - a)
            before, after = keys[n - 1] if n else None, keys[n + 2] if n + 2 < len(keys) else None
            out = []
            for i in range(len(p)):
                way = (q[i] - p[i]) / long
                begin = pace((p[i] - before[1][i]) / (a - before[0]), way) if before and a > before[0] else 0.0
                end = pace(way, (after[1][i] - q[i]) / (after[0] - b)) if after and after[0] > b else 0.0
                out.append(p[i] + (q[i] - p[i]) * u * u * (3 - 2 * u) + long * u * (1 - u) * (begin * (1 - u) - end * u))
            return tuple(out)
    return keys[-1][1]


def pace(one, two):
    """How fast to go through a key between two ways: the harmonic mean, so that nothing goes past its key."""
    return 2 * one * two / (one + two) if one * two > 0 else 0.0


HAND_LATE = 0.13  # seconds the left hand is behind the right one in a search


def behind(t, hand, whiles):
    """Nobody moves both hands at the very same moment: while they search, the left one is a little behind."""
    return t - (HAND_LATE * sum(ease(t, a - 0.2, a + 0.3) - ease(t, b - 0.5, b) for a, b in whiles) if hand == "l" else 0)


def pressed(at, t, side, whiles):
    """A hand that searches presses and lets go again as it goes along, instead of gliding over the clothes."""
    on = sum(ease(t, a, a + 0.3) - ease(t, b - 0.3, b) for a, b in whiles)
    off = on * 0.012 * (0.5 + 0.5 * math.sin(t * math.tau * 1.5 + side * 0.9))
    return (at[0] + side * off * 0.6, at[1] - off * 0.8, at[2])


def standing(tall):
    return 1.0 * (tall / 1.8 - 1)


def posed(tall, hips, turn, pitch, hands, feet, elbows=(0.5, -0.6, -0.8), knees=0.05, miss=None, twist=0.0):
    """Joints in the world. hands, feet: places in the world, or for hands ("own", place seen by the leaning chest)."""
    k = tall / 1.8
    for side, h in ((-1, "l"), (1, "r")):  # the hips sink a little when a foot is far away, as in every step
        x, y, _ = world((side * 0.095, 0.02, 0), hips, turn)
        flat, leg = math.hypot(feet[h][0] - x, feet[h][1] - y), (own.THIGH + own.CALF) * k * 0.997
        if flat < leg:
            hips = (hips[0], hips[1], min(hips[2], feet[h][2] + math.sqrt(leg ** 2 - flat ** 2) + 0.037 * k))
    cp, sp = math.cos(pitch), math.sin(pitch)
    ct, st = math.cos(twist), math.sin(twist)

    def chest(x, y, z):
        # Turn about the inclined spine. Keep the pelvis, soles and contact points in place.
        x, y = x * ct - y * st, x * st + y * ct
        return world((x, y * cp + z * sp, z * cp - y * sp), hips, turn)[:2] + (hips[2] + (z * cp - y * sp) * k,)

    j = {"pelvis": chest(0, 0, 0.058), "spine": chest(0, -0.03, 0.241), "neck": chest(0, 0.01, 0.53), "head": chest(0, 0.04, 0.655)}
    for side, s in ((-1, "l"), (1, "r")):
        shoulder, want = chest(side * 0.19, -0.02, 0.465), hands[s]
        if want[0] == "own":
            want = chest(*want[1])
        pole = world((side * elbows[0], elbows[1], elbows[2]), (0, 0), turn)
        elbow, wrist = bend(shoulder, want, own.UPPER, own.FORE, pole)
        if math.dist(wrist, want) < 0.07:  # the shoulder comes along that far: scene-clips.py turns the collarbone
            wrist = want
        x, y, _ = world((side * 0.095, 0.02, 0), hips, turn)
        hip = (x, y, hips[2] - 0.037 * k)
        knee, ankle = bend(hip, feet[s], own.THIGH * k, own.CALF * k, world((side * knees, 1, 0.1), (0, 0), turn))
        j.update({f"{s}_arm": shoulder, f"{s}_elbow": elbow, f"{s}_hand": wrist, f"{s}_leg": hip, f"{s}_knee": knee, f"{s}_foot": ankle})
        if miss is not None:
            who = "officer" if tall == OFFICER else "other"
            for what, far in ((f"{who} {s}_hand", math.dist(wrist, want)), (f"{who} {s}_foot", math.dist(ankle, feet[s]))):
                miss.setdefault(what, []).append(far)
    return j


def steps(path, times, wide=0.1, take=0.4):
    """Feet that follow a body: one at a time, and they stand still in between. path(t) = x, y, turn. One pair of places a time."""
    def home(t, s):
        x, y, turn = path(t)
        return world((-wide if s == "l" else wide, 0, ANKLE), (x, y), turn)

    down, going, out, last = {s: home(times[0], s) for s in "lr"}, None, [], "r"
    for t in times:
        if going and t >= going[1] + take - 1e-6:
            down[going[0]], last, going = going[3], going[0], None
        if not going:
            for s in ("r", "l") if last == "l" else ("l", "r"):
                to = home(t + take, s)
                if math.dist(to, down[s]) > 0.05:
                    going = (s, t, down[s], to)
                    break
        feet = dict(down)
        if going:
            p = (t - going[1]) / take
            at = mix(going[2], going[3], ease(p, 0, 1))
            feet[going[0]] = (at[0], at[1], ANKLE + 0.06 * math.sin(math.pi * p))
        out.append(feet)
    return out


def stance(x, y, width, lead=0.0, turn=0.0):
    """World ankle targets. Positive lead puts the left shoe a little farther forward."""
    return {h: world((side * width / 2, -side * lead / 2, ANKLE), (x, y), turn)
            for side, h in ((-1, "l"), (1, "r"))}


def search_steps(t, start, moves):
    """Each move names the first foot and the next stance. Move the outside foot
    first on a sidestep. Give both feet time on the ground at each transfer.
    Return the weight shift in local coordinates so it mirrors with the car."""
    feet = dict(start)
    shift = sink = 0.0
    for begin, end, first, target in moves:
        if t < begin - 0.18:
            break
        if t >= end + 0.18:
            feet.update(target)
            continue
        duration = end - begin
        for h, a, b in ((first, begin, begin + 0.47 * duration),
                        ("r" if first == "l" else "l", begin + 0.54 * duration, end)):
            p = ease(t, a, b)
            x, y, _ = mix(feet[h], target[h], p)
            stride = math.dist(feet[h], target[h])
            # A low passing arc with zero vertical velocity at lift and landing.
            lift = min(0.048, 0.012 + 0.067 * stride) * 4 * p * (1 - p)
            if t >= a:  # anticipate a transfer without grounding the previous step early
                feet[h] = (x, y, ANKLE + lift)
            load = ease(t, a - 0.18, a + 0.07) - ease(t, b - 0.12, b + 0.08)
            shift += (1 if h == "l" else -1) * min(0.033, 0.09 * stride) * load
            # Absorb the landing in the knees before fully loading this foot.
            sink += 0.016 * (ease(t, b - 0.21, b) - ease(t, b, b + 0.18))
    return feet, shift, sink


def between(p1, q1, p2, q2):
    """How far two bones are apart."""
    best = 9.0
    for n in range(7):
        a = mix(p1, q1, n / 6)
        way = [q - p for p, q in zip(p2, q2)]
        long = sum(v * v for v in way) or 1e-9
        u = min(1, max(0, sum((x - p) * v for x, p, v in zip(a, p2, way)) / long))
        best = min(best, math.dist(a, mix(p2, q2, u)))
    return best


class Box:
    """Something solid. ahead: where its long side points."""

    def __init__(self, name, color, at, size, ahead=(0, 1, 0), up=(0, 0, 1), kind="box", solid=True):
        self.name, self.color, self.kind, self.solid = name, color, kind, solid
        self.at, self.size, self.ahead, self.up = at, size, unit(ahead), unit(up)

    def line(self, t):
        return (f"rec: s {self.name} {self.kind} {self.color} {round(t * 1000)} | {text(self.at)} | {text(self.size)} | "
                f"{text(self.ahead)} | {text(self.up)}")

    def away(self, p):
        a, u = self.ahead, self.up
        right = (a[1] * u[2] - a[2] * u[1], a[2] * u[0] - a[0] * u[2], a[0] * u[1] - a[1] * u[0])
        off = [x - y for x, y in zip(p, self.at)]
        far = [abs(sum(x * y for x, y in zip(off, w))) - s / 2 for w, s in zip((right, a, u), self.size)]
        return math.hypot(*(max(f, 0) for f in far)) if max(far) > 0 else max(far)


class Scene(own.Scene):
    def __init__(self, name, near, seconds, view, fixed=()):
        super().__init__(name, near, seconds)
        self.view, self.fixed = view, list(fixed)
        self.lines.append("rec: view " + " ".join(str(round(v * 1000)) for v in view))
        self.lines += [b.line(0) for b in self.fixed]
        self.miss, self.close = {}, {}

    def put(self, t, you, them, boxes=(), seat=()):
        """you, them: joints and turn. seat: names of what the other one may sit on."""
        for who, one in (("y", you), ("t", them)):
            if one is None:
                continue
            j, turn = one
            at = j["pelvis"]
            put = [text(j[k]) for k in own.NAMES]
            for half in (0, 1):
                self.lines.append(f"rec: {who}{half + 1} {round(t * 1000)} -1 | {round(at[0] * 1000)} {round(at[1] * 1000)} "
                                  f"{round(at[2] * 1000)} {round(turn * 1000)} | " + " ".join(put[half * 8:half * 8 + 8]))
        self.lines += [b.line(t) for b in boxes]
        for who, one in (("officer", you), ("other", them)):
            for a, b, thick in PARTS if one else ():
                for box in self.fixed + list(boxes):
                    if box.solid and not (who == "other" and box.name in seat):
                        far = min(box.away(mix(one[0][a], one[0][b], n / 5)) for n in range(6)) - thick
                        self.note(f"{who} {b} to {box.name}", far, t)
        for a, b, thick in PARTS if you and them else ():
            for c, d, thin in PARTS:
                self.note(f"officer {b} to other {d}", between(you[0][a], you[0][b], them[0][c], them[0][d]) - thick - thin, t)

    def note(self, what, far, t):
        if far < self.close.get(what, (9, 0))[0]:
            self.close[what] = (far, t)

    def report(self):
        print(f"{self.name}: {self.seconds} s")
        for what, far in self.miss.items():  # one for each moment
            if max(far) > 0.02:
                late = [n / own.HERTZ for n, v in enumerate(far) if v > 0.02]
                print(f"  {what} misses its place by up to {max(far) * 100:.1f} cm at {far.index(max(far)) / own.HERTZ:.1f} s, "
                      f"{len(late)} moments from {late[0]:.1f} to {late[-1]:.1f} s")
        worst = [w for n, w in enumerate(sorted((far, t, what) for what, (far, t) in self.close.items())) if n < 2 or w[0] < -0.01]
        for far, t, what in worst:
            print(f"  {what}: {far * 100:+.1f} cm at {t:.1f} s{'  INTO EACH OTHER' if far < -0.01 else ''}")


def up(z):
    return GROUND + z


def door(name, hinge, angle, long=0.95):
    """A left door that is hinged at its front edge. Its panel, and the frame of its window."""
    way = (-math.sin(angle), -math.cos(angle), 0)
    middle = tuple(h + w * long / 2 for h, w in zip(hinge, way))
    end = tuple(h + w * (long - 0.02) for h, w in zip(hinge, way))
    return [Box(name, "car", (middle[0], middle[1], up(0.72)), (0.07, long, 0.64), way),
            Box(name + "_top", "car", (middle[0], middle[1], up(1.62)), (0.04, long, 0.04), way),
            Box(name + "_post", "car", (end[0], end[1], up(1.33)), (0.04, 0.04, 0.6), way)], end


def car(front_door=True, rear_door=True, tail=True):
    """A police SUV, 1.9 m wide, 4.8 m long and 1.7 m high, pointing ahead, its middle at 0, 0. The roof is left open to look in."""
    b = [Box("floor", "car", (0, -0.1, up(0.33)), (1.84, 4.4, 0.14)),
         Box("bonnet", "car", (0, 1.7, up(0.72)), (1.8, 1.4, 0.55)),
         Box("dash", "dark", (0, 0.98, up(0.85)), (1.7, 0.16, 0.4)),
         Box("seat_l", "seat", (-0.42, 0.3, up(0.6)), (0.5, 0.5, 0.16)),
         Box("seat_l_back", "seat", (-0.42, 0.0, up(0.98)), (0.48, 0.12, 0.7), (0, 1, 0.2), (0, -0.2, 1)),
         Box("seat_r", "seat", (0.42, 0.3, up(0.6)), (0.5, 0.5, 0.16)),
         Box("seat_r_back", "seat", (0.42, 0.0, up(0.98)), (0.48, 0.12, 0.7), (0, 1, 0.2), (0, -0.2, 1)),
         Box("bench", "seat", (0, -0.88, up(0.55)), (1.5, 0.5, 0.18)),
         Box("bench_back", "seat", (0, -1.2, up(0.95)), (1.5, 0.12, 0.72), (0, 1, 0.2), (0, -0.2, 1)),
         Box("trunk_floor", "dark", (0, -1.8, up(0.67)), (1.5, 1.05, 0.1)),
         Box("bumper", "car", (0, -2.37, up(0.55)), (1.84, 0.1, 0.35)),
         Box("side_r", "car", (0.92, -0.1, up(0.72)), (0.07, 2.2, 0.64))]
    for x in (-0.89, 0.89):
        side = "l" if x < 0 else "r"
        b += [Box(f"rear_{side}", "car", (x, -1.8, up(0.8)), (0.1, 1.15, 0.8)),
              Box(f"rail_{side}", "car", (x * 0.93, -0.7, up(1.68)), (0.06, 3.0, 0.05)),
              Box(f"post_b_{side}", "car", (x * 0.97, -0.17, up(1.05)), (0.06, 0.08, 1.25)),
              Box(f"post_c_{side}", "car", (x * 0.97, -1.25, up(1.4)), (0.06, 0.1, 0.55)),
              Box(f"post_a_{side}", "car", (x * 0.95, 0.95, up(1.33)), (0.05, 0.06, 0.75), (0, 1, 0.35), (0, -0.35, 1))]
        for y in (1.6, -1.6):
            b.append(Box(f"wheel_{side}_{'f' if y > 0 else 'b'}", "dark", (x, y, up(0.36)), (0.36, 0.36, 0.24), (0, 1, 0), (1, 0, 0), "rod"))
    if front_door:
        b += door("front_door", (-0.92, 0.88), 0, 1.0)[0]
    if rear_door:
        b += door("rear_door", (-0.92, -0.22), 0)[0]
    if tail:
        b.append(Box("tail", "car", (0, -2.36, up(1.15)), (1.7, 0.08, 0.85)))
    return b


def own_hand(*p):
    return ("own", p)


def reach_from(start, goal, p):
    """A hand on its way from one place in the world to another."""
    return mix(start, goal, p)


def cuffs(first, second, share):
    """The two bracelets: on the first wrist and, when share is 1, on the second."""
    (elbow1, wrist1), (elbow2, wrist2), hand = first, second, share[1]
    a = tuple(w - 0.03 * v for w, v in zip(wrist1, unit([w - e for w, e in zip(wrist1, elbow1)]))) if share[0] >= 1 else hand
    b = tuple(w - 0.03 * v for w, v in zip(wrist2, unit([w - e for w, e in zip(wrist2, elbow2)]))) if share[0] >= 2 else (
        hand if share[0] == 1 else tuple(h + d for h, d in zip(hand, (0.03, 0, -0.05))))
    out = []
    for name, at, elbow, wrist, on in (("cuff_a", a, elbow1, wrist1, share[0] >= 1), ("cuff_b", b, elbow2, wrist2, share[0] >= 2)):
        way = unit([w - e for w, e in zip(wrist, elbow)]) if on else (0, 1, 0.2)
        out.append(Box(name, "steel", at, (0.056, 0.056, 0.022) if on else (0.04, 0.04, 0.015), (way[2], 0.3, -way[0]), way, "rod", False))
    gap = [q - p for p, q in zip(a, b)]
    out.append(Box("chain", "steel", mix(a, b, 0.5), (0.007, 0.007, max(math.hypot(*gap), 0.01)), (0.31, 0.2, 0.9) if abs(gap[2]) < 0.05 else (0, 1, 0),
                   gap if math.hypot(*gap) > 0.01 else (1, 0, 0), "rod", False))
    return out


def cuff():
    s = Scene("own_cuff", 1.0, 11.0, (-1, -0.2, 0.3, 2.3, 0, -0.3, -0.05))
    times = s.times()
    them_at = lambda t: (0, 0, math.pi * (1 - ease(t, 0.8, 2.6)))  # told to turn round
    you_at = lambda t: (0.03, -1.0 + 0.47 * ease(t, 2.4, 3.4), 0)
    them_feet, you_feet = steps(them_at, times), steps(you_at, times, 0.13)
    for n, t in enumerate(times):
        sway = 0.004 * math.sin(t * 1.7)
        x, y, turn = them_at(t)
        back = ease(t, 2.4, 3.3)
        hands = {}
        for side, h in ((-1, "l"), (1, "r")):  # from the sides, around the hips, behind the back
            hands[h] = own_hand(*keyed(back, [(0, (side * 0.24, 0.04, -0.06)), (0.5, (side * 0.25, -0.16, -0.03)), (1, (side * 0.075, -0.225, -0.01))]))
        them = posed(OTHER, (x + sway, y, standing(OTHER)), turn, 0.03 + 0.05 * back, hands, them_feet[n], (0.7, -0.9, -0.2), miss=s.miss)
        x, y, turn = you_at(t)
        wrist = {h: them[f"{h}_hand"] for h in "lr"}
        hold = tuple(a + b for a, b in zip(wrist["l"], (-0.03, -0.045, 0.055)))  # the left hand holds their left forearm
        rest = {h: world((d * 0.26, 0.06, -0.09), (x, y), turn) for d, h in ((-1, "l"), (1, "r"))}
        belt = (x + 0.215, y - 0.07, 0.06)
        first = tuple(a + b for a, b in zip(wrist["r"], (0.02, -0.085, -0.015)))
        second = tuple(a + b for a, b in zip(wrist["l"], (0.045, -0.085, -0.025)))
        arm = mix(them["r_arm"], them["r_elbow"], 0.7)
        arm = (arm[0] + 0.05, arm[1] - 0.055, arm[2])
        left = mix(rest["l"], hold, ease(t, 3.4, 4.0))
        right = keyed(t, [(3.6, rest["r"]), (4.3, belt), (4.6, belt), (5.4, first), (6.0, first), (6.6, second), (7.2, second), (8.3, arm)])
        if t < 3.4:
            left = rest["l"]
        you = posed(OFFICER, (x - sway, y, 0), turn, 0.02 + 0.14 * ease(t, 3.4, 4.2) - 0.06 * ease(t, 7.4, 8.4), {"l": left, "r": right},
                    you_feet[n], (0.6, -0.5, -0.8), miss=s.miss)
        on = 0 if t < 5.7 else 1 if t < 6.9 else 2
        pouch = (you["pelvis"][0] + 0.145, you["pelvis"][1] - 0.04, 0.05)
        there = pouch if t < 4.4 else tuple(a + b for a, b in zip(you["r_hand"], (-0.01, 0.075, 0.0)))
        s.put(t, (you, 0), (them, them_at(t)[2]), cuffs((them["r_elbow"], wrist["r"]), (them["l_elbow"], wrist["l"]), (on, there)))
    return s


def seat():
    s = Scene("own_seat", 0.6, 12.0, (-1, -0.12, 0.42, 3.1, -1.05, -0.75, -0.1), car(rear_door=False))
    times, hinge = s.times(), (-0.92, -0.22)
    # They stand with the back to the open door, take a small step back, sit down, turn and take the legs in.
    walk = lambda t: (-1.32 + 0.25 * ease(t, 0.6, 1.9), -0.76, math.pi / 2)
    you_at = lambda t: keyed(t, [(0.8, (-1.42, -1.36, -0.5)), (1.9, (-1.36, -1.34, -0.5)), (7.4, (-1.36, -1.34, -0.5)),
                                 (8.6, (-1.90, -1.06, 0.05)), (9.0, (-1.90, -1.06, 0.05)), (10.4, (-1.36, -1.42, -0.62))])
    out, you_feet = steps(walk, times), steps(you_at, times, 0.12)
    for n, t in enumerate(times):
        x, y, turn = walk(t)
        down, round_ = ease(t, 2.3, 4.2), ease(t, 5.0, 7.0)
        hips = (x, y, standing(OTHER))
        hips = keyed(t, [(2.3, hips), (4.2, (-0.66, -0.76, up(0.785))), (5.0, (-0.66, -0.76, up(0.785))), (7.0, (-0.42, -0.90, up(0.785)))])
        turn = math.pi / 2 * (1 - round_)
        pitch = 0.03 + 0.78 * ease(t, 2.0, 3.4) - 0.62 * ease(t, 4.3, 5.6) - 0.27 * ease(t, 5.6, 7.0)
        feet = dict(out[n])
        for h, a, b, to in (("r", 4.7, 6.0, (-0.32, -0.36, up(0.485))), ("l", 5.7, 7.0, (-0.52, -0.36, up(0.485)))):
            y = feet[h][1]  # up, over the sill and down
            feet[h] = keyed(t, [(a, feet[h]), (a + 0.5, (feet[h][0] + 0.02, y, up(0.58))), (b - 0.3, (to[0] - 0.05, to[1] - 0.05, up(0.60))), (b, to)])
        cuffed = {"l": own_hand(-0.06, -0.205, 0.02), "r": own_hand(0.06, -0.205, 0.02)}
        them = posed(OTHER, hips, turn, pitch, cuffed, feet, (0.7, -0.9, -0.2), miss=s.miss)
        angle = 1.22 * (1 - ease(t, 9.0, 10.6))
        panel, end = door("rear_door", hinge, angle)
        ox, oy, oturn = you_at(t)
        rest = {h: world((d * 0.26, 0.06, -0.09), (ox, oy), oturn) for d, h in ((-1, "l"), (1, "r"))}
        arm = mix(them["l_arm"], them["l_elbow"], 0.55)
        arm = (arm[0] - 0.02, arm[1] - 0.075, arm[2])
        crown = (them["head"][0] - 0.05, them["head"][1] - 0.075, them["head"][2] + 0.115)  # between the head and the roof
        edge = (end[0] - 0.05 * math.cos(angle) - 0.03 * math.sin(angle), end[1] - 0.05, up(0.98))
        left = keyed(t, [(3.0, arm), (4.0, rest["l"]), (8.2, rest["l"]), (8.9, edge), (10.1, edge), (11.1, rest["l"])])
        right = keyed(t, [(2.2, rest["r"]), (3.4, crown), (5.4, crown), (6.4, rest["r"])])
        lean = 0.05 + 0.22 * (ease(t, 1.6, 3.2) - ease(t, 5.4, 6.4)) + 0.17 * (ease(t, 8.3, 9.0) - ease(t, 10.7, 11.6))
        you = posed(OFFICER, (ox, oy, 0), oturn, lean, {"l": left, "r": right}, you_feet[n], miss=s.miss)
        s.put(t, (you, oturn), (them, turn), panel + cuffs((them["r_elbow"], them["r_hand"]), (them["l_elbow"], them["l_hand"]), (2, them["r_hand"])),
              ("bench", "bench_back"))
    return s


def leg_search(y, side, approach, right, across, centre, retreat):
    """Approach with a staggered stance. Take two sidesteps to change legs.
    A loaded front knee can then bend outwards without crossing the other foot."""
    home = stance(0, -0.95, 0.26)
    square = stance(0, y, 0.30, 0.095)
    mid = sum(across) / 2
    moves = [(*approach, "l", square), (*right, "r", stance(side, y, 0.34, 0.10)),
             (across[0], mid, "l", stance(0, y, 0.30)), (mid, across[1], "l", stance(-side, y, 0.34, -0.10)),
             (*centre, "r", square), (*retreat, "r", home)]
    return home, moves, across


def search_pose(t, x, y, low, bow, working, hands, travel, elbows, miss):
    home, moves, (a, b) = travel
    feet, shift, sink = search_steps(t, home, moves)
    # Keep the knees bent between sides. Rising all the way up here snaps
    # the trailing knee straight just as that foot leaves the ground.
    across = ease(t, a - 0.36, a + 0.34) - ease(t, b - 0.34, b + 0.42)
    low += (1 - low) * 0.15 * across
    shift *= 1 - 0.48 * across
    # Settle on the inside knee as the hands work down a leg. The hips move
    # back first, then the shoulders come in closer as the search reaches the ankle.
    ankle = ease(low, 0.55, 1.0)
    inside = -x * ankle
    pitch = 0.05 + 0.10 * working + 0.35 * bow + 0.62 * low
    hips = (x + shift + 0.113 * inside, y - 0.06 * low + 0.013 * ankle - 0.05 * bow,
            -0.60 * low - 0.10 * bow - sink - 0.015 * working * (1 - low))
    twist = 0.18 * inside - 0.85 * shift
    return posed(OFFICER, hips, 0, pitch, hands, feet, elbows, 0.55 * low + 0.05, miss, twist)


def patdown():
    s = Scene("own_patdown", 0.5, 19.5, (-0.8, -0.55, 0.3, 2.4, 0, -0.2, -0.02))
    times = s.times()
    wide = {"l": (-0.24, 0, ANKLE), "r": (0.24, 0, ANKLE)}
    # From behind, then low next to the right leg, then low next to the left one
    you_at = lambda t: (0.36 * (ease(t, 6.4, 7.6) - ease(t, 11.2, 13.0)) - 0.36 * (ease(t, 11.2, 13.0) - ease(t, 16.6, 17.8)),
                        -0.95 + 0.45 * ease(t, 0.4, 1.4) - 0.45 * ease(t, 17.8, 19.0), 0)
    travel = leg_search(-0.50, 0.36, (0.36, 1.47), (6.4, 7.58), (11.26, 13.04), (16.65, 17.78), (17.84, 19.12))
    for t in times:
        x, y, turn = you_at(t)
        sway = 0.003 * math.sin(t * 1.4) - 0.025 * x
        arms = {"l": (-0.71, -0.02, 0.50), "r": (0.71, -0.02, 0.50)}
        them = posed(OTHER, (sway, 0, -0.045), 0, 0.02 + 0.01 * math.sin(1.6 * t), arms, wide, (0, -0.2, -1), miss=s.miss)
        low = ease(t, 7.4, 8.8) - ease(t, 10.8, 11.9) + ease(t, 12.6, 14.0) - ease(t, 16.0, 17.1)
        hands = {}
        for side, h in ((-1, "l"), (1, "r")):
            limb = lambda p, q, share: mix(them[f"{h}_{p}"], them[f"{h}_{q}"], share)
            near = lambda p, dx, dy, dz: (p[0] + side * dx, p[1] + dy, p[2] + dz)
            rest = (x + side * 0.26, y + 0.06, -0.09)
            keys = [(0.8, rest), (1.8, near(them[f"{h}_arm"], 0.06, -0.09, 0.0)),
                    (2.6, near(limb("elbow", "hand", 0.2), 0, -0.09, 0.0)), (3.4, near(limb("arm", "elbow", 0.4), 0, -0.09, -0.03)),
                    (4.0, (side * 0.19, -0.06, 0.33)), (5.0, (side * 0.2, -0.04, 0.08)), (5.5, (side * 0.09, -0.195, 0.02)),
                    (6.2, (side * 0.2, -0.05, 0.0))]
            ready = (x + side * 0.22, y + 0.25, 0.05 - 0.4 * low)
            for leg, out, start in (("r", 1, 8.5), ("l", -1, 13.7)):  # one hand on the outside of the leg, one behind it
                keys.append((start - 1.1, ready))
                off = (out * 0.115, -0.04) if side == out else (-out * 0.01, -0.13)
                for wait, joint, dz in ((0, "leg", -0.12), (0.8, "knee", 0.05), (1.7, "foot", 0.16), (2.1, "foot", 0.16)):
                    q = them[f"{leg}_{joint}"]
                    keys.append((start + wait, (q[0] + off[0], q[1] + off[1], q[2] + dz)))
                keys.append((start + 3.3, ready))
            late = behind(t, h, ((1.9, 6.1), (8.5, 10.6), (13.7, 15.8)))
            hands[h] = pressed(keyed(late, keys + [(18.0, rest)]), late, side, ((1.9, 6.1), (8.5, 10.6), (13.7, 15.8)))
        working = ease(t, 0.8, 1.7) - ease(t, 17.0, 18.0)
        bow = 0.49 * (ease(t, 3.75, 5.0) - ease(t, 6.1, 7.0))
        you = search_pose(t, x, y, low, bow, working, hands, travel, (0.7, -0.4, -0.6), s.miss)
        s.put(t, (you, 0), (them, 0))
    return s


def frisk():
    """The pat-down of a prisoner: the arms stay behind the back, so it is the shoulders, the outside of the arms, the hips and the legs."""
    s = Scene("own_frisk", 0.5, 15.0, (-0.8, -0.55, 0.3, 2.4, 0, -0.2, -0.02))
    times = s.times()
    apart = {"l": (-0.13, 0, ANKLE), "r": (0.13, 0, ANKLE)}
    you_at = lambda t: (0.38 * (ease(t, 4.0, 5.0) - ease(t, 7.9, 9.2)) - 0.38 * (ease(t, 7.9, 9.2) - ease(t, 12.2, 13.2)),
                        -0.95 + 0.39 * ease(t, 0.3, 1.2) - 0.39 * ease(t, 13.4, 14.4), 0)
    travel = leg_search(-0.56, 0.38, (0.21, 1.27), (3.97, 5.04), (7.77, 9.33), (12.24, 13.27), (13.37, 14.48))
    for t in times:
        x, y, turn = you_at(t)
        cuffed = {"l": own_hand(-0.075, -0.225, -0.01), "r": own_hand(0.075, -0.225, -0.01)}
        them = posed(OTHER, (0.003 * math.sin(t * 1.4), 0, standing(OTHER)), 0, 0.06, cuffed, apart, (0.7, -0.9, -0.2), miss=s.miss)
        low = ease(t, 4.7, 5.8) - ease(t, 7.6, 8.5) + ease(t, 8.9, 10.0) - ease(t, 11.8, 12.7)
        hands = {}
        for side, h in ((-1, "l"), (1, "r")):
            limb = lambda p, q, share: mix(them[f"{h}_{p}"], them[f"{h}_{q}"], share)
            near = lambda p, dx, dy, dz: (p[0] + side * dx, p[1] + dy, p[2] + dz)
            rest = (x + side * 0.26, y + 0.06, -0.09)
            keys = [(0.7, rest), (1.6, near(them[f"{h}_arm"], 0.05, -0.08, 0.03)), (2.2, near(limb("arm", "elbow", 0.4), 0.075, -0.04, 0)),
                    (2.8, near(limb("arm", "elbow", 0.9), 0.08, -0.02, 0)), (3.5, near(them[f"{h}_leg"], 0.13, -0.08, 0.03)),
                    (4.0, near(them[f"{h}_leg"], 0.13, -0.08, -0.05))]
            ready = (x + side * 0.24, y + 0.22, 0.0 - 0.35 * low)
            for leg, out, start in (("r", 1, 5.8), ("l", -1, 10.0)):
                keys.append((start - 0.9, ready))
                off = (out * 0.115, -0.04) if side == out else (-out * 0.01, -0.13)
                for wait, joint, dz in ((0, "leg", -0.16), (0.7, "knee", 0.05), (1.4, "foot", 0.23), (1.7, "foot", 0.23)):
                    q = them[f"{leg}_{joint}"]
                    keys.append((start + wait, (q[0] + off[0], q[1] + off[1], q[2] + dz)))
                keys.append((start + 2.6, ready))
            late = behind(t, h, ((1.7, 3.9), (5.8, 7.5), (10.0, 11.7)))
            hands[h] = pressed(keyed(late, keys + [(13.4, rest)]), late, side, ((1.7, 3.9), (5.8, 7.5), (10.0, 11.7)))
        bow = ease(t, 2.6, 3.5) - ease(t, 4.0, 4.8)
        working = ease(t, 0.85, 1.6) - ease(t, 12.8, 13.6)
        you = search_pose(t, x, y, low, bow, working, hands, travel, (0.9, -0.5, -0.4), s.miss)
        s.put(t, (you, 0), (them, 0), cuffs((them["r_elbow"], them["r_hand"]), (them["l_elbow"], them["l_hand"]), (2, them["r_hand"])))
    return s


def front():
    """You open the door from its back edge, go around it, search, and shut it from the same place. The script moves the door as DOOR says."""
    hinge = (-0.92, 0.88)
    s = Scene("own_front", 0.6, 14.2, (-0.85, -0.6, 0.6, 2.7, -0.85, 0.25, 0.0), car(front_door=False))
    times = s.times()
    swung = lambda t: ease(t, *DOOR[:2]) - ease(t, *DOOR[2:])
    late = lambda t: 1.6 + (t - 2.6) * 1.2  # the time of what happens inside the car

    def you_at(t):
        u = late(t)
        x, y = keyed(t, [(1.5, (-1.34, -0.31)), (2.7, (-1.22, 0.36)), (11.4, (-1.22, 0.36)), (12.5, (-1.34, -0.31))])
        return x - 0.2 * (ease(u, 5.4, 6.3) - ease(u, 9.9, 10.8)), y, -math.pi / 2

    # Lead with the foot nearest the opening. Leave the rear foot clear of the
    # sill when leaning on the seat and bring it back first to look underneath.
    def facing(x, y, lead=0.0):
        return stance(x, y, 0.32, lead, -math.pi / 2)

    home, passing = facing(-1.34, -0.31), facing(-1.32, 0.025)
    seat, floor = facing(-1.34, 0.36, 0.025), facing(-1.47, 0.36, 0.12)
    travel = [(1.43, 2.11, "l", passing), (2.11, 2.84, "l", seat), (5.73, 6.55, "r", floor),
              (9.43, 10.31, "l", seat), (11.27, 11.97, "r", passing), (11.97, 12.58, "r", home)]
    for t in times:
        x, y, turn = you_at(t)
        feet, shift, sink = search_steps(t, home, travel)
        u = late(t)
        rest = {h: world((d * 0.26, 0.06, -0.09), (x, y), turn) for d, h in ((-1, "l"), (1, "r"))}
        in_ = ease(u, 0.9, 2.2) - ease(u, 11.0, 12.2)
        low = ease(u, 6.3, 7.3) - ease(u, 8.9, 9.9)  # down to look under the seat
        prop = (-0.62, 0.46, up(0.765))  # the left hand leans on the seat
        panel, end = door("front_door", hinge, 1.42 * swung(t), 1.0)
        edge = (end[0] - 0.094 - 0.066 * (1 - swung(t)), end[1] - 0.042, up(0.95))
        if t < 2.0:  # the left hand pulls the door as far as it reaches, and pushes it shut in the end
            hold = ease(t, 0.2, DOOR[0]) - ease(t, 0.85, 1.2)
        elif t > 12.4:
            hold = ease(t, 13.0, 13.35) - ease(t, DOOR[3] + 0.1, DOOR[3] + 0.6)
        else:
            hold = 0
        left = keyed(u, [(1.6, rest["l"]), (3.0, prop), (10.6, prop), (11.8, rest["l"])])
        left = mix(left, edge, hold)
        # Draw the hand back as the door sweeps past the wrist.
        clear = ease(t, 0.78, 1.05) - ease(t, 1.10, 1.40)
        clear += 0.4 * (ease(t, 12.91, 13.16) - ease(t, 13.19, 13.45))
        left = (left[0] - 0.008 * clear, left[1] - 0.037 * clear, left[2])
        # Pull the fingers clear of the cushion before reaching down beside it.
        right = keyed(u, [(1.7, rest["r"]), (3.2, (-0.42, 0.244, up(0.762))), (4.0, (-0.30, 0.36, up(0.768))),
                          (4.6, (-0.27, 0.24, up(0.76))), (5.2, (-0.30, 0.32, up(0.768))), (6.2, (-0.92, 0.30, up(0.80))),
                          (6.68, (-0.93, 0.24, up(0.585))), (7.2, (-0.762, 0.22, up(0.494))), (8.0, (-0.719, 0.16, up(0.49))),
                          (8.8, (-0.719, 0.32, up(0.49))), (9.29, (-0.920, 0.27, up(0.59))), (9.78, (-0.881, 0.26, up(0.80))),
                          (10.6, (-0.55, 0.36, up(0.92))), (11.8, rest["r"])])
        ahead = 0.14 * (ease(u, 1.9, 3.0) - ease(u, 10.9, 11.8) - ease(u, 4.9, 6.0) + ease(u, 10.0, 10.8))
        # Brace on the left, follow the searching hand with the shoulders,
        # then sit back through the legs before reaching down to the floor.
        reach = ease(u, 3.2, 4.35) - ease(u, 4.9, 5.65)
        brace = ease(u, 2.0, 3.1) - ease(u, 10.4, 11.7)
        hips = (x + ahead + 0.015 * reach, y - shift + 0.022 * brace, -0.07 * in_ - 0.28 * low - sink)
        pitch = 0.03 + 1.17 * in_ + 0.2 * hold + 0.035 * reach
        # While ducking into the opening, bring the elbows back before the
        # shoulders roll forward. A downward pole crosses the wrist
        # direction at the sill and flips the bracing arm in a few frames.
        duck = ease(t, 1.85, 2.55) - ease(t, 3.2, 3.95) + ease(t, 9.8, 10.6) - ease(t, 11.5, 12.15)
        elbows = mix((0.05, -0.35, -0.6), (0.24, -0.75, -0.30), duck)
        you = posed(OFFICER, hips, turn, pitch, {"l": left, "r": right}, feet, elbows,
                    0.13 + 0.30 * in_, s.miss, 0.065 * reach - 0.105 * hold - shift)
        s.put(t, (you, turn), None, panel)
    return s


def trunk():
    fixed = car(tail=False) + [Box("tail", "car", (0, -2.62, up(1.98)), (1.7, 0.9, 0.08), (0, 1, -0.12), (0, 0.12, 1))]
    s = Scene("own_trunk", 0.6, 12.0, (-0.8, -0.85, 0.6, 2.8, 0, -2.4, 0.05), fixed)
    times = s.times()
    you_at = lambda t: (0, -3.2 + 0.42 * (ease(t, 0.4, 1.6) - ease(t, 10.4, 11.6)), 0)
    home = stance(0, -3.2, 0.26)
    travel = [(0.43, 1.64, "l", stance(0, -2.78, 0.35, 0.04)), (10.39, 11.61, "r", home)]
    for t in times:
        x, y, turn = you_at(t)
        feet, shift, sink = search_steps(t, home, travel)
        in_ = ease(t, 1.5, 2.6) - ease(t, 9.6, 10.8)
        rest = {h: (x + d * 0.26, y + 0.06, -0.09) for d, h in ((-1, "l"), (1, "r"))}
        aside = 0.36 * ease(t, 3.4, 4.6)
        bag = (-0.12 + aside, -2.05, up(0.87))
        # Approach the bag from outside, lift the right hand over its end,
        # then move along the zip. Both wrists clear the lip on the way out.
        side = {h: (bag[0] + d * 0.327, bag[1] - 0.06, bag[2] + 0.02) for d, h in ((-1, "l"), (1, "r"))}
        # Keep the forearm outside the trailing corner while sliding the bag.
        sweep = ease(t, 3.9, 4.49)
        side["r"] = (side["r"][0] + 0.016 * sweep, side["r"][1] - 0.022 * sweep, side["r"][2])
        left = keyed(t, [(1.7, rest["l"]), (2.45, (-0.5, -2.31, -0.075)), (3.0, side["l"]), (4.7, side["l"]),
                         (5.5, (-0.34, -2.0, up(0.81))), (6.6, (-0.155, -1.98, up(0.81))), (7.4, (-0.40, -2.18, up(0.816))),
                         (8.6, (-0.175, -2.18, up(0.81))), (9.6, (-0.2, -2.25, up(0.835))), (10.1, (-0.23, -2.52, -0.086)),
                         (10.8, rest["l"])])
        zip_ = (bag[0], bag[1] - 0.03, bag[2] + 0.207)
        right = keyed(t, [(1.7, rest["r"]), (2.45, (0.29, -2.31, -0.075)), (3.0, side["r"]), (4.54, side["r"]),
                          (5.02, (0.59, -2.135, 0.138)), (5.78, (zip_[0] - 0.12, zip_[1], zip_[2])),
                          (6.8, (zip_[0] + 0.12, zip_[1], zip_[2])), (8.8, zip_), (9.5, zip_),
                          (10.13, (0.28, -2.43, 0.108)), (10.8, rest["r"])])
        # Load the front foot, shift with the bag and follow the left hand as it
        # reaches under the bag. Keep the right wrist at the zipper.
        follow = keyed(t, [(1.55, (0, 0)), (2.92, (-0.04, 0.0)), (4.52, (0.06, 0.0)),
                           (5.4, (-0.035, 0.035)), (6.6, (0, 0.033)), (7.25, (-0.047, 0.0)),
                           (8.7, (0.02, 0.0)), (9.5, (-0.02, 0.0)), (10.7, (0, 0))])
        hips = (x + shift + follow[0], y + 0.12 * in_ + follow[1], -0.03 * in_ - sink)
        you = posed(OFFICER, hips, 0, 0.03 + 0.86 * in_, {"l": left, "r": right}, feet,
                    (0.7, -0.3, -0.5), 0.1, s.miss, -0.8 * follow[0] - shift)
        s.put(t, (you, 0), None, [Box("bag", "bag", bag, (0.5, 0.28, 0.26))])
    return s


def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else "."
    os.makedirs(folder, exist_ok=True)
    for make in (cuff, seat, patdown, frisk, front, trunk):
        s = make()
        with open(os.path.join(folder, s.name + ".log"), "w", encoding="utf-8") as f:
            f.write("\n".join(s.lines) + "\n")
        s.report()


if __name__ == "__main__":
    main()
