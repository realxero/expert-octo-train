# NPC voices and local speech

## Hear the person you stopped

Open **Alt+O → Settings**, enable **Spoken lines**, set **Voice volume** above zero and select **NPC voice → Game only**. New profiles start here. Existing profiles keep their saved voice choice. Try a driver's first greeting, offer a pedestrian directions, or start an interview at a call. Watch the speaker and compare the reaction with the caption. These changes still need a single-player patrol.

| NPC voice | What happens |
| --- | --- |
| **Game only** | The live NPC can deliver supported reactions in their own game voice. Other dialogue stays in captions. No model download is needed for these reactions. |
| **Game + assigned** | The game handles short courtesies. A person you explicitly assign can also speak full LFR replies using a permitted local reference. Anyone without an assignment uses game replies and captions. |
| **Game + local** | The game handles short courtesies. The normal local cast reads the longer lines and can fill in when a courtesy is refused or silent. |
| **Local speech** | The normal local cast reads the LFR dialogue. |

Officer, crew and dispatch lines use the local helper in every mode. The game's audio controls set the volume of in-game voices. Zero LFR volume stops new speech requests and keeps captions. The backup F4 switches follow this order of priority — **Game voices only for NPCs**, **Use assigned NPC voices**, then **NPC greetings in their own voice**. Turning all three off selects local speech.

## What the NPC can actually say

The [VISE speech notes for 1.2.2 and game 1.0.2.1](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-deep/ambient-speech-1.0.2.1.md) describe a request to the live person by context. The game chooses a variation and controls their face. It may refuse or remain silent. The interface has no field for free text. LFR never records, extracts or overrides a game voice.

All 24 driver opening lines and both participants in each of the 18 ordinary interview scenes have a selected reaction. A person can greet you, sound disappointed, thank you or say goodbye. A fleeing suspect can taunt you. A freed hostage can thank you. Exact words vary. When only part of a driver's answer fits a reaction, the full caption stays readable. A greeting never counts as an interview, ID, testimony, consent or evidence.

LFR checks the live speaker, model, distance and encounter before a reply. An existing greeting, provocation or conversation can suppress a request. A simpler equivalent is tried only after an explicit refusal. A short goodbye, a returned wallet's thank-you or a final statement can start for up to five seconds after release. A longer statement can finish while the same person is close and no new encounter has started. The helper yields to the same NPC speaking in the game. [LFR Doctor](DIAGNOSTICS.md) counts the game's reported speech contexts separately from local playback. Only a player can verify what was audible and how it looked.

## Optional custom lines for one person

**Game + assigned** uses a synthetic performance on this PC. It cannot identify or clone a game's voice from a pedestrian. Supply your own performance or one expressly licensed by that speaker for synthesis in LFR. Do not use game dialogue, other mods' audio or recordings without permission. Neither the model nor a sample is included in the download.

1. Close the game. Keep the normal LFR voices installed with the matching plugin and helper. These use sherpa-onnx 2.0.4 on the CPU. The updated setup script repairs only its standard files and leaves personal sample folders in place. Read the [Pocket TTS model terms](https://huggingface.co/kyutai/pocket-tts) and the [sherpa-onnx English int8 setup](https://k2-fsa.github.io/sherpa/onnx/tts/pocket.html). The extra model costs memory and CPU time.
2. Put the seven trusted files in `plugins/lfr_voice/model/pocket/` directly. They are `lm_flow.int8.onnx`, `lm_main.int8.onnx`, `encoder.onnx`, `decoder.int8.onnx`, `text_conditioner.onnx`, `vocab.json` and `token_scores.json`.
3. Use `plugins/lfr_voice/model/reference/` for the sample. Use a clean single-speaker mono WAVE recording, 3–10 seconds at 24 kHz, 16-bit PCM. Women's slots are `p0`, `p1`, `p3` and `p4`. Men's slots are `p5`, `p6`, `p7` and `p9`. For example, pair `p5.wav` with `p5.consent.txt`. With permission, save this exact line as plain UTF-8 without a BOM.

```text
I have explicit permission to synthesize this voice in LFR.
```

4. Start a shift and select **Game + assigned**. Once the helper is ready, open the full talk menu for a driver, pedestrian or interview participant. Press **Local AI voice for this person** to cycle through compatible loaded slots, then ask a question. Cycle to **None** to clear it. The short aim menu stays unchanged. Reopen the full menu if the helper was loading.
5. Try a second person. They start unassigned. A witness keeps their choice when you reopen their interview in the same case. Assignments never enter the save and expire with that contact, shift or helper. A missing model, unusable slot or failed synthesis leaves the caption. A long assigned answer waits until every part is ready. It may take longer or time out.

Only the dialogue, request token, slot and pace go to the helper. The script checks the speaker again at playback. The helper rechecks permission and sample contents before using a cached result and after generation. Changing a file cannot retract a reply already handed to the player. To withdraw a sample, close the game, remove its reference and acknowledgement, and clear the generated cache in `scripts/lfr/voices/made/`. Keep those folders private.

## Normal local voices and mouths

The standard local cast can remember up to 40 recent civilian choices per session, including returning drivers recognized by their LFR record. A new civilian with an unknown voice group stays captioned. Older optional `s0`, `s1`, `s3`, `s4`, `s5`, `s6`, `s7` and `s9` samples with matching permission files belong to the shared local cast. Use the separate `p` slots for individual assignments. Officer and dispatch slots cannot receive references.

If an answer expires, the person leaves, or the game starts speaking, LFR cancels any outstanding work for that line. Voice helper 1.1.1 removes cancelled requests from its queue and asks an active model to stop at its [next progress callback](https://github.com/k2-fsa/sherpa-onnx/blob/v2.0.4/sherpa-onnx/c-api/c-api.h#L2726-L2757). A model may finish its current audio chunk first. Partial audio from a cancelled request is discarded. Unrelated dispatch or witness lines keep their order.

The helper measures speech intervals in generated audio, including cache hits. LFR uses them to time existing talking-face clips and leave pauses clear. The shortest clip lasts about 1.33 seconds. Mouth movement is approximate and can overrun short words. Older helpers can supply just a duration.

Switch to **Game only** to stop using local civilian voices. For a full rollback, restore the matching scripts, plugin and helper from one backup. Never share models, samples, permission files, cache files or private logs in a pull request.
