# Feature matrix: HeyClicky vs open-source Clicky vs Luno

Source of HeyClicky features: [heyclicky-spec.md](heyclicky-spec.md) (section numbers in the § column).
"Open-source Clicky" means the MIT repo Luno was built from (commit `e71105c`).

**Prompt numbers** are the planned Luno build order. Prompts 1–2 are done; the rest are a proposal and can be reordered.

| # | Luno prompt (plan) |
|---|--------------------|
| 1 | Base import, rebrand, offline stubs (**done**) |
| 2 | HeyClicky behaviour spec + this matrix (**done**) |
| 3 | Backend: Cloudflare Worker + Supabase auth, `luno://` sign-in callback, Keychain token storage |
| 4 | Listening: Sarvam realtime STT (codemix) streamed, Apple Speech fallback |
| 5 | Speaking: Sarvam Bulbul over WebSocket, sentence-level streaming, system-voice fallback |
| 6 | Brain: Codex app-server (primary), Bedrock (backup), Gemini (last resort); Luno's own system prompt and pointing grammar; streamed response card |
| 7 | Always-on voice: VAD, turn gating, barge-in, Escape to interrupt |
| 8 | Annotations and drawing: target/hover/type/shape/highlight tags, drawing canvas, scroll-following |
| 9 | Walkthroughs: multi-step guides with speech↔drawing beat sync |
| 10 | Cards: pinned cards, place card, markdown viewer with tables |
| 11 | Notch panel and edge shelf, agent HUD |
| 12 | Agent jobs: Codex threads, approvals, steer/interrupt, job store, work folder |
| 13 | Browser extension and native-messaging host |
| 14 | App connections and custom MCP connectors, connection suggestions |
| 15 | Routines: scheduled jobs, sleep/offline catch-up |
| 16 | Dictation: system-wide insert, cleanup, correction learning |
| 17 | Document reading: frontmost document via Accessibility, folder access |
| 18 | Onboarding polish: guided permissions, drawn tour, plans and credits |

## Matrix

| HeyClicky feature | § | Open-source Clicky has it? | Luno prompt |
|-------------------|---|----------------------------|-------------|
| Menu bar app, floating panel | 1 | Yes | 1 (done) |
| Push-to-talk (hold modifier hotkey) | 2 | Yes (Control + Option, CGEvent tap) | 1 (done) |
| Streaming realtime voice session | 2 | No (record, then transcribe) | 4, 5 |
| Always-on voice with barge-in | 2 | No | 7 |
| Selectable voices / personalities | 2 | No (one ElevenLabs voice) | 5 |
| Escape to interrupt | 2 | No | 7 |
| `[POINT:x,y:label(:screenN)]` pointing | 3 | Yes | 1 (done) |
| Target ring (`TARGET`), hover, type-here, shapes, highlight | 3 | No | 8 |
| Images in replies (`IMAGES`) | 3 | No | 10 |
| On-screen drawing canvas, handwriting, captions | 4 | No | 8 |
| Annotations follow scrolling windows | 4 | No | 8 |
| User annotation sent as context | 4 | No | 8 |
| Ink notes (saved handwritten notes) | 4 | No | 8 |
| Drawing save and video export | 4 | No | 8 |
| Guided walkthroughs (multi-step) | 5 | No | 9 |
| Speech↔drawing beat sync | 5 | No | 9 |
| Follow-up text injection / clipboard handoff | 5 | No | 9 |
| Response card (streamed text near cursor) | 6 | Partial (text bubble beside cursor) | 6 |
| Pinned cards on screen edge | 6 | No | 10 |
| Place card (search, details, photos) | 6 | No | 10 |
| Table and markdown viewer (live reload) | 6 | No | 10 |
| Stock quote / image gallery in card | 6 | No | 10 |
| Notch panel with tabs and composer | 7 | No | 11 |
| Edge shelf with job rail | 7 | No | 11 |
| Agent HUD, cost per turn, attention sounds | 7 | No | 11 |
| Morning suggestions | 7 | No | 15 |
| Codex app-server agent threads | 8 | No | 6, 12 |
| Approvals for commands, file changes, permissions | 8 | No | 12 |
| Steer / interrupt a running agent | 8 | No | 12 |
| Job store, step watcher, work folder reports | 8 | No | 12 |
| Computer-use consent | 8 | No | 12 |
| Rate-limit display | 8 | No | 12 |
| Browser extension + native host (tool calls) | 9 | No | 13 |
| Multi-browser and profile support | 9 | No | 13 |
| Connector integrations (Gmail, Jira, Linear …) | 10 | No | 14 |
| Bundled skills (GitHub, Notion, Spotify …) | 10 | No | 14 |
| Custom MCP connectors with OAuth | 10 | No | 14 |
| Dwell-based connection suggestions | 10 | No | 14 |
| Routines (scheduled repeating jobs) | 11 | No | 15 |
| Sleep/offline routine catch-up | 11 | No | 15 |
| System-wide dictation into any app | 12 | No (dictation only feeds the assistant) | 16 |
| Dictation cleanup and correction learning | 12 | No | 16 |
| Clipboard fallback without Accessibility | 12 | No | 16 |
| Apple Speech provider | 12 | Yes | 1 (done, as fallback) |
| Read the frontmost document (`AXDocument`) | 13 | No | 17 |
| Desktop/Documents/Downloads access | 13 | No | 17 |
| Permission onboarding (mic, screen, accessibility) | 14 | Yes | 1 (done) |
| Guided permission coach, Automation permission | 14 | No | 18 |
| Animated onboarding tour | 14 | Partial (welcome text + video) | 18 |
| Account sign-in | 14 | No | 3 |
| Plans, credits, checkout, referrals | 14 | No | 18 (later) |
| Multi-monitor screenshots | — | Yes | 1 (done) |
| Keychain token storage | 15 | No | 3 |
| Local activity / app-usage timelines | 15 | No | 14 (only if suggestions need it; privacy review first) |
| Server-side memory and chat history | 15 | No | 3 (backend), 6 (use) |
| 18 UI languages | 1 | No | Not planned yet |
| Auto-update | 1 | Yes (Sparkle, removed from Luno) | Not planned yet (needs Luno's own feed and key) |
| Crash reporting / analytics | 1 | Yes (PostHog, removed from Luno) | Not planned yet (needs your decision) |

## Luno extras (not in HeyClicky)

| Feature | Luno prompt |
|---------|-------------|
| Codemix Indian-language speech (Sarvam) | 4 |
| Indian voices (Bulbul) | 5 |
| Bring-your-own ChatGPT plan as primary brain | 6 |
| Three-tier brain fallback with per-stage latency log | 6 |
