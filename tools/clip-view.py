#!/usr/bin/env python3
"""Draws clips of ours the way the game would play them, in Blender: joint after joint from the turns in the clip files' source.

    python3 tools/clip-view.py CLIPS SCENES own_patdown --out DIR [--movie]

CLIPS is what scene-clips.py wrote (lfr_*.vanim.json and paths.json), SCENES the folder with the scenes' lines, for the car.
The palms are light and the backs of the hands dark, so that a hand the wrong way round is seen. Needs bpy, Pillow and ffmpeg.
"""
import argparse
import importlib.util
import json
import math
import os
import shutil
import subprocess

import bpy
from mathutils import Matrix, Quaternion, Vector
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, file))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


clips, draw = load("scene_clips", "scene-clips.py"), load("blender_scenes", "blender-scenes.py")
PARENT = dict(clips.PARENT)  # as measured in the game
for s in "lr":
    for f in range(5):
        for k in range(3):
            PARENT[f"{s}_finger{f}{k}"] = f"{s}_hand" if k == 0 else f"{s}_finger{f}{k - 1}"
FINGER = [[(0.010, 0.040, -0.017), (0.055, 0, 0), (0.034, 0, 0)], [(0.013, 0.029, -0.006), (0.073, 0, 0), (0.048, 0, 0)],
          [(0.016, 0.006, -0.009), (0.070, 0, 0), (0.050, 0, 0)], [(0.014, -0.015, -0.009), (0.065, 0, 0), (0.048, 0, 0)],
          [(0.011, -0.036, -0.015), (0.062, 0, 0), (0.038, 0, 0)]]


def place(name):
    side, part = (name[0], name[2:]) if name[1:2] == "_" else ("r", name)
    p = FINGER[int(part[6])][int(part[7])] if part.startswith("finger") else clips.PLACE.get(part, (0, 0, 0))
    return Vector((p[0], p[1], -p[2] if side == "l" else p[2]))


def stand(clip, ground, k, step):
    """Every joint of every moment, in the world."""
    tracks = {}
    for t in clip["tracks"]:
        tracks[t["bone"][5:], t["kind"]] = t["keyframes"]
    out = []
    for n in range(0, clip["frames"], step):
        _, x, y, turn = ground[0]  # they stay where they began, the clip does the rest
        level, (right, ahead, up), q = Matrix.Rotation(turn, 3, "Z"), tracks["root", "boneTranslation"][n], tracks["root", "boneRotation"]
        q = q[n] if len(q) > 1 else q[0]
        joints = {"root": (Vector((x, y, 0)) + level @ Vector((right, ahead, up - (1 - k))), level @ Quaternion((q[3], q[0], q[1], q[2])).to_matrix())}
        for name, parent in PARENT.items():
            keys = tracks[name, "boneRotation"]
            q = keys[n] if len(keys) > 1 else keys[0]
            at, axes = joints[parent]
            joints[name] = (at + axes @ (place(name) * k), axes @ Quaternion((q[3], q[0], q[1], q[2])).to_matrix())
        out.append(joints)
    return out


