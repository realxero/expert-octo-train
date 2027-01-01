# Patrol expansion test plan

This is a candidate for offline testing. Record the commit, game and VISE versions, active plugins, input method, display scale, machine and test save. The package targets game 1.0.2.1 on Windows. A successful simulation cannot establish in-game compatibility.

## Focus for the NPC voice and motion draft

These checks are pending in single-player. Use the Test build for staged calls. Keep the log local. The [motion viewer](ENGINEERING.md) shows the authored poses before play. No recording session is needed.

1. Set **Settings → NPC voice → Game only** with **Spoken lines** on and positive volume. Listen at a driver's window, offer directions on foot and greet two different witnesses. Watch their faces and check that long answers stay readable. With an [authorized sample](LOCAL-SPEECH.md), try **Game + assigned** on one person. The next person's voice selection should start at **None**.
2. Try an eye or breath test, a pat-down and a search at a front door. Check the grip, the feet and both sides of the door as it moves. If the clip fails to start, mark the moment.
3. Ask for a tow on a street near a freeway. If possible use an empty motorcycle. Watch where the truck starts, when it calls in and whether the operator reaches the lever before the load moves. [Route comparison](DIAGNOSTICS.md) is optional.
4. Request EMS or the coroner on level ground. Check that two people face the casualty, lift together and stay beside them at the rear doors. A blocked path should leave the person supported or on the ground.
5. Stage an ATM or bank call. Check the people and equipment when you arrive. If setup fails, use **Test → Mark this moment in the log**. A separate missing sedan, store alarm or boat ramp interview should survive a brief fall. A hurt person needs treatment before it resumes.

## Choose a build

Use `LeonidaFirstResponder-Offline.zip` from the **LeonidaFirstResponder-Offline** test artifact. Compare its SHA-256 with the adjacent checksum file. The normal development artifact keeps the Test page and increased pursuit odds. Use a clean disposable install for each build so a stale recorder or plugin cannot survive an overlay.

For a source build, run the standard Windows plugin build and repository checks, then run `python -I tools/package.py` and `python -I tools/offline-package.py` from the checkout. The second step requires the complete seven-file plugin set. It checks every file against the checkout or the plugin output, disables the Test page, restores ordinary pursuit odds and verifies the new manifest. It leaves the development sources and ZIP untouched.

## Before a public beta

Use a separate offline save. Back up the matching mod data and build. Keep the officer-body lock in place. Start with a clean test profile, then repeat on a copy of a profile from before this change. The pack manager adds `lfr.packs` to the existing `lfr.assignments` and `lfr.lookouts` keys. Older builds ignore these, and may also ignore waiting court cases and ownership metadata. To roll back, restore both the original build and its matching save.

| Scenario | Expected result | Status |
| --- | --- | --- |
| Ten duty cycles, keyboard and controller, two departments | Correct car, radio number and call preference per department. No duplicate personnel or prompts. | Pending |
| Call two patrol units. Hold one, drive away, regroup, dismiss one and call another | The right officer responds. A replacement never inherits the previous order. Check loss after 38 seconds at scene. | Pending |
| Install Coast Patrol and Boardwalk in a scratch build. Toggle each off duty, then change shift and reload | Disabled calls stay out of rotation. Saved cars, unit numbers and preferences still win. The two switches are independent. | Pending |
| Leave two units on scene for three minutes, then interrupt a drive-away with a pursuit | Check the 38-second point. Compare each disappearance with the backup reason in the local log. A chase breaks the drive-away countdown. | Pending |
| Fire and injuries, ambulance first, then fire | Two distinct crew members arrive in each truck. EMS waits until safe. Extinguished fires and detours recover. | Pending |
| Tow, coroner, helicopter and road response | Evidence and occupied cars are protected. No coroner without confirmed death. No road hazards after cancellation. | Pending |
| Approach a passer-by, interrupt with a call and try again near an officer | No movement orders or new records. No stale menu or response after walking away. | Pending |
| Compare both versions of each investigative scene | CAD lists missing questions. No premature citation. Lost actors, cancellation and reload clean up. | Pending |
| Check a real plate, request a follow-up, reload before sign-off, then change shift | Only a new shift advances the lead. Name, model or plate changes must never grant an arrest. | Pending |
| Fill the board, send a sighting, then switch profiles | Active cases survive. The incident points to the right record. Progress and verdicts stay separate. | Pending |
| Hot reload, death, removal, restart during each activity | No duplicated dismissals, stale world objects, notices or unexpected save overwrites. | Pending |
| Install and remove the ZIP in a disposable copy | No Test page, test odds or dependency on optional voice models. The old build and save can be restored. | Pending |

## Extended test

In the LFR menu, turn on **Settings > 60-minute patrol test** just before setting out. It starts disabled on each load. Switching it off or unloading ends the test early. The local log receives a `patrol-test` line at the start, every ten minutes and at completion or an early stop. The test never sends data off the machine.

Each summary covers one interval. The `n` field counts VISE tick intervals, with p50, p95 and p99 rounded up to a millisecond. The `stalls` count covers missing, invalid and half-second or longer intervals. These intervals do not advance the test clock or contribute to percentiles. The backup and save counters show current and peak dispatched units and pending save keys. The `failed` value counts modules disabled in that interval. Check the ordinary error messages for individual failures. A reload begins a new session and requires a fresh test.

Run the same 60-minute route without the mod and with this build. Include congested roads, a pursuit and one multi-service scene. Use the same external performance measurement for both runs. Record actual frame-time percentiles, memory, frame rate and entity counts separately from the VISE interval summary. Compare queued saves and script errors at the start and every ten minutes. Compare the final idle counts after sign-off. Retain redacted, local diagnostics for each failure with the smallest reproduction and expected result.

The native validator warns about TASK_GO_STRAIGHT_TO_COORD in world/walking. The guard checks the task mapping and field ranges before issuing the documented 80-byte request. It cannot confirm engine behavior. Check walking, transport and scene positioning on the target build. Stop testing on crashes, unexplained entity loss or a persistent save warning. Leave the release pending until those issues have been investigated, the results above are recorded and distribution is approved.
