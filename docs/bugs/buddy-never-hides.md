# Bug: the cursor buddy stays on screen forever

## Symptom

The mascot by the pointer is always there, even when the user is reading, typing or not using Luno.

## Root cause

`BlueCursorView` had no way to hide while following the pointer. The only idle behaviour was a "sleeping" pose after 10 minutes, and the sleeping mascot is still drawn. "Show Luno by the cursor" is all or nothing: on, it never leaves; off, it only appears for a turn.

## Fix

- `BuddyAutoHide` decides; `BuddyVisibilityController` watches. It checks the pointer 20 times a second and watches typing through a global key monitor (⌘ and ⌃ shortcuts aren't typing).
- **Tucks away** after 4 seconds without mouse movement (Settings → Cursor: 2–30 seconds or Never), and at once when the user types ("Hide while I type", on by default). It shrinks to 55%, fades and drops 6 points in 0.24 s on an ease-out curve. With Reduce Motion it only fades.
- **Pops back** on any mouse movement over 1.5 points, with a short spring.
- **Never hides** while Luno is listening, thinking, speaking, dictating, pointing or flying, drawing or inking, running a computer task, waiting for the user (a task card, or an agent's question or approval), showing "didn't catch that", onboarding or in a walkthrough.

## Tests

`LunoTests/BuddyAutoHideTests.swift` (16 checks), using a fake clock, pointer and busy state.