def person(who, moments, cloth, skin, palm, dark):
    def part(kind, name, mat, joint, middle, size, way=None):
        o = draw.solid(kind, f"{who} {name}", mat)
        for n, joints in enumerate(moments):
            at, axes = joints[joint]
            turn = axes.to_quaternion() @ (Vector(way).to_track_quat("Z", "Y") if way else Quaternion())
            draw.key(o, n + 1, at + axes @ Vector(middle), size, turn)

    x = (1, 0, 0)
    part("ball", "hips", cloth, "pelvis", (0.03, 0.01, 0), (0.12, 0.11, 0.165))
    part("ball", "belly", cloth, "spine1", (0.02, 0.02, 0), (0.15, 0.11, 0.15))
    part("ball", "chest", cloth, "spine3", (0.10, 0.045, 0), (0.18, 0.125, 0.175))
    part("rod", "neck", skin, "neck1", (0.0, 0, 0), (0.055, 0.055, 0.17), (1, 0, 0))
    part("ball", "head", skin, "head", (0.05, 0.02, 0), (0.125, 0.10, 0.078))
    part("ball", "nose", skin, "head", (-0.005, 0.118, 0), (0.02, 0.02, 0.013))
    part("box", "glasses", dark, "head", (0.035, 0.10, 0), (0.025, 0.04, 0.13))
    for s, sign in (("l", 1), ("r", -1)):  # the palm is on this side of z
        part("ball", s + " shoulder", cloth, f"{s}_upperarm", (0.01, 0, 0), (0.07, 0.065, 0.065))
        part("rod", s + " upper", cloth, f"{s}_upperarm", (0.15, 0, 0), (0.05, 0.05, 0.30), x)
        part("ball", s + " elbow", skin, f"{s}_forearm", (0, 0, 0), (0.043, 0.043, 0.043))
        part("rod", s + " fore", skin, f"{s}_forearm", (0.133, 0, 0), (0.038, 0.038, 0.266), x)
        part("box", s + " palm", palm, f"{s}_hand", (0.05, 0, sign * 0.012), (0.095, 0.085, 0.014))
        part("box", s + " back", dark, f"{s}_hand", (0.05, 0, -sign * 0.006), (0.095, 0.085, 0.022))
        for f in range(5):
            for k in range(3):
                long = (FINGER[f][k + 1][0] if k < 2 else 0.026)
                part("rod", f"{s} finger{f}{k}", skin, f"{s}_finger{f}{k}", (long / 2, 0, 0), (0.009, 0.009, long), x)
        part("rod", s + " thigh", cloth, f"{s}_thigh", (0.22, 0, 0), (0.078, 0.078, 0.44), x)
        part("ball", s + " knee", cloth, f"{s}_calf", (0, 0, 0), (0.062, 0.062, 0.062))
        part("rod", s + " calf", cloth, f"{s}_calf", (0.21, -0.005, 0), (0.052, 0.052, 0.43), x)
        part("box", s + " shoe", dark, f"{s}_foot", (0.095, -0.005, 0), (0.095, 0.075, 0.27), (math.cos(0.45), math.sin(0.45), 0))


# What the right hand holds, as data/scenes hangs it on: a place seen by PH_R_Hand and turns around x and then z. Its boxes: middle and size.
TESTER = [((0, 0.005, 0.063), (0.062, 0.042, 0.125)), ((-0.052, 0.005, 0.062), (0.044, 0.012, 0.012))]
HELD = {"own_breath": ((0.009, -0.012, -0.05), math.pi / 2, math.pi, TESTER),
        "own_eye": ((0.039, 0.095, -0.015), 0, math.pi / 2, [((0, 0, 0), (0.15, 0.008, 0.008))])}


