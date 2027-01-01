#!/usr/bin/env python3
"""Builds build/plugins: lfr_lamps.asi, lfr_voice.asi and the folder lfr_voice with its helper. Works on any system and gives the
same bytes everywhere, so a copy can be checked against the one the tests on GitHub ran with. Needs: pip install ziglang==0.17.1

    tools/build-plugin.py <VISE's source folder>        run from the repository's top folder"""
import hashlib
import pathlib
import shutil
import subprocess
import sys

LAMPS, VOICE = "1.3.0", "1.1.0"
out, voice = pathlib.Path("build/plugins"), pathlib.Path("plugins-source/lfr_voice")
(out / "lfr_voice").mkdir(parents=True, exist_ok=True)


def build(source, target, *more):
    target = out / target
    subprocess.run([sys.executable, "-m", "ziglang", "c++", "-target", "x86_64-windows-gnu", "-mcpu=x86_64", "-std=c++20", "-O2", "-s",
                    "-Wall", "-Wextra", "-Werror", *more, "-I", str(pathlib.Path(source).parent), "-I", f"{sys.argv[1]}/sdk/include",
                    source, "-o", str(target)], check=True)
    for extra in (*target.parent.glob("*.pdb"), *target.parent.glob("*.lib")):
        extra.unlink()
    print(hashlib.sha256(target.read_bytes()).hexdigest(), target)


build("plugins-source/lfr_lamps/src/main.cpp", "lfr_lamps.asi", "-shared", f'-DLFR_LAMPS_VERSION="{LAMPS}"')
build(f"{voice}/src/main.cpp", "lfr_voice.asi", "-shared", f'-DLFR_VOICE_VERSION="{VOICE}"')
build(f"{voice}/src/helper.cpp", "lfr_voice/lfr_voice.exe", "-municode")
for name in ("words.txt", "tokens.txt", "get-voices.cmd", "get-voices.ps1"):
    shutil.copyfile(voice / name, out / "lfr_voice" / name)
