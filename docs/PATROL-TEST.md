# Patrol expansion test plan

This is a candidate for offline testing. Record the commit, game and VISE versions, active plugins, input method, display scale, machine and test save. The package targets game 1.0.2.1 on Windows. A successful simulation cannot establish in-game compatibility.

## Before a public beta

Use a separate offline save. Back up the matching mod data and build. Keep the officer-body lock in place. Start with a clean test profile, then repeat on a copy of a profile from before this change. The new keys are lfr.assignments and lfr.lookouts. Older builds ignore these, and may also ignore waiting court cases and ownership metadata. To roll back, restore both the original build and its matching save.

| Scenario | Expected result | Status |
| --- | --- | --- |
| Ten duty cycles, keyboard and controller, two departments | Correct car, radio number and call preference per department. No duplicate personnel or prompts. | Pending |
| Call two patrol units. Hold one, drive away, regroup, dismiss one and call another | The right officer responds. A replacement never inherits the previous order. Check loss after 38 seconds at scene. | Pending |
| Fire and injuries, ambulance first, then fire | Two distinct crew members arrive in each truck. EMS waits until safe. Extinguished fires and detours recover. | Pending |
| Tow, coroner, helicopter and road response | Evidence and occupied cars are protected. No coroner without confirmed death. No road hazards after cancellation. | Pending |
| Approach a passer-by, interrupt with a call and try again near an officer | No movement orders or new records. No stale menu or response after walking away. | Pending |
| Compare both versions of each investigative scene | CAD lists missing questions. No premature citation. Lost actors, cancellation and reload clean up. | Pending |
| Check a real plate, request a follow-up, reload before sign-off, then change shift | Only a new shift advances the lead. Name, model or plate changes must never grant an arrest. | Pending |
| Fill the board, send a sighting, then switch profiles | Active cases survive. The incident points to the right record. Progress and verdicts stay separate. | Pending |
| Hot reload, death, removal, restart during each activity | No duplicated dismissals, stale world objects, notices or unexpected save overwrites. | Pending |
| Install and remove the ZIP in a disposable copy | No recorder startup, test odds or dependency on optional voice models. The old build and save can be restored. | Pending |

## Extended test

Run the same 60-minute route without the mod and with this build. Include congested roads, a pursuit and one multi-service scene. Record frame-time p50, p95 and p99, memory, frame rate, entity counts, queued saves and script errors at the start and every ten minutes. Compare the final idle counts after sign-off. Retain redacted, local diagnostics for each failure with the smallest reproduction and expected result.

The native validator warns about TASK_GO_STRAIGHT_TO_COORD in world/walking. Check walking, transport and scene positioning on the target build. Stop testing on crashes, unexplained entity loss or a persistent save warning. Leave the release pending until those issues have been investigated, the results above are recorded and distribution is approved.
