#!/usr/bin/env python3
"""Builds the test scenes in Blender, to scale, from what LFR's recorder wrote to vise.log, and checks them.

    pip install bpy pillow          (Blender as a Python module; tried with 5.2.6 on Python 3.13)
    python3 tools/blender-scenes.py vise.log --out DIR [--near breath=0.75] [--out-from-car 1.3] [--car 1.9x4.8x1.45]

For every take it writes a .blend file that can be opened and played in Blender, a sheet of pictures (front, side and top at
eight moments), and says: how far the breath tester is from the mouth, and how close the driver comes to the car, which stands
along the way the driver walks, once on each side. --near and --out-from-car try other places without the game.

What is measured: every joint and the thing in the hand, ten times a second. What is not: the bodies are drawn as thick lines
around those joints, the mouth is a point 10 cm ahead of the middle of the head, and the car is a box of the size given.
"""
import argparse
import importlib.util
import math
import os
import shutil
import subprocess

import bpy
from mathutils import Matrix, Vector
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("scene_preview", os.path.join(HERE, "scene-preview.py"))
preview = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preview)

FPS = 10
THICK = {"pelvis": 0.13, "spine": 0.15, "neck": 0.06, "head": 0.1, "l_leg": 0.09, "r_leg": 0.09, "l_knee": 0.06, "r_knee": 0.06,
         "l_hand": 0.032, "r_hand": 0.032}
LIMB = 0.045
EYES_UP = 0.075  # above the mouth
WALKS = {"walk_turn", "own_walk"}  # takes where the driver needs room along the car
MOMENTS = 6
CLOSE = 0.95  # metres across the picture of the heads
GAP_M = 0.25  # half a body: closer to the car than this, an arm or a leg can touch it


def material(name, color):
    m = bpy.data.materials.new(name)
    m.diffuse_color = (*color, 1)
    if m.node_tree is None:
        m.use_nodes = True
    shader = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = 0.7
    return m


def solid(kind, name, mat):
    if kind == "rod":
        bpy.ops.mesh.primitive_cylinder_add(vertices=16, radius=1, depth=1)
    elif kind == "ball":
        bpy.ops.mesh.primitive_uv_sphere_add(segments=20, ring_count=12, radius=1)
    else:
        bpy.ops.mesh.primitive_cube_add(size=1)
    o = bpy.context.object
    o.name = name
    o.rotation_mode = "QUATERNION"
    o.data.materials.append(mat)
    return o


def key(o, frame, place, scale, turn=None):
    o.location, o.scale = place, scale
    o.keyframe_insert("location", frame=frame)
    o.keyframe_insert("scale", frame=frame)
    if turn is not None:
        if o.rotation_quaternion.dot(turn) < 0:
            turn = -turn
        o.rotation_quaternion = turn
        o.keyframe_insert("rotation_quaternion", frame=frame)


def moved(take, near):
    """The frames in order, with you moved to another distance when that is asked for."""
    shift = 0 if near is None else take["near"] - near
    out = []
    for ms, f in sorted(take["frames"].items()):
        g = {"ms": ms}
        for who in "yt":
            if who in f:
                up = Vector((0, shift if who == "y" else 0, 0))
                g[who] = {"at": Vector(f[who]["at"]) + up, "turn": f[who]["turn"],
                          "bones": {n: Vector(p) + up for n, p in f[who]["bones"].items()}}
        if "thing" in f:
            g["thing"] = [Vector(p) + Vector((0, shift, 0)) for p in f["thing"]]
        out.append(g)
    return out


def floor_of(frames):
    feet = [w["bones"][b].z for f in frames for w in (f.get("y"), f.get("t")) if w for b in ("l_foot", "r_foot") if b in w["bones"]]
    return min(feet) - 0.08 if feet else -1.0


