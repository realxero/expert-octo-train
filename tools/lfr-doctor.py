#!/usr/bin/env python3
"""LFR patrol diagnostics. Reads one operator-selected local log, never the game.

This program has no HTTP listener, upload, shell command or write operation.
Run once for a JSON summary or use --stdio as a local MCP tools server.
All output values come from a closed vocabulary and bounded numeric fields.
"""
import argparse
import collections
import io
import json
import math
import os
from pathlib import Path
import re
import stat
import sys

MAX_BYTES = 16 * 1024 * 1024
MAX_LINE = 8192
MAX_RPC = 65536
PROTOCOLS = ("2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05")
REPLIES = frozenset("hello friendly thanks bye taunt greet_back whats_up disappointed warm_thanks farewell".split())
SERVICES = frozenset("tow ems coroner fire helicopter roadblock spike_strip police supervisor transport".split())
# Closed vocabularies only. Never echo a reason supplied by an arbitrary log.
REFUSALS = frozenset("no_eligible_target occupied_vehicle protected_vehicle evidence_not_released "
                     "service_busy capacity_full water_scene not_available no_safe_place no_chase "
                     "no_chase_or_search chase_ended road_service_busy road_cooldown not_on_road "
                     "unsafe_chase unsafe_strip_target invalid_or_ended_scene".split())
TOW_SCAN = frozenset("none_nearby out_of_range model_unreadable speed_unreadable dimensions_unreadable "
                     "seats_unreadable protected_vehicle occupied_vehicle evidence_not_released too_large "
                     "moving unsupported_model".split())
REPORTS = frozenset("spawned moving arrived ready gone treated hospital work_finished blocked crew_lost target_gone air_timeout "
                    "hit avoided stopped turned_around never_came".split())
CLIPS = frozenset("own_breath_you own_breath_them own_eye_you own_eye_them own_eye_drunk_them own_frisk_you "
                  "own_front_you own_front_right_you own_patdown_you own_patdown_them own_trunk_you".split())
PHASES = frozenset("accepted offered declined expired resolved cancelled on_scene en_route".split())
PRIORITY = frozenset("store_robbery bank_robbery atm_robbery knife_threat hostage shots_fired drive_by".split())
CALLOUTS = PRIORITY | frozenset(
    "pool_float parking_lot_bump gator_queue missing_sedan beach_bag late_night_swerve sprinkler_feud "
    "store_alarm boat_ramp warrant_check unpaid_pump last_song plastic_date fruit_stand tile_critic "
    "patio_clubhouse chair_holiday lizard_tour squeegee_review human_turnstile button_tax vip_lunch sandcastle_charge".split())
REASONS = frozenset("player_cancelled scene_unavailable entity_lost off_duty death reload unload unavailable "
                    "clock_reset invalid_clock record_refused".split())
DETAILS = frozenset("confirmed_decline left_area setting_disabled officer_missing officer_dead scene_missing "
                    "cast_lost cast_failed shots props_missing field_lost priority_lost priority_medical "
                    "priority_failed priority_timeout priority_unfinished priority_revoked".split())
EQUIPMENT = frozenset("inventory_unreadable give_refused preexisting request_unknown actor_lost not_delivered "
                      "draw_unconfirmed ammo_type ammo_refused ammo_unconfirmed clip_unconfirmed unconfirmed".split())
PROPERTY = frozenset("store_robbery bank_robbery atm_robbery".split())
CLEANUP = frozenset("approach cast load equip confront drive disarm evidence custody".split())
POLICE = frozenset("en_route on_scene none moved lost blocked left walks waits done".split())
CHANGES = frozenset("contact pending cooperating resisting vehicle_fleeing vehicle_slowing vehicle_exiting "
                    "vehicle_stopped vehicle_bailing foot_running foot_hiding foot_tired foot_tiring foot_giving_up "
                    "surrendered caught escaped ended".split())
# No dynamic names, coordinates, plate numbers, statements or log excerpts in results.
PREFIX = re.compile(r"\b(services|chase|armed|arrest|backup|calls|stop|voice|test): (.*)")
NUMBER = r"([0-9]{1,6}(?:\.[0-9]{1,3})?)"
JOINT = re.compile(r"(?:right hand|left hand|head|hips) (-?\d{1,5}) (-?\d{1,5}) (-?\d{1,5})\b")
CLIP = re.compile(r"clip (own_[a-z_]{1,30}), second " + NUMBER
                  + r", (?:turned (-?\d{1,3}), )?cm off to the right, ahead, up: (.*)")
TRANSITION = re.compile(r"([a-z_]+) -> ([a-z_]+), " + NUMBER + r" s in, they do " + NUMBER
                        + r" m/s, " + NUMBER + r" m away, seen (true|false), damage " + NUMBER
                        + r", at the wheel (true|false)")
# The reason is matched locally. Only fixed categories leave the process.
ROAD_SAMPLE = re.compile(r"check ([0-9]{1,4}) at " + NUMBER + r" m, " + NUMBER + r" m/s, " + NUMBER + r" s: (.{1,48})")
LAYOUT = re.compile(r"in place after ([0-9]{1,4}) probes, " + NUMBER + r" m ahead, road " + NUMBER + r" m wide, ([012]) cars")
# Route comparisons are optional. Only admit the observer's fixed vocabulary and
# numeric format. The unit of the two raw readings has not been established.
ROUTE_START = (r"(?:none|(?:street|near|ring) direct=([0-9]{1,3}\.[0-9])m raw="
               r"([0-9]{1,6}\.[0-9]{2}|pending|no_pair|disabled|profile|refused|invalid|skipped|lost|unreadable|empty|timeout))")
ROUTE_PROBE = re.compile(
    r"route probe (tow|ems|fire|coroner|transport) "
    r"(arrived|ended|cancelled|recovery|retarget|limit|unconfirmed|unreadable|landing_changed|jump|no_bay|invalid_bay) "
    r"t=[0-9]{1,2}\.[0-9]{2}s sampled=([0-9]{1,4}\.[0-9])m gap=(?:unknown|([0-9]{1,4}\.[0-9])m) "
    r"chosen=" + ROUTE_START + r" other=" + ROUTE_START)
