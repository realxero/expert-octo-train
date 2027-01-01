#!/usr/bin/env python3
"""LFR's own sobriety tests, made from scratch: writes the movements as recorder lines, for tools/blender-scenes.py to draw.

    python3 tools/own-scenes.py DIR      writes own_breath.log, own_eye.log, own_one_leg.log and own_walk.log
    python3 tools/blender-scenes.py DIR/own_walk.log --out DIR --movie

Nothing here comes from the game's files. The bodies are as big as the two that were measured in the game on 2026-12-30. Hands and
feet are given, arms and legs are worked out backwards from them. How the tests go is from the usual roadside tests: nine
heel-to-toe steps, a turn and nine back; one foot held about 15 cm up; a pen about 33 cm from the eyes, a little above them.
Drafts to look at: to become clips for the game they still need the game's skeleton (how long each bone is, how it turns).
"""
import math
import os
import sys

HERTZ = int(os.environ.get("LFR_HERTZ", "10"))  # 30 for scene-clips.py
MOUTH_AHEAD, MOUTH_DOWN = 0.10, 0.05  # from the middle of the head: the eyes are level with it, the mouth is below them
UPPER, FORE = 0.308, 0.266  # arm lengths
THIGH, CALF = 0.458, 0.436
FLOOR = -0.93  # the ankles of somebody who stands, seen from the middle of the body
# The tester stands upright in the fist, its tube on top of the first finger: from the wrist to the tube's end, along the hand,
# up and to the left. Measured on the game's own tester, see GRIP in scene-clips.py.
ALONG, ABOVE, ASIDE = 0.159, 0.050, 0.045
MIDDLE = 0.09  # from the mouthpiece back to the middle of the tester
PEN_FROM_WRIST = (-0.015, 0.115, 0.055)  # from the wrist to where the fingers hold the pen: right, ahead, up
PEN_UP = 0.115  # from there to its tip
STEP = 0.28  # a foot long: heel to toe

NAMES = ["pelvis", "spine", "neck", "head", "l_arm", "l_elbow", "l_hand", "r_arm", "r_elbow", "r_hand",
         "l_leg", "l_knee", "l_foot", "r_leg", "r_knee", "r_foot"]


def ease(t, a, b):
    p = min(1, max(0, (t - a) / (b - a)))
    return p * p * (3 - 2 * p)


def mix(a, b, p):
    return tuple(x + (y - x) * p for x, y in zip(a, b))


def unit(a):
    long = math.sqrt(sum(v * v for v in a))
    return tuple(v / long for v in a)


def bend(root, end, one, two, pole):
    """The joint between two bones that go from root to end, bent towards the pole, and where the end really gets."""
    way = [h - s for h, s in zip(end, root)]
    far = min(math.sqrt(sum(v * v for v in way)), (one + two) * 0.998)
    straight = unit(way)
    along = (one ** 2 - two ** 2 + far ** 2) / (2 * far)
    off = math.sqrt(max(one ** 2 - along ** 2, 0))
    dot = sum(a * b for a, b in zip(pole, straight))
    side = unit([d - dot * u for d, u in zip(pole, straight)])
    middle = tuple(s + along * u + off * v for s, u, v in zip(root, straight, side))
    return middle, tuple(s + far * u for s, u in zip(root, straight))


def person(tall, lean=0.02, sway=0.0, hands=None, feet=None, drop=0.0, look_down=0.0, balance=0.0):
    """Joints seen by the person: right, ahead, up from the middle of a body that stands.

    hands and feet: {"l": place, "r": place} seen the same way, those left out hang or stand. drop: how far the hips sink.
    """
    k = tall / 1.8
    hands, feet = hands or {}, feet or {}

    def top(x, y, z):
        # The hips can shift under a steady head during the two standing tests.
        weight = balance * (1 - max(z, 0) / 0.655)
        return (x + weight + sway * (z + 0.9), y + lean * max(z, 0), z * k - (1 - k) - drop)

    j = {"pelvis": top(0, 0, 0.058), "spine": top(0, -0.03, 0.241), "neck": top(0, 0.01, 0.53),
         "head": top(0, 0.03 + 0.05 * look_down, 0.655 - 0.015 * look_down)}
    for side, name in ((-1, "l"), (1, "r")):
        shoulder = top(side * 0.19, -0.02, 0.465)
        elbow, wrist = bend(shoulder, hands.get(name, top(side * 0.26, 0.05, -0.09)), UPPER, FORE, (side * 0.35, -0.25, -1))
        hip = top(side * 0.095, 0.02, -0.037)
        knee, ankle = bend(hip, feet.get(name, (side * 0.1, 0, FLOOR * k - 1.0 * (1 - k))), THIGH * k, CALF * k, (side * 0.05, 1, 0))
        j.update({f"{name}_arm": shoulder, f"{name}_elbow": elbow, f"{name}_hand": wrist,
                  f"{name}_leg": hip, f"{name}_knee": knee, f"{name}_foot": ankle})
    return j


