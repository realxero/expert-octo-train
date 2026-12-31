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

    def test_safe_refusal_categories_and_approach_recovery(self):
        self.log.write_text("""services: tow refused: no_eligible_target
services: tow scan: seats_unreadable at -1m
services: tow scan: SECRET at 3m
services: tow refused: SECRET
services: tow rechecking SECRET
services: tow rechecking dimensions_unreadable
services: tow recheck accepted
services: tow refused: seats_unreadable
services: transport approach failed: out of reach 54.1m after 18.0s
services: transport approach order refused 1 at 0.5s
services: ems crew lost: unreadable member 2 during there after 1.50s
services: coroner crew lost: SECRET member 1 during there after 1.50s
services: tow: approach_failed
""", encoding="utf-8")
        data = doctor.summary(self.src)
        self.assertNotIn("SECRET", json.dumps(data))
        services = data["metrics"]["services"]
        self.assertEqual(services["tow"], {"refused": 3, "refused_no_eligible_target": 1,
                                          "recheck_dimensions_unreadable": 1, "recheck_accepted": 1,
                                          "refused_seats_unreadable": 1,
                                          "refused_other": 1, "scan_seats_unreadable": 1, "approach_failed": 1})
        self.assertEqual(services["transport"], {"stopped_too_far": 1, "drive_orders_refused": 1})
        self.assertEqual(services["ems"], {"crew_unreadable": 1})

    def test_carry_winch_pursuit_and_speech_timing(self):
        self.log.write_text("""services: ems transfer pair, 12.2m to rear, 2 legs, animation true
services: ems contact 0.24m after 1.05s
services: coroner transfer load failed after 3.1s: SECRET
services: tow alignment failed: range, 1.0m across 27.0m behind
services: tow winch failed: path blocked
services: tow deck confirmed after 7.10s
services: tow winch failed: SECRET
backup: pursuit slot 6 catch-up after 4.0s gap 120m unit 23.5m/s target 27.0m/s
backup: pursuit slot 6 rejoined after 10.5s gap 42m unit 31.2m/s target 26.0m/s
backup: pursuit slot 1 SECRET after 2.0s gap 923m unit 4.2m/s target 18.0m/s
voice: dispatcher heard after 6.3 s, made in 1.1 s
voice: skipped radio superseded
""", encoding="utf-8")
        stats = doctor.summary(self.src)["metrics"]
        self.assertNotIn("SECRET", json.dumps(stats))
        self.assertEqual(stats["services"]["ems"], {"two_responders": 1, "contact_confirmed": 1, "max_contact_cm": 24})
        self.assertEqual(stats["services"]["coroner"], {"transfer_failed_load": 1})
        self.assertEqual(stats["services"]["tow"], {"alignment_range": 1, "winch_path_blocked": 1, "deck_confirmed": 1})
        self.assertEqual(stats["backup"], {"pursuit_catch_up": 1, "pursuit_rejoined": 1,
                                           "max_pursuit_gap_m": 120, "latest_rejoin_s": 10.5})
        self.assertEqual(stats["voice"]["ready_wait_at_least_2s"], 1)
        self.assertEqual(stats["voice"]["skipped_radio_superseded"], 1)
        self.assertEqual(stats["voice"]["max_ready_wait_s"], 5.2)

    def test_pullovers_and_road_equipment(self):
        self.log.write_text("""stop: taken at 12.0 m/s, at a red light
stop: no place here (other side or level / bay occupied), it drives on first: true
stop: still seeking after 4.0 s, approach occupied / traffic in path
stop: bay measured edge, 28.5 m ahead, -0.2 m right, attempt 2 at 5.5 s, task true
stop: parked after 8.2 s, 0.3 m off, 1 retries
stop: bay heading, 25.0 m ahead, 1.6 m right, attempt 1 at 0.1 s, task false
stop: releasing after 4 retries in 17.9 s, missed approach, -5.5 ahead and 1.4 across
stop: no shoulder in 45.1 s, last reason no side marker / no road edge
stop: no place here (SECRET), it drives on first: true
stop: still seeking after 9.2 s, SECRET
stop: bay SECRET, 725125 m ahead, 1.2 m right, attempt 1 at 1.4 s, task true
services: roadblock: searching_road
services: roadblock check 1 at 149 m, 21.1 m/s, 0.0 s: a crossing
services: roadblock check 9 at 70 m, 15.5 m/s, 4.1 s: traffic
services: roadblock check 999 at 999 m, 10.0 m/s, 0.1 s: SECRET
services: roadblock in place after 11 probes, 57 m ahead, road 6.00 m wide, 1 cars
services: roadblock in place after 2 probes, 127 m ahead, road 14.00 m wide, 2 cars
services: roadblock reports ready: ok after 8.30s
services: spike_strip: road_timeout
services: spike_strip check 3 at 82 m, 29.0 m/s, 1.1 s: not loaded there
services: spike_strip reports hit: ok after 13.10s
services: spike_strip reports hit: wrong_target after 8.90s
""", encoding="utf-8")
        data = doctor.summary(self.src)
        self.assertNotIn("SECRET", json.dumps(data))
        self.assertNotIn("725125", json.dumps(data))
        stops = data["metrics"]["stops"]
        self.assertEqual((stops["started"], stops["parked"], stops["max_park_s"], stops["max_offset_m"]), (1, 1, 8.2, 0.3))
        self.assertEqual((stops["bay_measured_edge"], stops["bay_heading"], stops["task_refused"]), (1, 1, 1))
        self.assertEqual((stops["search_timeouts"], stops["retries_exhausted"], stops["max_retries"]), (1, 1, 4))
        self.assertEqual((stops["rejection_samples"], stops["sample_side"], stops["sample_traffic"], stops["sample_alignment"]),
                         (3, 1, 2, 1))
        self.assertEqual(doctor.summary(self.src, "stops")["metrics"], {"stops": stops})
        services = data["metrics"]["services"]
        block = services["roadblock"]
        self.assertEqual((block["searching_road"], block["sample_crossing"], block["sample_traffic"], block["max_probes"]),
                         (1, 1, 1, 11))
        self.assertEqual((block["min_lead_m"], block["min_road_width_m"], block["one_car"], block["two_cars"]), (57, 6, 1, 1))
        self.assertEqual(block["ready_worst_s"], 8.3)
        strip = services["spike_strip"]
        self.assertEqual((strip["road_timeout"], strip["sample_unloaded"], strip["hit"], strip["rejected_reports"]), (1, 1, 1, 1))

    def test_motion_without_raw_dialogue_or_coordinates(self):
        self.log.write_text("""services: animation stabilize enter_front_rf playing after 0.47s at 1.05m, 8 degrees off
services: animation stabilize idle_d absent after 0.79s
services: animation load timeout stabilize exit_front
services: animation refused hook rf_enter
services: animation unavailable spray idle_a
services: spray water effect confirmed
services: spray prop attachment lost
services: spray prop attachment lost after 0.53s, read false
services: spray prop regrip requested
services: k9 checked 4 at 1.2m, sniff clip true
services: transport escort arm playing at 0.32 right 0.27 ahead
services: animation SECRET clip playing after 0.20s
stop: exhibit in hand
stop: exhibit left hand 9 cm, transfer true
stop: exhibit right hand unread, transfer false
stop: scene walk_turn interrupted after 2.10 s, officer=true partner=false
stop: scene eye of our own did not load, the older one instead
stop: scene eye played to the end
arrest: animation played to the end, m apart: SECRET
arrest: seating started 0.67 s late
arrest: seating seat lost before door shut
calls: clip small playing after 0.72 s, retry=true
calls: reach small hand 12 cm lifted=true
calls: reach small hand 41 cm lifted=false
calls: clip small interrupted
calls: clip SECRET did not start
armed: bank perimeter, officer ignore=true reports=false
armed: bank suspect report suppression requested
armed: bank guard targeting officer, clear=true count=1
armed: bank guard no longer targets officer
armed: bank witnesses first_shot true
armed: bank witnesses ending unread
armed: bank witnesses SECRET unread
""", encoding="utf-8")
        stats = doctor.summary(self.src)["metrics"]
        self.assertNotIn("SECRET", json.dumps(stats))
        self.assertNotIn("0.32", json.dumps(stats))
        clips = stats["clips"]
        self.assertEqual(clips["crew_stabilize"], {"playing": 1, "last_start_s": 0.47,
                         "peak_turn_degrees": 8, "absent": 1, "load_timeout": 1})
        self.assertEqual(clips["crew_hook"], {"refused": 1})
        self.assertEqual(clips["crew_spray"], {"unavailable": 1, "water_effect_confirmed": 1, "prop_attachment_lost": 2,
                                              "prop_read_refused": 1, "prop_regrip_requested": 1})
        self.assertEqual(clips["k9"], {"sniff_seen": 1})
        self.assertEqual(clips["transport"], {"arm_playing": 1})
        self.assertEqual(clips["vehicle"], {"in_hand": 1})
        self.assertEqual(clips["vehicle_left"], {"lift_requested": 1, "worst_closest_cm": 9})
        self.assertEqual(clips["vehicle_right"], {"left_in_place": 1, "unread": 1})
        self.assertEqual(clips["scene_walk_turn"], {"interrupted": 1})
        self.assertEqual(clips["scene_eye"], {"fallback": 1, "complete": 1})
        self.assertEqual(clips["cuffing"], {"complete": 1})
        self.assertEqual(clips["seating"], {"started": 1, "max_start_s": 0.67, "interrupted": 1})
        self.assertEqual(clips["field_small"], {"playing": 1, "max_start_s": 0.72, "retry_worked": 1,
                         "lift_requested": 1, "left_in_place": 1, "worst_closest_cm": 41, "interrupted": 1})
        self.assertEqual(stats["incidents"], {"bank_perimeters": 1, "officer_report_request_refused": 1,
                         "suspect_report_requests": 1, "guard_redirect_samples": 1, "guard_clears_observed": 1,
                         "witness_probe_first_shot_true": 1, "witness_probe_ending_unread": 1})

    def test_crew_and_load_must_move(self):
        self.log.write_text("""services: tow departure order 1 accepted false after 0.0s
services: tow departure order 2 accepted true after 2.6s
services: tow departing 4.7m, load 4.4m at 8.4m/s after 3.3s
services: tow: operator out of reach during controls after 16.1s, 7.7m away
services: ems departure stalled 3.8m, load 0.0m at 0.0m/s after 8.1s
services: ems departure lost after 2.1s, crew true, load false, positions false, speed nil
services: coroner: exit still seated after 3.1s
services: coroner: passenger exit refused
services: coroner: passenger and seat clear after 1.2s
services: coroner seat unknown during walk at 0.1s
stop: opening a gap at 8.0 m/s behind 7.6, cruise 4.6: true
stop: opening a gap at 6.1 m/s behind 8.0, cruise 3.1: false
stop: opening a gap at 6.1 m/s behind SECRET, cruise 3.1: true
""", encoding="utf-8")
        stats = doctor.summary(self.src)["metrics"]
        self.assertEqual(stats["stops"], {"gap_requested": 1, "gap_refused": 1})
        self.assertEqual(stats["services"]["tow"], {"departure_orders": 2, "departure_orders_refused": 1,
                         "load_moving": 1, "departure_worst_s": 3.3, "operator_out_of_reach": 1})
        self.assertEqual(stats["services"]["ems"], {"load_stalled": 1, "load_unverified": 1,
                         "departure_worst_s": 8.1})
        self.assertEqual(stats["services"]["coroner"], {"exit_unconfirmed": 2, "exit_confirmed": 1,
                         "exit_worst_s": 1.2, "seat_unverified": 1})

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
        self.assertIn("lfr_stops", {x["name"] for x in replies[2]["result"]["tools"]})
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