BAY = re.compile(r"bay (heading|side|measured edge), " + NUMBER + r" m ahead, -?" + NUMBER
                 + r" m right, attempt ([0-9]{1,3}) at " + NUMBER + r" s, task (true|false)")
PARKED = re.compile(r"parked after " + NUMBER + r" s, " + NUMBER + r" m off, ([0-9]{1,3}) retries")
ROAD_WHY = {
    "traffic": "traffic", "a crossing": "crossing", "a bend": "bend", "road turns away": "bend",
    "bridge or unsupported verge": "support", "overhead or unloaded": "support", "not loaded there": "unloaded",
    "a slope": "level", "uneven road": "level", "not level": "level",
    "too narrow": "width", "road narrows": "width", "unknown width": "width", "no measured edges": "width",
    "no escape lane": "gap", "no direction": "route", "not on a road": "route", "off pavement": "route",
    "no road further on": "route", "the road is lost": "route", "road too long": "route",
}
STOP_WHY = {
    "no side marker": "missing_marker", "at a red light": "red_light",
    "in a crossing": "junction", "before a crossing": "junction", "crossing ahead": "junction",
    "at a junction": "junction", "crossing near bay": "junction", "in a turn": "bend", "in a bend": "bend",
    "not known where it is": "position", "speed unknown": "position", "heading unknown": "position",
    "slowing for the shoulder": "braking", "bay too close for speed": "braking",
    "ground unavailable": "ground", "lane not on road": "edge", "edge unknown": "edge", "no road edge": "edge",
    "narrow or divided": "edge", "shoulder level": "edge", "uneven road edge": "edge", "off pavement": "edge",
    "other side or level": "side", "oncoming side": "side", "angle or side": "side", "edge too steep": "side",
    "sight unknown": "sight", "outer edge hidden": "sight", "bay occupancy unknown": "unknown_traffic",
    "approach occupancy unknown": "unknown_traffic", "bay occupied": "traffic", "approach occupied": "traffic",
    "traffic in path": "traffic", "not parallel at the shoulder": "alignment", "no progress to the shoulder": "stalled",
}
MOTIONS = frozenset("check revive stabilize dress assist reassess examine passenger lift carry unload "
                    "connect hook spray cover".split())
GESTURES = frozenset("alligator iguana dance stress fold watch inspect small bag duffle aim kneel".split())
SCENES = frozenset("eye eye_signs breath walk_turn one_leg person prisoner vehicle".split())
METRICS = ("services", "incidents", "clips", "voice", "chases", "backup", "stops")
TOOLS = {
    "lfr_patrol": ("all", "Summarize a private patrol. Check by_call for outcomes, first_arrivals for police and flight_starts for pursuits."),
    "lfr_response": ("services", "Count requests, refusals, camera sightings, arrivals, route failures and optional route comparisons."),
    "lfr_incidents": ("incidents", "Show call outcomes, scene setup failures, blocked actions and weapon checks. Cleanup can follow any outcome."),
    "lfr_clips": ("clips", "Report joint offsets, scene playback, service actions and prop contact without entity identifiers."),
    "lfr_chases": ("chases", "Separate routine driver responses from flight starts, pursuit transitions and moving surrenders."),
    "lfr_voice": ("voice", "Count NPC replies by context, assigned voice use and local speech latency without dialogue."),
    "lfr_backup": ("backup", "Count police requests, first arrivals and pursuit gaps. Shared starts also include service vehicles."),
    "lfr_stops": ("stops", "Count pullovers, sampled shoulder rejections, refusals and measured parking results."),
}


class Source:
    """A fixed regular file. Replacements require restarting the helper."""
    def __init__(self, path):
        if str(path).startswith(("\\\\", "//")):
            raise ValueError
        self.path = Path(path).expanduser().resolve(strict=True)
        if str(self.path).startswith(("\\\\", "//")):
            raise ValueError
        self.identity = self.path.stat()
        if not stat.S_ISREG(self.identity.st_mode):
            raise ValueError

    def read(self):
        with self.path.open("rb") as stream:
            current = os.fstat(stream.fileno())
            if not stat.S_ISREG(current.st_mode) or not os.path.samestat(current, self.identity):
                raise ValueError
            offset = max(0, current.st_size - MAX_BYTES)
            stream.seek(offset)
            data = stream.read(MAX_BYTES)
        if offset:
            data = data.partition(b"\n")[2]
        return data, bool(offset)


def peak(counter, key, value):
    counter[key] = max(counter.get(key, 0), value)


def route_probe(rows, body):
    match = ROUTE_PROBE.fullmatch(body)
    if not match:
        return
    name, outcome, sampled, gap, direct, first, alternate, second = match.groups()
    if (direct is None) != (gap is None):
        return
    if direct is None and (alternate is not None or outcome == "arrived"):
        return
    count = rows.setdefault(name, collections.Counter())
    count["probe_samples"] += 1
    if outcome == "arrived":
        # The crew often parks short of the bay. Include the final gap when
        # comparing the observed path to a straight line to that same bay.
        excess = float(sampled) + float(gap) - float(direct)
        peak(count, "probe_max_excess_m", max(0, round(excess, 1)))
        count["probe_arrivals"] += 1
    if direct is not None and alternate is None:
        count["probe_no_alternative"] += 1
    if "timeout" in (first, second):
        count["probe_timeouts"] += 1
    if "profile" in (first, second) or "disabled" in (first, second):
        count["probe_unavailable"] += 1
    values = [float(v) for v in (first, second) if v and v[0].isdigit() and v != "0.00"]
    if len(values) < 2:
        count["probe_one_value" if values else "probe_no_values"] += 1
        return
    count["probe_pairs"] += 1
    if values[1] < values[0]:
        count["probe_other_lower_raw"] += 1
        if float(alternate) > float(direct):
            count["probe_other_lower_despite_farther"] += 1
    elif values[0] < values[1]:
        count["probe_chosen_lower_raw"] += 1
    else:
        count["probe_equal_raw"] += 1


