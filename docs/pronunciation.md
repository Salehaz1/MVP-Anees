# محسن النطق — pronunciation (Phase 9)

The only module the audit found with **no reusable `.py`**. The logic lived in
`notebooks/improve_pronounciation.ipynb`, coupled to Colab and to downloading its
reference audio from YouTube at runtime.

## What was extracted

`app/ml/pronunciation.py` carries the notebook's pipeline: mono mixdown, silence
trim, peak normalisation, resample to 16 kHz, then
`masumtechnonext/wav2vec2-arabic-letter-verifier` — 28 Arabic letters plus
`Unknown`, used as-is with no fine-tuning, exactly as the notebook does.

Dropped: `google.colab.files`, the Gradio demo, the Deno install, and the
runtime YouTube download.

## Three engineering changes the notebook did not need

**The threshold is read, not hardcoded.** The notebook uses `86.0`. The model
publishes `calibration.json` with `confidence_threshold: 0.86` alongside the
measurements that justify it — 99.3% of correct pronunciations accepted, 0%
wrong-letter leak, 5.1% unknown leak. Reading it means a future model swap brings
its own threshold instead of inheriting one that no longer fits.

**Inference runs off the event loop.** `model.evaluate` is synchronous and
CPU-bound. Called inline in an async handler it stalls every other request on the
worker for its duration, so the service dispatches it through
`asyncio.to_thread`.

**The model loads at startup, and is optional.** Loading pulls ~360 MB and takes
seconds. Doing it on first request would block that request behind a download.
It is **off by default** so work on the other modules starts instantly:

```bash
PRONUNCIATION_MODEL_ENABLED=true uvicorn app.main:app
```

When disabled or failed, the endpoint answers 503 and `/ready` reports
`pronunciation_model: disabled | unavailable`. It is reported but does **not**
make the service unready — the other thirteen endpoints are unaffected, so this
is a degraded feature, not a down service.

## The client must send WAV

`soundfile` cannot decode m4a/AAC, and **that is what iOS records by default**.
The backend deliberately does not depend on ffmpeg for this.

The contract is **16 kHz mono PCM WAV**, which is also the model's native format,
so nothing is transcoded anywhere in the path. On iOS that means configuring
`AVAudioRecorder` with `kAudioFormatLinearPCM` rather than accepting the default.

An undecodable upload returns `unsupported_audio_format` with the expected format
in `details`.

## Scoring and feedback

Scored on the probability the model assigns to the **target letter**, not its
top-1 confidence. A recording where the model is 90% sure it heard a different
letter should score low, and top-1 confidence would score it high.

Feedback has three bands rather than pass/fail, because a near miss and a
completely wrong sound need different advice:

| Situation | Message |
|---|---|
| Correct | `ممتاز! أتقنت حرف ب 🌟` |
| Right letter, under threshold | `قريب جدًا من حرف ب! 👏` + "say it a little more clearly" |
| Heard a different letter | `سمعنا حرف ه بدل ح 🔄` — naming it is the actionable part |
| Unrecognisable | "record somewhere quieter" |

Nothing says "wrong" or "failed". Per the design-system rule, mistakes are not
failure states — and a test asserts it.

## Recordings are not stored

`pronunciation_attempts` keeps the scores. `audio_path` stays null.

This is a child's voice. It is not needed to compute progress, and retaining
audio of children raises a retention and consent question the product has not
answered. Storing it should be a deliberate decision with a policy behind it, not
a side effect of building the feature.

## Open decision: reference audio

The child hears the letter before recording it. Where that audio comes from is
**unresolved**, and it needs a decision rather than a script.

The notebook cuts 28 clips from a Noorani Qaida recitation on YouTube. Two
problems:

- **Reliability** — a production request would depend on YouTube being reachable
  and on `yt-dlp` still matching their player.
- **Licensing** — extracting someone's recording for local experimentation is one
  thing; redistributing it inside an App Store app is another. That is the team's
  call.

`scripts/build-pronunciation-references.py` performs the extraction once,
offline, from the notebook's already-approved timestamps. It **refuses to run**
without `--i-have-cleared-the-licensing`.

**The alternative worth considering first:** iOS can speak Arabic letters on
device with `AVSpeechSynthesizer` and an `ar-SA` voice. No assets, no download,
no licensing question. The trade-off is pedagogical — a Qaida reciter
demonstrates *makhraj*, where in the mouth the sound is formed, and a TTS voice
does not. For the letters children confuse by place of articulation (ح/ه, س/ص,
ت/ط) that difference is the whole lesson.

A reasonable middle path is TTS now, curated recordings later for the letters
that need them.

The backend already supports both. `/pronunciation/reference/{letter}` returns a
stored clip when `PRONUNCIATION_ASSETS_URL` is set, and otherwise returns
`source: "device_tts"` with `speech_text` — the letter plus a fatḥa, so the
synthesiser says the letter's *sound* ("ba") rather than reading its alphabet
name ("bāʾ"). A child imitating the name would learn the wrong thing.

## Accuracy, honestly

The notebook's own manual test was 21/28 accepted at the 0.86 threshold, on one
recording per letter by an adult. That is the number to hold in mind: roughly a
quarter of genuinely correct adult pronunciations were rejected.

Children's voices are higher-pitched and less consistent than the adult speech
this model was trained on, so the real rejection rate for the actual audience is
probably worse and is unmeasured. The three-band feedback softens the experience
— a rejected-but-close attempt is told it was close rather than that it failed —
but it does not fix the underlying rate.

Worth measuring with real child recordings in Phase 19 before this ships to
anyone.
