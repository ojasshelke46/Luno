# Demo Day runbook

Luno runs a four-minute demo of itself after one line: "Hey Luno, what can you do?". Everything it says and does is in two files you can edit tonight without rebuilding:

- `demo/config.json`: names, accounts, repos, volumes and a switch per beat. It is git-ignored because this repo is public. `setup.sh` makes it from `config.example.json`.
- `demo/demo_day.json`: every beat's lines, cues, sounds and timings, plus the diagram's nodes.

Controls: right-click the Luno menu bar icon. **Demo Day…** opens the control window.

## Tonight

1. Fill every `FILL_ME` in `demo/config.json`:
   - your Gmail;
   - the three senders, with their real names, emails and the deck sender's role;
   - `spoken_line` (how Luno names the deck sender);
   - the Notion parent page id;
   - optionally the Sarvam speaker under `voice` (one speaker for every line).
2. Run `demo/setup.sh`. It:
   - checks the config;
   - leaves the red panic in its own Terminal window;
   - creates the private demo repo with its late-night history and PRs A and B;
   - makes the lecture PDF and the sounds;
   - plants the notch bug on `demo/notch_stutter`.
3. Build the stage app from the bug branch so the bug is real on stage: `git switch demo/notch_stutter`, then ⌘R in Xcode.
4. Ask the three real people to email you tonight. Drop your deck at `demo/fixtures/deck.pdf`.
5. In **Demo Day…**:
   - watch the three emails tick off (checked every 30 s);
   - click **Make Notion demo page**;
   - fix any red permission.
6. Make two Shortcuts if you want Do Not Disturb handled for you: "Demo Focus On" (Set Focus: Do Not Disturb on) and "Demo Focus Off".
7. **Prewarm**, then **Record Fallbacks**, so each live beat has a recording.
8. **Rehearse** with the timer overlay. Live steps use fixtures; the voice, animation and windows are real. It writes `docs/demo/rehearsal_<time>.md`: the total time, each beat's timeline (every phrase, pause, hold and visual), lines that started before their visual settled, lines cut off and frame hitches with their cause. Without the app: `scripts/test-demo-rehearsal.sh [name] [beat]` (silent stand-ins of each phrase's length).
   - **Pacing lives in `demo_day.json`.** `[pause 600]` inside a line adds 600 ms there. `pause_before_ms` / `pause_after_ms` go round a line. `hold` waits for the room after a line, from `min_ms` to `max_ms`; your → (or the clicker's Page Down) ends it early. `settle_ms` on a cue makes the voice wait for that visual. `rhythm` sets the gaps after sentences, colons, lines and reveals. `pace` is Sarvam's speed, and `gap_between_beats_ms` the gap between beats. The script is fitted to about 4:09. Never change words to save time: shorten pauses.
9. Run `demo/reset.sh` between rehearsals.

## Ten minutes before

**Stage Mode On** → **Sound Check** (pick the venue output in **Output Device**) → **Prewarm** (every row green; a red row says exactly what to run, and Demo Mode won't start the show until it's fixed or you click **Start anyway**) → open the reply draft in Gmail and attach `deck.pdf` → switch **Demo Mode** on.

## On stage

Hold Control + Option and say the line. Hidden keys while it runs (Control + Option + Command plus):

| Key | Does |
|---|---|
| → | next beat |
| F | play this beat's fallback |
| P | pause or resume |
| Esc | abort (Luno goes back into the notch) |
| ↑ / ↓ | volume |

Without modifiers, **→** or the clicker's **Page Down** ends a hold (after "hands off the keyboard", Luno waits for the room for 1.8 to 3.5 s) or skips the current pause. Nothing shows on screen.

At the end, click **Merge** on the PR Luno opens. You have 20 seconds; after that it closes without the confetti.

## If the Wi-Fi dies

Use **Offline Run**. It plays the cached voice and the recorded fallbacks with the blob and sounds on top.

## RULES

- **Sarvam is the only voice. No fallback voice, ever.** One Sarvam model and one speaker (`voice` in `config.json`) say every line, in every language. The Kannada line is the same speaker in kn-IN, so the voice never changes mid demo.
- If Sarvam fails live, Luno plays the Sarvam audio made at prewarm. If that's missing, it asks Sarvam twice more. If it still can't, the line appears as a caption card and Luno stays silent.
- Prewarm makes every line again with Sarvam. Each cached line records its provider and speaker; any cached audio that didn't come from Sarvam is deleted.
- ElevenLabs is only for making sound effects and music files. It never speaks.
- Luno never sends email or messages, never merges, never approves, and never deletes anything it didn't create. The draft stays a draft. The calendar event, the PR comment and the label are created live, and `reset.sh` removes only those.
