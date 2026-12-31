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
SERVICES = frozenset("tow ems coroner fire helicopter roadblock spike_strip police supervisor transport".split())
REPORTS = frozenset("spawned arrived ready gone treated hospital work_finished blocked crew_lost target_gone".split())
CLIPS = frozenset("own_breath_you own_breath_them own_eye_you own_eye_them own_eye_drunk_them own_frisk_you "
                  "own_front_you own_front_right_you own_patdown_you own_patdown_them own_trunk_you".split())
PHASES = frozenset("accepted offered declined expired resolved cancelled on_scene en_route".split())
PRIORITY = frozenset("store_robbery bank_robbery atm_robbery knife_threat hostage shots_fired drive_by".split())
CHANGES = frozenset("contact pending cooperating resisting vehicle_fleeing vehicle_slowing vehicle_exiting "
                    "foot_running foot_hiding foot_tired surrendered caught escaped ended".split())
# No dynamic names, coordinates, plate numbers, statements or log excerpts in results.
PREFIX = re.compile(r"\b(services|chase|armed|backup|calls|stop|voice|test): (.*)")
NUMBER = r"([0-9]{1,6}(?:\.[0-9]{1,3})?)"
JOINT = re.compile(r"(?:right hand|left hand|head|hips) (-?\d{1,5}) (-?\d{1,5}) (-?\d{1,5})\b")
CLIP = re.compile(r"clip (own_[a-z_]{1,30}), second " + NUMBER
                  + r", (?:turned (-?\d{1,3}), )?cm off to the right, ahead, up: (.*)")
TRANSITION = re.compile(r"([a-z_]+) -> ([a-z_]+), " + NUMBER + r" s in, they do " + NUMBER
                        + r" m/s, " + NUMBER + r" m away, seen (true|false), damage " + NUMBER
                        + r", at the wheel (true|false)")
METRICS = ("services", "incidents", "clips", "voice", "chases", "backup")
TOOLS = {
    "lfr_patrol": ("all", "Summarize a local patrol log without text, identifiers, paths or positions."),
    "lfr_response": ("services", "Count requests, refusals, camera sightings, arrival acknowledgments and route failures."),
    "lfr_incidents": ("incidents", "Summarize call transitions and priority incident outcomes."),
    "lfr_clips": ("clips", "Report peak joint offsets in centimeters and turning angles for LFR authored clips."),
    "lfr_chases": ("chases", "Count pursuit transitions, wheel mismatches and early moving surrenders."),
    "lfr_voice": ("voice", "Summarize local speech latency without dialogue."),
    "lfr_backup": ("backup", "Count backup creation failures and unconfirmed moves."),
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


def service(rows, body):
    def row(service_id):
        return rows.setdefault(service_id, collections.Counter())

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
    event = re.fullmatch(r"reports (\w+): (\w+)(?: after " + NUMBER + "s)?", detail)
    view = re.fullmatch(r"in view after " + NUMBER + "s", detail)
    recovery = re.fullmatch(r"move readback " + NUMBER + "m off at " + NUMBER + "s", detail)
    away = re.match("comes no closer than " + NUMBER + " m, now " + NUMBER + " m at ", detail)
    if event and event[1] in REPORTS:
        if event[2] != "ok":
            count["rejected_reports"] += 1
        else:
            count[event[1]] += 1
            if event[3] and event[1] in ("arrived", "ready", "spawned"):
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
    elif detail.startswith("requested move "):
        count["move_requests"] += 1
    elif detail.startswith(("cannot be put closer:", "placement not confirmed", "could not stop safely")):
        count["placement_failures"] += 1
    elif detail.startswith("crew lost:"):
        count["crew_losses"] += 1
    elif detail in {"queued_capacity", "work_failed", "arrival_timeout", "completed", "failed", "cancelled"}:
        count[detail] += 1


def count_line(stats, prefix, body):
    if prefix == "services":
        service(stats["services"], body)
    elif prefix == "stop":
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
            peak(count, "max_wait_s", float(voice[1]))
            peak(count, "max_generation_s", float(voice[2]))
            if float(voice[1]) >= 2:
                count["wait_at_least_2s"] += 1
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
            if transition[2].startswith("foot_") and transition[8] == "true":
                count["foot_while_driving"] += 1
    elif prefix == "calls":
        call = re.match(r"lfr\.callout\.[a-z0-9_]+ ([a-z_]+)(?:,|$)", body)
        if call and call[1] in PHASES:
            stats["incidents"][call[1]] += 1
        elif body.startswith("field lost or incomplete "):
            stats["incidents"]["missing_field_target"] += 1
    elif prefix == "armed":
        case = re.match(r"([a-z_]+) closed at ([a-z_]+) ", body)
        if case and case[1] in PRIORITY:
            stats["incidents"][case[1] + "_closed"] += 1
        elif body == "seen firing":
            stats["incidents"]["observed_shots"] += 1
        elif body.startswith("could not verify removal"):
            stats["incidents"]["unconfirmed_disarm"] += 1
    elif prefix == "backup":
        if "was loaded and asked for, but not found" in body:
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
        count_line(stats, entry[1], entry[2])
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
                      "serverInfo": {"name": "lfr-doctor", "version": "1.0.0"}}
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
