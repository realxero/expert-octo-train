# Local speech and NPC replies

**Experimental on the draft branch.** The existing helper makes speech locally on the CPU. The new voice and face paths have not been played in the game. No additional voice package is required for ordinary LFR voices.

## Hear the person you are talking to

In **LFR menu → Settings**, turn on **Spoken lines**, set **Voice volume** above zero and choose **NPC voice → Game only**. During a street contact, try offering directions to the station and then saying goodbye. The person can greet you, thank you and say goodbye in their own in-game voice. Some drivers also greet you at the window or thank you for a warning.

| NPC voice | What you hear |
| --- | --- |
| **Game only** | Only the actual NPC can speak. Their authored answers stay in captions. If the game cannot play an appropriate reply, the caption stands alone. |
| **Game + local** | The game handles short courtesies. The local helper reads longer answers and can fill in if the game declines a reply or stays silent. |
| **Local speech** | The local helper reads NPC dialogue. This remains the default on a fresh setup. |

The setting affects drivers, pedestrians and people at calls. The officer, dispatch and radio crews keep using local voices. Game audio settings control the loudness of the NPC's own voice. Setting LFR voice volume to zero prevents new requests and keeps captions. LFR leaves an in-progress game conversation alone.

Existing saves keep their settings. In the backup F4 menu, **Game voices only for NPCs** overrides **NPC greetings in their own voice**. Turn off the override to return to the previous setting. Selecting a different **NPC voice** in the LFR menu also changes the corresponding F4 switches.

## What the game can say

On VISE 1.2.2 and game build 1.0.2.1, the [VISE speech notes](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-deep/ambient-speech-1.0.2.1.md) describe requests by speech context. The game picks a variation for the current person. Exact wording and delivery can differ from the caption. LFR asks for greetings, friendly greetings, thanks and goodbyes only. In **Game only**, a driver can voice the greeting in a longer reply while the full text stays up to read. No ambient reply supplies a name, testimony, evidence or consent. The native has no free-text input. LFR never captures game audio or changes a person's in-game voice.

A request can succeed and still produce no sound. LFR checks the active speech context and whether the last context changed since the request. It checks again before playing a delayed local fallback. Look for `voice: ambient reply confirmed` in a private local log, then verify the sound and face movement in play. A context read alone cannot verify what you heard.

## How local speech works

The helper makes synthetic dialogue on this PC. LFR remembers up to 40 recent civilian voices during a session, including returning drivers it recognizes by their record. It checks the live person's model and voice group. An unidentified new civilian keeps their captions until a voice can be matched. This does not clone their game voice.

For generated speech, the helper detects speech intervals in the finished audio, including cache hits. During playback the game gets talking-face clips matched to those intervals. The shortest clip lasts about 1.33 seconds and may overrun a short word. This is approximate timing, without phoneme-level lip shapes. Older helpers can still send just a duration.

## Optional, permission-based civilian voice slots

The additional model is [Kyutai Pocket TTS](https://huggingface.co/kyutai/pocket-tts), distributed separately. Read its terms before using it. Only supply your own performance or a recording expressly licensed by that speaker for this use. No game dialogue, impersonations, voice packs or recordings taken from other mods. Speech produced by this path is synthetic.

1. Keep the normal LFR voice setup. The existing helper and sherpa-onnx 2.0.4 are required for playback and fallback. The optional model is excluded from the installer and offline zip.
2. The seven files from the [sherpa-onnx English Pocket TTS int8 conversion](https://k2-fsa.github.io/sherpa/onnx/tts/pocket.html) belong directly under `plugins/lfr_voice/model/pocket/`. They are `lm_flow.int8.onnx`, `lm_main.int8.onnx`, `encoder.onnx`, `decoder.int8.onnx`, `text_conditioner.onnx`, `vocab.json` and `token_scores.json`. Use only trusted model files. This adds memory and CPU cost.
3. A civilian reference belongs under `plugins/lfr_voice/model/reference/`. Choose a matching slot. The women's slots are `s0`, `s1`, `s3`, `s4`. The men's are `s5`, `s6`, `s7`, `s9`. Officer and dispatch slots are excluded. For example, `s5.wav` needs a clean 3–10 second, single-speaker mono WAVE recording at 24 kHz and 16-bit PCM.
4. Only with permission, put the following acknowledgement on one line in the matching file, for example `s5.consent.txt`, saved as plain UTF-8 without a BOM.

```text
I have explicit permission to synthesize this voice in LFR.
```

The helper reads the slots when starting. Missing files, unsupported references and a generation failure that returns no audio fall back to the regular voice. Keep both the reference folder and `scripts/lfr/voices/made/` private. The latter contains generated audio cached on disk. Different samples have separate cache keys. Disabling a slot stops reuse but does not delete generated files. To withdraw a voice, stop the game, remove its local reference and acknowledgement and clear the generated voice cache. Revert the entire voice change by restoring the previous matching helper, plugin and scripts from backup. Never include local model, sample, cache or consent files in a pull request.