def world(p, at, turn):
    c, s = math.cos(turn), math.sin(turn)
    return (at[0] + c * p[0] - s * p[1], at[1] + s * p[0] + c * p[1], p[2])


def text(p):
    return " ".join(str(round(v * 1000)) for v in p)


class Scene:
    def __init__(self, name, near, seconds, held=None):
        self.name, self.seconds, self.worst = name, seconds, 0.0
        self.lines = [f"rec: mouth {round(MOUTH_AHEAD * 1000)} {round(-MOUTH_DOWN * 1000)}",
                      f"rec: take {name} near {round(near * 1000)} seconds {seconds} you - - them - -"]
        if held:
            self.lines.append(f"rec: held {held}")

    def times(self):
        return [n / HERTZ for n in range(int(self.seconds * HERTZ) + 1)]

    def add(self, t, you, them, thing=None):
        """you, them: joints, place and turn. thing: its middle, the way it points and its left."""
        for who, (j, at, turn) in (("y", you), ("t", them)):
            put = [text(world(j[k], at, turn)) for k in NAMES]
            for half in (0, 1):
                self.lines.append(f"rec: {who}{half + 1} {round(t * 1000)} -1 | {round(at[0] * 1000)} {round(at[1] * 1000)} 0 "
                                  f"{round(turn * 1000)} | " + " ".join(put[half * 8:half * 8 + 8]))
        if thing:
            middle, ahead, left = thing
            ends = [tuple(p + 0.1 * v for p, v in zip(middle, way)) for way in (ahead, left)]
            self.lines.append(f"rec: p {round(t * 1000)} | {text(middle)} | {text(ends[0])} | {text(ends[1])}")


def test_pose(tall, lean, sway, t, seconds, load, wrist=None):
    """Stagger the officer's stance under the working arm. Keep the subject's
    head at its test height while they settle their weight independently."""
    testing = wrist is not None
    ready = ease(t, 0, 0.74) - ease(t, seconds - 0.85, seconds)
    breath = math.sin(t * (1.43 if testing else 1.73) + (0.6 if testing else 2.9))
    shift = ready * (0.004 * breath + 0.019 * load)
    if not testing:
        return person(tall, lean, sway, balance=shift)
    feet = {"l": (-0.138, -0.057, FLOOR), "r": (0.126, 0.045, FLOOR)}
    return person(tall, lean + 0.009 * ready * breath, sway, {"r": wrist}, feet,
                  drop=0.010 + 0.007 * ready * (1 - 0.45 * breath), balance=shift)


def breath():
    near = 0.8
    s = Scene("own_breath", near, 12.0, "remote")
    for t in s.times():
        sway = 0.002 * math.sin(t * 1.6)
        blow = ease(t, 3.2, 4.0) - ease(t, 8.0, 8.8)
        driver = test_pose(1.75, 0.02 + 0.06 * blow, sway, t, s.seconds, 0.45 - 0.75 * blow)
        head = world(driver["head"], (0, near), math.pi)
        mouth = (head[0], head[1] - MOUTH_AHEAD, head[2] - MOUTH_DOWN)  # the officer looks ahead, so this is how they see it
        chest = (0.10, 0.27, 0.27)
        ready = (mouth[0] + 0.02, mouth[1] - 0.10, mouth[2] - 0.02)  # held out, just short of the mouth
        rest = (0.25, 0.14, -0.20)
        at = mix(rest, chest, ease(t, 0.4, 1.4))  # up to the chest, a look at it
        at = mix(at, ready, ease(t, 2.0, 3.0))
        at = mix(at, mouth, ease(t, 3.4, 4.0))
        at = mix(at, chest, ease(t, 8.4, 9.4))  # back, to read it
        at = mix(at, rest, ease(t, 11.0, 12.0))
        out = ease(t, 2.0, 3.0) - ease(t, 8.4, 9.4)
        look = ease(t, 0.4, 1.4) - ease(t, 11.0, 12.0)
        turn = mix((0, 0.6, -0.8), (-0.25, 0.8, 0.5), look)  # the way the tester points: down at the side, tilted to read it
        turn = unit(mix(turn, (0, 0.985, 0.17), out))  # and to the mouth
        over = unit(tuple((0, 0, 1)[i] - turn[2] * turn[i] for i in range(3)))  # out of the palm
        left = (over[1] * turn[2] - over[2] * turn[1], over[2] * turn[0] - over[0] * turn[2], over[0] * turn[1] - over[1] * turn[0])
        wrist = tuple(a - ALONG * v - ABOVE * u - ASIDE * w for a, v, u, w in zip(at, turn, over, left))
        brace = ease(t, 1.66, 2.73) - ease(t, 8.27, 9.47)
        officer = test_pose(1.8, 0.02 + 0.05 * out, -sway, t, s.seconds, 1.24 * brace - 0.34, wrist)
        real = tuple(p + ALONG * v + ABOVE * u + ASIDE * w for p, v, u, w in zip(officer["r_hand"], turn, over, left))
        if 4.2 <= t <= 8.0:
            s.worst = max(s.worst, math.dist(real, mouth))
        s.add(t, (officer, (0, 0), 0), (driver, (0, near), math.pi), (tuple(p - MIDDLE * v for p, v in zip(real, turn)), turn, left))
    return s, "the mouthpiece from the mouth"