def body(who, frames, mat, skin, gripping=()):
    rods = {link: solid("rod", f"{who} {link[1]}", mat) for link in preview.LINKS}
    balls = {b: solid("ball", f"{who} {b} joint", mat) for b in preview.BONES}
    hands = {h: solid("ball", f"{who} {h} open", skin) for h in ("l_hand", "r_hand") if h not in gripping}
    for n, f in enumerate(frames):
        bones = f[who]["bones"] if who in f else {}
        for (a, b), rod in rods.items():
            if a in bones and b in bones and (bones[b] - bones[a]).length > 0.001:
                way = bones[b] - bones[a]
                thick = THICK.get(b, LIMB)
                key(rod, n + 1, bones[a] + way / 2, (thick, thick, way.length), way.to_track_quat("Z", "Y"))
        for h, hand in hands.items():
            if h in bones and h[0] + "_elbow" in bones and (bones[h] - bones[h[0] + "_elbow"]).length > 0.001:
                way = (bones[h] - bones[h[0] + "_elbow"]).normalized()
                key(hand, n + 1, bones[h] + way * 0.055, (0.042, 0.03, 0.075), way.to_track_quat("Z", "Y"))
        for b, ball in balls.items():
            if b in bones:
                key(ball, n + 1, bones[b], (THICK.get(b, LIMB),) * 3)


def face(who, frames, white, dark, skin):
    """Eyes, a nose and a mouth, so that anybody sees which is which. They turn with the body, not with the head.
    The pupils follow the thing in the hand when it is near."""
    parts = {n: solid("ball", f"{who} {n}", m) for n, m in (("left eye", white), ("right eye", white), ("left pupil", dark),
                                                            ("right pupil", dark), ("nose", skin), ("lips", dark))}
    for n, f in enumerate(frames):
        if who not in f or "head" not in f[who]["bones"]:
            continue
        fx, fy = preview.ahead(f[who]["turn"])
        ahead, right, up = Vector((fx, fy, 0)), Vector((fy, -fx, 0)), Vector((0, 0, 1))
        mouth, turn = Vector(preview.mouth(f[who])), ahead.to_track_quat("Y", "Z")
        for side, name in ((-1, "left"), (1, "right")):
            eye = mouth + up * EYES_UP + right * side * 0.034 - ahead * 0.008
            key(parts[name + " eye"], n + 1, eye, (0.017, 0.01, 0.013), turn)
            gaze = Vector()
            if who == "t" and "thing" in f and (f["thing"][0] - eye).length < 0.6:
                way = (f["thing"][0] - eye).normalized()
                gaze = right * way.dot(right) * 0.013 + up * way.dot(up) * 0.008
            key(parts[name + " pupil"], n + 1, eye + ahead * 0.008 + gaze, (0.008, 0.005, 0.009), turn)
        key(parts["nose"], n + 1, mouth + up * 0.036 + ahead * 0.006, (0.012, 0.018, 0.018), turn)
        key(parts["lips"], n + 1, mouth, (0.028, 0.008, 0.008), turn)