def thing(moments, mat, dark, at, tilt, turn, boxes):
    for i, (middle, size) in enumerate(boxes):
        o = draw.solid("box", f"thing {i}", dark if i else mat)
        for n, joints in enumerate(moments):
            hand, axes = joints["r_hand"]
            own = axes @ Matrix.Rotation(turn, 3, "Z") @ Matrix.Rotation(tilt, 3, "X")
            draw.key(o, n + 1, hand + axes @ (Vector(at) + Vector((0.076, 0, 0))) + own @ Vector(middle), size, own.to_quaternion())


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("clips")
    p.add_argument("scenes")
    p.add_argument("name")
    p.add_argument("--out", required=True)
    p.add_argument("--movie", action="store_true")
    p.add_argument("--threads", type=int, default=0)
    p.add_argument("--moments", type=int, default=6)
    a = p.parse_args()
    os.makedirs(a.out, exist_ok=True)
    step, paths = clips.FPS // 10, json.load(open(os.path.join(a.clips, "paths.json"), encoding="utf-8"))
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene, mat = bpy.context.scene, draw.material
    skin, palm, dark = mat("skin", (0.62, 0.38, 0.26)), mat("palm", (0.95, 0.75, 0.62)), mat("dark", (0.03, 0.03, 0.035))
    spots, both, count = [], {}, 0
    for who, word, color in (("y", "you", (0.05, 0.14, 0.5)), ("t", "them", (0.55, 0.1, 0.08))):
        file = os.path.join(a.clips, f"lfr_{a.name}_{word}.vanim.json")
        if os.path.exists(file):
            clip = json.load(open(file, encoding="utf-8"))["clips"][0]
            both[who] = stand(clip, paths[clip["name"]], clips.SCALE[who], step)
            count = len(both[who])
            spots += [j["pelvis"][0] for j in both[who]]
            person(word, both[who], mat(word, color), skin, palm, dark)
            if who == "y" and a.name in HELD:
                thing(both[who], mat("thing", (0.75, 0.6, 0.05)), dark, *HELD[a.name])
    take = draw.preview.read(os.path.join(a.scenes, a.name + ".log"))[0]
    draw.solids(take, [{"ms": n * 100} for n in range(count)])
    ground = draw.solid("box", "ground", mat("ground", (0.5, 0.5, 0.5)))
    ground.location, ground.scale = (0, 0, -1.05), (30, 30, 0.1)
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
    sun.data.energy, sun.rotation_euler = 3, (0.6, -0.4, 0)
    camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
    camera.data.type = "ORTHO"
    scene.collection.objects.link(sun)
    scene.collection.objects.link(camera)
    scene.camera, scene.world = camera, bpy.data.worlds.new("sky")
    for n in scene.world.node_tree.nodes if scene.world.node_tree else ():
        if n.type == "BACKGROUND":
            n.inputs["Color"].default_value, n.inputs["Strength"].default_value = (0.8, 0.85, 0.9, 1), 0.8
    scene.frame_start, scene.frame_end = 1, count
    draw.ready(a.threads)
    middle = sum(spots, Vector()) / len(spots)
    view = take.get("view") or [-1, -0.35, 0.3, 2.6 + (max((s - middle).length for s in spots)), middle.x, middle.y, -0.1]
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(a.out, a.name + ".blend"))
    size = 520
    scene.render.resolution_x = scene.render.resolution_y = size
    sheet = Image.new("RGB", (size * a.moments, size * 2), "white")
    pen, one = ImageDraw.Draw(sheet), os.path.join(a.out, a.name + "-one.png")
    for i in range(a.moments):
        n = round((i + 0.5) * (count - 1) / a.moments)
        scene.frame_set(n + 1)
        hands = [both["y"][n][h][0] for h in ("l_hand", "r_hand")]
        for row, (way, to, wide) in enumerate(((view[:3], view[4:], view[3]), ((-view[0] * 0.9, view[1] - 0.2, view[2] + 0.4), sum(hands, Vector()) / 2, 1.1))):
            draw.look(camera, Vector(to), Vector(way).normalized(), wide)
            scene.render.filepath = one
            bpy.ops.render.render(write_still=True)
            sheet.paste(Image.open(one).convert("RGB"), (size * i, size * row))
            pen.text((size * i + 8, size * row + 6), f"{n / 10:.1f} s", fill="black")
    os.remove(one)
    sheet.save(os.path.join(a.out, a.name + ".png"))
    if a.movie:
        scene.render.resolution_x, scene.render.resolution_y = 520, 390
        scene.cycles.samples, scene.cycles.max_bounces, scene.render.use_persistent_data = 6, 1, True
        draw.look(camera, Vector(view[4:]), Vector(view[:3]).normalized(), view[3] * 1.3)
        spot = os.path.join(a.out, a.name + "-frames")
        os.makedirs(spot, exist_ok=True)
        for n in range(count):
            scene.frame_set(n + 1)
            scene.render.filepath = os.path.join(spot, f"{n:04d}.png")
            bpy.ops.render.render(write_still=True)
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-framerate", "10", "-i", os.path.join(spot, "%04d.png"), "-pix_fmt", "yuv420p", "-r", "30",
                        os.path.join(a.out, a.name + ".mp4")], check=True)
        shutil.rmtree(spot)


if __name__ == "__main__":
    main()