BAY_CAUSES = {"no road or target": "no_target", "busy or vacancy unconfirmed": "occupancy",
              "out of reach or target unreadable": "reach"}


def approach(count, name, detail):
    if detail == "it is not known where to go":  # old logs do not distinguish the causes
        count["bay_missing"] += 1
    elif block := re.fullmatch(r"no usable bay for " + NUMBER + "s after " + NUMBER + "s en route: (.*)", detail):
        cause = BAY_CAUSES.get(block[3])
        if cause is not None:
            count["bay_missing"] += 1
            count["bay_missing_" + cause] += 1
            peak(count, "max_bay_wait_s", float(block[1]))
    elif found := re.fullmatch("found a bay after " + NUMBER + "s waiting", detail):
        count["bay_recovered"] += 1
        peak(count, "max_bay_wait_s", float(found[1]))
    elif re.fullmatch("resumed its approach at " + NUMBER + "m", detail):
        count["drive_resumed"] += 1
    elif detail == "retargeting a moving scene":
        count["retargeted"] += 1
    elif name == "tow":
        walk = re.fullmatch(r"controls walk (ordered|refused), try [0-9]{1,2} leg [0-9]{1,2}/[0-9]{1,2} "
                            + NUMBER + "m at " + NUMBER + "s", detail)
        if walk:
            count["lever_walk_" + walk[1]] += 1
        elif re.fullmatch(r"controls walk stalled, leg [0-9]{1,2}/[0-9]{1,2} " + NUMBER + "m left after " + NUMBER + "s", detail):
            count["lever_walk_stalled"] += 1
        elif re.fullmatch(r"controls no clear walk, try [0-9]{1,2} at " + NUMBER + "s", detail):
            count["lever_walk_blocked"] += 1


def service(rows, body):
    def row(service_id):
        return rows.setdefault(service_id, collections.Counter())

    if body.startswith("route probe "):
        route_probe(rows, body)
        return
    requested = re.fullmatch(r"requested (\w+) at " + NUMBER + "s", body)
    if requested and requested[1] in SERVICES:
        row(requested[1])["requested"] += 1
        return
    name, _, detail = body.partition(" ")
    if name == "no" and detail.startswith("place for a roadblock ahead:"):
        row("roadblock")["no_placement"] += 1
        return
    if name.startswith("k9.") and name[3:] in ("incoming", "failed", "waiting", "recall", "unavailable", "alert", "clear", "found", "done"):
        row("k9")[name[3:]] += 1
        return
    if name.rstrip(":") not in SERVICES:
        return
    count = row(name.rstrip(":"))
    if name.rstrip(":") in ("tow", "ems", "fire", "coroner", "transport"):
        approach(count, name.rstrip(":"), detail)
    if name.rstrip(":") in ("roadblock", "spike_strip"):
        sample = ROAD_SAMPLE.fullmatch(detail)
        layout = LAYOUT.fullmatch(detail)
        if sample:
            category = ROAD_WHY.get(sample[5])
            if category:
                count["sample_" + category] += 1
                peak(count, "max_probes", int(sample[1]))
            return
        if layout:
            peak(count, "max_probes", int(layout[1]))
            for key, value in (("min_lead_m", float(layout[2])), ("min_road_width_m", float(layout[3]))):
                count[key] = min(count.get(key, value), value)
            if layout[4] in ("1", "2"):
                count["one_car" if layout[4] == "1" else "two_cars"] += 1
            return
        if detail in ("searching_road", "road_timeout"):
            count[detail] += 1
            return
        if detail == "lost its lead before setup finished":
            count["lost_lead"] += 1
            return
    if name.rstrip(":") in ("ems", "tow", "coroner"):
        order = re.fullmatch(r"departure order ([1-3]) accepted (true|false) after " + NUMBER + "s", detail)
        moved = re.fullmatch(r"(departing|departure stalled) " + NUMBER + "m, load " + NUMBER +
                             "m at " + NUMBER + "m/s after " + NUMBER + "s", detail)
        if order:
            count["departure_orders"] += 1
            if order[2] == "false":
                count["departure_orders_refused"] += 1
            return
        if moved:
            count["load_moving" if moved[1] == "departing" else "load_stalled"] += 1
            peak(count, "departure_worst_s", float(moved[5]))
            return
        if detail.startswith("departure lost after "):
            count["load_unverified"] += 1
            return
        if detail.startswith("operator out of reach during "):
            count["operator_out_of_reach"] += 1
            return
        if detail.startswith("seat changed during ") or detail.startswith("seat unknown during "):
            count["seat_unverified"] += 1
            return
        if detail == "passenger exit refused" or detail.startswith("exit still "):
            count["exit_unconfirmed"] += 1
            return
        exit_time = re.fullmatch("passenger and seat clear after " + NUMBER + "s", detail)
        if exit_time:
            count["exit_confirmed"] += 1
            peak(count, "exit_worst_s", float(exit_time[1]))
            return
    event = re.fullmatch(r"reports (\w+): (\w+)(?: after " + NUMBER + "s)?", detail)
    view = re.fullmatch(r"in view after " + NUMBER + "s", detail)
    recovery = re.fullmatch(r"move readback " + NUMBER + "m off at " + NUMBER + "s", detail)
    away = re.match("comes no closer than " + NUMBER + " m, now " + NUMBER + " m at ", detail)
    if event and event[1] in REPORTS:
        if event[2] != "ok":
            count["rejected_reports"] += 1
        else:
            count[event[1]] += 1
            if event[3] and event[1] in ("arrived", "ready", "spawned", "moving"):
                peak(count, event[1] + "_worst_s", float(event[3]))
    elif view:
        count["camera_sightings"] += 1
        peak(count, "first_view_worst_s", float(view[1]))
        if float(view[1]) > 45:
            count["first_view_over_45s"] += 1
    elif recovery:
        count["move_readbacks"] += 1
        peak(count, "max_move_miss_m", float(recovery[1]))
    elif away:
        count["stalled_approaches"] += 1
        peak(count, "max_drift_m", max(0, float(away[2]) - float(away[1])))
    elif detail.startswith("refused:"):
        count["refused"] += 1
        cause = detail.removeprefix("refused:").strip()
        safe = cause in REFUSALS or (name == "tow" and cause in TOW_SCAN)
        count["refused_" + (cause if safe else "other")] += 1
    elif name == "tow" and detail.startswith("rechecking "):
        reason = detail.removeprefix("rechecking ")
        if reason in ("speed_unreadable", "seats_unreadable", "dimensions_unreadable"):
            count["recheck_" + reason] += 1
    elif name == "tow" and detail == "recheck accepted":
        count["recheck_accepted"] += 1
    elif name == "tow" and detail.startswith("scan: "):
        scan = re.fullmatch(r"scan: ([a-z_]+) at (-?[0-9]{1,3})m", detail)
        if scan and scan[1] in TOW_SCAN:
            count["scan_" + scan[1]] += 1
    elif name == "tow" and detail.startswith("alignment failed: "):
        cause = detail.removeprefix("alignment failed: ").split(",", 1)[0]
        if cause in ("range", "height", "angle", "ramp"):
            count["alignment_" + cause] += 1
    elif name == "tow" and detail.startswith("winch failed: "):
        cause = detail.removeprefix("winch failed: ").split(" after ", 1)[0]
        if cause in ("unknown", "foreign", "offset", "path blocked", "attachment refused"):
            count["winch_" + cause.replace(" ", "_")] += 1
    elif name == "tow" and detail.startswith("deck confirmed after "):
        count["deck_confirmed"] += 1
    elif name in ("ems", "coroner") and detail.startswith("transfer "):
        failure = re.match(r"transfer (pair|lift|carry|load|boarding) failed after " + NUMBER + r"s: ", detail)
        if failure:
            count["transfer_failed_" + failure[1]] += 1
        elif detail.startswith("transfer pair,"):
            count["two_responders"] += 1
    elif name in ("ems", "coroner") and detail.startswith("contact "):
        contact = re.fullmatch("contact " + NUMBER + "m after " + NUMBER + "s", detail)
        if contact:
            count["contact_confirmed"] += 1
            peak(count, "max_contact_cm", round(float(contact[1])*100))
    elif name == "coroner" and detail.startswith("at rear, van attachment and position confirmed "):
        count["van_confirmed"] += 1
    elif name == "helicopter" and detail.startswith("retry off camera at "):
        count["flight_retries"] += 1
    elif name == "helicopter" and detail in ("launch order refused", "follow order refused"):
        count["flight_orders_refused"] += 1
    elif detail.startswith("approach order refused "):
        count["drive_orders_refused"] += 1
    elif detail.startswith("stopped outside working reach"):
        count["stopped_too_far"] += 1
    elif name == "transport" and detail.startswith("approach failed: "):
        why = detail.removeprefix("approach failed: ").split(" after ", 1)[0]
        if why.startswith("out of reach "):
            count["stopped_too_far"] += 1
        elif why in ("blocked", "crew", "crew_lost", "no passenger route"):
            count["approach_" + why.replace(" ", "_")] += 1
    elif detail.startswith("crew lost: "):
        reason = detail.removeprefix("crew lost: ").partition(" member ")[0]
        if reason in ("replaced", "unreadable", "dead", "missing claim", "claim changed"):
            count["crew_" + reason.replace(" ", "_")] += 1
    elif detail.startswith("requested move "):
        count["move_requests"] += 1
    elif detail.startswith(("cannot be put closer:", "placement not confirmed", "could not stop safely")):
        count["placement_failures"] += 1
    elif detail.startswith("crew lost:"):
        count["crew_losses"] += 1
    elif detail in {"queued_capacity", "work_failed", "crew_failed", "approach_failed", "arrival_timeout", "completed", "failed", "cancelled"}:
        count[detail] += 1


