# 12M: frame hitches after the pacing and smoothness work

Same method as `12M_hitches_before.md`: the rehearsal harness (`scripts/test-demo-rehearsal.sh`) with
fixtures for live steps, silent stand-ins of each phrase's real length, a muted mixer, and real stage,
diagram windows and animation. The display runs at 120 Hz, so a hitch (a frame over 16.7 ms) means at
least one 60 Hz frame was missed.

## Whole run

| Run | Code | Length | Over 16.7 ms | Over 33 ms | Over 50 ms | Lines cut | Spoke before visual settled |
|---|---|---|---|---|---|---|---|
| Before 12M | a477707 | 3:39 | 164 | 16 | 1 | not measured | not measured |
| First 12M build | before the diagram fixes | 5:08 | 465 | 308 | 244 | 0 | 0 |
| Run 1 | after the first scene-lock fix | 4:28 | 44 | 3 | 1 | 0 | 0 |
| **Run 2** | **final** | **4:28** | **28** | **1** | **0** | **0** | **0** |
| Run 3 | final; a build and diagram renders ran beside it | 4:28 | 55 | 0 | 0 | 0 | 0 |

Full reports: `12M_after_run1.md`, `12M_after_run2.md`, `12M_after_run3.md`. Each has the per-beat
timelines (every phrase, pause, hold, gate and cue).

## What changed the numbers

1. **Labels projected without SceneKit's lock.** Explain Mode's 30 Hz label timer called
   `SCNView.projectPoint` for each label. Each call waits for the scene lock, which the render thread
   holds for a whole 4× multisampled frame. A main-thread sample showed 23% of the time blocked there,
   and frames ran at 75–85 ms whenever the diagram was open. Labels are now projected with the camera's
   own matrices. The camera's on-screen transform is recorded by the render thread each frame
   (`ExplainCameraSampler`), so the main thread never takes the lock. Diagram beat: 311 hitches (182 over
   50 ms) → 8–14, worst 21–43 ms. This also fixes Explain Mode's own window.
2. **Nothing built mid-show.** The stage, the diagram panel and the SceneKit shaders are prepared at
   prewarm. The diagram is rebuilt at the next prewarm, not when it hides (that rebuild cost a 53 ms frame
   at the start of `students`).
3. **Motion on SceneKit's clock.** The spin and the drop shake are SceneKit actions on the render
   thread, not main-actor sleep loops or a Core Animation shake (which turned on layer backing for the
   3D view).
4. **Blocking work off the main thread.** OCR (`find_text`) and AppleScript (Chrome tabs, Terminal)
   run off it.
5. **Fast state kept out of big views.** The blob's talk level is a closure read by its own timeline
   view, and the mixer meter updates the panel at 10 Hz, not 60.

## Hitches per beat, run 2

| Beat | Over 16.7 ms | Over 50 ms |
|---|---|---|
| wake | 2 | 0 |
| screen | 3 | 0 |
| inbox | 4 | 0 |
| calendar_github | 0 | 0 |
| roast | 0 | 0 |
| agents | 2 | 0 |
| diagram | 12 | 0 |
| students | 1 | 0 |
| report | 1 | 0 |
| ending | 3 | 0 |

## Worst 10, run 2

| t (s) | ms | Beat | Running | Likely cause |
|---|---|---|---|---|
| 157.0 | 43 | diagram | nothing | The diagram window's first frames on screen |
| 184.7 | 29 | students | open_space | The diagram window closing (fade and scene release) |
| 243.7 | 29 | ending | await_merge | The merge confetti burst starting |
| 139.8 | 28 | agents | agents_start | The helpers appearing (four SwiftUI agents inserted) |
| 63.9 | 26 | inbox | nothing | An email card's spring settling |
| 0.1 | 26 | wake | blob_drop | The first frame of the show |
| 170.8 | 25 | diagram | diagram_node | A block landing (new geometry on screen) |
| 35.1 | 25 | screen | find_text | The underline mark appearing |
| 139.2 | 22 | agents | blob_split | The blob splitting |
| 29.3 | 22 | screen | find_text | The underline mark appearing |

The causes for the rows with nothing attributed are inferred from what the timeline shows at that
moment.

## Against the 12M target

- **None over 50 ms:** met in runs 2 and 3.
- **Under 10 over 16.7 ms:** not met (28 and 55). What remains is one-off frames of 17–43 ms, one to four
  per beat, at moments when a SwiftUI view appears or the diagram window opens or closes. On a 120 Hz
  display these are single missed 60 Hz frames. The next step would be to keep the diagram window and
  the helpers on screen but invisible for the whole show, so they never get inserted mid-beat.
- **Live runs differ.** Real Sarvam audio playback and the real apps (Chrome, Terminal, Preview) add
  their own work. Check the in-app **Rehearse** report (`docs/demo/rehearsal_<time>.md`) on the stage Mac.