def drunk_eye():
    return eye("own_eye_drunk", 0.028)


def eye(name="own_eye", drunk=0.0):
    """drunk: how much the driver sways to the sides, per metre of height, and half of it ahead and back. The pen does not follow that."""
    near = 1.0
    s = Scene(name, near, 16.0, "pen")
    for t in s.times():
        sway = 0.002 * math.sin(t * 1.3)
        settle = ease(t, 5.2, 6.7) - ease(t, 11.5, 13.3) - 0.45
        driver = test_pose(1.75, 0.02, sway, t, s.seconds, settle)
        head = world(driver["head"], (0, near), math.pi)
        if drunk:
            on = ease(t, 0, 1.5) - ease(t, 14.5, 16.0)
            driver = test_pose(1.75, 0.02 + on * drunk * (0.5 * math.sin(t * 1.9) + 0.4 * math.sin(t * 0.83)),
                               sway + on * drunk * (0.7 * math.sin(t * 1.27) + 0.3 * math.sin(t * 2.3)), t, s.seconds, settle)
        up = ease(t, 0.5, 1.6) - ease(t, 14.6, 15.8)
        # to one side and to the other, twice, two seconds from the middle to the end
        side = 0.19 * math.sin((min(max(t, 2.4), 14.4) - 2.4) * math.tau / 6) if t < 14.4 else 0
        # the tip is just above the eyes, the fingers hold the lower end, so the hand is below the officer's own face
        grip = mix((0.24, 0.24, -0.02), (side, head[1] - 0.085 - 0.33, head[2] + 0.02 - PEN_UP), up)
        turn, officer = 0.0, {}
        for _ in range(6):  # the hand points where the forearm points
            wrist = tuple(g - d for g, d in zip(grip, world(PEN_FROM_WRIST, (0, 0), turn)))
            officer = test_pose(1.8, 0.02 + 0.06 * up, -sway, t, s.seconds, 0.38 * up + 2.0 * side, wrist)
            way = [h - e for h, e in zip(officer["r_hand"], officer["r_elbow"])]
            turn = 0.7 * math.atan2(-way[0], way[1])
        real = tuple(w + d for w, d in zip(officer["r_hand"], world(PEN_FROM_WRIST, (0, 0), turn)))
        s.worst = max(s.worst, math.dist(real, grip))
        s.add(t, (officer, (0, 0), 0), (driver, (0, near), math.pi), (real, (0, 0, 1), (-math.cos(turn), -math.sin(turn), 0)))
    return s, "the pen from its way"


def watching(t):
    """The officer stands with the hands together in front of the belt."""
    sway = 0.002 * math.sin(t * 1.1)
    return person(1.8, 0.02, sway, {"r": (0.05, 0.22, 0.02), "l": (-0.05, 0.24, 0.0)})


