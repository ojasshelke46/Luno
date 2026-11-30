# Bug: "Search Whisper Flow on Google" gets "I can't"

## Symptom

On 30 Nov at 14:14 IST, the user said "हे Luno, can you search on Chrome about Whisper Flow?". Luno told them which word to type instead of searching. They repeated it ("Chrome is connected by extension, so use the extension and do it") and got another refusal. The Chrome extension was connected at the time.

## Evidence

- In the Sent requests log, both turns went to provider **ChatGPT** (the voice lane), not an agent or a computer task.
- Their instructions end with: *"Answer using the supplied images and conversation only. Never use tools."*
- `scripts/diagnose.sh`:
  - `"हे Luno, can you search…" → brain, voice lane (no tools)`
  - `computer planner mentions the Chrome extension: false`

## Root cause

1. **(a) Routing by word list.** `ComputerTaskTrigger.isTask` strips English fillers ("hey", "can", "you") and checks that the *first* word is a verb. The Devanagari "हे" (hey) isn't a filler, so the request fell through to the voice lane. The follow-up starts with "Okay, but…", which fails the same way.
2. **(b) The voice prompt forbids tools** and never says what Luno can do. The model sensibly replies as a guide that can't act.
3. **(f) The extension's tools existed only in one place:** "Luno agent …" Codex threads (`AgentTools.browserSpecs`). The voice lane and the computer planner never saw them. Even a correctly routed task would have driven Chrome by clicking on screen, not through the extension.

## Fix (Part B and Part D)

- An intent router: browser tasks always go to a lane with tools. Fillers in any script are stripped, and the intent is classified rather than read from the first word.
- A "What you can do right now" block from the live `CapabilityRegistry` in every lane.
- A refusal guard that retries on the tool lane.
- A browser engine (CDP in a background tab group) that the planner and the agents both use.
