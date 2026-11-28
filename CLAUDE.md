# Luno — Agent Instructions

<!-- Single source of truth for every AI coding agent. AGENTS.md is a symlink to this file. -->

Luno is a native macOS menu bar AI buddy that lives next to the cursor. Hold a
hotkey, speak, and Luno answers out loud and can point at things on screen.
It started as a college OJT project and is being built as a startup product.
Goal: match HeyClicky's features, then go beyond them.

## Permanent rules

These rules apply to every change, by every agent, in every session.

1. **Clean room.** We may study HeyClicky's *behaviour* (what it does, how it
   feels, timings we can observe). We never copy its decompiled code, prompts,
   sounds, images, videos, backend URLs or keys. The MIT-licensed open-source
   Clicky repo is our base and is credited in `THIRD_PARTY_NOTICES.md`; its
   branding, analytics, assets and backend URLs have been removed and must not
   come back.
2. **No secrets in the app.** Every key lives on our Cloudflare Worker as a
   secret. The app binary, Info.plist, and repo contain no API keys, tokens or
   private URLs. Nothing goes in `worker/.dev.vars` that gets committed.
3. **Stack.** Do not swap a component without asking.
   - App: Swift 6 (language mode 6) + SwiftUI/AppKit, macOS 14.2+
   - Listening: Sarvam realtime speech-to-text (`saaras:v3-realtime`, codemix mode)
   - Speaking: Sarvam Bulbul TTS over WebSocket
   - Brain, in priority order: the user's ChatGPT plan via the Codex app-server
     (primary) → Claude on AWS Bedrock (backup) → Gemini free tier (last resort)
   - Backend: Cloudflare Worker + Supabase
   - Fallbacks: Apple Speech framework (listening) and macOS system voice (speaking)
4. **Latency matters most.** Stream everything (audio in, tokens, audio out),
   keep connections warm, and log the timing of every stage. Every push-to-talk
   turn is timed by `LunoTurnTimer`; new pipeline stages must add a `mark(...)`.
5. **Commit after each prompt.** Keep `docs/PROGRESS.md` updated with what is
   done, what is next, and blockers.
6. **Ask first** before installing anything system-wide (Homebrew packages,
   global npm packages, runtimes) or creating any cloud account or project.

## Architecture

- **App type**: menu bar only (`LSUIElement=true`): no Dock icon, no main window.
- **Bundle id**: `in.luno.app` · **URL scheme**: `luno://` (opens the panel for now)
- **UI**: SwiftUI hosted in AppKit `NSPanel`s via `NSHostingView`.
  - Menu bar panel: `NSStatusItem` + custom borderless non-activating `NSPanel`.
  - Cursor overlay: full-screen transparent `NSPanel` per display that hosts the
    buddy cursor, waveform, spinner, speech bubbles and pointing animation.
- **Hotkey**: hold **Control + Option** to talk. Uses a listen-only `CGEvent`
  tap (needs Accessibility permission).
- **Pipeline for one turn** (`CompanionManager`):
  hotkey down → record (`BuddyDictationManager`) → hotkey up → final transcript
  → screenshots of every display (ScreenCaptureKit) → brain (`LunoBrainRouter`,
  streamed) → speech (`LunoSpeechOutput`) → optional pointing.
- **Pointing**: the brain ends its reply with `[POINT:x,y:label:screenN]` or
  `[POINT:none]`. `CompanionManager.parsePointingCoordinates` strips the tag
  before speaking and maps screenshot pixels to global screen points.
- **Concurrency**: the app target uses `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`
  and Swift 6 strict concurrency. Timer/AppKit callbacks that fire on the main
  run loop use `MainActor.assumeIsolated`.

### Current state of each stage

| Stage | Now | Target |
|-------|-----|--------|
| Listening | Apple Speech (`AppleSpeechTranscriptionProvider`) | Sarvam realtime STT, Apple Speech as fallback |
| Brain | `StubBrainProvider` (canned, offline) | Codex app-server → Bedrock → Gemini |
| Speaking | macOS system voice (`SystemVoiceSpeechOutput`) | Sarvam Bulbul over WebSocket, system voice as fallback |
| Backend | `worker/` skeleton: `/health` + 501 stubs | Worker routes + Supabase auth |

### Cloudflare Worker (`worker/`)

The app never calls a provider directly with a key. Planned routes are listed
at the top of `worker/src/index.ts`. Every route except `/health` must be
authenticated (Supabase JWT) and rate-limited before any public build.

## Key files

