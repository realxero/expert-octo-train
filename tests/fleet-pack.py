#!/usr/bin/env python3
"""Exercise the fleet SDK in disposable source copies with no game files or live data."""
from contextlib import redirect_stdout
from copy import deepcopy
import importlib.util
from io import StringIO
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
TOOL = "tools/fleet-pack.py"
SPEC = importlib.util.spec_from_file_location("fleet_pack", ROOT / TOOL)
fleet = importlib.util.module_from_spec(SPEC)
sys.dont_write_bytecode = True
SPEC.loader.exec_module(fleet)
sdk = fleet.sdk


class FleetTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        for name in ("tools/callout-pack.py", TOOL, fleet.AGENCIES, fleet.CARS):
            target = self.root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / name, target)
        # Tests can also run in a checkout that already has packs installed.
        for name, data in fleet.render([]).items():
            target = self.root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(data, encoding="utf-8", newline="\n")
        self.pack = sdk.read(ROOT / "sdk/examples/coast-patrol.json")
        self.example = self.root / "sample.json"
        sdk.write(self.example, self.pack)

    def snapshot(self):
        return {name: (self.root / name).read_bytes() for name in fleet.OUTPUTS}

    def command(self, *args):
        p = subprocess.run([sys.executable, "-I", TOOL, *args], cwd=self.root, capture_output=True, text=True)
        self.assertEqual(p.returncode, 0, p.stderr)
        return p.stdout

    def test_installed_order_preview_and_removal(self):
        clean = self.snapshot()
        self.command("check")
        self.command("validate", self.example)
        self.command("install", self.example, "--dry-run")
        self.assertEqual(self.snapshot(), clean)
        self.command("install", self.example)
        self.assertIn("coast_patrol 1.0.0 Coast Patrol (vbpd, klpd)", self.command("list"))
        self.command("check")
        installed = self.snapshot()
        self.assertIn(b'id = "vbpd", cars = { "buffalo_2", "lowline_3" }, number = "42", beat = "coast"', installed[fleet.MODULE])
        self.assertIn(b'id = "klpd", cars = { "granger", "bison_1" }, number = "21", beat = "road"', installed[fleet.MODULE])
        self.assertEqual(sdk.read(self.root / fleet.REGISTRY)["packs"], [self.pack])
        self.command("remove", "coast_patrol", "--dry-run")
        self.assertEqual(self.snapshot(), installed)
        self.command("remove", "coast_patrol")
        self.assertEqual(self.snapshot(), clean)

    def test_reject_invalid_payloads_without_changes(self):
        before = self.snapshot()
        for key, value, message in (
            ("sdk_version", True, "sdk_version"), ("sdk_version", 2, "sdk_version"),
            ("id", "../../secret", "ID"), ("id", "fleet" * 5, "ID"),
            ("name", '";return {} --', "fleet name"), ("name", "  ", "fleet name"),
            ("name", "n" * 29, "fleet name"), ("version", "01.1.2", "version"),
            ("module", "custom.luau", "exactly"), ("agencies", [], "1-8 agencies"),
            ("agencies", self.pack["agencies"] * 5, "1-8 agencies"),
            ("row.id", "vice_city", "unknown agency"), ("row.id", "klpd", "already assigned"),
            ("row.cars", ["0x8BDE041C"], "ID"), ("row.cars", ["stanierg2"], "unknown car"),
            ("row.cars", ["buffalo_1"] * 2, "duplicate car"), ("row.cars", [], "1-8 cars"),
            ("row.cars", ["buffalo_1"] * 9, "1-8 cars"), ("row.cars", [False], "ID"),
            ("row.number", 12, "radio number"), ("row.number", "99", "radio number"),
            ("row.beat", "industrial", "beat"), ("row.livery", 1, "exactly"),
        ):
            with self.subTest(key=key, value=value):
                data = deepcopy(self.pack)
                row = data["agencies"][0] if key.startswith("row.") else data
                row[key.removeprefix("row.")] = value
                sdk.write(self.example, data)
                with self.assertRaisesRegex(ValueError, message):
                    fleet.run(self.root, "install", self.example)
                self.assertEqual(self.snapshot(), before)
        self.example.write_bytes(b'{"id":"a","id":"b"}')
        with self.assertRaisesRegex(ValueError, "duplicate JSON key"):
            fleet.run(self.root, "install", self.example)
        self.example.write_bytes(b" " * (fleet.MAX_BYTES + 1))
        with self.assertRaisesRegex(ValueError, "16 KiB"):
            fleet.run(self.root, "install", self.example)
        with self.assertRaisesRegex(ValueError, "not installed"):
            fleet.run(self.root, "remove", "unknown")
        self.assertEqual(self.snapshot(), before)

    def test_reject_conflicts_and_preserve_other_fleets(self):
        with redirect_stdout(StringIO()):
            fleet.run(self.root, "install", self.example)
            before = self.snapshot()
            with self.assertRaisesRegex(ValueError, "already installed"):
                fleet.run(self.root, "install", self.example)
            self.pack.update(id="bay", name="Bay")
            sdk.write(self.example, self.pack)
            with self.assertRaisesRegex(ValueError, "vbpd already assigned by coast_patrol"):
                fleet.run(self.root, "install", self.example)
            self.assertEqual(self.snapshot(), before)
            self.pack["agencies"] = [dict(id="wbpd", cars=["granger"], number="12", beat="every")]
            sdk.write(self.example, self.pack)
            fleet.run(self.root, "install", self.example)
            ids = [p["id"] for p in sdk.read(self.root / fleet.REGISTRY)["packs"]]
            self.assertEqual(ids, ["bay", "coast_patrol"])
            fleet.run(self.root, "remove", "bay")
            self.assertEqual(self.snapshot(), before)

    def test_bound_and_windows_round_trip(self):
        for name, data in self.snapshot().items():
            (self.root / name).write_bytes(data.replace(b"\n", b"\r\n"))
        before = self.snapshot()
        with redirect_stdout(StringIO()):
            for agency in ("klpd", "hpd", "wbpd", "vcpd", "vbpd", "mcso", "lcso", "uscg"):
                self.pack.update(id=agency, name=agency, agencies=[dict(self.pack["agencies"][0], id=agency)])
                sdk.write(self.example, self.pack)
                fleet.run(self.root, "install", self.example)
            full = self.snapshot()
            self.assertTrue(all(b"\r\n" in data for data in full.values()))
            self.pack.update(id="extra", agencies=[dict(self.pack["agencies"][0], id="lhp")])
            sdk.write(self.example, self.pack)
            with self.assertRaisesRegex(ValueError, "up to 8"):
                fleet.run(self.root, "install", self.example)
            self.assertEqual(self.snapshot(), full)
            for pack in sdk.read(self.root / fleet.REGISTRY)["packs"]:
                fleet.run(self.root, "remove", pack["id"])
            self.assertEqual(self.snapshot(), before)

    def test_local_edits_block_check_and_remove(self):
        self.command("install", self.example)
        saved = self.snapshot()
        for file, old, new in ((fleet.REGISTRY, b"coast_patrol", b"edited"), (fleet.MODULE, b"42", b"24")):
            path = self.root / file
            path.write_bytes(saved[file].replace(old, new))
            before = self.snapshot()
            for action in ("check", "remove"):
                with self.assertRaisesRegex(ValueError, "stale"):
                    fleet.run(self.root, action, "coast_patrol")
                self.assertEqual(self.snapshot(), before)
            path.write_bytes(saved[file])

    def test_rollback_on_failed_registry_write(self):
        before = self.snapshot()
        replace = sdk.os.replace

        def fail(src, dest):
            if dest == self.root / fleet.REGISTRY:
                raise OSError("registry is read only")
            return replace(src, dest)

        with patch.object(sdk.os, "replace", side_effect=fail):
            with self.assertRaisesRegex(OSError, "registry is read only"):
                fleet.run(self.root, "install", self.example)
        self.assertEqual(self.snapshot(), before)


if __name__ == "__main__":
    unittest.main()