def held(kind, frames, green, dark, skin):
    """The thing in the right hand. "remote": the tester lies in the palm, the fingers close around its left side and the thumb
    over it. "pen": it stands between the thumb and the first finger, the others are curled."""
    def part(kind, name, mat, middle, size, way=None):
        return solid(kind, name, mat), Vector(middle), size, way

    # seen by the tester: ahead, left, up, from its middle
    parts = [] if kind == "pen" else [part("box", "tester", green, (0, 0, 0), (0.12, 0.05, 0.024)),
             part("rod", "mouthpiece", dark, (0.075, 0, 0), (0.007, 0.007, 0.03), (1, 0, 0)),
             part("box", "screen", dark, (0.02, 0, 0.0125), (0.035, 0.034, 0.002)),
             part("ball", "palm", skin, (-0.02, 0, -0.026), (0.052, 0.042, 0.015))]

    def bone(name, a, b, thick):
        a, b = Vector(a), Vector(b)
        parts.append(part("rod", name, skin, (a + b) / 2, (thick, thick, (b - a).length), tuple(b - a)))
        parts.append(part("ball", name + " end", skin, b, (thick,) * 3))
        parts.append(part("ball", name + " start", skin, a, (thick,) * 3))

    if kind == "pen":  # from where the fingers hold it: ahead is up here, up is towards the officer. The wrist is at -0.055, -0.015, 0.115
        parts += [part("rod", "pen", green, (0.035, 0, 0), (0.0045, 0.0045, 0.145), (1, 0, 0)),
                  part("rod", "tip", dark, (0.111, 0, 0), (0.003, 0.003, 0.010), (1, 0, 0)),
                  part("ball", "palm", skin, (-0.036, -0.012, 0.078), (0.040, 0.019, 0.048), (-0.35, -0.05, 1))]
        bone("first a", (-0.022, 0.002, 0.058), (0.012, 0.016, 0.026), 0.0088)  # over the pen's left side
        bone("first b", (0.012, 0.016, 0.026), (0.004, 0.009, -0.004), 0.0075)
        bone("second a", (-0.022, 0.006, 0.046), (-0.012, 0.018, 0.014), 0.0085)
        bone("second b", (-0.012, 0.018, 0.014), (-0.016, 0.003, -0.011), 0.0075)  # its tip is in front of the pen
        bone("thumb a", (-0.042, -0.026, 0.066), (-0.018, -0.027, 0.032), 0.0105)
        bone("thumb b", (-0.018, -0.027, 0.032), (0.0, -0.011, 0.004), 0.009)  # against its right side
        for i in range(2):  # the other two are curled into the palm
            x = -0.040 - i * 0.017
            bone(f"finger {i}a", (x, 0.004, 0.050), (x - 0.004, 0.016, 0.022), 0.0085)
            bone(f"finger {i}b", (x - 0.004, 0.016, 0.022), (x - 0.010, -0.004, 0.018), 0.008)
            bone(f"finger {i}c", (x - 0.010, -0.004, 0.018), (x - 0.012, -0.014, 0.036), 0.0075)
    for i in range(4 if kind == "remote" else 0):
        x = 0.026 - i * 0.019
        bone(f"finger {i}a", (x, 0.02, -0.026), (x, 0.036, -0.010), 0.009)
        bone(f"finger {i}b", (x, 0.036, -0.010), (x, 0.033, 0.013), 0.008)
        bone(f"finger {i}c", (x, 0.033, 0.013), (x, 0.016, 0.021), 0.0075)
    if kind == "remote":
        bone("thumb a", (-0.045, -0.025, -0.024), (-0.03, -0.037, 0.0), 0.012)
        bone("thumb b", (-0.03, -0.037, 0.0), (-0.012, -0.022, 0.021), 0.010)
    for n, f in enumerate(frames):
        if len(f.get("thing", ())) != 3:
            continue
        at, x, y = f["thing"]
        ahead = (x - at).normalized()
        left = ((y - at) - ahead * (y - at).dot(ahead)).normalized()
        frame = Matrix((ahead, left, ahead.cross(left))).transposed().to_quaternion()
        for o, middle, size, way in parts:
            turn = frame @ Vector(way).to_track_quat("Z", "Y") if way else frame
            key(o, n + 1, at + frame @ middle, size, turn)


def shoes(who, frames, mat):
    for foot in ("l_foot", "r_foot"):
        shoe = solid("box", f"{who} {foot} shoe", mat)
        for n, f in enumerate(frames):
            if who in f and foot in f[who]["bones"]:
                fx, fy = preview.ahead(f[who]["turn"])
                ahead = Vector((fx, fy, 0))
                key(shoe, n + 1, f[who]["bones"][foot] + ahead * 0.06 - Vector((0, 0, 0.045)), (0.09, 0.27, 0.07),
                    ahead.to_track_quat("Y", "Z"))


COLORS = {"car": (0.75, 0.75, 0.8), "dark": (0.05, 0.05, 0.06), "seat": (0.22, 0.2, 0.18), "steel": (0.9, 0.75, 0.1), "bag": (0.05, 0.3, 0.12)}


