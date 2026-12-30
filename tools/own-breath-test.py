#!/usr/bin/env python3
"""LFR's own breath test, made from scratch: writes the movement as recorder lines, for tools/blender-scenes.py to draw.

    python3 tools/own-breath-test.py > breath.log && python3 tools/blender-scenes.py breath.log --out DIR

Nothing here comes from the game's files. The bodies have ordinary proportions (1.80 m and 1.75 m), not measured ones, and the
arm is worked out backwards from where the tester has to be: at the mouth. A draft to look at. To become a clip for the game it
still needs the game's skeleton (which way each joint turns).
"""
import math

NEAR, SECONDS, HERTZ = 0.78, 12.0, 10
MOUTH_AHEAD, MOUTH_DOWN = 0.095, 0.07  # from the middle of the head: the eyes are level with it, the mouth is below them
UPPER, FORE = 0.29, 0.27  # arm lengths
# The tester lies in the palm like a remote control: from the wrist to the mouthpiece, along it and across it.
ALONG, ABOVE = 0.165, 0.028
MIDDLE = 0.09  # from the mouthpiece back to the middle of the tester


def ease(t, a, b):
    p = min(1, max(0, (t - a) / (b - a)))
    return p * p * (3 - 2 * p)


def mix(a, b, p):
    return tuple(x + (y - x) * p for x, y in zip(a, b))


def unit(a):
    long = math.sqrt(sum(v * v for v in a))
    return tuple(v / long for v in a)


def arm(shoulder, hand, out):
    """The elbow for a hand at this place, hanging down and a little to the outside."""
    way = [h - s for h, s in zip(hand, shoulder)]
    far = min(math.sqrt(sum(v * v for v in way)), (UPPER + FORE) * 0.985)
    straight = unit(way)
    along = (UPPER ** 2 - FORE ** 2 + far ** 2) / (2 * far)
    off = math.sqrt(max(UPPER ** 2 - along ** 2, 0))
    down = [out * 0.35, 0, -1]
    dot = sum(a * b for a, b in zip(down, straight))
    side = [d - dot * u for d, u in zip(down, straight)]
    long = math.sqrt(sum(v * v for v in side))
    elbow = tuple(s + along * u + off * v / long for s, u, v in zip(shoulder, straight, side))
    return elbow, tuple(s + far * u for s, u in zip(shoulder, straight))


def person(t, tall, lean, hand, sway):
    """Joints seen by the person: right, ahead, up from the middle of the body. hand: where the right wrist goes, or nil."""
    k = tall / 1.8
    top = lambda x, y, z: (x + sway * z, y + lean * max(z, 0), z * k)
    j = {"pelvis": (0, 0, 0), "spine": top(0, 0, 0.32), "neck": top(0, 0.01, 0.53), "head": top(0, 0.05, 0.69)}
    for side, name in ((-1, "l"), (1, "r")):
        shoulder = top(side * 0.18, 0, 0.47)
        rest = top(side * 0.25, 0.07, -0.06)
        to = hand if side == 1 and hand else rest
        elbow, wrist = arm(shoulder, to, side)
        j.update({f"{name}_arm": shoulder, f"{name}_elbow": elbow, f"{name}_hand": wrist,
                  f"{name}_leg": (side * 0.1, 0, -0.05), f"{name}_knee": (side * 0.11, 0.03, -0.47 * k),
                  f"{name}_foot": (side * 0.12, 0, -0.9 * k)})
    return j


NAMES = ["pelvis", "spine", "neck", "head", "l_arm", "l_elbow", "l_hand", "r_arm", "r_elbow", "r_hand",
         "l_leg", "l_knee", "l_foot", "r_leg", "r_knee", "r_foot"]


def text(p):
    return " ".join(str(round(v * 1000)) for v in p)


def main():
    print(f"rec: mouth {round(MOUTH_AHEAD * 1000)} {round(-MOUTH_DOWN * 1000)}")
    print("rec: held")
    print(f"rec: take own_breath near {round(NEAR * 1000)} seconds {SECONDS} you - - them - -")
    for n in range(int(SECONDS * HERTZ) + 1):
        t = n / HERTZ
        breath = 0.004 * math.sin(t * 1.6)
        blows = ease(t, 3.2, 4.0) - ease(t, 8.0, 8.8)
        driver = person(t, 1.75, 0.02 + 0.06 * blows, None, breath)
        head = driver["head"]
        mouth = (-head[0], NEAR - head[1] - MOUTH_AHEAD, head[2] - MOUTH_DOWN)  # seen by the officer, who is opposite
        chest = (0.10, 0.27, 0.27)
        ready = (mouth[0] + 0.02, mouth[1] - 0.10, mouth[2] - 0.02)  # held out, just short of the mouth
        rest = (0.25, 0.07, -0.06)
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
        wrist = tuple(a - ALONG * v - ABOVE * u for a, v, u in zip(at, turn, over))
        officer = person(t, 1.8, 0.05 * out, wrist, -breath)
        for who, j, y, way, heading in (("y", officer, 0, 1, 0), ("t", driver, NEAR, -1, 3142)):
            put = [text((p[0] * way, y + p[1] * way, p[2])) for p in (j[k] for k in NAMES)]
            for half in (0, 1):
                print(f"rec: {who}{half + 1} {round(t * 1000)} -1 | 0 {round(y * 1000)} 0 {heading} | " + " ".join(put[half * 8:half * 8 + 8]))
        real = tuple(w + ALONG * v + ABOVE * u for w, v, u in zip(officer["r_hand"], turn, over))
        middle = tuple(p - MIDDLE * v for p, v in zip(real, turn))
        ends = [tuple(p + 0.1 * v for p, v in zip(middle, way)) for way in (turn, left)]
        print(f"rec: p {round(t * 1000)} | {text(middle)} | {text(ends[0])} | {text(ends[1])}")
        gap = math.dist(real, mouth)
        if 4.2 <= t <= 8.0:
            worst.append(gap)


worst = []
if __name__ == "__main__":
    main()
    import sys
    print(f"from 4.2 to 8.0 s the mouthpiece is at most {max(worst) * 100:.1f} cm from the mouth", file=sys.stderr)
