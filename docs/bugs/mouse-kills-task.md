# Bug: moving the mouse kills a running task

## Symptom

Touching the trackpad while Luno works stops the task.

## Evidence

- `computer-tasks.json`: two tasks `stopped` with 0 steps, after 0 s and 1.2 s.
- `scripts/diagnose.sh`:
  - `a 7 pt mouse move → move(7.0) (stop after 6.0 pt within 0.3 s)`.
  - `a key press → stop(keyboard)`.

## Root cause

**(g)** `KillSwitchMonitor` was built for foreground control: Luno moved the real cursor, so any real input meant "the user is taking over". It listens to mouse moves, clicks, scrolls and keys. Six points of travel stops the task, so the user can't keep working.

## Fix (Part D6)

- Background engines (browser and native) never touch the real cursor or keyboard, so real input no longer stops anything.
- One task stops with its HUD stop button or by voice ("stop the WhatsApp task").
- Everything stops with Escape pressed twice or "stop everything".
- Only borrow mode, which uses the real cursor after the user says yes, still stops when the mouse moves.