def solids(take, frames):
    """Cars, doors, handcuffs: what our own scenes put around the people."""
    colors = {}
    for (name, kind, color), places in take.get("solids", {}).items():
        colors[color] = colors.get(color) or material("solid " + color, COLORS[color])
        o = solid(kind, name, colors[color])
        for ms, (at, size, ahead, up) in places:
            y, z = Vector(ahead).normalized(), Vector(up)
            z = (z - y * z.dot(y)).normalized() if kind == "box" else z.normalized()
            if kind == "box":
                turn = Matrix((y.cross(z), y, z)).transposed().to_quaternion()
            else:
                turn = z.to_track_quat("Z", "Y")
            n = next((i for i, f in enumerate(frames) if f["ms"] >= ms), 0)
            if len(places) == 1:
                o.location, o.scale, o.rotation_quaternion = at, size, turn
            else:
                key(o, n + 1, Vector(at), size, turn)


def car_box(first, side, away, size):
    """The car next to somebody who looks along it: its middle, on their right (1) or left (-1)."""
    fx, fy = preview.ahead(first["turn"])
    right = Vector((fy, -fx, 0))
    wide, _, _ = size
    return first["at"] + right * side * (away + wide / 2), right, Vector((fx, fy, 0))


def clearance(frames, middle, right, along, size):
    """The least room between any joint of the driver and the car, and when. Below 0: inside it."""
    best = None
    for f in frames:
        for p in f["t"]["bones"].values() if "t" in f else ():
            off = p - middle
            a, b = abs(off.dot(right)) - size[0] / 2, abs(off.dot(along)) - size[1] / 2
            far = math.hypot(max(a, 0), max(b, 0)) if a > 0 or b > 0 else max(a, b)
            if best is None or far < best[0]:
                best = (far, f["ms"] / 1000)
    return best


def look(camera, at, way, wide):
    camera.location = at + way * 12
    camera.rotation_euler = (-way).to_track_quat("-Z", "Y").to_euler()
    camera.data.ortho_scale = wide


def build(take, near, away, size):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    frames = moved(take, near)
    if not frames:
        return None
    blue, red = material("you", (0.05, 0.14, 0.5)), material("driver", (0.55, 0.1, 0.08))
    green, grey, black = material("thing", (0.02, 0.6, 0.15)), material("ground", (0.5, 0.5, 0.5)), material("dark", (0.01, 0.01, 0.01))
    skin = material("skin", (0.75, 0.45, 0.3))
    white, grip = material("eyes", (1, 1, 1)), take.get("held")
    for who, clothes, shoe in (("y", blue, (0.03, 0.05, 0.15)), ("t", red, (0.2, 0.04, 0.03))):
        if any(who in f for f in frames):
            body(who, frames, clothes, skin, ("r_hand",) if grip and who == "y" else ())
            shoes(who, frames, material("shoes " + who, shoe))
            face(who, frames, white, black, clothes)
    if grip:
        held(grip, frames, green, black, skin)
    solids(take, frames)
    thing = solid("rod", "thing", green)
    for n, f in enumerate(frames):
        if "thing" in f and len(f["thing"]) == 3 and not grip:
            at, x, _ = f["thing"]
            key(thing, n + 1, at, (0.02, 0.02, 0.15), (x - at).to_track_quat("Z", "Y"))
    if grip or not any(len(f.get("thing", ())) == 3 for f in frames):
        bpy.data.objects.remove(thing)
    low = floor_of(frames)
    ground = solid("box", "ground", grey)
    ground.location, ground.scale = (0, 0, low - 0.05), (30, 30, 0.1)
    report = []
    if take["name"] in WALKS and "t" in frames[0]:
        for side, name in ((1, "right"), (-1, "left")):
            middle, right, along = car_box(frames[0]["t"], side, away, size)
            far, when = clearance(frames, middle, right, along, size)
            verdict = "WALKS INTO THE CAR" if far <= 0 else "touches it, most likely" if far < GAP_M else "free"
            report.append(f"  car on the {name}, {away:.2f} m away: the closest joint is {far:+.2f} m from it at {when:.1f} s, {verdict}")
        middle, right, along = car_box(frames[0]["t"], 1, away, size)
        car = solid("box", "car", material("car", (0.75, 0.75, 0.8)))
        car.location, car.scale = (middle.x, middle.y, low + size[2] / 2), size
        car.rotation_quaternion = along.to_track_quat("Y", "Z")
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
    sun.data.energy, sun.rotation_euler = 3, (0.6, 0.3, 0)
    camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
    camera.data.type = "ORTHO"
    scene.collection.objects.link(sun)
    scene.collection.objects.link(camera)
    scene.camera = camera
    scene.world = bpy.data.worlds.new("sky")
    sky = next(n for n in scene.world.node_tree.nodes if n.type == "BACKGROUND") if scene.world.node_tree else None
    if sky is not None:
        sky.inputs["Color"].default_value, sky.inputs["Strength"].default_value = (0.8, 0.85, 0.9, 1), 0.8
    scene.render.fps, scene.frame_start, scene.frame_end = FPS, 1, len(frames)
    return frames, report


