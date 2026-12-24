#!/usr/bin/env python3
"""Builds build/plugins/lfr_lamps.asi. Works on any system and gives the same bytes everywhere, so a copy can be checked
against the one the tests on GitHub ran with. Needs: pip install ziglang==0.17.1

    tools/build-plugin.py <VISE's source folder>        run from the repository's top folder"""
import hashlib
import pathlib
import subprocess
import sys

VERSION = "1.2.0"
source, out = "plugins-source/lfr_lamps/src", pathlib.Path("build/plugins/lfr_lamps.asi")
out.parent.mkdir(parents=True, exist_ok=True)
subprocess.run([sys.executable, "-m", "ziglang", "c++", "-target", "x86_64-windows-gnu", "-mcpu=x86_64", "-std=c++20", "-O2", "-s",
                "-shared", "-Wall", "-Wextra", "-Werror", f'-DLFR_LAMPS_VERSION="{VERSION}"', "-I", source,
                "-I", f"{sys.argv[1]}/sdk/include", f"{source}/main.cpp", "-o", str(out)], check=True)
for extra in (*out.parent.glob("*.pdb"), *out.parent.glob("*.lib")):
    extra.unlink()
print(hashlib.sha256(out.read_bytes()).hexdigest(), out)
