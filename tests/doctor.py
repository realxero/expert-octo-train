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

    def test_game_voice_confirmation_is_separate_from_local_playback(self):
        self.log.write_text("""voice: ambient reply requested
voice: ambient reply confirmed after 0.30 s
voice: ambient reply requested
voice: ambient reply confirmed between ticks
voice: ambient reply requested
voice: ambient reply stayed silent
voice: ambient reply local fallback
voice: ambient reply requested
voice: ambient reply refused
voice: ambient reply busy
voice: ambient reply expired
voice: ambient reply confirmed after 6.20 s PRIVATE
voice: ambient reply PRIVATE
voice: person heard after 1.0 s, made in 0.5 s
""", encoding="utf-8")
        result = doctor.summary(self.src, "voice")
        self.assertNotIn("PRIVATE", json.dumps(result))
        voice = result["metrics"]["voice"]
        self.assertEqual((voice["heard"], voice["game_requested"], voice["game_confirmed"]), (1, 4, 2))
        self.assertEqual((voice["game_worst_confirm_s"], voice["game_between_ticks"]), (0.3, 1))
        for key in ("stayed_silent", "local_fallback", "busy", "expired", "refused"):
            self.assertEqual(voice["game_" + key], 1)

    def test_cues_use_a_closed_vocabulary_and_keep_retry_and_assigned_playback_separate(self):
        self.log.write_text("""voice: ambient reply requested warm_thanks
voice: ambient reply retry thanks
voice: ambient reply confirmed after 0.10 s thanks
voice: ambient reply requested disappointed
voice: ambient reply stayed silent disappointed
voice: ambient reply confirmed between ticks disappointed
voice: ambient reply interacting
voice: ambient reply disabled
voice: ambient reply requested PRIVATE
voice: ambient reply confirmed after 6.20 s PRIVATE
voice: ambient reply retry ../other
voice: ambient reply requested hello extra
voice: assigned heard after 1.0 s, made in 0.5 s
voice: assigned generation failed
voice: assigned generation failed PRIVATE
voice: local reply yielded to game speech
voice: local reply yielded to game speech PRIVATE
""", encoding="utf-8")
        result = doctor.summary(self.src, "voice")
        self.assertNotIn("PRIVATE", json.dumps(result))
        self.assertNotIn("other", json.dumps(result))
        voice = result["metrics"]["voice"]
        self.assertEqual((voice["heard"], voice["assigned_heard"], voice["assigned_failed"]), (1, 1, 1))
        self.assertEqual((voice["game_requested"], voice["game_retry"], voice["game_confirmed"]), (2, 1, 2))
        self.assertEqual((voice["game_interacting"], voice["game_disabled"], voice["local_yielded"]), (1, 1, 1))
        self.assertEqual(voice["by_reply"], {"warm_thanks": {"requested": 1}, "thanks": {"retry": 1, "confirmed": 1},
                                              "disappointed": {"requested": 1, "stayed_silent": 1, "confirmed": 1}})
        self.assertEqual(voice["game_worst_confirm_s"], 0.1)

    def test_progress_is_separate_from_spawning_and_arrival(self):
        self.log.write_text("""services: ems reports spawned: ok after 1.75s
services: ems reports moving: ok after 2.50s
services: ems reports moving: wrong_stage after 9.00s
services: ems reports arrived: ok after 21.23s
""", encoding="utf-8")
        ems = doctor.summary(self.src)["metrics"]["services"]["ems"]
        self.assertEqual((ems["moving"], ems["rejected_reports"]), (1, 1))
        self.assertEqual((ems["spawned_worst_s"], ems["moving_worst_s"], ems["arrived_worst_s"]),
                         (1.75, 2.5, 21.23))

    def test_optional_route_comparisons_are_separate_from_dispatch(self):
        self.log.write_text("""services: route probe tow arrived t=3.50s sampled=100.0m gap=0.0m chosen=street direct=100.0m raw=138.00 other=ring direct=130.0m raw=161.00
services: route probe tow arrived t=25.23s sampled=158.1m gap=3.2m chosen=near direct=98.5m raw=179.22 other=street direct=110.0m raw=120.67
services: route probe tow recovery t=4.22s sampled=256.0m gap=52.0m chosen=street direct=100.0m raw=121.33 other=ring direct=120.0m raw=121.33
services: route probe tow arrived t=17.41s sampled=120.0m gap=4.0m chosen=ring direct=130.0m raw=no_pair other=none
services: route probe coroner recovery t=7.20s sampled=80.4m gap=45.2m chosen=near direct=90.0m raw=timeout other=ring direct=140.0m raw=116.72
services: route probe ems ended t=1.03s sampled=2.1m gap=88.0m chosen=street direct=90.0m raw=profile other=near direct=75.0m raw=disabled
services: route probe transport no_bay t=4.01s sampled=0.2m gap=unknown chosen=none other=none
services: route probe fire cancelled t=1.11s sampled=1.0m gap=95.4m chosen=near direct=96.0m raw=refused other=ring direct=99.0m raw=skipped
""", encoding="utf-8")
        rows = doctor.summary(self.src, "services")["metrics"]["services"]
        self.assertEqual(rows["tow"], {"probe_samples": 4, "probe_arrivals": 3, "probe_pairs": 3,
                                       "probe_chosen_lower_raw": 1, "probe_other_lower_raw": 1,
                                       "probe_other_lower_despite_farther": 1, "probe_equal_raw": 1,
                                       "probe_max_excess_m": 62.8, "probe_no_alternative": 1, "probe_no_values": 1})
        self.assertEqual(rows["coroner"], {"probe_samples": 1, "probe_one_value": 1, "probe_timeouts": 1})
        self.assertEqual(rows["ems"], {"probe_samples": 1, "probe_no_values": 1, "probe_unavailable": 1})
        for name in ("transport", "fire"):
            self.assertEqual(rows[name], {"probe_samples": 1, "probe_no_values": 1})

    def test_route_response_mcp_excludes_unknown_or_private_values(self):
        sample = ("services: route probe ems arrived t=10.59s sampled=110.5m gap=2.1m "
                  "chosen=street direct=100.0m raw=115.86 other=ring direct=80.0m raw=95.31")
        bad = [sample.replace(before, after) for before, after in (
            ("ems", "SECRET"), ("arrived", "SECRET"), ("street", "SECRET"),
            ("115.86", "SECRET"), ("115.86", "nan"), ("110.5m", "725125.0m"),
            ("2.1m", "unknown"), ("100.0m", "-10.0m"), ("95.31", "1e20"))]
        bad += [sample + " handle=903727", sample + " SECRET", sample + " x=582112"]
        self.log.write_text("\n".join(["[21:36:24] lfr: " + sample, *bad]), encoding="utf-8")
        server = doctor.Server(self.src)
        server.handle(request(1, "initialize", protocolVersion="2025-11-25"))
        server.handle({"jsonrpc": "2.0", "method": "notifications/initialized"})
        reply = server.handle(request(2, "tools/call", name="lfr_response", arguments={}))
        data = json.loads(reply["result"]["content"][0]["text"])
        self.assertEqual(data["metrics"], {"services": {"ems": {"probe_samples": 1, "probe_arrivals": 1,
                         "probe_pairs": 1, "probe_other_lower_raw": 1, "probe_max_excess_m": 12.6}}})
        for private in ("SECRET", "725125", "903727", "582112", "21:36:24", "10.59", "115.86", "95.31"):
            self.assertNotIn(private, json.dumps(reply))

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

    def test_ground_and_walk_recovery_stay_separate_from_arrivals(self):
        self.log.write_text("""services: fire: it is not known where to go
services: fire no usable bay for 6.1s after 11.6s en route: no road or target
services: fire no usable bay for 6.2s after 8.8s en route: busy or vacancy unconfirmed
services: fire no usable bay for 9.0s after 11.1s en route: PRIVATE
services: transport no usable bay for 6.0s after 6.0s en route: out of reach or target unreadable
services: transport found a bay after 2.0s waiting
services: transport resumed its approach at 42m
services: transport retargeting a moving scene
services: tow controls no clear walk, try 3 at 5.0s
services: tow controls walk ordered, try 1 leg 1/2 6.2m at 0.5s
services: tow controls walk refused, try 2 leg 1/2 6.2m at 1.5s
services: tow controls walk stalled, leg 1/2 3.2m left after 2.5s
services: tow controls walk ordered, try 1 leg 1/2 6.2m at 0.5s PRIVATE
""", encoding="utf-8")
        stats = doctor.summary(self.src, "services")["metrics"]["services"]
        self.assertEqual(stats["fire"], {"bay_missing": 3, "bay_missing_no_target": 1,
                         "bay_missing_occupancy": 1, "max_bay_wait_s": 6.2})
        self.assertEqual(stats["transport"], {"bay_missing": 1, "bay_missing_reach": 1, "bay_recovered": 1,
                         "drive_resumed": 1, "retargeted": 1, "max_bay_wait_s": 6.0})
        self.assertEqual(stats["tow"], {"lever_walk_ordered": 1, "lever_walk_refused": 1,
                         "lever_walk_stalled": 1, "lever_walk_blocked": 1})

    def test_pauses_are_not_cancellations_or_dispositions(self):
        self.log.write_text("""calls: missing_sedan paused at witness, subject=fallen witness=ready
calls: missing_sedan resumed witness after 1.0s
calls: missing_sedan paused at review, subject=hurt witness=hurt
calls: missing_sedan EMS report for witness
calls: missing_sedan EMS report for subject
calls: missing_sedan resumed review after 29.6s
calls: boat_ramp no recovery after 5.0s, subject=unknown witness=ready
calls: store_alarm death confirmed, subject=ready witness=dead
calls: PRIVATE paused at review, subject=hurt witness=ready
calls: missing_sedan paused at review, subject=PRIVATE witness=ready
calls: store_alarm EMS report for PRIVATE
""", encoding="utf-8")
        stats = doctor.summary(self.src, "incidents")["metrics"]["incidents"]
        self.assertEqual(stats, {"by_call": {
            "missing_sedan": {"paused": 2, "resumed": 2, "max_pause_s": 29.6, "pause_fallen": 1,
                              "pause_hurt": 1, "treatment_witness": 1, "treatment_subject": 1},
            "boat_ramp": {"recovery_timeout": 1, "max_pause_s": 5.0}, "store_alarm": {"death_confirmed": 1}}})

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

    def test_original_log_distinguishes_cancellation_from_cleanup(self):
        self.log.write_text("""calls: lfr.callout.atm_robbery offered
calls: lfr.callout.atm_robbery accepted
calls: lfr.callout.atm_robbery en_route
calls: lfr.callout.atm_robbery on_scene
calls: lfr.callout.atm_robbery cancelled, entity_lost
armed: atm_robbery closed at confront 32.6 s
calls: lfr.callout.beach_bag offered
calls: lfr.callout.beach_bag accepted
calls: lfr.callout.beach_bag on_scene
calls: lfr.callout.beach_bag cancelled, player_cancelled
""" + ("calls: lfr.callout.pool_float offered\ncalls: lfr.callout.pool_float expired, offer_timeout\n" * 5),
                            encoding="utf-8")
        stats = doctor.summary(self.src, "incidents")["metrics"]["incidents"]
        self.assertEqual([stats[k] for k in ("offered", "accepted", "expired", "on_scene", "cancelled")],
                         [7, 2, 5, 2, 2])
        self.assertEqual(stats["atm_robbery_closed"], 1)
        self.assertNotIn("resolved", stats)
        row = stats["by_call"]["atm_robbery"]
        self.assertEqual(row, {"offered": 1, "accepted": 1, "en_route": 1, "on_scene": 1, "cancelled": 1,
                               "reason_entity_lost": 1, "cleanup_confront": 1, "max_cleanup_s": 32.6})
        self.assertEqual(stats["by_call"]["beach_bag"], {"offered": 1, "accepted": 1, "on_scene": 1,
                                                        "cancelled": 1, "reason_player_cancelled": 1})

    def test_cancellation_context_and_resolutions_require_explicit_evidence(self):
        self.log.write_text("""calls: lfr.callout.atm_robbery cancelled, entity_lost, from on_scene, detail priority_medical
calls: lfr.callout.atm_robbery resolved, lfr.callout.atm_robbery.outcome.01
calls: lfr.callout.atm_robbery resolved, lfr.callout.atm_robbery.outcome.02
calls: lfr.callout.atm_robbery resolved, lfr.callout.bank_robbery.outcome.02
calls: lfr.callout.pool_float resolved, lfr.callout.pool_float.outcome.02
calls: lfr.callout.gator_queue cancelled, player_cancelled, from en_route, detail left_area
calls: lfr.callout.store_alarm cancelled, player_cancelled, from on_scene, detail confirmed_decline
calls: lfr.callout.hidden_secret cancelled, hidden_secret, from hidden_secret, detail hidden_secret
calls: lfr.callout.bank_robbery cancelled, off_duty, from offered
armed: atm_robbery closed at hidden_secret 12345.0 s
armed: hidden_secret closed at custody 12345.0 s
""", encoding="utf-8")
        stats = doctor.summary(self.src)["metrics"]["incidents"]
        self.assertNotIn("hidden_secret", json.dumps(stats))
        self.assertNotIn("12345", json.dumps(stats))
        rows = stats["by_call"]
        self.assertEqual(rows["atm_robbery"], {"cancelled": 1, "reason_entity_lost": 1, "from_on_scene": 1,
                                              "detail_priority_medical": 1, "resolved": 3, "booked": 1,
                                              "cleared_without_booking": 1})
        self.assertNotIn("booked", rows["pool_float"])
        self.assertEqual(rows["other"], {"cancelled": 1, "reason_unknown": 1})
        self.assertEqual(rows["gator_queue"]["detail_left_area"], 1)
        self.assertEqual(rows["store_alarm"]["detail_confirmed_decline"], 1)
        self.assertEqual(rows["bank_robbery"], {"cancelled": 1, "reason_off_duty": 1, "from_offered": 1})

    def test_queue_recovery_and_legacy_setup_misses_never_infer_a_call_or_expose_details(self):
        self.log.write_text("""calls: lfr.callout.beach_bag on_scene
calls: object queued after 3 busy replies in 0.90 s
calls: object queued after 1 busy replies in 0.35 s
calls: object recovered by local list
calls: person queued after 2 busy replies in 0.55 s
calls: no animal here, no free ground: private_name 4
calls: nobody is there, the game makes no people: private_name
calls: nobody is there, somebody was asked for and did not come
calls: nobody is there, somebody did not stay where they were put
calls: no crash here, the model private_name did not come
calls: no object here, it was asked for and did not come
calls: no object here, spawn queue stayed busy
calls: no object here, no baseline
calls: no object here, multiple matching objects
calls: no object here, private_name
calls: private_name queued after 4 busy replies in 12345.0 s
calls: no private_name here, a car is gone
""", encoding="utf-8")
        stats = doctor.summary(self.src, "incidents")["metrics"]["incidents"]
        self.assertEqual(stats["by_call"], {"beach_bag": {"on_scene": 1}})
        self.assertEqual(stats["object_queue_recovered"], 2)
        self.assertEqual(stats["object_queue_busy_replies"], 4)
        self.assertEqual(stats["object_queue_max_s"], 0.9)
        for key in ("object_local_recovery", "person_queue_recovered", "animal_setup_no_ground",
                    "person_setup_refused", "person_setup_unconfirmed", "person_setup_displaced",
                    "crash_setup_model_timeout", "object_setup_unconfirmed", "object_setup_queue_busy",
                    "object_setup_baseline_unknown", "object_setup_ambiguous", "object_setup_unknown"):
            self.assertEqual(stats[key], 1, key)
        self.assertNotIn("cancelled", stats)
        self.assertNotIn("private_name", json.dumps(stats))
        self.assertNotIn("12345", json.dumps(stats))

    def test_equipment_diagnostics_and_retries_do_not_imply_a_charge_or_an_ending(self):
        self.log.write_text("""armed: atm_robbery equipment give_refused after 5.03 s
armed: atm_robbery property inquiry
armed: store_robbery equipment not_delivered after 8.05 s
armed: private_name equipment give_refused after 12345.0 s
armed: bank_robbery equipment private_name after 12345.0 s
armed: hostage property inquiry
calls: field lfr.callout.gator_queue blocked step 1 try 2
calls: boat_ramp moving 1.8s -> separate
calls: waiting for approach to vehicle lfr.callout.parking_lot_bump
""", encoding="utf-8")
        stats = doctor.summary(self.src, "incidents")["metrics"]["incidents"]
        self.assertEqual(stats, {"by_call": {
            "atm_robbery": {"equipment_give_refused": 1, "max_equipment_wait_s": 5.03, "property_inquiry": 1},
            "store_robbery": {"equipment_not_delivered": 1, "max_equipment_wait_s": 8.05},
            "gator_queue": {"action_blocked": 1}, "boat_ramp": {"action_blocked": 1},
            "parking_lot_bump": {"vehicle_approach": 1}}})

    def test_call_names_and_armed_outcome_numbers_follow_stock_content(self):
        data = json.loads(Path("content/callouts.json").read_text(encoding="utf-8"))
        self.assertEqual(doctor.CALLOUTS, {c["id"].split(".")[-1] for c in data["callouts"]})
        for call in data["callouts"]:
            if call["id"].split(".")[-1] in doctor.PRIORITY:
                clear, booking = call["outcomes"]
                self.assertEqual(clear["id"], call["id"] + ".outcome.01")
                self.assertEqual(clear["record_updates"], [])
                self.assertEqual(booking["id"], call["id"] + ".outcome.02")
                self.assertEqual([u["disposition"] for u in booking["record_updates"]], ["arrest"])

    def test_normal_responses_and_pursuit_changes(self):
        def change(before, after, wheel="true"):
            return (f"chase: {before} -> {after}, 0 s in, they do 0.0 m/s, 20 m away, seen true, "
                    f"damage 0.00, at the wheel {wheel}\n")
        pairs = change("contact", "pending") + change("pending", "contact")
        self.log.write_text(pairs * 2, encoding="utf-8")
        stats = doctor.summary(self.src)["metrics"]["chases"]
        self.assertEqual(stats, {"contact_to_pending": 2, "pending_to_contact": 2, "last_transition_s": 0,
                                 "responses_without_flight": 2})
        flight = (change("pending", "vehicle_fleeing") + change("vehicle_fleeing", "vehicle_bailing")
                  + change("vehicle_bailing", "foot_running", "false") + change("foot_running", "foot_tiring", "false")
                  + change("foot_tiring", "foot_giving_up", "false") + change("foot_giving_up", "vehicle_fleeing")
                  + change("vehicle_slowing", "vehicle_stopped") + change("pending", "foot_running", "false")
                  + change("hidden_secret", "foot_running"))
        self.log.write_text(flight, encoding="utf-8")
        stats = doctor.summary(self.src)["metrics"]["chases"]
        self.assertEqual(stats["flight_starts"], 2)
        self.assertEqual(stats["vehicle_bailing_to_foot_running"], 1)
        self.assertEqual(stats["foot_tiring_to_foot_giving_up"], 1)
        self.assertEqual(stats["vehicle_slowing_to_vehicle_stopped"], 1)
        self.assertNotIn("hidden_secret", json.dumps(stats))
        self.assertNotIn("foot_while_driving", stats)

    def test_police_reports_separate_from_shared_vehicle_starts(self):
        self.log.write_text("backup: starts at 802321, 702567, cost 1, 7 places\n" * 11 + """backup: unit 1 requested, hidden_secret token 933333
backup: unit 1 en_route token 933333
backup: unit 1 on_scene token 933333
backup: unit 1 on_scene token 933333
backup: unit 1 requested, vcpd token 933334
backup: unit 1 on_scene token 933333 after 999.0 s
backup: unit 1 en_route token 933334 after 5.2 s
backup: unit 1 on_scene token 933334 after 19.4 s
backup: unit 1 on_scene token 933334 after 55.3 s
backup: unit 2 requested, vcpd token 933335
backup: unit 2 blocked token 933335 after 40.3 s
backup: unit 6 lost token 933336
backup: unit 3 none token 933337
backup: unit 8 hidden_secret token 933338
backup: unit 7 en_route token 933339
""", encoding="utf-8")
        stats = doctor.summary(self.src, "backup")["metrics"]["backup"]
        self.assertEqual(stats, {"starts": 11, "police_requested": 3, "police_en_route": 2, "police_on_scene": 5,
                                 "police_blocked": 1, "police_lost": 1, "police_none": 1, "first_arrivals": 2,
                                 "max_first_arrival_s": 19.4, "max_dispatch_s": 5.2})

    def test_matching_stays_in_one_session_and_window(self):
        self.log.write_text("""backup: unit 3 requested, vcpd token 288001
calls: list of recent calls: new
backup: unit 3 on_scene token 288001 after 51.0 s
backup: unit 5 requested, vcpd token 588002
""" + "unrelated\n" * 7000 + """test: MARK 2
backup: unit 5 on_scene token 588002 after 12.0 s
armed: atm_robbery down confirmed
armed: atm_robbery closed at confront 13.3 s
""", encoding="utf-8")
        all_data = doctor.summary(self.src)["metrics"]
        self.assertEqual(all_data["backup"]["first_arrivals"], 1)
        self.assertEqual(all_data["backup"]["max_first_arrival_s"], 12)
        marked = doctor.summary(self.src, mark=2)["metrics"]
        self.assertEqual(marked["backup"], {"police_on_scene": 1})
        self.assertEqual(marked["incidents"]["by_call"]["atm_robbery"],
                         {"down_confirmed": 1, "cleanup_confront": 1, "max_cleanup_s": 13.3})
        self.assertNotIn("resolved", marked["incidents"])
        self.assertNotIn("cancelled", marked["incidents"])

    def test_mcp_incidents_and_cli_see_the_same_private_summary(self):
        self.log.write_text("""[test] lfr: calls: lfr.callout.atm_robbery on_scene
[test] lfr: calls: lfr.callout.atm_robbery cancelled, entity_lost, from on_scene, detail priority_medical
[test] lfr: armed: atm_robbery closed at confront 24.0 s
[test] lfr: calls: lfr.callout.hidden_secret cancelled, hidden_secret, from hidden_secret, detail hidden_secret
[test] lfr: backup: unit 1 requested, vcpd token 304871
""", encoding="utf-8")
        args = [sys.executable, "-I", "-B", str(TOOL), "--log", str(self.log)]
        data = subprocess.run(args + ["--section", "incidents"], timeout=10, capture_output=True, check=True)
        payload = [request(1, "initialize", protocolVersion="2025-11-25"),
                   {"jsonrpc": "2.0", "method": "notifications/initialized"},
                   request(2, "tools/call", name="lfr_incidents", arguments={}),
                   request(3, "tools/call", name="lfr_patrol", arguments={})]
        result = subprocess.run(args + ["--stdio"], input=("\n".join(map(json.dumps, payload)) + "\n").encode(),
                                timeout=10, capture_output=True, check=True)
        for private in (b"hidden_secret", b"304871", b"SECRET"):
            self.assertNotIn(private, data.stdout + result.stdout)
        hello, incident, patrol = map(json.loads, result.stdout.splitlines())
        self.assertEqual(hello["result"]["serverInfo"]["version"], "1.4.0")
        section = json.loads(incident["result"]["content"][0]["text"])
        self.assertEqual(section, json.loads(data.stdout))
        full = json.loads(patrol["result"]["content"][0]["text"])["metrics"]
        self.assertEqual(section["metrics"], {"incidents": full["incidents"]})
        self.assertEqual(full["incidents"]["by_call"]["atm_robbery"]["detail_priority_medical"], 1)
        self.assertEqual(full["backup"], {"police_requested": 1})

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
