# Private patrol diagnostics

LFR Doctor reads one local UTF-8 log you choose. It never connects to VISE or the game. There is no network listener, file browser, upload, game control or write tool. Keep the log and any per-machine editor configuration outside the repository.

## A quick check

Use Python 3.9 or later. No packages are required.

The **LeonidaFirstResponder** test download includes a copy of LFR Doctor 1.4.0 beside the installer. The game updater leaves it there. For an existing local MCP setup, point the script argument at the new copy or replace just the old helper in its dedicated location. Keep the Python executable, log argument and `--stdio` unchanged. Restart that local MCP server. A successful `lfr_patrol` call tests access to the selected log. A successful protocol handshake alone only tests startup.

For a one-time check from the extracted test folder, run this in PowerShell. Use the file containing the LFR events. The launcher log may contain no patrol data.

```powershell
py -3 -I -B .\lfr-doctor.py --log "$env:LOCALAPPDATA\larp-more-better\bin\vise.log" --section services
```

From a source checkout use the following commands.

```sh
python -I tools/lfr-doctor.py --log "<private log>"
python -I tools/lfr-doctor.py --log "<private log>" --section services --mark 2
python -I tools/lfr-doctor.py --log "<private log>" --section stops
```

A mark means the number shown by **Test → Mark this moment in the log**. It looks at the latest matching mark in the last 16 MiB, with up to 64 KiB before and 16 KiB after it. Multiple events can overlap. The unfiltered report includes the whole tail. An absent mark returns an error. A log rotated to a different file requires restarting the helper.

## Local MCP

