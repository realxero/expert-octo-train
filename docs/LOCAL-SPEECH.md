# Local speech and NPC replies

**Experimental on the draft branch.** The existing helper makes speech locally on the CPU. The new voice and face paths have not been played in the game. No additional voice package is required for ordinary LFR voices.

## Let the NPC speak a short reply

Turn on **Spoken lines** and **NPC greetings in their own voice**. The game chooses a variation of a greeting, thanks or goodbye for that specific person. It may differ from the caption. Game audio settings control its loudness. LFR at zero volume sends no new requests. An already speaking NPC is left alone. No voice is reassigned, captured or cloned.

This targets VISE 1.2.2 and build 1.0.2.1. The [VISE speech notes](https://github.com/letilav0/VISE/blob/v1.2.2/docs/re-deep/ambient-speech-1.0.2.1.md) document a small set of ambient contexts. A successful request can be silent. LFR checks the current context before and after the request. Refused requests and silence use the normal helper when available. Check for `voice: ambient reply confirmed` in a private local log and verify sound and face movement in play.

Names, statements, evidence, consent and case facts stay in the authored dialogue. They cannot be sent to this native as free text. For generated speech, the helper detects speech intervals in the finished audio, including cache hits. During playback the game gets talking-face clips matched to those intervals. The shortest clip lasts about 1.33 seconds and may overrun a short word. This is approximate timing, without phoneme-level lip shapes. Older helpers can still send just a duration.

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
