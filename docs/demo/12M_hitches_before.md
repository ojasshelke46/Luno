# 12M: frame hitches before the pacing and smoothness work

Measured on the code before 12M (commit a477707), built into the rehearsal harness with the new
`DemoProfiler` added and nothing else changed. A display link on the stage window records every frame
interval. A frame over 16.7 ms counts as a hitch (one 60 Hz frame or more missed). The harness uses
fixtures for the live steps, silent stand-ins for speech and a muted mixer. All windows, the stage,
the diagram and the animation are real.

## Whole run

| Run | Length | Frames | Over 16.7 ms | Over 33 ms | Over 50 ms |
|---|---|---|---|---|---|
| Baseline 1 | 3:39 | 25,989 | 164 | 16 | 1 |
| Baseline 2 | discarded | | 47 | 18 | 1 |

Baseline 2 took 14.5 minutes of wall time and has a 3.55 s stall in `students` with no step running.
The Mac most likely slept, so that run isn't used for comparisons.

The last live run of the old code (its own frame-jitter counter, real Sarvam audio, real apps) logged
185 hitches.

## Hitches per beat (baseline 1)

| Beat | Over 16.7 ms | Over 33 ms | Over 50 ms |
|---|---|---|---|
| wake | 25 | 0 | 0 |
| screen | 17 | 0 | 0 |
| inbox | 30 | 0 | 0 |
| calendar_github | 25 | 0 | 0 |
| roast | 0 | 0 | 0 |
| agents | 1 | 0 | 0 |
| diagram | 45 | 15 | 1 |
| students | 1 | 1 | 0 |
| report | 0 | 0 | 0 |
| ending | 20 | 0 | 0 |

## Worst 10

| t (s) | ms | Beat | Cause |
|---|---|---|---|
| 134.0 | 143 | diagram | The explainer window, its SwiftUI tree and the SceneKit scene were built on the main thread when the beat asked for them |
| 157.5 | 36 | students | The quiz card and the lecture window opened in the same frame |
| 155.3 | 34 | diagram | The spin: a `Task.sleep(16 ms)` loop on the main actor turned the model one step per wake-up and slipped whenever the main actor was busy |
| 155.4 | 34 | diagram | Same spin loop |
| 155.1 | 33 | diagram | Same spin loop |
| 154.8 | 33 | diagram | Same spin loop |
| 154.6 | 33 | diagram | Same spin loop |
| 154.9 | 33 | diagram | Same spin loop |
| 155.0 | 33 | diagram | Same spin loop |
| 154.3 | 33 | diagram | Same spin loop |

## Top 5 causes

These come from the measurements above, a code audit and main-thread samples taken during 12M.

1. **Windows and scenes built mid-beat.** The diagram's panel, SwiftUI tree and SceneKit scene were
   created when `diagram_show` fired. This caused the run's one 143 ms frame.
2. **Labels projected under SceneKit's scene lock.** A 30 Hz timer projected every label with
   `SCNView.projectPoint`. Each call waits for the scene lock, which the render thread holds for a whole
   4× multisampled frame. A main-thread sample during the diagram showed 23% of the main thread blocked
   there. With the 12M layout it held most frames at 75–85 ms.
3. **Motion driven by a sleep loop on the main actor.** The diagram spin was a `Task.sleep` loop, not
   SceneKit's own clock. Each step landed late whenever anything else ran, which gave the run of 33 ms
   frames.
4. **Blocking work on the main thread in live mode.** `find_text` ran Vision OCR on the main thread.
   Showing a Chrome tab or the terminal ran `NSAppleScript` synchronously. Each costs from tens to
   hundreds of milliseconds, and the harness stubs them out, so they appear only in live runs (185 there).
5. **Fast-changing state published into big SwiftUI trees.** The blob's talk level was `@Published` at
   30 Hz and the mixer meter at 60 Hz. Each change invalidated the whole stage view and the control
   panel.

## Line timing (Phase 0)

The old code had no per-line timeline; it timed beats only. In the last live log the `report` beat
ran 4.2 s and its line finished, so it wasn't cut that time. The old code could still cut it: every
beat ran under a `max_duration` deadline that cancelled the beat task, speech included. A slow Writer
or a long line would have stopped mid-word. 12M removes that: a deadline now only shortens pauses
(see `12M_hitches_after.md` and the rehearsal reports, which time every phrase, pause, gate and hold).
