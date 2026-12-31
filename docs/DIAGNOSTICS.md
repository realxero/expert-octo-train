# Private patrol diagnostics

LFR Doctor reads one local UTF-8 log you choose. It never connects to VISE or the game. There is no network listener, file browser, upload, game control or write tool. Keep the log and any per-machine editor configuration outside the repository.

## A quick check

Use Python 3.9 or later. No packages are required.

The **LeonidaFirstResponder** test download includes a copy of LFR Doctor 1.1 beside the installer. The game updater leaves it there. For an existing local MCP setup, point the script argument at the new copy or replace just the old helper in its dedicated location. Keep the Python executable, log argument and `--stdio` unchanged. Restart that local MCP server. A successful `lfr_patrol` call tests access to the selected log. A successful protocol handshake alone only tests startup.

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
| `lfr_incidents` | Offers, attendance and disposition counts, priority cases closed, missing targets and observed shots. Bank counts distinguish report suppression requests and samples of security targeting the officer. Closure can include cancellation. |
| `lfr_chases` | Mode transitions, reported duration and moving wheel surrenders under three minutes. Check apparent foot transitions while driving against actual play. |
| `lfr_clips` | Maximum 3D joint error, the sampled clip second, maximum absolute rotation and counts above 30 cm. Crew, field, arrest and search counters distinguish observed playback, interrupted actions, equipment failure, misses and fallback scenes. Older samples may lack an angle. |
| `lfr_voice` | First audio generation time, additional delay until playback, the two-second counts for each, and superseded service updates. The additional delay can include an earlier speaker or the gap between sentences. |
| `lfr_backup` | Starts, unconfirmed moves, missing entities, pursuit gaps, catch-up orders and returns to following distance. Rejoining measures elapsed pursuit time for that unit. |

## Reading a response

The request count includes a request which was refused before any vehicle existed. `refused_*` groups known reasons even on older logs. The new `scan_*` counters describe why a tow candidate was skipped. A `recheck_*` reading records a brief wait for the original vehicle. Only `recheck_accepted` means dispatch accepted that request afterwards. Check arrival and departure separately. For example, `scan_seats_unreadable` means the operator could not verify every seat. The helper discards unknown reason text. Waiting for a crew, a rejected drive order, an approach stall, a crew read failure and an unfinished transfer have separate counters. One request can contribute to several of them.

A transfer pair, hand contact, verified rear handoff and movement with the load are different events. `deck_confirmed` requires the towed vehicle to be attached at the measured final offset. A verified departure also needs both loads and vehicles to move. The helicopter shares a 45-second approach deadline across attempts. A late sighting or a blocked approach cannot prove the underlying reason.

## Checking a motion problem

Use `--section clips` after a patrol. A crew role can have several phases. The last phase start is measured from the start of that role. A missing clip, an interrupted clip and a missing prop are different problems. The worst closest distance is the largest of the minimum measured hand gaps per interaction. A requested transfer can still fail. The separate in-hand count comes from the vehicle exhibit's attachment check.

For an ambulance, coroner or tow truck, the services section counts accepted and refused departure orders separately from movement. `load_moving` requires two readings showing the original load moving with the vehicle. `load_stalled` and `load_unverified` distinguish a timeout from lost readback. A passenger exit needs a vacant seat and a person outside the vehicle.

Use `--section incidents` for the bank. The first observed shot and cleanup each sample whether the game reports active witnesses for the officer. These counters cannot identify a caller or confirm that a scripted alarm stayed silent. Guard redirects count sampled task requests. The separate clear observation checks the target on a later tick. Only the officer, the spawned suspect and verified security are considered by the perimeter logic.

## Limits

A rejection sample reflects a rate-limited log entry. Several checks can happen between entries. A sighting can be a vehicle only partly on screen. Markers and log entries do not establish that a player saw an animation, heard the right line or received help. Logs from older builds have fewer fields. Incomplete lines, lines over 8192 bytes and unknown events can be ignored. Counts describe the selected window. They do not reconstruct removed requests or groups of events across log rotation. Never put raw logs, save files, screenshots, local configuration or private voice references on GitHub.

Run `python -I -B tests/doctor.py` to exercise the command line, protocol and privacy filters on synthetic data.
