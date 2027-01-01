"""Stamp a local Windows updater for exactly the unmodified Test ZIP from this job."""
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import runpy


def prepare(build, commit):
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("Expected the full commit ID")
    template = Path(__file__).with_name("install-test.py").read_text(encoding="utf-8")
    path = build / "LeonidaFirstResponder.zip"
    digest = sha256(path.read_bytes()).hexdigest()
    code = template.replace('COMMIT = ""', f'COMMIT = "{commit}"').replace('DIGEST = ""', f'DIGEST = "{digest}"')
    stamped = build / "Install-LFR.py"
    stamped.write_bytes(code.encode("utf-8"))
    kit = runpy.run_path(str(stamped))
    kit["payload"](path)  # read every byte, verify allowlist, layout, manifest and digest
    launcher = r"""@echo off
setlocal
echo Close GTA VI first. The updater will back up and verify the current offline LFR install.
pushd "%SystemRoot%\System32" || exit /b 1
"%SystemRoot%\System32\where.exe" py.exe >nul 2>nul
if errorlevel 1 (
    python.exe -I -B "%~dp0Install-LFR.py" --install
) else (
    py.exe -3 -I -B "%~dp0Install-LFR.py" --install
)
set "status=%errorlevel%"
popd
if not "%status%"=="0" echo Update did not finish. See the message above. Requires Python 3.9 or newer.
pause
exit /b %status%
"""
    (build / "Install-LFR.cmd").write_bytes(launcher.replace("\n", "\r\n").encode("ascii"))
    # Sidecars for the operator only. Never add a local path or bundle a log.
    # The verified inner ZIP remains the updater's sole input.
    source = Path(__file__).resolve().parent
    (build / "lfr-doctor.py").write_bytes((source / "lfr-doctor.py").read_bytes())
    (build / "LFR-Diagnostics.md").write_bytes((source.parent / "docs/DIAGNOSTICS.md").read_bytes())
    print("Test ZIP", commit, "SHA256", digest)


if __name__ == "__main__":
    sha = os.environ["GITHUB_SHA"]
    if os.environ.get("GITHUB_EVENT_NAME") == "pull_request":
        event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_bytes())
        sha = event["pull_request"]["head"]["sha"]
    prepare(Path("build"), sha)