def ready(threads):
    scene = bpy.context.scene
    if not hasattr(scene, "cycles"):
        bpy.ops.preferences.addon_enable(module="cycles")
    scene.render.engine = "CYCLES"  # the only one that needs no graphics card
    scene.cycles.device, scene.cycles.samples = "CPU", 16
    scene.cycles.use_denoising = False  # takes longer than the picture itself
    if threads:
        scene.render.threads_mode, scene.render.threads = "FIXED", threads


def movie(take, frames, folder):
    """Every moment from the front and the side at an angle, as a video that plays at the real speed. Needs ffmpeg."""
    scene, camera = bpy.context.scene, bpy.context.scene.camera
    scene.render.resolution_x, scene.render.resolution_y = 520, 390
    scene.cycles.samples, scene.cycles.max_bounces = 6, 1
    scene.render.use_persistent_data = True  # only what moves is read again
    pelvis = [f[w]["at"] for f in frames for w in "yt" if w in f]
    low, high = (Vector([pick(p[i] for p in pelvis) for i in range(3)]) for pick in (min, max))
    walks = take["name"] in WALKS
    way = Vector((-1, 0.75 if walks else -0.35, 0.5 if walks else 0.25)).normalized()
    if "view" in take:
        look(camera, Vector(take["view"][4:]), Vector(take["view"][:3]).normalized(), take["view"][3] * 1.3)
    else:
        look(camera, (low + high) / 2 - Vector((0, 0, 0 if walks else -0.15)), way, max(3.1, (high - low).length * 1.2 + 2.2))
    spot = os.path.join(folder, take["name"] + "-frames")
    os.makedirs(spot, exist_ok=True)
    for n in range(len(frames)):
        scene.frame_set(n + 1)
        scene.render.filepath = os.path.join(spot, f"{n:04d}.png")
        bpy.ops.render.render(write_still=True)
    path = os.path.join(folder, take["name"] + ".mp4")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-framerate", str(FPS), "-i", os.path.join(spot, "%04d.png"), "-pix_fmt", "yuv420p",
                    "-r", "30", path], check=True)
    shutil.rmtree(spot)
    print("  " + path)


