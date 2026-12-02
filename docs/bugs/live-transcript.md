# The live transcript shows different words, often right only after release (Prompt 12I bug 1)

**Sources:**
- Xcode's launch record of 1 Dec 15:42 (13 voice turns with Sarvam, 26,480 console lines).
- The listening code.
- New measurements: `scripts/test-listening-clips.sh` and `LunoTests/LiveTranscriptTests.swift`.

## What the evidence shows

| Question from the prompt | Finding |
|---|---|
| Is the audio really 16 kHz mono PCM16? Chunk size? Resampling damage? | **Yes, and it's clean.** Twenty clips (English, Hindi, Hinglish, Marathi) went through the app's own converter (48 kHz float microphone buffers of 1024 frames → `BuddyPCM16AudioConverter` → 1280-byte batches): 16 kHz mono PCM16, median message 43 ms, full length, no clipping, and **bit-identical** to converting each clip in one go. A 440 Hz test tone keeps its frequency and level. One oddity: the *first* converter in a process drops about 3 ms early on (same spectrum, later converters are bit-identical). It's harmless and not the cause. |
| Is voice processing (12G) mangling it? | It was **off** on every turn ("voice processing off" in the log). The voice gate passed all speech ("speech 10.6 s, sent 10.6 s"). |
| Do partials come from a different model or mode than the final? | No: one socket, one model (`saaras:v3-realtime`), codemix, `stream_type=fast`. **Fast partials are guesses that Sarvam revises with every event**, and Luno showed each guess as it was. That is the "different words while I speak". |
| Is the language flipping mid-utterance? | `language_code=auto` was sent on every connection, so Sarvam re-decided the language with every event. Luno passed the *last* reported language on as the reply language. All 13 finals that day ended `en-IN`; partial languages weren't logged before this fix. |
| Previous utterance's partials, or two sockets mixed? | The socket layer already ignored Sarvam utterance indices from earlier presses, but **the UI had no press id**. A late callback from an earlier session (a replaced Apple Speech fallback, or a session that was still finishing) updated whichever bubble was showing. |
| Anything else? | **Two of the 13 "finals" were really the last partial.** `transcript_final +3014 ms` and `+3012 ms` are exactly the 3.0 s failover wait plus dispatch: Sarvam's final hadn't come, and `BuddyDictationManager` submitted `latestRecognizedText` (a guess) to the brain as if it were final. **And one 10.7 s press (turn 5, the WhatsApp draft request) got no partial and no final at all.** The socket took the audio and answered nothing, no error fired, so nothing failed over, and Luno stayed silent. See [whatsapp-sent-a-draft.md](whatsapp-sent-a-draft.md). |

## The fix

| Part | What |
|---|---|
| **Stable display** | `TranscriptStabilizer` (LocalAgreement-2): a word is committed only once two partials in a row agree on it (ignoring case and punctuation), and committed words never change on screen. The bubble shows committed words at full strength and the unstable tail at 40% opacity in italics. |
| **Final on release** | The bubble crossfades (0.18 s, none with Reduce Motion) to the real final. Only a final is passed on, to the brain, a message or a paste (`BuddyDictationManager.hasReceivedFinalTranscript`). |
| **No final in time** | If Sarvam's final hasn't come 2.5 s after key-up, the press is replayed into Apple Speech (the audio is already kept for failover). If Sarvam's final then arrives first, it still wins. If no final comes from either, Luno says "Sorry, I didn't catch that. Say it again?" and shows the "didn't catch that" chip. It never acts on a guess. |
| **A stuck socket** | If 3 s of speech have gone out with no partial back, the press is replayed into Apple Speech while the user is still talking. |
| **Language lock** | Settings → Language is used as before. With Auto, the languages Sarvam reports in the first second vote (ties go to the first heard), and that language is locked for the utterance. Later flips are logged and ignored (`LanguageLock`). The socket stays in codemix mode, so Hinglish keeps both scripts. |
| **Utterance ids** | Every press gets an id (`BuddyDictationManager.currentUtteranceID`). Partial, final and error callbacks carry the id of the press they belong to and are dropped if it isn't the current one. The bubble resets its agreement on a new id. |
| **Diagnostics** | "Save what Luno hears (last 10 presses)" in the Option-click debug panel. It writes exactly the PCM sent to Sarvam as a WAV, plus a JSON file with every partial and final (time, text, language, Sarvam utterance index) and the audio format report, into Application Support/Luno/Listening debug. Partials and finals are also in the `listening` debug log, with text private. |

## Tests

- **`LunoTests/LiveTranscriptTests.swift`** (43 checks):
  - commits only what two partials agree on;
  - committed words never change (0), while a raw bubble changed 3 or more shown words on the same partials;
  - the language lock, including ties and a chosen language;
  - a 48 kHz stereo tone reaches Sarvam as 16 kHz mono PCM16 in ~43 ms messages, with frequency, level and duration kept, and its WAV header says so;
  - earlier presses' utterances are ignored;
  - word error rate;
  - the debug recorder keeps 10 presses.
- **`scripts/test-listening-clips.sh`**: 20 clips through the real pipeline. The audio-format results are above.
  - **Stability and WER with Apple's on-device recognizer**, measured 2 Dec on 11 clips (English and Hinglish; this Mac has no on-device Hindi or Marathi model). This runs as a tiny app, because macOS gives Speech Recognition only to apps, not to a terminal tool, and needs one "Allow".
    - Shown words that later changed: **19 with the old bubble, 0 committed words with the new one**.
    - Final word error rate: English 0.0%, Hinglish 15.6% (Apple's English-India model reading Hinglish), overall 6.1%. The scoring ignores hyphens and number formatting.
  - **Live Sarvam:** `--sarvam` runs the same clips with `LUNO_E2E_BASE_URL` and a signed-in `LUNO_E2E_ACCESS_TOKEN`. It needs the user's token, so it hasn't been run.
