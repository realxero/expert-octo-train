#!/usr/bin/env python3
"""Run the SDK against disposable copies only. Invoke with python -I tests/callout-pack.py."""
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
TOOL = "tools/callout-pack.py"
SPEC = importlib.util.spec_from_file_location("callout_pack", ROOT / TOOL)
sdk = importlib.util.module_from_spec(SPEC)
sys.dont_write_bytecode = True
SPEC.loader.exec_module(sdk)


class PackTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        for file in (*sdk.INPUTS, *sdk.GENERATORS, sdk.VOICE, TOOL):
            target = self.root / file
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / file, target)
        self.pack = sdk.read(ROOT / "sdk/examples/boardwalk.json")
        self.pack["id"] = "test_boardwalk"
        self.pack["calls"][0]["title"] = "Boardwalk SDK Test"
        self.example = self.root / "example.json"
        sdk.write(self.example, self.pack)

    def snapshot(self):
        return {n: (self.root / n).read_bytes() for n in sdk.OUTPUTS}

    def command(self, *args):
        process = subprocess.run([sys.executable, "-I", TOOL, *args], cwd=self.root, capture_output=True, text=True)
        self.assertEqual(process.returncode, 0, process.stderr)
        return process.stdout

    def test_install_and_remove(self):
        clean = self.snapshot()
        self.command("validate", self.example)
        self.command("install", self.example, "--dry-run")
        self.assertEqual(self.snapshot(), clean)
        self.command("install", self.example)
        self.assertIn("test_boardwalk 1.0.0 (1 calls)", self.command("list"))
        installed = self.snapshot()
        self.assertTrue(all(clean[n] != installed[n] for n in installed))
        call = sdk.read(self.root / sdk.CALLS)["callouts"][-1]
        scene = sdk.read(self.root / sdk.SCENES)["scenes"][-1]
        self.assertEqual(call["id"], "lfr.callout.community.test_boardwalk.towel_stand")
        self.assertEqual(scene["id"], call["id"])
        self.assertEqual(set(scene["inquiry"]), {"subject", "witness"})
        self.assertEqual(len(scene["statements"]), 4)
        self.assertEqual([o["record_updates"][0]["offense_ids"] for o in call["outcomes"]], [[], ["lfr.offense.trespass"]])
        self.assertTrue(all(o["record_updates"][0]["conviction"] is False for o in call["outcomes"]))
        for file in (*sdk.MODULES, sdk.FIXTURE):
            self.assertIn(call["id"].encode(), installed[file])
        with self.assertRaisesRegex(ValueError, "already installed"):
            sdk.run(self.root, "install", self.example)
        self.command("remove", "test_boardwalk", "--dry-run")
        self.assertEqual(self.snapshot(), installed)
        self.command("remove", "test_boardwalk")
        self.assertEqual(self.snapshot(), clean)

    def test_multiple_packs_and_edit_detection(self):
        with redirect_stdout(StringIO()):
            sdk.run(self.root, "install", self.example)
            self.pack["id"] = "test_other"
            sdk.write(self.example, self.pack)
            with self.assertRaisesRegex(ValueError, "duplicate title"):
                sdk.run(self.root, "install", self.example)
            self.pack["calls"][0]["title"] = "The Spare Umbrella"
            sdk.write(self.example, self.pack)
            sdk.run(self.root, "install", self.example)
            sdk.run(self.root, "remove", "test_boardwalk")
        self.assertIn("test_other 1.0.0", self.command("list"))
        edited = sdk.read(self.root / sdk.SCENES)
        edited["scenes"][-1]["titles"]["witness"] = "Changed"
        sdk.write(self.root / sdk.SCENES, edited)
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "edited rows"):
            sdk.run(self.root, "remove", "test_other")
        self.assertEqual(self.snapshot(), before)

    def test_rejections_preserve_files(self):
        before = self.snapshot()
        for path, value, message in (
            (("sdk_version",), 2, "sdk_version"),
            (("sdk_version",), True, "sdk_version"),
            (("version",), "1.x", "version"),
            (("id",), "../elsewhere", "ID"),
            (("script",), "run.py", "exactly"),
            (("calls",), self.pack["calls"] * 2, "duplicate call"),
            (("calls",), self.pack["calls"] * 33, "32 total"),
            (("calls", 0, "location_type"), "ocean", "location_type"),
            (("calls", 0, "subject", "title"), " vendor ", "distinct titles"),
            (("calls", 0, "subject", "opening"), "a\nb", "opening"),
            (("calls", 0, "witness", "question"), "Missing punctuation", "question"),
            (("calls", 0, "contact", "subject"), "text: {unsafe}", "subject"),
            (("calls", 0, "citation", "offense_id"), "lfr.offense.dui", "citation"),
            (("calls", 0, "citation", "conviction"), True, "exactly"),
            (("calls", 0, "subject", "personality_id"), "lfr.personality.unknown", "no personality"),
            (("calls", 0, "dispatch_line"), "Zzxunknown.", "does not know"),
        ):
            with self.subTest(path=path, message=message):
                pack = deepcopy(self.pack)
                row = pack
                for key in path[:-1]:
                    row = row[key]
                row[path[-1]] = value
                sdk.write(self.example, pack)
                with self.assertRaisesRegex(ValueError, message):
                    sdk.run(self.root, "install", self.example)
                self.assertEqual(self.snapshot(), before)
        self.example.write_text('{"id":"a","id":"b"}', encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "duplicate JSON key"):
            sdk.run(self.root, "install", self.example)
        self.example.write_bytes(b" " * (sdk.MAX_BYTES + 1))
        with self.assertRaisesRegex(ValueError, "64 KiB"):
            sdk.run(self.root, "install", self.example)
        with self.assertRaisesRegex(ValueError, "not installed"):
            sdk.run(self.root, "remove", "test_missing")
        self.assertEqual(self.snapshot(), before)

    def test_stale_module_not_overwritten(self):
        path = self.root / sdk.MODULES[0]
        path.write_bytes(path.read_bytes() + b"-- local edit\n")
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "stale"):
            sdk.run(self.root, "install", self.example)
        self.assertEqual(self.snapshot(), before)

    def test_failed_last_write_restores_all_outputs(self):
        before = self.snapshot()
        replace = sdk.os.replace

        def fail_at_registry(src, dest):
            if dest == self.root / sdk.LEDGER:
                raise OSError("simulated write error")
            return replace(src, dest)

        with patch.object(sdk.os, "replace", side_effect=fail_at_registry):
            with self.assertRaisesRegex(OSError, "simulated write error"):
                sdk.run(self.root, "install", self.example)
        self.assertEqual(self.snapshot(), before)


if __name__ == "__main__":
    unittest.main()