def pullover(count, body):
    gap = re.fullmatch("opening a gap at " + NUMBER + " m/s behind " + NUMBER + ", cruise " + NUMBER +
                       ": (true|false)", body)
    if gap:
        count["gap_requested" if gap[4] == "true" else "gap_refused"] += 1
        return
    if re.fullmatch(r"taken at " + NUMBER + r" m/s(?:, at a red light)?", body):
        count["started"] += 1
        return
    bay = BAY.fullmatch(body)
    parked = PARKED.fullmatch(body)
    if bay:
        key = {"heading": "bay_heading", "side": "bay_side", "measured edge": "bay_measured_edge"}[bay[1]]
        count[key] += 1
        if bay[6] == "false":
            count["task_refused"] += 1
        peak(count, "max_bay_wait_s", float(bay[5]))
        return
    if parked:
        count["parked"] += 1
        peak(count, "max_park_s", float(parked[1]))
        peak(count, "max_offset_m", float(parked[2]))
        peak(count, "max_retries", int(parked[3]))
        return
    initial = re.fullmatch(r"no place here \((.{1,128})\), it drives on first: (true|false)", body)
    seeking = re.fullmatch(r"still seeking after " + NUMBER + r" s, (.{1,128})", body)
    timeout = re.fullmatch(r"no shoulder in " + NUMBER + r" s, last reason (.{1,128})", body)
    released = re.fullmatch(r"releasing after ([0-9]{1,3}) retries in " + NUMBER + r" s, (.{1,128})", body)
    if initial:
        reason = initial[1]
        if initial[2] == "false":
            count["wander_refused"] += 1
    elif seeking:
        reason = seeking[2]
        peak(count, "max_search_s", float(seeking[1]))
    elif timeout:
        count["search_timeouts"] += 1
        peak(count, "max_search_s", float(timeout[1]))
        # The last reason is a repeat of the previous sample.
        return
    elif released:
        count["retries_exhausted"] += 1
        peak(count, "max_retries", int(released[1]))
        peak(count, "max_search_s", float(released[2]))
        reason = released[3]
    else:
        return
    categories = set()
    for cause in reason.split(" / ", 1):
        if cause in STOP_WHY:
            categories.add(STOP_WHY[cause])
        elif re.fullmatch(r"missed approach, -?" + NUMBER + r" ahead and " + NUMBER + r" across", cause):
            categories.add("alignment")
    if categories:
        count["rejection_samples"] += 1
        for category in categories:
            count["sample_" + category] += 1


