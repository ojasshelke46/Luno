# Bug: Luno transcribes songs, other people and noise

## Symptom

Luno acts on things the user didn't say to it: music playing in the room, other people talking, background noise.

## Evidence

From Luno's own record of what it sent the brain (Application Support/Luno/Sent requests), 30 Nov, about 17:20 IST. "Rock and Roll Soniye" was playing on Spotify (the next turn asks Spotify for the next song), and this went to the brain as the user's question:

> User: Rock and Roll सोड़िए रवि तू भी तू मेरे संग डो
> Luno: क्या आप "रॉक ऐंड रोल सोणिये" गाना चलाना चाहते हैं?

A second lyric-like line, "क्या तुमसे कम है रब का", was sent the same minute.

## When the microphone is open

| Suspect | Finding |
|---|---|
| Always-on mode on by default | **No.** There is no always-on mode in the code. The only ways in are the talk shortcut, the dictation shortcut and the hub's hold-to-talk button. |
| Circle to Search leaving the mic open | **No.** It rides on the talk shortcut's press and release. |
| Mic never closed after push to talk | **Possible.** The key-up comes from a CGEvent tap. macOS switches the tap off when it times out or another app takes secure input, and a key-up in that moment is lost. Nothing then closed the microphone until the next press. |
| Mic opened outside push to talk | **Yes.** Settings → Microphone started a level meter (an open microphone) whenever the page was on screen. In the popped-out hub that can be indefinitely, and the meter restarted itself after a test recording. |

## Why everything got transcribed

- **Noise suppression was off by default.** The toggle that turns on Apple's voice processing (noise suppression, echo cancellation, automatic gain) read `defaults.bool(forKey:)`, which is false until set.
- **Nothing stood between the microphone and Sarvam.** Every buffer during a press was streamed. Sarvam's own VAD settings can't help: Luno uses manual endpointing (the key press decides), and Sarvam ignores VAD tuning in that mode.
- **Nothing checked the transcript.** A song's lyrics, another person's sentence or a recogniser's stock phrase from noise went straight to the router.
- **Nothing knew the user's voice.**

## Fix

- **Microphone open only while the keys are held:**
  - A watchdog checks the real key state 5 times a second during a press and ends it if the keys are up (or after 2 minutes).
  - The Settings meter runs only when the user presses Test.
  - Every close goes through one `closeMicrophone()`, which logs how long the mic was open.
- **Cleaner audio:**
  - Voice processing is on by default.
  - While the keys are held, other sounds drop to 20% volume and come back on release. Pausing Spotify, Music and Chrome media is an extra option.
  - A gate drops audio below the room's noise floor, with a pre-roll and hang-over.
- **Only the user's voice:**
  - A 30-second enrollment (three sentences) makes an on-device voiceprint with the WeSpeaker ResNet34 model (CC BY 4.0).
  - Audio is checked in 0.8 s pieces, and other voices never reach Sarvam.
  - A sensitivity slider is in Settings → Microphone.
- **Junk transcripts:**
  - Empty, too short, a stock noise phrase, a song (Apple's sound classifier, unless the words are clearly a request or the voice is confirmed), or another speaker.
  - Luno shows "didn't catch that" instead of acting.
- **Always-on** (not built yet): `WakePhrase` requires "Hey Luno" and a speaker check pass.

## Tests

`scripts/test-voice.sh` and `LunoTests/ListeningTests.swift`. Results are in `docs/ojt-report-data.md` under Prompt 12G.
