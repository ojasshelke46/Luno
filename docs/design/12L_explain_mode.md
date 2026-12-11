# 12L: Explain Mode

Point at anything while you talk. Luno marks it on your screen, opens a live
explainer, builds it part by part and teaches it out loud.

Reference: `docs/reference/clicky/` (8 frames from a 3 min 47 s recording of
Clicky). We copy the behaviour, not code, prompts, sounds or images
(CLAUDE.md rule 1).

## What the reference shows (timings measured from the frames)

| Moment | Behaviour |
|---|---|
| Keys held | Red trail of about 4 pt follows the cursor. Each point fades over about 1.2 s, so a circle drawn around the heart is fully visible only while the hand is moving (frames 07, 7.5–12 s). A small red waveform badge sits just right of the cursor. |
| Notch | A black pill grows from the notch with a word on the left and an indicator on the right: `Listening` (teal dots), `Thinking` (purple dots), `Speaking` (orange bars). It collapses back to the notch when idle (frame 06). |
| Clear | `× Clear` chip hangs under the notch while any mark is on screen (frames 01, 05). |
| Release → first mark | The screen mark (a hand-drawn ellipse round the heart, a red spiral at the engine's centre) appears with the explainer window. |
| Explainer | Floating panel near the object, about 50% of the screen, cream canvas, short lowercase title in the title bar ("turbofan cutaway", "the heart's two pumps"). It builds in about 4 s steps: fan + bypass duct, cutaway, compressor, combustor, turbine. Each label appears when the part is named, in a handwritten face with a leader line. Blue arrow = bypass air, orange = hot core. The camera orbits slowly. A red pointer moves to each part as it's named (frame 08, 36–68 s). |
| End | Three follow-up chips under the notch in the language spoken (Hindi in frame 05), plus `× Clear`. |
| Didn't hear | A bubble at the cursor: "I didn't catch that. Hold the keys while you talk, then let go." |

## Reused, not rebuilt

| Need | Existing piece | Change |
|---|---|---|
| Hold to talk, transcript, language | `GlobalPushToTalkShortcutMonitor`, `FallbackTranscriptionProvider`, `CompanionManager` | Explain Mode is a route, not a new hotkey |
| Cursor path while held | `CirclePath` (points + times) from Circle to Search | Recorded on every press; fading trail renderer is new |
| Screenshots, crops, shield | `CompanionScreenCapture`, `CirclePath.crop`, `PrivacyShield` (`ShieldedJPEG` only) | Add the "with strokes" copy (like `ShieldedJPEG.marked`) |
| Marks on the real screen | `ScreenDrawing` + `DrawingAnchors` (follow window, fade on scroll, "Redraw?") + `DrawingGrounder` (OCR / precision pass) | New shapes: hand-drawn outline with jitter, spiral target |
| Marks timed with speech | `TeachingMode` (drawings belong to the sentence; appear when it plays) | Beats use the same clock |
| Luno pointer | `GhostCursorController` (mascot ghost, arc glide) | A ghost that can fly into the explainer window |
| Notch pill | `NotchHubModel.VoiceStatus` (idle, listening, thinking, answering) | Word + animated indicator wings, smooth width; Clear chip and follow-up chips under the notch reuse the notice slot |
| Toast | `LunoToastAndPanel` | Cursor-anchored variant |
| Speech | `LunoSpeechOutput` → `SarvamTTSPlayer` (sentence queue, cache, fallback) | Per-beat chunks with a "started" callback; prefetch next beat |
| Window placement | `WindowLayoutManager` (busy region, emptiest side) + `OverlayRegistry` | Register the explainer as a card |
| 2D fallback | `DiagramSpec` / `DiagramRenderer` | Fed from the same parts and beats |
| Brain | `LunoBrainRouter`, strongest model (12K), web search for facts | New instructions + streamed JSON |
| History | Notch hub history | Saved explainers |

Explain Mode does not touch `ComputerTaskRunner`, `TaskScheduler` or any 12J/12K agent code.

## New pieces

```
Luno/Explain/
  InkTrail.swift              fading Catmull-Rom trail on the overlay; strokes with timestamps
  ExplainRequest.swift        what goes to the brain: shot, shot+ink, crop (+20%), strokes, word alignment
  ExplainRouter.swift         when a turn is an explainer (IntentRouter rule; no topic words)
  ExplainJSON.swift           lenient JSON values and the streaming decoder (fields and array elements as they close)
  SceneSpec.swift             spec types, parsing with repair, limits, validation, stream assembler
  ExplainInstructions.swift   the JSON Schema and instructions given to the model
  SceneBuilder.swift          spec → SceneKit nodes (primitives, lathe, extrude, tube, blob, array, text3d)
  ClayLook.swift              materials, lights, AO, contact shadow, cutaway clip + hatch
  ExplainerWindow.swift       floating non-activating panel, title, hover controls, captions
  LabelLayer.swift            projected handwritten labels with leader lines, overlap-free layout
  FlowArrows.swift            animated arrows along paths
  BeatPlayer.swift            beats ↔ speech clock: actions start when the beat's audio starts
  ExplainVerifier.swift       labels vs narration vs parts; repairs or drops mismatches
  FollowUpChips.swift         chips under the notch, user's language, 20 s lifetime
  ExplainSave.swift           MP4/GIF/PNG/Notes export, hub history
  VisualTypes/                math stepper, chart, code trace, timeline (2D renderers on the same beats)
```

## Data flow

1. **Key down.** The notch shows `Listening`. `InkTrail` starts recording the cursor (points + times, global CG). The badge follows the cursor. The capture starts concurrently, as it does today.
2. **While held.** The trail draws and fades (1.2 s per point). Transcript partials keep word times.
3. **Key up.** Too little audio or text → toast at the cursor, in the user's language; stop. Otherwise the notch shows `Thinking`.
4. **Route.** `IntentRouter` sends "how does this work / explain this / what is this" (and the same in Hindi and Hinglish), when there is ink or a pointed object, to Explain Mode. Everything else keeps today's routes.
5. **Resolve "this".** In order: inked region (stroke bounding box + 20%), then the object under the cursor (AX element or OCR box), then the front window. Words said while a stroke was drawn are paired with that stroke.
6. **Request** (strongest model, all images through `PrivacyShield`): full shot, shot with strokes, high-resolution crop, stroke geometry, aligned transcript, language. For niche, recent or specific topics, a web-search fact check runs first.
7. **Stream back** one JSON object, in this order: `title`, `visual` type, the screen `mark` for the object, `parts`, then `beats`. The decoder emits each complete element as it arrives.
8. **Within 2 s:** the window opens (emptiest side, from `WindowLayoutManager`) with the title and a shimmer, and the screen mark draws itself (400 ms).
9. **Play.** For each beat: speak `say` (the next beat is prefetched). When its audio starts, run the beat's actions (reveal, cut away, label, flow, camera, point) and fly the ghost to the focus part, then to the screen mark if the beat has one. The notch shows `Speaking`.
10. **Verify** in parallel with beat 1. `ExplainVerifier` checks each beat's labels against its words and parts. Beats not yet played are fixed or have their bad labels dropped.
11. **End.** Up to three follow-up chips (with "quiz me" and "go deeper" when they fit) and `× Clear`. Controls stay live: rotate, zoom, click a part, pause, replay, previous, next, speed, captions, save.
12. **Failure.** The spec fails validation twice → a 2D diagram of the same parts and beats. No parts at all → a narrated card. Never an empty window.

## Scene spec (summary)

`title`, `visual` (`model3d`, `diagram2d`, `math`, `chart`, `code`, `timeline`), `materials`, `parts[]` {`id`, `parent`, `geometry`, `material`, `transform`}, `labels[]` {`text`, `part`, `point`, `side`}, `flows[]` {`path` (part-relative points), `color`, `speed`, `kind`}, `camera` {`start`, `orbit`, `poses`}, `beats[]` {`say`, `focus`, `actions[]`}, `mark` {`type`, `target`}, `followUps[]`, `sources[]`.

Geometry types: `box`, `sphere`, `cylinder`, `cone`, `torus`, `capsule`, `plane`, `lathe` (profile + `sweepAngle`), `extrude` (shape + depth + bevel), `tube` (spline + radius), `blob` (spheres + blend), `array` (part + radial/linear count), `text3d`. Units are a normalised object space (the object fits in a 2-unit cube); the renderer frames it.

**Repairs:**
- unknown part references are dropped;
- missing parents become the root;
- numbers outside their limits are clamped;
- duplicate ids are renamed;
- labels without a part go to the nearest part;
- beats longer than 2 sentences are split.

**Limits:** at most 60 parts, at most 64 array copies, and 150k triangles in all. Arrays reuse one geometry.

## Order of work

| Slice | Contents | Done when |
|---|---|---|
| L1 ✅ | Ink trail, cursor badge, notch words + indicators, Clear chip, toast | Matches frames 01, 05, 06 and 07 side by side |
| L2 ✅ | Spec, validation, repair, streaming decoder, schema | Unit tests for 40 generated specs and malformed input |
| L3 ✅ | SceneKit builder, clay look, cutaway, labels, flows, camera | Snapshot of 10 fixed subjects at each beat end |
| L4 ✅ | Beat player with speech, ghost pointer, screen marks (outline, target, arrow, underline, label) | Beats and audio stay within 300 ms in the harness |
| L5 ✅ | Brain instructions, routing, resolve "this", verifier, web check, follow-ups, languages | ExplainEval routing and resolution graders |
| L6 ✅ | Interaction, controls, depth, quiz me, save, history | Manual checks plus harness clicks |
| L7 ✅ | 2D diagram, math, chart, code trace, timeline renderers; fallback | Each type in the eval |
| L8 ✅ | ExplainEval (≥40 subjects, ≥20% Hindi or Hinglish), `docs/evals/12L.md` | Targets met; 12K smoke tasks still pass |
| L9 ✅ | After the first live run: spoken intro before the parts, Sarvam stall recovery, effects everywhere, MP4 with sound | Intro, stall, effects and soundtrack tests; eval still 44/44 |

### L9: sound and the first seconds

- **Intro.** The schema asks for `intro`, one or two sentences in the reply language, right after `visual`. The assembler makes it beat 0 (`isIntro`), and the session speaks it at once over the sketching window while the parts stream. It replaces ~35 s of silence while the model wrote every part before the first beat. Parts are capped at 5 to 14, with short numbers and 4 to 8 lathe points.
- **Sarvam stalls.** First audio may take 3 s (was 2). A socket that hasn't answered gets one fresh socket and a resend; after that Luno asks Sarvam twice more, then stays silent. (Since 11 Dec Sarvam is the only voice; the system voice was removed.) When it does, audio already received plays out first, so a reply is never cut mid-word or spoken by both voices.
- **Effects** (`ExplainSounds.swift`, all synthesized, peak 0.22 under a narration near 1):

| Moment | Sound |
|---|---|
| Window opens | airy swell under two rising notes |
| Brain writing | looped pencil strokes, faded out at the first spoken beat |
| Parts or board appear | soft pluck |
| Beat starts | its most visible action: cutaway slice, flow whoosh, reveal pluck, highlight bell, step taps, camera swoosh, label tick, pointer blip; otherwise a page turn |
| Quiz | rising triad (right), two low notes (wrong) |
| Saved | shutter |
| Last beat ends | three-note resolve |
| Close | falling two notes |

- **MP4 with sound.** Each beat's narration is the Sarvam audio the user heard: short phrases come from the phrase cache, long sentences from the last ~24 MB the player kept. Anything else is rendered offline in the system voice. The effects are mixed in at each beat, and each beat's frames are held for its narration plus a 0.35 s gap. The GIF stays silent.

## Risks

- **3D quality from a spec.** The model has to compose recognisable objects from primitives. The schema's examples teach composition (lathe profiles, arrays, blobs), never specific topics. The verifier, plus the 2D fallback, keeps a bad model off screen.
- **Latency.** The strongest model is slow to its first token. The title and the screen mark come first in the stream. A fast-lane call can give the title and mark in parallel.
- **Word timings.** Sarvam's streaming TTS gives no word timings, so labels start at the beat's first audio and are offset by character position within `say`. The macOS voice gives word callbacks and uses them.
- **Clean room.** The handwritten label face must be a font we may ship (an OFL hand-lettered face) or our own, not Clicky's.