| File | Lines | Purpose |
|------|-------|---------|
| `Luno/LunoApp.swift` | ~80 | Entry point. `CompanionAppDelegate` creates the menu bar panel, starts `CompanionManager`, handles `luno://` URLs, registers the login item (Release only). |
| `Luno/CompanionManager.swift` | ~660 | Central state machine: permissions, hotkey transitions, the response pipeline, pointing, transient overlay, onboarding hint. |
| `Luno/LunoBrain.swift` | ~120 | `LunoBrainProvider` protocol, `LunoBrainRouter` (priority-order fallback), `StubBrainProvider`. |
| `Luno/LunoSpeechOutput.swift` | ~100 | `LunoSpeechOutput` protocol and `SystemVoiceSpeechOutput` (AVSpeechSynthesizer). |
| `Luno/LunoTurnTimer.swift` | ~60 | Per-turn stage timing, logged under subsystem `in.luno.app`, category `latency`. |
| `Luno/MenuBarPanelManager.swift` | ~250 | Status item (crescent moon icon) and the floating panel lifecycle. |
| `Luno/CompanionPanelView.swift` | ~625 | Panel UI: intro copy, permissions, Start button, brain/voice/listening status, footer. |
| `Luno/OverlayWindow.swift` | ~820 | Cursor overlay: cursor following, welcome text, waveform, spinner, bezier flight to pointed elements, multi-monitor. |
| `Luno/CompanionResponseOverlay.swift` | ~220 | Response bubble and waveform views. |
| `Luno/CompanionScreenCaptureUtility.swift` | ~130 | Multi-display JPEG screenshots via ScreenCaptureKit. |
| `Luno/BuddyDictationManager.swift` | ~865 | Microphone capture, push-to-talk sessions, transcript finalization, audio levels. |
| `Luno/BuddyTranscriptionProvider.swift` | ~40 | STT provider protocol and factory (Apple Speech today). |
| `Luno/AppleSpeechTranscriptionProvider.swift` | ~150 | Apple Speech provider (fallback listener). |
| `Luno/BuddyAudioConversionSupport.swift` | ~110 | PCM16 conversion and WAV helpers. |
| `Luno/GlobalPushToTalkShortcutMonitor.swift` | ~145 | Listen-only CGEvent tap for the hotkey. |
| `Luno/WindowPositionManager.swift` | ~265 | Permission checks/prompts and window placement helpers. |
| `Luno/DesignSystem.swift` | ~880 | `DS` design tokens (colors, radii, styles). |
| `Luno/AppBundleConfiguration.swift` | ~30 | Reads values from the app's Info.plist. |
| `worker/src/index.ts` | ~55 | Cloudflare Worker skeleton. |

## Build & run

```bash
open Luno.xcodeproj
# Scheme: Luno · Signing & Capabilities: pick your own Team · ⌘R
```

- Pick a real signing team (a free Personal Team works). An unsigned or ad-hoc
  build gets a new identity on every build, so macOS keeps forgetting the
  Accessibility / Screen Recording / Microphone grants.
- Run the app from Xcode, not from the terminal. A terminal `xcodebuild` that
  writes to Xcode's DerivedData re-signs the app and can invalidate those grants.
  Agents may compile-check with
  `xcodebuild ... -derivedDataPath <scratch dir> CODE_SIGNING_ALLOWED=NO build`
  as long as they never launch that build.
- Latency logs: Xcode console, or Console.app filtered to subsystem `in.luno.app`.
- Known non-blocking warnings: `onChange(of:perform:)` deprecation in
  `OverlayWindow.swift`; Sendable warnings in `BuddyAudioConversionSupport.swift`
  (the AVAudioConverter input block runs synchronously, so they are false positives).

## Code style & conventions

### Naming

- Be as clear and specific as possible. Optimize for clarity over concision: a
  developer with zero context should understand a name on its own.
- No single-character names. Prefer `originalQuestionLastAnsweredDate` over `originalAnswered`.
- Pass arguments with the same names as the original variables.

### Clarity

- Clear beats clever. More lines are fine if they read better.
- Comments explain *why*, especially for AppKit bridging and concurrency workarounds.

### Swift / SwiftUI

- SwiftUI for all UI unless only AppKit can do it (e.g. `NSPanel`).
- UI state changes on the main actor; async/await everywhere.
- Every button shows a pointer cursor on hover; think through hover for every
  interactive element.
- New network clients stream and reuse one long-lived `URLSession` (creating and
  invalidating sessions per request corrupts the connection pool).

### Do not

- Re-add analytics, crash reporting, auto-update, or any third-party SDK without asking.
- Add features or refactors beyond the current prompt.
- Put user-facing copy, prompts or assets from Clicky/HeyClicky back into the app.

## Git workflow

- Commit after each prompt with an imperative, "why"-focused message.
- Remote `upstream` is the original open-source repo. Never push to it.
- Branch names: `feature/description` or `fix/description`. Don't force-push `main`.

## Keeping this file current

When you add, delete or substantially resize a file, change the architecture,
or change how to build, update this file in the same commit.
