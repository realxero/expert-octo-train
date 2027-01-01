# NPC voices

Open **Alt+O → Settings**, turn on **Spoken lines**, raise **Voice volume** above zero and select **NPC voice → Game only**. You can hear the live person's own greetings and reactions. Other answers stay in captions. The game picks the words and facial movement. This needs no extra download.

For the officer, dispatch and local speech, close the game and run `plugins\lfr_voice\get-voices.cmd` once for the normal voices (about 460 MB). **Game + local** fills gaps with local synthetic voices. **Local speech** uses those for all dialogue.

**Game + assigned** can speak custom lines using your own or an expressly authorized performance on this PC. The optional Pocket TTS model and sample are separate. With compatible samples loaded, use **Local AI voice for this person** in the full conversation menu. Each new contact starts with **None**. LFR never records or extracts the NPC's voice.

## Optional voice for a single contact

1. With the game closed, set up the standard voices first. Get the [English int8 Pocket TTS model](https://k2-fsa.github.io/sherpa/onnx/tts/pocket.html) separately and review [its terms](https://huggingface.co/kyutai/pocket-tts). Put `lm_flow.int8.onnx`, `lm_main.int8.onnx`, `encoder.onnx`, `decoder.int8.onnx`, `text_conditioner.onnx`, `vocab.json` and `token_scores.json` directly under `plugins/lfr_voice/model/pocket/`.
2. Put a single clean voice sample in `plugins/lfr_voice/model/reference/`. Use 3–10 seconds of mono, 24 kHz, 16-bit PCM WAVE. Select `p0`, `p1`, `p3` or `p4` for women and `p5`, `p6`, `p7` or `p9` for men. For example, pair `p5.wav` with `p5.consent.txt`. Use only your own or an expressly licensed performance. Never supply game or other mods' audio. Save the exact permission statement on one plain UTF-8 line without a BOM.

```text
I have explicit permission to synthesize this voice in LFR.
```

3. Start a shift, choose **Game + assigned** and reopen the full talk menu for a driver, witness or pedestrian once the voice helper is ready. Cycle through compatible samples or choose **None**. If no sample is available, the game can still handle short reactions and the captions show the full answer. Assignments last only for the encounter. To withdraw one, close the game, remove the sample and permission file, and clear the cache.

Generated audio is cached in `made` here. Close the game before clearing it. Keep your cache, reference and permission files private. See `NOTICE.md` for credits.
