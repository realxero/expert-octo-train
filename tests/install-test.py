"""Exercise a stamped update without loading plugins or accessing a real game folder."""
from contextlib import redirect_stdout
from hashlib import sha256
import importlib.util
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import struct
import zlib
import unittest
from unittest.mock import patch
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
SHA = "0123456789abcdef" * 2 + "01234567"


def module(path):
    spec = importlib.util.spec_from_file_location("fixture", path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def put(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


class LocalUpdate(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name).resolve()
        self.root = self.work / "mock runner" / "bin"
        self.build = self.work / "build"
        self.archive = self.build / "LeonidaFirstResponder.zip"
        self.save = "scripts/.data/lfr.json"
        self.loader = "scripts/lfr.luau"
        self.before = {
            "vise.ini": b"fixture", self.loader: b'old require("lfr/core/state")', self.save: b'{"setting":1}',
            "scripts/lfr/sirens/custom.wav": b"custom sound", "plugins/lfr_lamps.asi": b"old lights",
            "plugins/lfr_voice/model/voice.bin": b"voice", "mods.json": b"some other mod",
            "plugins/lfr_voice/model/reference/p1.wav": b"private sample placeholder",
            "plugins/lfr_voice/model/reference/p1.consent.txt": b"private marker",
            "plugins/lfr_voice/model/pocket/encoder.onnx": b"optional model",
            "scripts/lib/lfr/core/state.luau": b"old state", "scripts/unrelated.luau": b"preserve",
            "scripts/.data/another.json": b"unrelated", "plugins/lfr_voice/reference.wav": b"reference",
        }
        for name, data in self.before.items():
            put(self.root / name, data)
        manifest = json.loads((ROOT / "mods.json").read_bytes())
        put(self.work / "mods.json", json.dumps(manifest).encode())
        for name in manifest["files"] + ["LICENSE", "NOTICE.md", "README.md"]:
            put(self.work / name, (ROOT / name).read_bytes())
        for name in module(ROOT / "tools/install-test.py").PLUGINS:
            put(self.build / name, b"fixture for " + name.encode("ascii"))
        subprocess.run([sys.executable, "-I", str(ROOT / "tools/package.py")],
                       cwd=self.work, stdout=subprocess.PIPE, check=True)
        self.maker = module(ROOT / "tools/prepare-install.py")
        with redirect_stdout(io.StringIO()):
            self.maker.prepare(self.build, SHA)
        self.m = module(self.build / "Install-LFR.py")
        self.files = self.m.payload(self.archive)
        self.m.closed = lambda: None

    def update(self, **args):
        with redirect_stdout(io.StringIO()):
            return self.m.update(self.root, self.files, **args)

    def state(self):
        return {f.relative_to(self.root).as_posix(): f.read_bytes() for f in self.root.rglob("*") if f.is_file()}

    def test_map_symbols_are_packaged_and_limited_to_owned_paths(self):
        symbols = ["ems", "tow", "fire", "coroner", "helicopter", "roadblock", "spike_strip", "k9", "transport"]
        symbols.extend(f"unit_{i}" for i in range(1, 7))
        files = json.loads((ROOT / "mods.json").read_text(encoding="utf-8"))["files"]
        hashes = set()
        for symbol in symbols:
            name = f"scripts/lfr/icons/{symbol}.png"
            self.assertTrue(self.m.owned(name))
            self.assertIn(name, files)
            raw = (ROOT / name).read_bytes()
            hashes.add(sha256(raw).digest())
            self.assertEqual(raw[:8], bytes.fromhex("89504e470d0a1a0a"))
            self.assertEqual(struct.unpack_from(">IIBB", raw, 16), (128, 128, 8, 3))
            pos, chunks = 8, {}
            while pos < len(raw):
                size, kind = struct.unpack_from(">I4s", raw, pos)
                end = pos + size + 8
                self.assertEqual(zlib.crc32(raw[pos+4:end]), struct.unpack_from(">I", raw, end)[0])
                chunks[kind] = raw[pos+8:end]
                pos = end + 4
            image = zlib.decompress(chunks[b"IDAT"])
            self.assertEqual(len(image), 128 * 129)
            self.assertEqual(chunks[b"tRNS"][image[1]], 0)
            self.assertEqual(chunks[b"tRNS"][image[64*129+65]], 255)
        self.assertEqual(len(hashes), len(symbols))
        for bad in ("unit_7", "unit_16", "my_icon", "unit_1/extra"):
            self.assertFalse(self.m.owned(f"scripts/lfr/icons/{bad}.png"))

    def test_doctor_stays_outside_the_game(self):
        self.assertEqual((self.build / "lfr-doctor.py").read_bytes(), (ROOT / "tools/lfr-doctor.py").read_bytes())
        self.assertEqual((self.build / "LFR-Diagnostics.md").read_bytes(), (ROOT / "docs/DIAGNOSTICS.md").read_bytes())
        self.update(install=True)
        self.assertEqual(self.state(), {**self.before, **self.files})
        self.assertFalse(any(path.endswith(("lfr-doctor.py", "LFR-Diagnostics.md")) for path in self.state()))

    def test_read_only_then_update_and_restore(self):
        self.assertEqual(self.m.COMMIT, SHA)
        self.assertEqual(self.m.DIGEST, sha256(self.archive.read_bytes()).hexdigest())
        self.assertTrue((self.build / "Install-LFR.cmd").is_file())
        self.update()
        self.assertFalse((self.root.parent / "LFR-backups").exists())
        self.assertEqual(self.state(), self.before)
        backup = self.update(install=True)
        self.assertEqual(self.state(), {**self.before, **self.files})
        self.assertEqual((backup / self.save).read_bytes(), self.before[self.save])
        self.assertIsNone(self.update(install=True))
        put(self.root / self.save, b"later patrol")
        later = self.update(restore=backup)
        self.assertEqual(self.state(), {**self.before, self.save: b"later patrol"})
        self.assertEqual((later / self.save).read_bytes(), b"later patrol")
        self.update(restore=backup, restore_save=True)
        self.assertEqual(self.state(), self.before)

    def test_interruption_rolls_back_both_new_and_replaced_files(self):
        original = self.m.replace
        def write(path, data):
            if path == self.root / self.loader and data == self.files[self.loader]:
                raise OSError("simulated lock on entry point")
            original(path, data)
        self.m.replace = write
        with self.assertRaisesRegex(ValueError, "Restored all changed files"):
            self.update(install=True)
        self.assertEqual(self.state(), self.before)

    def test_game_opens_during_backup(self):
        with patch.object(self.m, "closed", side_effect=[None, ValueError("game is open")]):
            with self.assertRaisesRegex(ValueError, "game is open"):
                self.update(install=True)
        self.assertEqual(self.state(), self.before)

    def test_bad_backup_and_newer_install(self):
        backup = self.update(install=True)
        put(self.root / self.loader, b"newer lfr/core/state")
        with self.assertRaisesRegex(ValueError, "Another build"):
            self.update(restore=backup)
        put(backup / self.save, b"damage")
        with self.assertRaisesRegex(ValueError, "verification failed"):
            self.update(restore=backup)
        self.assertEqual((self.root / self.loader).read_bytes(), b"newer lfr/core/state")

    def test_refuse_wrong_zip_or_unowned_paths(self):
        for name in ("../file", "scripts/lfr.luau:bad", self.save, "plugins/other.asi", "scripts/lib/lfr/../oops.luau"):
            self.assertFalse(self.m.owned(name))
        with ZipFile(self.archive, "a") as z:
            z.writestr("../escape", b"x")
        with self.assertRaisesRegex(ValueError, "Wrong or damaged ZIP"):
            self.m.payload(self.archive)
        self.m.DIGEST = sha256(self.archive.read_bytes()).hexdigest()
        with self.assertRaisesRegex(ValueError, "Unexpected or duplicate"):
            self.m.payload(self.archive)
        self.assertEqual(self.state(), self.before)

    @unittest.skipIf(sys.platform == "win32", "creating Windows symlinks requires a separate user privilege")
    def test_refuse_redirected_subfolder(self):
        (self.root / "mods").symlink_to(self.work, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "redirected"):
            self.update(install=True)
        self.assertEqual(self.state(), self.before)

    @unittest.skipUnless(sys.platform == "win32" and shutil.which("pwsh"), "PowerShell 7 on Windows")
    def test_voice_repair_preserves_personal_material(self):
        subprocess.run([shutil.which("pwsh"), "-NoProfile", "-NonInteractive", "-File",
                        str(ROOT / "tests/voice-setup.ps1"), "-Scratch", str(self.work)], check=True, timeout=45)

    @unittest.skipUnless(sys.platform == "win32", "Windows process listing")
    def test_windows_game_guard(self):
        m = module(self.build / "Install-LFR.py")
        m.closed()
        line = b'"tasklist.exe","10","x","1","10 K"\r\n'
        for data in (b'', line + b'"game_scarlett_master.exe","20","x","1","10 K"\r\n',
                     line + b'"lfr_voice.exe","30","x","1","10 K"\r\n'):
            with patch.object(subprocess, "check_output", return_value=data):
                with self.assertRaises(ValueError):
                    m.closed()


if __name__ == "__main__":
    unittest.main()
