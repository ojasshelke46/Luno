# Luno progress

_Last updated: 2026-11-29_

## Done

- **Base imported.** Cloned the MIT open-source Clicky repo (commit `e71105c`). The remote is renamed to `upstream` so nothing can be pushed to it.
- **Renamed to Luno everywhere.** Folder, Xcode project, target, shared scheme, test targets, product name, bundle id `in.luno.app`, URL scheme `luno://`, and all user-facing text.
- **Removed from the base:**
  - all Clicky/HeyClicky branding
  - PostHog analytics and its key, plus Sparkle auto-update and its feed URL and signing key
  - an email form that posted users' emails to the original author's FormSpark account
  - the hosted onboarding video, the music and sound effects, and third-party screenshots and photos
  - the original authors' Apple team IDs, the release script, and the old worker routes
- **New Luno app icon and crescent menu bar icon.** Both are drawn by us.
- **MIT notice kept** in `THIRD_PARTY_NOTICES.md`.
- **Swift 6 language mode.** The app and tests compile with no errors.
- **Pipeline interfaces with offline stubs:**
  - `LunoBrainRouter` with its priority-order fallback. Today it runs `StubBrainProvider`.
  - `LunoSpeechOutput`. Today it uses the macOS system voice.
  - Listening uses Apple Speech.
- **Per-turn latency log** (`LunoTurnTimer`) covers hotkey, recording, transcript, screenshots, first token, brain done and speech start.
- **Worker skeleton** (`luno-worker`): `/health` plus 501 stubs for the planned routes.
- **Unit tests added** for point-tag parsing and brain fallback. They compile but have not been run yet: run them with ⌘U.

## Next

1. Run on a real Mac from Xcode: confirm the menu bar icon, panel, permissions, hotkey and stub reply, and record the baseline latency numbers here.
2. Create the Cloudflare and Supabase accounts (needs your OK). Deploy the worker with auth on every route except `/health`.
3. Build the Sarvam realtime STT provider (`saaras:v3-realtime`, codemix) behind the worker, with Apple Speech as the fallback.
4. Stream Sarvam Bulbul TTS over WebSocket, speaking sentence by sentence while the brain streams, with the system voice as the fallback.
5. Brain providers: Codex app-server (the user's ChatGPT plan), then Bedrock, then Gemini through the worker. Write Luno's own system prompt with the `[POINT:…]` protocol.
6. Keep connections warm: pre-open the STT socket on hotkey down, and keep TLS to the worker alive.
7. Before the first public build: decide Luno's own license, ship `THIRD_PARTY_NOTICES.md` inside the app bundle, and set up our own update channel.

## Blockers / open questions

- **Accounts:** no Cloudflare, Supabase, Sarvam, AWS or Gemini accounts or keys yet. These need your go-ahead to create.
- **Codex app-server integration:** needs a design decision on how Luno finds and launches the user's Codex install and signs them in.
- **Luno's own license:** proprietary or open source. Not yet decided.