def choreography(rows, prefix, body):
    def row(name):
        return rows.setdefault(name, collections.Counter())

    if prefix == "services":
        timed = re.fullmatch(r"animation ([a-z_]+) [a-z0-9_]+ (playing|absent) after " + NUMBER
                             + r"s(?: at " + NUMBER + r"m(?:, " + NUMBER + r" degrees off)?)?", body)
        failed = re.fullmatch(r"animation (unavailable|load timeout|refused) ([a-z_]+) [a-z0-9_]+", body)
        prop = re.fullmatch(r"([a-z_]+) (prop attached|prop missing|prop regrip requested|prop attachment lost|"
                            r"water effect (?:not )?confirmed)(?: after " + NUMBER + "s, read (true|false))?", body)
        sniff = re.fullmatch(r"k9 checked [0-9]+ at " + NUMBER + r"m, sniff clip (true|false)", body)
        if timed and timed[1] in MOTIONS:
            count = row("crew_" + timed[1])
            count[timed[2]] += 1
            if timed[2] == "playing":
                peak(count, "last_start_s", float(timed[3]))
            if timed[5] is not None:
                peak(count, "peak_turn_degrees", float(timed[5]))
        elif failed and failed[2] in MOTIONS:
            row("crew_" + failed[2])[failed[1].replace(" ", "_")] += 1
        elif prop and prop[1] in MOTIONS:
            count = row("crew_" + prop[1])
            count[prop[2].replace(" ", "_")] += 1
            if prop[4] == "false":
                count["prop_read_refused"] += 1
        elif sniff:
            row("k9")["sniff_seen" if sniff[2] == "true" else "sniff_missing"] += 1
        elif body.startswith("transport escort arm playing at "):
            row("transport")["arm_playing"] += 1
    elif prefix == "calls":
        contact = re.fullmatch(r"reach (small|bag|duffle) hand (?:([0-9]{1,4}) cm|unread) lifted=(true|false)", body)
        cue = re.fullmatch(r"clip ([a-z_]+) (?:playing after " + NUMBER + r" s, retry=(true|false)|(interrupted|did not start))", body)
        if contact:
            hand_contact(row("field_" + contact[1]), contact)
        elif cue and cue[1] in GESTURES:
            count = row("field_" + cue[1])
            if cue[4]:
                count[cue[4].replace(" ", "_")] += 1
            else:
                count["playing"] += 1
                peak(count, "max_start_s", float(cue[2]))
                if cue[3] == "true":
                    count["retry_worked"] += 1
    elif prefix == "stop":
        transfer = re.fullmatch(r"exhibit (left|right) hand (?:([0-9]{1,4}) cm|unread), transfer (true|false)", body)
        scene = re.fullmatch(r"scene (?:own_)?([a-z_]+) (.*)", body)
        if transfer:
            hand_contact(row("vehicle_" + transfer[1]), transfer)
        elif body in ("exhibit in vehicle", "exhibit in hand", "exhibit attachment failed"):
            row("vehicle")[body[8:].replace(" ", "_")] += 1
        elif scene and scene[1] in SCENES:
            outcome(row("scene_" + scene[1]), scene[2])
    elif prefix == "arrest":
        for start, name in (("seating ", "seating"), ("animation ", "cuffing"), ("cuffing ", "cuffing")):
            if body.startswith(start):
                outcome(row(name), body[len(start):])


def hand_contact(count, match):
    count["lift_requested" if match[3] == "true" else "left_in_place"] += 1
    if match[2] is None:
        count["unread"] += 1
    else:
        peak(count, "worst_closest_cm", int(match[2]))


def outcome(count, message):
    started = re.fullmatch(r"(?:playing after |started )" + NUMBER + r" s(?: late)?", message)
    if started:
        count["started"] += 1
        peak(count, "max_start_s", float(started[1]))
    elif message.endswith("the older one instead"):
        count["fallback"] += 1
    elif message.startswith("played to the end"):
        count["complete"] += 1
    elif message.startswith(("broke off", "interrupted", "cut short", "seat lost", "seat taken", "without shutting")):
        count["interrupted"] += 1
    elif message.startswith(("no safe space", "not possible", "could not reach", "test positions", "bad test positions",
                             "alignment refused", "walking path blocked", "officer did not", "driver did not")):
        count["position_failed"] += 1
    elif message.startswith(("did not", "clips did not", "refused", "seat request refused", "officer clip", "driver clip")):
        count["start_failed"] += 1


def call_row(count, name):
    # Never emit a name from a community pack or unknown log line.
    return count.setdefault("by_call", {}).setdefault(name if name in CALLOUTS else "other", collections.Counter())


def setup(count, body):
    """Old placement messages do not name a call. Never link them to an adjacent event."""
    if body == "object recovered by local list":
        count["object_local_recovery"] += 1
        return
    retry = re.fullmatch(r"(object|animal|crash|person) queued after ([0-9]{1,3}) busy replies in " + NUMBER + " s", body)
    if retry:
        name = retry[1] + "_queue"
        count[name + "_recovered"] += 1
        count[name + "_busy_replies"] += int(retry[2])
        peak(count, name + "_max_s", float(retry[3]))
        return
    if body.startswith("nobody is there, "):
        kind, reason = "person", body[len("nobody is there, "):]
    elif miss := re.fullmatch(r"no (object|animal|crash) here, (.*)", body):
        kind, reason = miss.groups()
    else:
        return
    if reason.startswith("no free ground") or reason == "no spot":
        code = "no_ground"
    elif reason.startswith(("the game makes no people:", "the game does not make it:")):
        code = "refused"
    elif reason.startswith("the model ") and reason.endswith(" did not come"):
        code = "model_timeout"
    elif reason in ("it was asked for and did not come", "somebody was asked for and did not come"):
        code = "unconfirmed"
    else:
        code = {"spawn queue stayed busy": "queue_busy", "no baseline": "baseline_unknown",
                "multiple matching objects": "ambiguous",
                "a car is gone": "vehicle_lost", "nobody to put it next to": "missing_person",
                "somebody did not stay where they were put": "displaced"}.get(reason, "unknown")
    count[kind + "_setup_" + code] += 1