def pictures(take, frames, folder):
    scene, camera = bpy.context.scene, bpy.context.scene.camera
    scene.render.resolution_x, scene.render.resolution_y = 420, 420
    own = [("front", Vector((0, -1, 0))), ("side", Vector((-1, 0, 0))), ("top", Vector((0, 0, 1)))]
    things = any("thing" in f for f in frames)
    rows = len(own) + (2 if things and "view" not in take else 1)
    sheet = Image.new("RGB", (420 * MOMENTS, 420 * rows), "white")
    pen = ImageDraw.Draw(sheet)
    spots = [f[w]["at"] for f in frames for w in "yt" if w in f]
    reach = max(max(p[i] for p in spots) - min(p[i] for p in spots) for i in (0, 1))
    wide = max(2.4, min(reach + 2, 8))
    middle = Vector(((max(p.x for p in spots) + min(p.x for p in spots)) / 2, (max(p.y for p in spots) + min(p.y for p in spots)) / 2, -0.05))
    for n in range(MOMENTS):
        at = round(n * (len(frames) - 1) / (MOMENTS - 1))
        scene.frame_set(at + 1)
        heads = [frames[at][w]["bones"]["head"] for w in "yt" if w in frames[at] and "head" in frames[at][w]["bones"]]
        between = sum(heads, Vector()) / len(heads) - Vector((0, 0, 0.1)) if heads else middle
        hand = frames[at]["thing"][0] if "thing" in frames[at] else frames[at]["y"]["bones"].get("r_hand", middle)
        views = [(name, way, middle, wide) for name, way in own]
        if "view" in take:
            v = take["view"]
            hands = [p for n, p in frames[at]["y"]["bones"].items() if n in ("l_hand", "r_hand")]
            views = [("angle", Vector(v[:3]).normalized(), Vector(v[4:]), v[3]), ("side", Vector((-1, 0, 0)), Vector(v[4:]), v[3]),
                     ("top", Vector((0, 0, 1)), Vector(v[4:]), v[3]), ("the hands", Vector(v[:3]).normalized(), sum(hands, Vector()) / 2, 1.1)]
        if "view" in take:
            pass
        elif things:
            views += [("close, side", Vector((-1, 0, 0)), between, CLOSE),
                      ("the hand", Vector((-0.75, -0.35, 0.55)).normalized(), hand, 0.34)]
        else:
            ankles = [p for n, p in frames[at]["t"]["bones"].items() if n in ("l_foot", "r_foot")]
            views.append(("the feet", Vector((-1, -0.3, 0.35)).normalized(), sum(ankles, Vector()) / 2, 1.1))
        for row, (name, way, to, across) in enumerate(views):
            look(camera, to, way, across)
            scene.render.filepath = os.path.join(folder, take["name"] + "-one.png")
            bpy.ops.render.render(write_still=True)
            sheet.paste(Image.open(scene.render.filepath).convert("RGB"), (420 * n, 420 * row))
            pen.text((420 * n + 8, 420 * row + 6), f"{name} {frames[at]['ms'] / 1000:.1f} s", fill="black")
    os.remove(os.path.join(folder, take["name"] + "-one.png"))
    path = os.path.join(folder, take["name"] + ".png")
    sheet.save(path)
    print("  " + path)


def main():
    ask = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ask.add_argument("log")
    ask.add_argument("--out", required=True)
    ask.add_argument("--movie", action="store_true", help="a video too")
    ask.add_argument("--movie-only", action="store_true", help="only the video")
    ask.add_argument("--threads", type=int, default=0, help="to draw several scenes at once")
    ask.add_argument("--take", action="append", help="only this one")
    ask.add_argument("--near", action="append", default=[], metavar="TAKE=METRES")
    ask.add_argument("--out-from-car", type=float, default=1.3, metavar="METRES")
    ask.add_argument("--car", default="1.9x4.8x1.45", metavar="WIDExLONGxHIGH")
    args = ask.parse_args()
    near = {k: float(v) for k, v in (n.split("=") for n in args.near)}
    size = tuple(float(v) for v in args.car.split("x"))
    os.makedirs(args.out, exist_ok=True)
    folder = os.path.abspath(args.out)
    for take in preview.read(args.log):
        if args.take and take["name"] not in args.take:
            continue
        preview.numbers_of(take)
        made = build(take, near.get(take["name"]), args.out_from_car, size)
        if made is None:
            continue
        frames, report = made
        for line in report:
            print(line)
        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(folder, take["name"] + ".blend"))
        ready(args.threads)
        if not args.movie_only:
            pictures(take, frames, folder)
        if args.movie or args.movie_only:
            movie(take, frames, folder)


if __name__ == "__main__":
    main()
