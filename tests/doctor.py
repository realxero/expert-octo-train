"""Only synthetic log lines. No installed game or user files."""
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

TOOL = Path("tools/lfr-doctor.py")
spec = importlib.util.spec_from_file_location("doctor", TOOL)
doctor = importlib.util.module_from_spec(spec)
spec.loader.exec_module(doctor)

LOG = r"""unrelated text SECRET
[1] services: requested ems at 100.34s
services: ems in view after 45.01s
services: ems reports arrived: ok after 48.50s
services: ems reports arrived: wrong_target after 10.00s
services: ems move readback 1.2m off at 10.0s
services: ems comes no closer than 50 m, now 395 m at 4.9 m/s, try 2
services: tow refused: no_eligible_target
services: tow: queued_capacity
services: tow reports spawned: ok
services: coroner refused: SECRET
services: SECRET refused: never
services: r-1 tow 101.2s dispatcher: SECRET
services: k9.incoming
test: MARK 12 at 183043, 582112, 901222, stop FALSE
stop: clip own_eye_you, second 3.9, turned -17, cm off to the right, ahead, up: right hand 9 12 0, head 3 4 0
stop: clip own_eye_you, second 5.0, cm off to the right, ahead, up: right hand 31 0 0
stop: clip own_frisk_you, second 5.0, turned 0, cm off to the right, ahead, up: no joints found
stop: clip own_SECRET, second 9.0, cm off to the right, ahead, up: head 100 100 100
voice: person heard after 2.5 s, made in 0.6 s
calls: lfr.callout.bank_robbery on_scene
calls: lfr.callout.bank_robbery resolved, lfr.callout.bank_robbery.outcome.02
armed: bank_robbery closed at custody 50.0 s
chase: vehicle_fleeing -> foot_running, 25 s in, they do 9.1 m/s, 43 m away, seen true, damage 0.07, at the wheel true
chase: end surrendered after 49.2s at 17.2 m/s wheel true
backup: starts at 725125, 903727, cost 1, 7 places
backup: move not confirmed at 725125, 903727
"""

def request(idx, method, **params):
    return {"jsonrpc": "2.0", "method": method, "id": idx, "params": params}


class Doctor(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.log = Path(tmp.name, "SECRET.txt")
        self.log.write_text(LOG, encoding="utf-8")
        self.src = doctor.Source(self.log)

    def test_measurements(self):
        value = doctor.summary(self.src)
        stats = value["metrics"]
        for sensitive in ("SECRET", "725125", "183043", "903727", "582112", "901222", "wrong_target", "r-1"):
            self.assertNotIn(sensitive, json.dumps(value))
        self.assertEqual(value["marks_seen"], 1)
        ems = stats["services"]["ems"]
        self.assertEqual((ems["requested"], ems["arrived"], ems["rejected_reports"]), (1, 1, 1))
        self.assertEqual(ems["first_view_over_45s"], 1)
        self.assertEqual((ems["arrived_worst_s"], ems["max_move_miss_m"], ems["max_drift_m"]), (48.5, 1.2, 345))
        self.assertEqual(stats["services"]["tow"]["spawned"], 1)
        self.assertEqual(stats["services"]["k9"]["incoming"], 1)
        self.assertEqual(stats["clips"]["own_eye_you"], {"samples": 2, "peak_turn_degrees": 17,
                         "at_second": 5, "max_joint_cm": 31, "samples_over_30cm": 1})
        self.assertEqual(stats["clips"]["own_frisk_you"]["without_joints"], 1)
        self.assertEqual(stats["incidents"]["bank_robbery_closed"], 1)
        self.assertEqual(stats["incidents"]["resolved"], 1)
        self.assertEqual(stats["chases"]["foot_while_driving"], 1)
        self.assertEqual(stats["chases"]["early_moving_surrenders"], 1)
        self.assertEqual(stats["voice"]["max_generation_s"], 0.6)
        self.assertEqual(stats["backup"]["move_unconfirmed"], 1)

    def test_stdio(self):
        init = request(1, "initialize", protocolVersion="2025-11-25", capabilities={}, clientInfo={"name": "t", "version": "1"})
        ready = {"jsonrpc": "2.0", "method": "notifications/initialized"}
        payload = [request(0, "tools/list"), init, ready, request(2, "tools/list"),
                   request(3, "tools/call", name="lfr_clips", arguments={"mark": 12}),
                   request(4, "tools/call", name="lfr_patrol", arguments={"path": "SECRET"}),
                   request(5, "tools/call", name="lfr_patrol", arguments={"mark": True}),
                   request(6, "tools/call", name="lfr_patrol", arguments={"mark": 7}),
                   request(7, "ping"), request(8, "arbitrary_command")]
        raw = ("\n".join(map(json.dumps, payload)) + "\n").encode()
        out = subprocess.run([sys.executable, "-I", str(TOOL), "--log", str(self.log), "--stdio"],
                             input=raw, timeout=15, check=True, capture_output=True)
        self.assertNotIn(b"SECRET", out.stdout)
        self.assertEqual(out.stderr, b"")
        replies = list(map(json.loads, out.stdout.splitlines()))
        self.assertEqual(len(replies), 9)
        self.assertEqual(replies[0]["error"]["code"], -32002)
        self.assertEqual(replies[1]["result"]["protocolVersion"], "2025-11-25")
        self.assertTrue(all(x["annotations"]["readOnlyHint"] for x in replies[2]["result"]["tools"]))
        stats = json.loads(replies[3]["result"]["content"][0]["text"])
        self.assertEqual(list(stats["metrics"]), ["clips"])
        self.assertTrue(stats["mark_window"])
        self.assertEqual(replies[4]["error"]["code"], -32602)
        self.assertEqual(replies[5]["error"]["code"], -32602)
        self.assertTrue(replies[6]["result"]["isError"])
        self.assertEqual(replies[7]["result"], {})
        self.assertEqual(replies[8]["error"]["code"], -32601)

    def test_fixed_file_and_bounds(self):
        self.log.write_text(LOG + "\n" + "a" * 8200 + "\ntest: MARK 120 at SECRET\n", encoding="utf-8")
        self.assertEqual(doctor.summary(self.src)["skipped_long_lines"], 1)
        for val in (0, -1, True, 4.0, "12", 1, 10000):
            with self.assertRaises(ValueError):
                doctor.summary(self.src, mark=val)
        self.log.rename(self.log.with_suffix(".old"))
        self.log.write_text("services: requested tow at 1.0s\n", encoding="utf-8")
        with self.assertRaises(ValueError):
            self.src.read()
        with self.assertRaises(ValueError):
            doctor.Source(self.log.parent)
        out = io.StringIO()
        doctor.serve(self.src, io.BytesIO(b"bad\n" + b"x" * 66000 + b"\n"), out)
        self.assertEqual([json.loads(row)["error"]["code"] for row in out.getvalue().splitlines()], [-32700, -32600])


if __name__ == "__main__":
    unittest.main()