INQUIRY = r"(missing_sedan|boat_ramp|store_alarm) "
CONDITION = r"(unknown|hurt|ready|fallen|dead)"
PAIR = ", subject=" + CONDITION + " witness=" + CONDITION
PHASE = r"(?:find|check|separate|moving|witness|interview|review)"


def inquiry_pause(count, body):
    if paused := re.fullmatch(INQUIRY + "paused at " + PHASE + PAIR, body):
        row = call_row(count, paused[1])
        row["paused"] += 1
        for condition in set(paused.groups()[1:]):
            if condition != "ready":
                row["pause_" + condition] += 1
    elif report := re.fullmatch(INQUIRY + r"EMS report for (subject|witness)", body):
        call_row(count, report[1])["treatment_" + report[2]] += 1
    elif resume := re.fullmatch(INQUIRY + "resumed " + PHASE + " after " + NUMBER + "s", body):
        row = call_row(count, resume[1])
        row["resumed"] += 1
        peak(row, "max_pause_s", float(resume[2]))
    elif timeout := re.fullmatch(INQUIRY + "no recovery after " + NUMBER + "s" + PAIR, body):
        row = call_row(count, timeout[1])
        row["recovery_timeout"] += 1
        peak(row, "max_pause_s", float(timeout[2]))
    elif death := re.fullmatch(INQUIRY + "death confirmed" + PAIR, body):
        call_row(count, death[1])["death_confirmed"] += 1


def dispatch(count, body):
    call = re.fullmatch(r"lfr\.callout\.([a-z0-9_]+) ([a-z_]+)(?:, *(.*))?", body)
    if not call or call[2] not in PHASES:
        if body.startswith("field lost or incomplete "):
            count["missing_field_target"] += 1
        elif body == "shots, the people run":
            count["shots_at_scene"] += 1
        elif approach := re.fullmatch(r"waiting for approach to vehicle lfr\.callout\.([a-z0-9_]+)", body):
            call_row(count, approach[1])["vehicle_approach"] += 1
        elif blocked := re.fullmatch(r"field lfr\.callout\.([a-z0-9_]+) blocked step [0-9]+ try [0-9]+", body):
            call_row(count, blocked[1])["action_blocked"] += 1
        elif body.startswith("boat_ramp moving ") and body.endswith("s -> separate"):
            call_row(count, "boat_ramp")["action_blocked"] += 1
        elif body.startswith(("missing_sedan ", "boat_ramp ", "store_alarm ")):
            inquiry_pause(count, body)
        else:
            setup(count, body)
        return
    name, stage, extra = call.groups()
    row = call_row(count, name)
    count[stage] += 1
    row[stage] += 1
    if stage == "cancelled":
        # Old builds give a reason only. Never infer the last stage from a different call or mark.
        reason, _, context = (extra or "").partition(", from ")
        row["reason_" + (reason if reason in REASONS else "unknown")] += 1
        previous, _, detail = context.partition(", detail ")
        if previous in ("offered", "accepted", "en_route", "on_scene"):
            row["from_" + previous] += 1
        if detail in DETAILS:
            row["detail_" + detail] += 1
    elif stage == "resolved" and name in PRIORITY:
        # Only these stock armed calls use the two verified disposition numbers.
        if extra == f"lfr.callout.{name}.outcome.02":
            row["booked"] += 1
        elif extra == f"lfr.callout.{name}.outcome.01":
            row["cleared_without_booking"] += 1


def police_report(count, waiting, body):
    request = re.fullmatch(r"unit ([1-6]) requested, [a-zA-Z0-9_.-]{1,64} token ([0-9]{1,12})", body)
    if request:
        count["police_requested"] += 1
        waiting[request[1]] = request[2]
        return
    report = re.fullmatch(r"unit ([1-6]) ([a-z_]+) token ([0-9]{1,12})(?: after " + NUMBER + " s)?", body)
    if not report or report[2] not in POLICE:
        return
    slot, event, token, seconds = report.groups()
    count["police_" + event] += 1
    # Match at most six outstanding requests. A unit can regroup on scene
    # repeatedly. Do not count a new arrival for that or for a reused slot.
    if waiting.get(slot) != token:
        return
    if event == "en_route" and seconds is not None:
        peak(count, "max_dispatch_s", float(seconds))
    if event == "on_scene":
        count["first_arrivals"] += 1
        if seconds is not None:
            peak(count, "max_first_arrival_s", float(seconds))
    if event in ("on_scene", "none", "blocked", "lost", "left", "done"):
        del waiting[slot]


