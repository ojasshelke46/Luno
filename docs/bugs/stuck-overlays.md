# The Helpers card and other overlays get stuck (Prompt 12I bug 4)

**Symptom:** the "Helpers" card (and other overlays) stayed on screen, couldn't be moved, never disappeared and blocked the user's work.

## Root causes (from the code)

| Overlay | Why it was stuck |
|---|---|
| Helpers card (`AgentHUDController`) | Its frame was recomputed at the top right on every change, with no drag. A finished job's card stayed until its own ✕ was clicked, so after a job the card stayed open with only results in it. It had no collapsed state, and nothing closed the whole card. |
| Task previews (`GhostCursorController`) | Re-positioned at the bottom right on every task update, so a drag would be undone at once. |
| File card and Circle to Search card | No drag. |
| Toasts | A 360 × 420 pt window in the top right, taking clicks across its whole area even when it held one small toast. |
| Every overlay | No single list of what's on screen, no "clear everything" key (Escape twice stopped computer tasks instead), and nothing kept overlays off the field being typed in (12G part 5 wasn't built). |

## The fix

- **`OverlayRegistry`:** every floating surface registers with a kind, an owner, a lifetime and a dismiss action. The audit is [docs/overlays.md](../overlays.md); a test checks that it lists every kind.
- **The Helpers card:**
  - It can be dragged by its whole header, snaps to screen edges within 24 pt, and the spot is remembered.
  - After 6 s without hover while jobs run, it collapses to a pill to the right of the notch ("2 working" with the helpers' mascots). Hovering or clicking the pill expands it.
  - ✕ or Escape collapses it; neither stops a job.
  - A job that needs the user always opens it.
  - When everything is done, the results show for 4 s (longer while hovered) and the card fades. It never stays open with nothing to show; the files stay in each job folder.
  - The rules are pure (`HelpersPresentation`), so they're tested directly.
- **Everything else:**
  - Toasts hide by themselves after 4 s (6 s with Undo).
  - The response bubble hides 6 s after the answer.
  - Every card can be dragged and has ✕.
  - Previews can be dragged and remembered, and hide when their task ends.
  - **Escape twice** clears every non-essential overlay. Jobs and tasks keep running. The confirm card, the ghost cursors and the take-over border are essential and stay.
  - Settings → Cursor → **Reset overlay positions**.
- **Click-through:** the Helpers card, the pill and the toasts let clicks through unless the pointer is on their visible part, or the card is asking for input (a job that needs an answer).
- **WindowLayoutManager** (12G part 5, the part this bug needs): reads the focused text field through Accessibility. The Helpers card, answer cards, toasts and previews move above it, below it or to the other side of the screen. The Helpers card re-checks twice a second while it's open and not hovered.

**A change in behaviour to confirm with the user:** in 12E, Escape twice stopped every computer task. The prompt now says Escape twice clears overlays and jobs keep running, so stopping is the Stop buttons or "stop everything". Sends still always need the confirm card, which Escape twice leaves in place.

## Tests

- **`LunoTests/OverlayTests.swift`:** 56 checks.
- **`scripts/test-overlays.sh`:** 17 checks with real windows and controllers, a scripted pointer and the scripted Codex app-server.
  - Helpers card: appears, drags, is remembered, snaps to an edge and passes clicks through.
  - It collapses to the pill after 6 s; hover expands it; ✕ and Escape collapse it without stopping the job.
  - Escape twice clears it (the job keeps running, the confirm card stays), and the result fades after 4 s.
  - A toast hides by itself and passes clicks through its empty space.
  - The answer and file cards drag and clear.
  - Reset positions works, and an overlay moves off the focused field.
- **`scripts/acceptance-e2e`:** updated for the new Escape-twice rule.
