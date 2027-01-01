"""Rebuild only LFR's own choreography and verify the shipped assets and poses."""
import importlib.util
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / "tools"
STREAM = ROOT / "mods/stream/addon"
POSES = ROOT / "scripts/lib/lfr/data/own_clips.luau"


def run(name, *args):
    command = [sys.executable, "-I", "-B", str(TOOLS / name), *(str(a) for a in args)]
    result = subprocess.run(command, cwd=ROOT, env={**os.environ, "LFR_HERTZ": "30"},
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if result.returncode:
        raise SystemExit(f"{name} failed, output follows\n{result.stdout}")
    return result.stdout


def vise_tool(vise, name):
    file = vise / "scripts" / "stream-anim" / f"{name}.py"
    spec = importlib.util.spec_from_file_location(name, file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def readback(data, clip, writer, inspector):
    """Decode LFR's own output via VISE's MIT stream inspector (letilav0).

    A tiny change in a packed component near half a turn can move the
    reconstructed joint by degrees. Check what survived the writer.
    """
    report = inspector.inspect_bytes(data)
    assert report["valid"], report["errors"]
    entry, = report["clips"]
    anim, = entry["anims"]
    block, = anim["blocks"]
    n = clip["frames"]
    assert block["frames"] == anim["frames"] == n
    parts = [[None] * 3 for _ in anim["tracks"]]
    for c in block["channels"]:
        index, axis = divmod(c["item"], 4)
        if c["kind"] == 0:
            parts[index] = [[v] * n for v in c["xyz"]]
        elif c["kind"] == 2:
            parts[index][axis] = [c["value"]] * n
        elif c["kind"] == 4:
            parts[index][axis] = c["values"]
        else:
            assert c["kind"] == 7 and axis == 3
    packed = {(tr["bone"], tr["kind"]): axes for tr, axes in zip(anim["tracks"], parts)}
    out = []
    for tr in clip["tracks"]:
        kind, bone = tr["kind"], tr["bone"]
        axes = packed.pop((writer.joaat(bone), writer.TRACKS[kind][0]))
        keys = list(zip(*axes))
        assert len(keys) == n
        if kind == "boneRotation":
            keys = [(*p, math.sqrt(max(0, 1 - sum(v*v for v in p)))) for p in keys]
            keys = [tuple(v / math.hypot(*q) for v in q) for q in keys]
            for i, key in enumerate(keys):
                source = tr["keyframes"][min(i, len(tr["keyframes"]) - 1)]
                cosine = abs(sum(a*b for a, b in zip(key, source))) / math.hypot(*source)
                error = math.degrees(2 * math.acos(min(1, cosine)))
                assert error < 1.1, (clip["name"], bone, i, "packed angular error", error)
        else:
            assert max(math.dist(a, b) for a, b in zip(keys, tr["keyframes"])) < 0.002
        out.append({**tr, "keyframes": keys})
    assert not packed
    return {**clip, "tracks": out}


def check_tracks(clip):
    name, frames = clip["name"], clip["frames"]
    assert clip["fps"] == 30 and frames > 1 and clip["root_space"] == "native", name
    seen, max_turn, max_move = set(), 0.0, 0.0
    for track in clip["tracks"]:
        bone, kind, keys = track["bone"], track["kind"], track["keyframes"]
        assert (bone, kind) not in seen and len(keys) in (1, frames), (name, bone)
        seen.add((bone, kind))
        for key in keys:
            assert all(math.isfinite(n) for n in key), (name, bone)
        if kind == "boneRotation":
            assert all(len(key) == 4 and abs(math.hypot(*key) - 1) < 0.001 for key in keys), (name, bone)
            for a, b in zip(keys, keys[1:]):
                # A quaternion and its negation describe the same orientation.
                cosine = abs(sum(x*y for x, y in zip(a, b))) / (math.hypot(*a) * math.hypot(*b))
                angle = 2 * math.degrees(math.acos(min(1, cosine)))
                assert angle < 13, (name, bone, "single frame rotation", angle)
                max_turn = max(max_turn, angle)
        else:
            assert kind == "boneTranslation" and bone == "skel_root", name
            for a, b in zip(keys, keys[1:]):
                assert len(a) == len(b) == 3
                max_move = max(max_move, math.dist(a, b))
    assert max_move < 0.06, (name, "root step", max_move)
    for bone in ("root", "spine_root", "l_hand", "r_hand"):
        assert ("skel_" + bone, "boneRotation") in seen, (name, bone)
    assert ("skel_root", "boneTranslation") in seen
    return max_turn, max_move


def verify(vise, work):
    files = sorted(STREAM.glob("lfr_own_*.zcd"))
    names = [path.stem.removeprefix("lfr_") for path in files]
    listed = json.loads((ROOT / "mods.json").read_text(encoding="utf-8"))["files"]
    assert len(names) == 11 and all(path.relative_to(ROOT).as_posix() in listed for path in files)
    poses = work / "poses.luau"
    stream = work / "stream"
    run("own-scenes.py", work)
    run("own-arrest-scenes.py", work)
    report = run("scene-clips.py", work, "--clips", *names, "--vise", vise, "--out", stream, "--luau", poses)
    misses = dict(re.findall(r"(?m)^(own_\w+): .*hands miss at most ([0-9.]+) cm", report))
    assert set(misses) == set(names), "missing clip measurements"
    largest, degrees, movement = 0, 0.0, 0.0
    writer, inspector = vise_tool(vise, "zcd_write"), vise_tool(vise, "zcd_inspect")
    mismatches = []
    for path, name in zip(files, names):
        spec = json.loads((stream / (path.stem + ".vanim.json")).read_text(encoding="utf-8"))
        assert spec["dict"] == path.stem and len(spec["clips"]) == 1 and spec["clips"][0]["name"] == name
        turn, step = check_tracks(spec["clips"][0])
        data = path.read_bytes()
        assert 0 < len(data) <= 65536, (name, "VISE clip size", len(data))
        if data != (stream / "addon" / path.name).read_bytes():
            mismatches.append(name)
        decoded = readback(data, spec["clips"][0], writer, inspector)
        packed_turn, packed_step = check_tracks(decoded)
        # The HTML and the anatomical checks see the actual exported tracks.
        spec["clips"] = [decoded]
        (stream / (path.stem + ".vanim.json")).write_text(json.dumps(spec), encoding="utf-8")
        largest = max(largest, len(data))
        degrees, movement = max(degrees, turn, packed_turn), max(movement, step, packed_step)
    if poses.read_bytes() != POSES.read_bytes():
        mismatches.append(POSES.name)
    worst = max(float(n) for n in misses.values())
    print(f"LFR choreography: {len(files)} clips, largest {largest} bytes, maximum authored hand error {worst:g} cm, "
          f"peak single-frame turn {degrees:.2f} degrees, root translation {movement*100:.2f} cm")
    assert not mismatches, "Rebuild LFR assets together: " + ", ".join(mismatches)
    assert worst <= 2.1, "Authored hand positions changed by more than the rounding allowance"
    page = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else work / "review.html"
    print(run("clip-review.py", stream, work, page), end="")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        verify(Path(sys.argv[1]).resolve(), Path(directory))