def count_line(stats, prefix, body, waiting):
    if prefix in ("services", "stop", "calls", "arrest"):
        choreography(stats["clips"], prefix, body)
    if prefix == "services":
        service(stats["services"], body)
    elif prefix == "stop":
        if not body.startswith("clip "):
            pullover(stats["stops"], body)
            return
        match = CLIP.fullmatch(body)
        if match and match[1] in CLIPS:
            count = stats["clips"].setdefault(match[1], collections.Counter())
            count["samples"] += 1
            if match[3] is not None:
                peak(count, "peak_turn_degrees", abs(int(match[3])))
            distances = [math.sqrt(sum(int(a)**2 for a in joint)) for joint in JOINT.findall(match[4])]
            if distances:
                worst = max(distances)
                if worst > count.get("max_joint_cm", -1):
                    count["max_joint_cm"] = round(worst, 1)
                    count["at_second"] = float(match[2])
                if worst > 30:
                    count["samples_over_30cm"] += 1
            else:
                count["without_joints"] += 1
    elif prefix == "voice":
        voice = re.fullmatch(r"[a-z_]+ heard after " + NUMBER + " s, made in " + NUMBER + " s", body)
        if voice:
            count = stats["voice"]
            count["heard"] += 1
            if body.startswith("assigned "):
                count["assigned_heard"] += 1
            peak(count, "max_wait_s", float(voice[1]))
            peak(count, "max_generation_s", float(voice[2]))
            after_ready = max(0, round(float(voice[1]) - float(voice[2]), 1))
            peak(count, "max_ready_wait_s", after_ready)
            if after_ready >= 2:
                count["ready_wait_at_least_2s"] += 1
            if float(voice[2]) >= 2:
                count["generation_at_least_2s"] += 1
            if float(voice[1]) >= 2:
                count["wait_at_least_2s"] += 1
        elif body == "local reply yielded to game speech":
            stats["voice"]["local_yielded"] += 1
        elif body == "assigned generation failed":
            stats["voice"]["assigned_failed"] += 1
        elif body.startswith("ambient reply "):
            result = body.removeprefix("ambient reply ")
            count = stats["voice"]
            # Old logs have no cue. Reject every suffix outside our fixed list.
            before, _, word = result.rpartition(" ")
            cue = word if word in REPLIES else None
            if cue:
                result = before
            confirmed = re.fullmatch("confirmed after " + NUMBER + " s", result)
            metric = None
            if confirmed:
                metric = "confirmed"
                peak(count, "game_worst_confirm_s", float(confirmed[1]))
            elif result == "confirmed between ticks":
                metric = "confirmed"
                count["game_between_ticks"] += 1
            elif result in ("requested", "busy", "refused", "stayed silent", "local fallback", "expired",
                            "retry", "interacting", "disabled"):
                metric = result.replace(" ", "_")
            if metric:
                count["game_" + metric] += 1
                if cue:
                    count.setdefault("by_reply", {}).setdefault(cue, collections.Counter())[metric] += 1
        elif body in ("skipped radio superseded", "skipped radio expired", "skipped radio synthesis delay"):
            stats["voice"][body.replace(" ", "_")] += 1
    elif prefix == "chase":
        end = re.fullmatch(r"end ([a-z_]+) after " + NUMBER + "s at " + NUMBER + " m/s wheel (true|false)", body)
        if end:
            count = stats["chases"]
            count["ended"] += 1
            peak(count, "longest_s", float(end[2]))
            if end[1] == "surrendered" and end[4] == "true" and float(end[2]) < 180 and float(end[3]) > 1:
                count["early_moving_surrenders"] += 1
        transition = TRANSITION.fullmatch(body)
        if transition and transition[1] in CHANGES and transition[2] in CHANGES:
            count = stats["chases"]
            count[transition[1] + "_to_" + transition[2]] += 1
            peak(count, "last_transition_s", float(transition[3]))
            if transition[1] == "pending" and transition[2] == "contact":
                count["responses_without_flight"] += 1
            if transition[1] in ("pending", "contact") and transition[2] in ("foot_running", "vehicle_fleeing"):
                count["flight_starts"] += 1
            if transition[2].startswith("foot_") and transition[8] == "true":
                count["foot_while_driving"] += 1
    elif prefix == "calls":
        dispatch(stats["incidents"], body)
    elif prefix == "armed":
        case = re.fullmatch(r"([a-z_]+) closed at ([a-z_]+) " + NUMBER + " s", body)
        if case and case[1] in PRIORITY and case[2] in CLEANUP:
            # This is teardown on every exit. Only dispatch logs a resolution.
            stats["incidents"][case[1] + "_closed"] += 1
            row = call_row(stats["incidents"], case[1])
            row["cleanup_" + case[2]] += 1
            peak(row, "max_cleanup_s", float(case[3]))
        elif (down := re.fullmatch(r"([a-z_]+) down confirmed", body)) and down[1] in PRIORITY:
            call_row(stats["incidents"], down[1])["down_confirmed"] += 1
        elif problem := re.fullmatch(r"([a-z_]+) equipment ([a-z_]+) after " + NUMBER + " s", body):
            if problem[1] in PRIORITY and problem[2] in EQUIPMENT:
                row = call_row(stats["incidents"], problem[1])
                row["equipment_" + problem[2]] += 1
                peak(row, "max_equipment_wait_s", float(problem[3]))
        elif inquiry := re.fullmatch(r"([a-z_]+) property inquiry", body):
            if inquiry[1] in PROPERTY:
                call_row(stats["incidents"], inquiry[1])["property_inquiry"] += 1
        elif body.startswith("bank perimeter, officer ignore="):
            stats["incidents"]["bank_perimeters"] += 1
            if body.endswith("reports=false"):
                stats["incidents"]["officer_report_request_refused"] += 1
        elif body == "bank suspect report suppression requested":
            stats["incidents"]["suspect_report_requests"] += 1
        elif body.startswith("bank guard targeting officer,"):
            stats["incidents"]["guard_redirect_samples"] += 1
        elif body == "bank guard no longer targets officer":
            stats["incidents"]["guard_clears_observed"] += 1
        elif match := re.fullmatch(r"bank witnesses (first_shot|ending) (true|false|unread)", body):
            stats["incidents"]["witness_probe_" + match[1] + "_" + match[2]] += 1
        elif body == "seen firing":
            stats["incidents"]["observed_shots"] += 1
        elif body.startswith("could not verify removal"):
            stats["incidents"]["unconfirmed_disarm"] += 1
    elif prefix == "backup":
        pursuit = re.fullmatch(r"pursuit slot [1-6] (catch-up|chase requested|rejoined|blocked|route refused|chase refused|no road|no heading)"
                               r" after " + NUMBER + "s gap " + NUMBER + "m unit " + NUMBER + "m/s target " + NUMBER + "m/s", body)
        if body.startswith("unit "):
            police_report(stats["backup"], waiting, body)
        elif pursuit:
            count = stats["backup"]
            count["pursuit_" + pursuit[1].replace(" ", "_").replace("-", "_")] += 1
            peak(count, "max_pursuit_gap_m", float(pursuit[3]))
            if pursuit[1] == "rejoined":
                peak(count, "latest_rejoin_s", float(pursuit[2]))
        elif "was loaded and asked for, but not found" in body:
            stats["backup"]["missing_entities"] += 1
        elif body.startswith("move not confirmed at "):
            stats["backup"]["move_unconfirmed"] += 1
        elif body.startswith("starts at "):
            stats["backup"]["starts"] += 1