def one_leg():
    near = 1.8
    s = Scene("own_one_leg", near, 16.0)
    for t in s.times():
        up = ease(t, 1.6, 2.6) - ease(t, 13.6, 14.6)
        shift = ease(t, 0.9, 1.7) - ease(t, 14.4, 15.3)  # the weight goes over the other foot first
        shake = up * (0.006 * math.sin(t * 2.1) + 0.004 * math.sin(t * 4.7))
        lean = -0.075 * shift
        floor = FLOOR
        raised = (0.09, 0.30 * up, floor + 0.15 * up + shake)
        arms = {"l": (-0.25 - 0.05 * up + shake, 0.05, -0.05), "r": (0.25 + 0.05 * up + shake, 0.05, -0.05)}
        driver = person(1.75, 0.02, lean / 0.9 + shake * 0.6, arms, {"l": (-0.1, 0, floor), "r": raised}, look_down=up)
        foot = driver["r_foot"]
        s.worst = max(s.worst, math.dist(foot, raised))
        s.add(t, (watching(t), (0, 0), 0), (driver, (0, near), math.pi))
    return s, "the raised foot from its place"


def walk():
    near, steps, pace = 1.5, 9, 0.75
    out, turned = 1.5, 1.5 + steps * pace
    back = turned + 2.6
    end = back + steps * pace + 1.0
    s = Scene("own_walk", near, round(end, 1))
    floor, narrow = FLOOR, 1.0
    for t in s.times():
        # The two feet along the line, in metres from the first: which one moves, from where to where.
        going = min(max((t - out) / pace, 0), steps)
        coming = min(max((t - back) / pace, 0), steps)
        turn = -math.pi * ease(t, turned + 0.2, back - 0.2)  # to the right: the left foot is the one in front then
        foot = {"l": 0.0, "r": STEP}  # heel to toe before the first step
        lift = {"l": 0.0, "r": 0.0}
        aside = {"l": 0.0, "r": 0.0}  # the foot that moves goes around the one that stands
        for n in range(steps):  # the foot behind goes in front of the other one
            who, p = "lr"[n % 2], min(max(going - n, 0), 1)
            foot[who] += 2 * STEP * ease(p, 0.2, 0.9)
            lift[who] += 0.05 * math.sin(math.pi * ease(p, 0.05, 0.95))
            aside[who] += 0.14 * max(0, math.sin(math.pi * p)) ** 0.5
        for n in range(steps):  # after the turn it is the same again, the other way
            who, p = "lr"[n % 2], min(max(coming - n, 0), 1)
            foot[who] -= 2 * STEP * ease(p, 0.2, 0.9)
            lift[who] += 0.05 * math.sin(math.pi * ease(p, 0.05, 0.95))
            aside[who] += 0.14 * max(0, math.sin(math.pi * p)) ** 0.5
        if turned < t < back:  # small steps on the spot
            p = (t - turned) / (back - turned) * 4
            lift["lr"[int(p) % 2]] += 0.03 * math.sin(math.pi * (p % 1))
        middle = (foot["l"] + foot["r"]) / 2
        moving = 1 if 0 < going < steps or 0 < coming < steps else 0
        wobble = 0.012 * math.sin(t * 2.3) * moving
        c, sn = math.cos(turn), math.sin(turn)
        feet = {}
        for who in "lr":  # on the line, seen by the body, which turns
            ahead = foot[who] - middle
            feet[who] = (sn * ahead + (aside[who] if who == "r" else -aside[who]), c * ahead, floor + lift[who])
        apart = [abs(a - b) for a, b in zip(feet["l"], feet["r"])]
        if apart[1] < 0.268:  # next to each other: the shoes are 9 cm wide
            narrow = min(narrow, apart[0])
        arms = {"l": (-0.24 + wobble, 0.04, -0.06), "r": (0.24 + wobble, 0.04, -0.06)}
        driver = person(1.75, 0.02, wobble * 0.7, arms, feet, 0.03, moving)
        s.worst = max(s.worst, *(math.dist(driver[w + "_foot"], feet[w]) for w in "lr"))
        s.add(t, (watching(t), (0, 0), 0), (driver, (0, near + middle), turn))
    print(f"own_walk: passing each other, the middles of the feet are at least {narrow * 100:.1f} cm apart (a shoe is 9 cm wide)")
    return s, "the feet from their places"


def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else "."
    os.makedirs(folder, exist_ok=True)
    for make in (breath, eye, drunk_eye, one_leg, walk):
        s, what = make()
        path = os.path.join(folder, s.name + ".log")
        with open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(s.lines) + "\n")
        print(f"{path}: {s.seconds} s, {what}: at most {s.worst * 100:.1f} cm")


if __name__ == "__main__":
    main()