In the local settings of an MCP client, launch this process over standard input and output. Substitute paths locally. Keep these values private. The server supports the [MCP stdio transport](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports), [initialization](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle) and [tools](https://modelcontextprotocol.io/specification/2025-11-25/server/tools).

```json
{
  "mcpServers": {
    "lfr-doctor": {
      "command": "python",
      "args": ["-I", "-B", "<absolute path to tools/lfr-doctor.py>", "--log", "<absolute path to the private log>", "--stdio"]
    }
  }
}
```

The client can request a fresh summary of this one file with an optional integer `mark` from 1 to 9999. It cannot choose another file. Only fixed keys, counts and measurements leave the process. A connected client may share these aggregates with its own provider. Use the one-shot command to keep the report local.

| Tool | How to read it |
| --- | --- |
| `lfr_patrol` | All sections, tail and mark coverage. An empty section means no matching samples. |
| `lfr_stops` | Attempts, verified stops, curb source, requests to open a gap in traffic, elapsed time, retries, task refusals and sampled reasons for rejecting a space. |
| `lfr_response` | Requests and refusals by service. First camera sighting requires a camera volume test and a clear sightline. Arrival is a separate positive report. The worst time includes waits and retries. Drift is the increase from closest approach in logged stall samples. Road searches include sampled rejections, leads, widths, layouts and outcomes. |
| `lfr_incidents` | Offers, attendance, cancellations and dispositions by call type, plus scene setup, blocked movement, equipment, cleanup and bank observations. |
| `lfr_chases` | Driver responses, flight starts, mode changes, reported duration and moving wheel surrenders under three minutes. Check apparent foot transitions while driving against actual play. |
| `lfr_clips` | Maximum 3D joint error, the sampled clip second, maximum absolute rotation and counts above 30 cm. Crew, field, arrest and search counters distinguish observed playback, interrupted actions, equipment failure, misses and fallback scenes. Older samples may lack an angle. |
| `lfr_voice` | Game reply requests, confirmed speech contexts, silent or refused requests, stale contacts and local fallbacks. First local audio generation time, additional delay until playback, the two-second counts for each, and superseded service updates. The additional delay can include an earlier speaker or the gap between sentences. |
| `lfr_backup` | Patrol requests, first arrivals, shared starts, failures, pursuit gaps, catch-up orders and returns to following distance. Rejoining measures elapsed pursuit time for that unit. |

## Reading a response

For EMS, coroner, fire and tow, `spawned` counts a created crew. The `moving` report records confirmed progress toward the same stopping place after an accepted order. `moving_worst_s` measures the longest wait for that progress. A crew already close enough to stop can arrive without an intermediate report. Only `arrived` records arrival.

The request count includes a request which was refused before any vehicle existed. `refused_*` groups known reasons even on older logs. The new `scan_*` counters describe why a tow candidate was skipped. A `recheck_*` reading records a brief wait for the original vehicle. Only `recheck_accepted` means dispatch accepted that request afterwards. Check arrival and departure separately. For example, `scan_seats_unreadable` means the operator could not verify every seat. The helper discards unknown reason text. Waiting for a crew, a rejected drive order, an approach stall, a crew read failure and an unfinished transfer have separate counters. One request can contribute to several of them.

A transfer pair, hand contact, verified rear handoff and movement with the load are different events. `deck_confirmed` requires the towed vehicle to be attached at the measured final offset. A verified departure also needs both loads and vehicles to move. The helicopter shares a 45-second approach deadline across attempts. A late sighting or a blocked approach cannot prove the underlying reason.

A missing stopping place appears as `bay_missing`. Newer runs distinguish road or target availability, occupancy and working reach. `bay_recovered` counts a successful search after a wait. `drive_resumed` means the original response made progress while a fallback was under consideration. None confirms arrival. For a tow, distinguish a blocked walk around the vehicles from a refused walking order, a stalled operator or a later winch failure using the `lever_walk_*` counters.

During the missing sedan, store alarm and boat ramp calls, `lfr_incidents` reports pauses, treatment of the subject or witness, resumes and timeouts separately. If both people are hurt, the same pause counts once. An interview resuming does not mean the call was resolved.

## Checking an NPC reply

Choose **Settings → NPC voice → Game only**, with spoken lines enabled and nonzero volume. Greet a pedestrian, offer directions, then end the conversation. Compare `game_requested` with `game_confirmed` using `lfr_voice`. A confirmation means the game reported the expected context. It cannot establish what you actually heard. `game_between_ticks` counts short replies within the confirmed total.

Use `by_reply` to see which reactions the game confirmed. `game_retry` means a simpler equivalent was requested after a refusal. `game_busy`, `game_interacting`, `game_disabled` and `game_expired` describe reasons a request could be skipped. A silent request can start late. These counters can overlap. Older logs have no breakdown by reaction.

`game_local_fallback` counts attempts to fill a missing reaction with local speech. `local_yielded` counts local civilian lines stopped or skipped for spontaneous game speech. `heard` and generation timings cover only local playback, including officer and radio lines. `assigned_heard` is the subset using an individually assigned voice. `assigned_failed` counts failed requests to the helper for that voice. The report contains no dialogue, audio, slot names or actor handles.

## Comparing ground service routes

**LFR menu > Settings > Compare service routes (test)** is experimental and off by default. On duty outside a chase, turn it on before requesting a tow, EMS, fire, coroner or prisoner transport. Stay at the scene. Turn it off again to stop sampling. One response is observed at a time. The observer never chooses a start, changes dispatch, issues a driving task or sets GPS.

Look for `services: route probe` in the local VISE log. These lines contain no positions, routes or handles. For a completed approach, `t` measures seconds from vehicle handoff, `sampled` adds the distances between vehicle readings about a quarter second apart, and `gap` is the distance remaining to the reserved stopping place. Both distances are in metres. Turns between samples can make the travelled distance look shorter. A recovery, changed target or missing vehicle ends the sample early.

`chosen` is the actual start. `other` is a nearby unseen candidate on a similar level from the same road search. Only the chosen start is driven. Each `direct` is straight-line distance to the same stopping place. `raw` is the game's simulated route result or a reason it was unavailable. Its units are unconfirmed. Compare it with completed approaches before drawing conclusions about time or distance. A partial sample cannot establish which start was faster.

Doctor 1.4.0 reports aggregates under `lfr_response` and `lfr_patrol`. These counters stay separate from dispatch reports.

| Counter | What it measures |
| --- | --- |
| `probe_samples`, `probe_arrivals` | Observations that ended, and those that ended on arrival. |
| `probe_pairs`, `probe_one_value`, `probe_no_values` | How often two, one or neither start returned a positive value. A pair may be recorded before a recovery. |
| `probe_no_alternative`, `probe_unavailable`, `probe_timeouts` | No second candidate, unsupported or disabled planner, or a route that took too long. |
| `probe_chosen_lower_raw`, `probe_other_lower_raw`, `probe_equal_raw` | Which reading was smaller, or whether they matched. |
| `probe_other_lower_despite_farther` | The alternative returned a smaller value despite a longer straight-line distance. |
| `probe_max_excess_m` | Largest extra distance on completed approaches. Add the final gap to the sampled distance and subtract the chosen straight-line distance, with a minimum of zero. |

The [VISE 1.2.2 notes for build 1.0.2.1](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-shards/streaming-physics-ai-1.0.2.1.md#L546-L548) describe the argument layouts and mark the create, exists and delete names as guesses. The observer checks all five mappings before opening a temporary route. It waits up to two seconds per candidate without holding up the crew, releasing each route before requesting another. Without a matching profile or a comparison start it only measures the vehicle. A lost route or failed cleanup disables further planning until reload.

## Reading a patrol summary

You can inspect a saved log with Doctor 1.4.0 without updating the game or playing another patrol. Use `lfr_patrol` or run this once from the folder containing the helper.

```powershell
py -3 -I -B .\lfr-doctor.py --log "$env:LOCALAPPDATA\larp-more-better\bin\vise.log"
```

- **Calls.** Look under `incidents.by_call`. The counters group stock call types. Unrecognized names become `other`. `expired` means an unanswered offer. `cancelled` includes withdrawn offers, manual cancellations and automatic endings. `reason_*` gives the dispatch reason. New logs also include a `from_*` stage and a `detail_*` when the host knows more. For example, `reason_player_cancelled` alone can mean a confirmed decline, leaving the scene or disabling calls. `reason_entity_lost` can include a medical ending. Only explicit details distinguish them. Multiple instances of a call type share one row.
- **Scene setup.** Look under `incidents` for `person_setup_*`, `animal_setup_*`, `crash_setup_*` and `object_setup_*`. These count placement problems, including those in older logs. The original messages have no call ID, so they are kept separate. A `*_queue_recovered` means a busy request was later accepted. `object_local_recovery` counts a new object found through a nearby list. Neither proves the incident finished.
- **Retries.** In `by_call`, `vehicle_approach` means LFR moved the marker to a car waiting for the officer to get closer. `action_blocked` counts attempts that could not move someone or clear an object. `equipment_give_refused` means the game declined the request. `equipment_not_delivered` means it took the request but the item never appeared within the wait. `property_inquiry` means the weapon report was unconfirmed and the clerk or customer can still be interviewed. Check the dispatch outcome for what happened next.
- **Armed incidents.** The legacy `*_closed` and `cleanup_*` counts record the end of scene handling, including cancellation. `max_cleanup_s` is the oldest scene age at cleanup. Only dispatch can report `resolved`. A matching stock armed outcome then supplies `booked` or `cleared_without_booking`. A booking does not establish guilt.
- **Backup.** `starts` counts vehicle creation across police and services. Use `police_requested`, `police_en_route` and `first_arrivals` for patrol units. `police_on_scene` includes repeat reports. First arrivals match a request in the same log window and count each slot assignment once. `max_dispatch_s` and `max_first_arrival_s` measure seconds from a request, including queue time, when the game logged them. A pursuit unit can join a chase without standing beside you.
- **Driver responses.** `pending_to_contact` and `responses_without_flight` describe the same return to cooperation. `flight_starts` counts observed transitions into fleeing from a pending response or contact. A driver bailing out and getting back in the car continues the same pursuit. A partial window may omit its start.

## Checking a motion problem

Use `--section clips` after a patrol. A crew role can have several phases. The last phase start is measured from the start of that role. A missing clip, an interrupted clip and a missing prop are different problems. The worst closest distance is the largest of the minimum measured hand gaps per interaction. A requested transfer can still fail. The separate in-hand count comes from the vehicle exhibit's attachment check.

For an ambulance, coroner or tow truck, the services section counts accepted and refused departure orders separately from movement. `load_moving` requires two readings showing the original load moving with the vehicle. `load_stalled` and `load_unverified` distinguish a timeout from lost readback. A passenger exit needs a vacant seat and a person outside the vehicle.

Use `--section incidents` for the bank. The first observed shot and cleanup each sample whether the game reports active witnesses for the officer. These counters cannot identify a caller or confirm that a scripted alarm stayed silent. Guard redirects count sampled task requests. The separate clear observation checks the target on a later tick. Only the officer, the spawned suspect and verified security are considered by the perimeter logic.

## Limits

A rejection sample reflects a rate-limited log entry. Several checks can happen between entries. A sighting can be a vehicle only partly on screen. Markers and log entries do not establish that a player saw an animation, heard the right line or received help. Logs from older builds have fewer fields. Incomplete lines, lines over 8192 bytes and unknown events can be ignored. Counts describe the selected window. They do not reconstruct removed requests or groups of events across log rotation. Never put raw logs, save files, screenshots, local configuration or private voice references on GitHub.

Run `python -I -B tests/doctor.py` to exercise the command line, protocol and privacy filters on synthetic data.