def summary(source, section="all", mark=None):
    if section not in ("all", *METRICS):
        raise ValueError
    if mark is not None and (type(mark) is not int or not 1 <= mark <= 9999):
        raise ValueError
    data, partial = source.read()
    stats = {name: collections.Counter() for name in METRICS}
    waiting = {}  # per summary window only. Never expose unit tokens.
    seen = skipped = matches = 0
    start, end = 0, len(data)
    if mark is not None:
        # A MARK is pressed just after a problem. Include some lines before
        # the button press as well as what followed. Prefer the latest session.
        pattern = re.compile(rb"\btest: MARK " + str(mark).encode("ascii") + rb"\b")
        for event in pattern.finditer(data):
            start, end = max(0, event.start() - 65536), event.end() + 16384
            matches += 1
        if not matches:
            raise ValueError
        if start:
            start = data.find(b"\n", start, event.start()) + 1 or event.start()
    for raw in io.BytesIO(data[start:end]):
        if len(raw) > MAX_LINE:
            skipped += 1
            continue
        line = raw.decode("utf-8", "replace").rstrip("\r\n")
        entry = PREFIX.search(line)
        if not entry:
            continue
        if entry[1] == "test" and entry[2].startswith("MARK "):
            seen += 1
        if entry[1] == "calls" and entry[2].startswith("list of recent calls:"):
            waiting.clear()  # a new session can restart the police token sequence
        count_line(stats, entry[1], entry[2], waiting)
    return {"tail_limited": partial, "mark_window": mark is not None, "marks_seen": seen,
            "skipped_long_lines": skipped, "metrics": stats if section == "all" else {section: stats[section]}}


def description(key):
    return {"name": key, "description": TOOLS[key][1],
            "inputSchema": {"type": "object", "additionalProperties": False,
                            "properties": {"mark": {"type": "integer", "minimum": 1, "maximum": 9999,
                                                   "description": "Optional Test page mark in the latest log tail."}}},
            "annotations": {"readOnlyHint": True, "destructiveHint": False,
                            "idempotentHint": True, "openWorldHint": False}}


def error(code, reason, request_id=None):
    return {"jsonrpc": "2.0", "id": request_id, "error": {"code": code, "message": reason}}


class Server:
    def __init__(self, source):
        self.source, self.initialized, self.ready = source, False, False

    def handle(self, data):
        if not isinstance(data, dict) or data.get("jsonrpc") != "2.0" or type(data.get("method")) is not str:
            return error(-32600, "Invalid Request")
        method = data["method"]
        if "id" not in data:
            if method == "notifications/initialized" and self.initialized:
                self.ready = True
            return None
        request_id = data["id"]
        if type(request_id) not in (str, int):
            return error(-32600, "Invalid Request")
        params = data.get("params", {})
        if type(params) is not dict:
            return error(-32602, "Invalid params", request_id)
        if method == "ping":
            result = {}
        elif method == "initialize":
            offered = params.get("protocolVersion")
            if type(offered) is not str:
                return error(-32602, "Missing protocol version", request_id)
            result = {"protocolVersion": offered if offered in PROTOCOLS else PROTOCOLS[0],
                      "capabilities": {"tools": {"listChanged": False}},
                      "serverInfo": {"name": "lfr-doctor", "version": "1.4.0"}}
            self.initialized, self.ready = True, False
        elif not self.ready:
            return error(-32002, "Initialize first", request_id)
        elif method == "tools/list":
            result = {"tools": [description(key) for key in TOOLS]}
        elif method == "tools/call":
            key, args = params.get("name"), params.get("arguments", {})
            if type(key) is not str or key not in TOOLS or type(args) is not dict or set(args) - {"mark"}:
                return error(-32602, "Unknown tool or arguments", request_id)
            if "mark" in args and (type(args["mark"]) is not int or not 1 <= args["mark"] <= 9999):
                return error(-32602, "Invalid mark", request_id)
            try:
                value = summary(self.source, TOOLS[key][0], args.get("mark"))
                result = {"content": [{"type": "text", "text": json.dumps(value, sort_keys=True)}], "isError": False}
            except (OSError, ValueError):
                result = {"content": [{"type": "text", "text": "Log unavailable, replaced or mark not found."}],
                          "isError": True}
        else:
            return error(-32601, "Method not found", request_id)
        return {"jsonrpc": "2.0", "id": request_id, "result": result}


def serve(source, stream, output):
    server = Server(source)
    while True:
        raw = stream.readline(MAX_RPC + 1)
        if not raw:
            return
        if len(raw) > MAX_RPC:
            while raw and not raw.endswith(b"\n"):
                raw = stream.readline(MAX_RPC + 1)
            reply = error(-32600, "Request too large")
        else:
            try:
                message = json.loads(raw.decode("utf-8"))
                reply = None if isinstance(message, dict) and "method" not in message and (
                    "result" in message or "error" in message) else server.handle(message)
            except (ValueError, RecursionError):
                reply = error(-32700, "Parse error")
        if reply is not None:
            print(json.dumps(reply, ensure_ascii=True, separators=(",", ":")), file=output, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--log", required=True, help="One private, local UTF-8 log.")
    parser.add_argument("--stdio", action="store_true", help="Run as a local MCP server.")
    parser.add_argument("--section", choices=("all", *METRICS), default="all")
    parser.add_argument("--mark", type=int, help="Limit the summary to the last occurrence of one Test mark.")
    args = parser.parse_args()
    if args.stdio and (args.mark is not None or args.section != "all"):
        parser.error("Select marks and sections with MCP tool arguments.")
    try:
        source = Source(args.log)
        if args.stdio:
            serve(source, sys.stdin.buffer, sys.stdout)
        else:
            print(json.dumps(summary(source, args.section, args.mark), sort_keys=True, indent=2))
    except (OSError, ValueError, RuntimeError):
        parser.error("No readable local log or matching mark.")


if __name__ == "__main__":
    main()
