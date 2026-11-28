# HeyClicky 1.1.7 — behaviour spec (clean room)

**What this is:** a description of what HeyClicky *does*, written so Luno can match the behaviour without reusing any of HeyClicky's code, prompts, sounds, images, videos, keys or backend URLs. Read [CLAUDE.md](../CLAUDE.md) rule 1 before using it.

**What this is not:** a copy of anything. No decompiled code, prompt text, asset or secret appears here. Tag names in brackets (for example `POINT`) are quoted only because they are wire-format syntax; Luno should design its own protocol and may choose different names.

## How to read the tags

| Tag | Meaning |
|-----|---------|
| **observed** | Seen directly in the shipped artifact (a plist value, a file in the bundle, a class or field name, a literal string). Static only: nothing was executed. |
| **inferred** | Concluded from several observed facts (names, strings, file layout). Likely, but not proven. |
| **unknown** | Not determinable from static evidence. Would need running the app or a deeper engine. |

No item in this document comes from running HeyClicky. "Observed" never means "observed at runtime".

## Target and method

- Artifact: `~/Downloads/HeyClicky.dmg` (SHA-256 `8b1a05b4…37599`), mounted read-only. App bundle id `com.humansongs.clicky`, version 1.1.7 (build 76), minimum macOS 14.2.
- Tooling: REA 6.10.1 through its CLI (the MCP server was registered for Claude Code but not yet loaded in this session). No disassembler engine was installed, by choice, so there is **no decompilation and no pseudocode** behind any claim.
- String evidence uses Apple's `strings -a -n 6` because REA's string search needs a disassembler engine.

### Evidence index

REA Evidence (full IDs; reproduce with the listed `rea` command against the mounted app):

| ID | REA operation | Subject | Evidence ID |
|----|---------------|---------|-------------|
| R1 | `inspect-plist` | `Contents/Info.plist` | `ev_ecdc75193dc2eae98caf3ae77e7f32d0ffac6992d9bbf3d5b39a76f570e5b573` |
| R2 | `inspect-plist` | `Resources/ClickyBuildInfo.plist` | `ev_abfd9b059136deac5520039d9739f8a5737316070fcbc9acf8bb73ba5ebadc90` |
| R3 | `inspect-signature` | `MacOS/HeyClicky` | `ev_e5470574555fa08eee3963534d981025dc84df82885c9f4b215a60a1aad3dba2` |
| R4 | `inspect-signature` | `Helpers/ClickyBrowserHost` | `ev_b7d4206ec680e72b3f64c5d302be3d291800d13aa15c660f9a680670c3d3f420` |
| R5 | `inspect-signature` | `Helpers/clicky-harness` | `ev_438ba1ea1b567822e3f147d7dadd7b889e6874d536c943e581f7f5c2198dbbca` |
| R6 | `inspect-artifact` (inventory) | `Helpers/ClickyBrowserHost` | `ev_08db6402714d21b904fc0020640584790f21a4156ff83e2187e23c7043540e52` (inventory substep `ev_bacd86f9c23684e2268ea590c8cdd1e0ea186e15c175994f093768542ac35997`) |
| R7 | `inspect-native-dispatch-metadata` | `MacOS/HeyClicky` (arm64) — 1,357 ObjC/Swift classes, 4,855 ivars, 3,803 method implementations | `ev_2f12162dbb464d991534157fe305796261c6b843bab5715a8124101e18014d63` |
| R8 | `inspect-artifact` | `Helpers/clicky-harness` | *none — failed:* "Bun standalone module graph layout is unsupported: multiple embedded graphs were located" |

Local string and inventory evidence (not REA records; reproducible with the command shown):

| ID | Command | Subject SHA-256 |
|----|---------|-----------------|
| S1 | `strings -a -n 6 Contents/MacOS/HeyClicky` | `ff825ecc564af8d888c4b37bd5d19847dc61e7361967237fa5355ea931a8a539` |
| S2 | `strings -a -n 6 Contents/Helpers/ClickyBrowserHost` | `0a0ad0ef870cebe0eb0ebf80fc3a1cc40c8b778a613cb6549f87ef888c6ec6f3` |
| S3 | `strings -a -n 6 Contents/Helpers/clicky-harness` | `42738cd0406acff30801649778d8b9f7ac4ea69f97da5bb20cddf21b188a0a3b` |
| S4 | `ls -R Contents/Resources` (218 entries) and reading resource text files | per-file |

Citations below look like `R7: ClickyJobStore` (a class name in R7) or `S1: "/brain/turn"` (a literal in S1).

---

## 1. App shape

- **observed** — Menu-bar-only app (`LSUIElement = true`), 18 localizations, Sparkle auto-update checking hourly, Sentry crash reporting, PostHog analytics. *R1*
- **observed** — Three executables: the main app, `ClickyBrowserHost` (≈225 KB) and `clicky-harness` (≈136 MB). All signed with Developer ID team `2UDAY4J48G`, hardened runtime. *R3, R4, R5*
- **observed** — The harness has JIT and unsigned-executable-memory entitlements and contains Bun runtime markers (`BUN_WORKER_*`, `bun.com`). *R5, S3*
- **inferred** — `clicky-harness` is a Bun-compiled JavaScript agent runtime that the app launches as a child process and talks to over a pipe (`R7: AgentHarnessRunnerProcess` has `process`, `stdinPipe`, `endpoint`). *R5, R7, S3*
- **observed** — Build metadata names an internal branch and commit; source paths in strings show the app grew from the same codebase as the open-source Clicky project. *R2, S1*

## 2. Voice: push-to-talk vs always-on

- **observed** — A global push-to-talk monitor exists, using a CGEvent tap that watches modifier keys and mouse events. *R7: GlobalPushToTalkShortcutMonitor; S1: push-to-talk event-tap log strings*
- **observed** — A separate realtime voice path exists with a flag for always-on mode. *R7: RealtimeVoiceController (`isAlwaysOnEnabled`), RealtimeVoiceClient, RealtimeDuplexAudioEngine, RealtimeMicrophoneCapture, RealtimePlayer*
- **inferred** — Always-on mode keeps a full-duplex audio session open. It detects speech start, gates each turn before committing it, discards non-speech, and lets the user interrupt (barge in) while the assistant is speaking. After a reply it waits for things to settle before listening again. *S1: "always-on" commit/discard/barge-in/settle log strings*
- **inferred** — Realtime sessions are brokered by the HeyClicky backend: there are session, turn, speak and warmup endpoints, and the voice model family is OpenAI realtime (`gpt-realtime`) with ten preview voices. A second voice family (Gemini TTS, about 30 preview voices) is also bundled. *S1: "/agent/realtime/session", "/agent/realtime/turn", "/agent/realtime/speak", "/agent/realtime/warmup", "gpt-realtime"; S4: realtime-voice-preview-*.mp3, gemini-voice-preview-*.mp3*
- **observed** — A user-selectable voice "personality" list exists (bright, bubbly, cheerful, expert, fun, gentle, kid, polished, smooth, techy, and others). *S4: voice-preview-*.mp3*
- **observed** — Pressing Escape interrupts. *S1: "escape-interrupt-tap" queue label*
- **unknown** — The exact default hotkey and whether always-on is on by default.

## 3. Pointing tag format

- **observed** — The reply text carries inline coordinate tags that the app strips before speaking. Literal templates in the binary:
  - `[POINT:x,y:label]` and `[POINT:none]` (same shape as open-source Clicky, plus an optional screen suffix, per the parser pattern) *S1*
  - `[TARGET:x,y,r:label]` — a point with a radius *S1*
  - `[HOVER:x,y,r:label]` *S1*
  - `[TYPE:x,y…]` — a location to type into *S1*
  - `[SHAPE:circle:cx,cy;ex,ey:label]`, `[SHAPE:arrow…]`, `[SHAPE:curve…]` *S1*
  - `[HIGHLIGHT]`, `[IMAGES:…]`, `[DONE]` *S1*
- **inferred** — `TARGET` drives a pulsing ring around a click target and `GuidedClickTargetScroll` scrolls the target into view; `HOVER` is a non-click indication; `TYPE` marks a text field for the user (or the agent) to type into. *R7: GuidedTargetPulseLayerView, GuidedClickTargetScroll, DetachedCursorClickCatcherView*
- **inferred** — Coordinates are in screenshot pixel space and mapped to screen points, as in open-source Clicky. *S1 parser pattern; open-source lineage*
- **unknown** — The full grammar of `IMAGES`, `TYPE` and `HIGHLIGHT` arguments.

## 4. Drawing and annotations

- **observed** — A full on-screen drawing system: canvas, pen cursor, live and native caption rendering, text shaping, "turbulence" (hand-drawn wobble), scroll following, a 3D stage, photo loading, an action-button panel, recent drawings, a save offer and video recording of a drawing. *R7: ScreenDrawingCanvas, ScreenDrawingPenCursorController, ScreenDrawingLiveCaption, ScreenDrawingTextShaper, ScreenDrawingTurbulence, ScreenDrawingScrollFollower/Watcher, ScreenDrawing3DStage, ScreenDrawingPhotoLoader, ClickyRecentDrawings, ClickyDrawingSaveOffer, ClickyDrawingVideoRecorder*
- **observed** — Bundled JavaScript drawing engines plus handwriting and sans fonts. *S4: clicky-draw-engine.js, clicky-draw-native.js, clicky-draw-pieces.js, clicky-three.js, clicky-three-parts.js, ClickyDraw-*.ttf*
- **observed** — A large set of tactile sound effects per drawing action (pen flick, highlighter, sticky press, tape, stamp, paper crumple, eraser, photo drop, and more). *S4: *.wav*
- **inferred** — Drawings follow the window being annotated when it scrolls, so annotations stay attached to content. *R7: ScreenDrawingScrollWatcher (`WatchedWindow`), ScreenDrawingScrollFollower*
- **inferred** — A separate "ink" notes system persists handwritten notes and actions. *R7: ClickyInkNoteStore, ClickyInkActionsStore, ClickyInkNotePages; S1: "ink.write", "ink.actions.write" queue labels*
- **inferred** — The user can annotate too (a gesture or drawing sent with the next turn as context). *R7: RealtimeVoiceController (`lastSubmittedAnnotationGesture`, `lastSubmittedAnnotationElements`)*

## 5. Walkthroughs

- **observed** — Guided, multi-step walkthroughs exist, with step tracking and a "step away" state. *R7: ClickyLiveSteps (`_steps`, `_plans`), RealtimeWalkthroughSync; S1: "Guided walkthrough step-away"*
- **inferred** — Spoken narration and on-screen drawing are synchronised beat by beat: drawing starts slightly ahead of the matching words, and later beats wait for earlier ones. *R7: RealtimeWalkthroughSync (`beatFractions`, `drawLeadFraction`, `playbackFraction`, `reachWaiters`, `finishWaiters`)*
- **inferred** — After a walkthrough step the app can hand a follow-up to the user's focused app by injecting text, falling back to the clipboard. *S1: "guided follow-up text injection", "clipboard handoff"*
- **unknown** — How a walkthrough decides a step is complete (clicked target, screen change, or user confirmation).

## 6. Cards: response, pinned, place, table, markdown

- **observed** — **Response card**: a floating card near the cursor showing streamed reply text with a status, an image gallery, places and a stock quote. *R7: ResponseCardViewModel (`_displayedText`, `_status`, `_galleryImages`, `_places`, `_stockQuote`), ResponseCardOverlayManager*
- **observed** — **Pinned cards**: cards can be pinned to the screen edge, stacked, expanded one at a time, and opened in a viewer. *R7: ScreenDrawingPinnedCards (`cards`, `expandedCardID`, `viewer`), ClickyEdgeShelfPins, ClickyEdgePinTransitions*
- **observed** — **Place card**: place search, a place detail overlay, and a photo strip. *R7: PlaceSearchAPI, PlaceDetailViewModel, PlaceDetailOverlayManager; S1: "PlaceCardView", "InlinePlacePhotoStrip"*
- **observed** — **Table and markdown**: a native markdown viewer with tables, quotes, copy blocks, animated images, selectable text and a file watcher for live reload. *R7: MarkdownViewer* classes (TableContent, TableAttachmentCell, QuotePlateBlock, CopyBlock, FileWatcher, DocumentModel)*
- **inferred** — Markdown documents the agent writes on disk are rendered live as they change. *R7: MarkdownViewerFileWatcher; NotchAgentPeekFileIndex*
- **unknown** — Which provider backs place search (no place-API host appears in the app; it likely goes through the HeyClicky backend).

## 7. Notch UI and agent HUD

- **observed** — A notch-anchored panel that expands and collapses, has tabs (chat, document, settings), a resizable chat, a composer with attachments, glow and activity indicators, countdown and dwell rings, and a hover ticker. *R7: NotchPanel, NotchPresenter, NotchWindowManager, ClickyNotchTabs (`_selected`, `_documentPath`, `composerDraftText`, `composerDraftAttachmentURLs`, `_settingsSection`), NotchChatSizeStore, NotchCornerGlowLayerView, NotchActivityIndicatorLayerView, NotchCountdownRingLayerView, NotchDwellRingLayerView*
- **observed** — An "edge shelf" (a tucked tab along the screen edge) shows running jobs and pinned items, with hover, a focused deck index, and an expanded state. *R7: ClickyEdgeShelfModel (`_isOpen`, `_shownJobRailKey`, `_isTabTucked`, `_deckFocusIndex`, `_isNotchExpanded`), ClickyEdgeShelfController/Panel/Geometry*
- **inferred** — The notch hides itself for full-screen apps and can shrink to a floating sliver. *R7: NotchPanelViewState (`_isSuppressedForFullscreen`, `_isFloatingSliver`, `_showsWorkingGlow`)*
- **observed** — Agent HUD pieces: a paywall HUD for agents, cost tracking per agent turn, launch timing logs, and a "needs you" sound for agent attention. *R7: AgentPaywallHUDManager, ClickyAgentTurnCostLedger, AgentLaunchTimingLog; S4: agent-launch.wav, agent-done.wav, agent-needs-you.wav, agent-close.wav*
- **observed** — A morning-suggestions surface lives in the notch. *S1: "NotchMorningSuggestionsSurface" source path*

## 8. Agent job lifecycle

- **observed** — Agent work runs through the Codex app-server protocol. The app manages a Codex process and a protocol client, and uses these JSON-RPC methods: `thread/start|resume|read|list|archive|unsubscribe|compacted|closed`, `turn/start|steer|interrupt|completed|plan/updated`, `item/started|completed`, `item/agentMessage/delta`, `item/reasoning/summaryTextDelta`, `item/commandExecution/outputDelta|requestApproval`, `item/fileChange/outputDelta|patchUpdated|requestApproval`, `item/permissions/requestApproval`, `account/login/start`, `account/rateLimits/updated`, `thread/tokenUsage/updated`. *R7: CodexProcessManager, CodexProtocolClient, CodexAgentSession; S1*
- **inferred** — Lifecycle: create a thread → start a turn → stream plan, thinking, commentary, tool steps, file patches and command output → stop on approval requests (commands, file changes, permissions) for the user → turn completes → job marked done; the user can steer or interrupt mid-turn. *R7: CodexAgentSession callbacks (`onTaskPlanUpdated`, `onTaskThinking`, `onTaskToolStep`, `onTaskFilePatchStreaming`, `onTaskComputerUse`, `onTurnCompleted`, `onAllTasksEnded`); S1 method list*
- **observed** — Jobs are stored and watched for step completion; a job may be linked to a routine. *R7: ClickyJobStore (`_jobs`, `jobIDsWithRoutines`), ClickyJobStepWatcher (`jobIDsSeenNotDone`, `jobIDsContinued`)*
- **observed** — Each job writes run reports and an index into a work folder on disk. *R7: ClickyWorkFolderFiles (`lastWrittenRunsBlockByJobID`, `lastIndexLinesByPath`); S1: "Application Support/HeyClicky/projects"*
- **inferred** — A separate in-house harness (the Bun helper) exposes session tools to the model: spawn, send, yield, interrupt and answer a pending request. *S1: "sessions_spawn", "sessions_send", "sessions_yield", "sessions_interrupt", "sessions_answer_request"*
- **observed** — A computer-use consent step exists before the agent drives the Mac. *R7: ClickyTakeOverConsentCard; S1: "/continue-after-computer-use-consent"*
- **observed** — Codex rate-limit percentage is surfaced to the UI. *R7: CodexAgentSession (`_codexRateLimitPercent`)*

## 9. Browser extension protocol

- **observed** — A Chromium extension with a fixed ID (`bphdnlcghkpiaoiplkhfofpfboddahce`), a setup page, and a native helper. *S4: ClickyBrowserExtensionID.txt, ClickyBrowserSetup.html; R6*
- **observed** — The native helper reads a `connection.json`, sends an `Authorization: Bearer` header, and speaks JSON-RPC with `method: "tools/call"`, `params.name` and `params.arguments`. It also handles `openApp`, profile and browser selection, and deep-links to `heyclicky://settings/browser`. *S2*
- **inferred** — The extension talks to `ClickyBrowserHost` through Chrome native messaging. The host forwards MCP-style tool calls to a local server inside the main app, authenticated with a bearer token from `connection.json`. *S2; R7: ClickyBrowserBridge (`server`, `peers`, `peerBrowsers`, `peerExtensions`, `_profiles`, `_selectedProfile`, `_isAwaitingExtension`)*
- **observed** — Supported browsers include Chrome, Arc, Brave, Chromium, Edge and Vivaldi; Firefox profiles are referenced too. *S1: "Application Support/{Google, Arc, BraveSoftware, Chromium, Microsoft Edge, Vivaldi, Firefox}"*
- **observed** — A bundled skill teaches the agent browser use: tabs, batching, confirmations, files, safety and troubleshooting. *S4: ClickyBundledSkills/clicky-browser/*
- **unknown** — The local transport between `ClickyBrowserHost` and the app (Unix socket, loopback port, or other).

## 10. App connections

- **observed** — Connector skills ship for ClickUp, Dropbox, Gmail, Google Docs, Google Tasks, HubSpot, Jira, Linear, Microsoft Teams, Outlook and Salesforce. *S4: ClickyIntegrationSkills/*
- **observed** — More knowledge skills ship for Airtable, Apple Notes, Apple Reminders, Blender, Claude Code, Codex, Excalidraw, Find My, GitHub (auth, code review, issues, PRs, repos), Google Workspace, iMessage, Linear, Maps, Notion, Obsidian, OCR and documents, Polymarket, PowerPoint, Spotify and YouTube. *S4: *.md*
- **inferred** — Third-party account linking goes through Composio, brokered by the HeyClicky backend. *S1: "/agent/composio/session", "/agent/integrations"; S3: "composio"*
- **observed** — Users can add custom connectors (MCP servers) with their own OAuth callback; drafts are saved. *R7: HomeSpaceCustomConnectorDraftStore; S1: "custom-connector-oauth-callback", "config/mcpServer/reload"*
- **inferred** — The app watches which app the user dwells in and suggests the matching connection or skill. *R7: IntegrationSuggestionMonitor (`cumulativeDwellSecondsByToolkit`, `cumulativeLearningDwellSecondsBySkillID`)*

## 11. Routines

- **observed** — Routines exist: named, repeating jobs with an id and a schedule. *S1: "routine_id", routine strings; R7: ClickyJobStore (`jobIDsWithRoutines`)*
- **inferred** — Schedules are stored server-side (cron) and run by the agent. Routines that fall due while the Mac is asleep or offline are held, then run after wake or reconnect. *S1: "/agent/cron/list", "/run-now", "due routine(s) now waiting for the internet", "holding … until the wake settle runs"; R7: ClickyRoutineNetworkObserver, ClickyRoutineFullWakeObserver*
- **inferred** — A routine's results show what changed since its last run. *S1 routine strings*
- **unknown** — Whether routines can run while the app is quit.

## 12. Dictation

- **observed** — System-wide dictation separate from talking to the assistant: a controller, a transcription client, a realtime transcriber, warm streaming, a correction learner, and a transcript archive. *R7: ClickyDictationController, DictationTranscriptionClient, DictationGeminiTranscriber, DictationCorrectionLearner, DictationAnnouncementManager; S1: "dictation.transcript-archive"*
- **observed** — Backend endpoints for transcription, cleanup and a short-lived Gemini token. *S1: "/v2/dictation/transcribe", "/v2/dictation/cleanup", "/v2/dictation/gemini-token"*
- **observed** — Text is inserted into the focused app via Accessibility; without that permission it is copied to the clipboard instead. *S1: Accessibility/clipboard fallback strings; R7: ClickyDictationController (`onDictationCopiedToClipboard`)*
- **inferred** — The app learns user-specific word corrections by watching edits after insertion. *R7: DictationCorrectionLearner (`observationTask`), ClickyDictationController (`onLearnedDictationWord`)*
- **observed** — Apple Speech remains as a provider. *R7: AppleSpeechTranscriptionProvider*

## 13. Document reading

- **observed** — Folder-access usage descriptions for Desktop, Documents and Downloads, explaining that the app reads the document being viewed so it can answer about the whole file. *R1*
- **observed** — It reads the frontmost window's document path through Accessibility (`AXDocument`). *S1: "AXDocument"*
- **inferred** — On a turn, the active document's path is resolved, its full content extracted, and sent as context. Markdown output opens in a document tab in the notch. *R7: RealtimeVoiceController (`lastSubmittedActiveDocumentReference`, `activeDocumentContextExtrac…`), ClickyNotchTabs (`_documentPath`, `documentThreadID`)*
- **observed** — An OCR-and-documents skill ships. *S4: ocr-and-documents.md*
- **unknown** — Which file types are parsed natively (PDF, DOCX, others) versus handed to the model.

## 14. Onboarding and permissions

- **observed** — Permissions requested: Microphone, Screen Recording (with the ScreenCaptureKit picker), Speech Recognition, Desktop/Documents/Downloads folder access, Accessibility, and Automation (Apple Events), and camera via entitlement. *R1, R3; S1: Accessibility and Automation strings; R7: AgentPermissionInspector*
- **observed** — A guided permission flow: a coordinator, a per-permission guide view, a premium guide assistant, and "drag the app into the Accessibility list" coaching. *R7: PermissionFlowCoordinator, PermissionGuideViewModel, PremiumPermissionGuideAssistant; S1*
- **observed** — Onboarding includes an animated "drawn" tour of the notch, a drive demo that points at targets, intro and paywall videos (local MP4s plus streaming from Mux), a tutorial window with a mic level meter, and a skip win-back popover. *R7: DrawnOnboardingNotchShowcase, OnboardingDriveDemo, OnboardingTutorialWindowManager, OnboardingSkipWinBackPopover; S4: onboarding-intro-v2.mp4, paywall-intro-v2.mp4; S1: "stream.mux.com"*
- **observed** — Sign-in via Supabase, with the callback returning through the `clicky://` / `heyclicky://` URL schemes. *R1: CFBundleURLTypes, SupabaseURL; R7: SupabaseAuthManager*
- **observed** — Paid plans, credits, checkout, billing portal, a starter plan and referrals. *S1: "/billing/checkout", "/billing/portal", "/billing/credits/reset", "/onboarding/starter-plan", "/me/referral", "/me/credits/switch"*

## 15. What is stored locally

- **observed** — Auth tokens (access and refresh) are kept in the Keychain, with cleanup on sign-out. *R7: SupabaseAuthManager (`accessToken`, `refreshToken`); S1: "ClickyKeychainStore", keychain log strings*
- **observed** — `~/Library/Application Support/HeyClicky/` (and a legacy `Clicky/`) holds `projects/` (agent work folders), `BrowserBridge/`, `Drive/`, and the Chrome extension copy. *S1*
- **observed** — SQLite timelines of activity and app usage: `activity-timeline.sqlite`, `app-usage-timeline.sqlite`. *S1*
- **observed** — A file-backed analytics queue (PostHog) and an `events.jsonl` event log. *R7: PostHog.PostHogFileBackedQueue; S1: "events.jsonl", "queue.plist"*
- **observed** — Ink notes, drawing actions, recent drawings, lessons, live notes, usage nudges, voice previews, chat size, and a home-space document and markdown cache. *R7: ClickyInkNoteStore, ClickyInkActionsStore, ClickyRecentDrawings, ClickyLessonStore, ClickyLiveNoteStore, ClickyUsageNudgeStore, VoicePreviewStore, NotchChatSizeStore, HomeSpace* caches*
- **observed** — A dictation transcript archive. *S1: "dictation.transcript-archive"*
- **inferred** — The assistant's long-term memory and companion history live on the server, not locally. *S1: "/me/memory", "/me/memory/save", "/me/companion-history"; R7: HeyClickyConversationHistory loads earlier messages over the network*
- **observed** — Some private locations (keys, keychains, browser profiles, app settings) are excluded from upload. *S1*

## 16. Network hosts

Presence of a host string does not prove the app contacts it. Status below is per host.

**First-party**

| Host | Status | Evidence |
|------|--------|----------|
| `api.heyclicky.com` | **observed** as `WorkerBaseURL` and `CodexWorkerBaseURL`; **inferred** base for every relative endpoint listed in §2, §8, §10–§14 | R1, S1 |
| `heyclicky.com`, `team.heyclicky.com` | **observed** strings; **inferred** web links | S1 |
| `heyclicky.canny.io` | **observed**; **inferred** feedback board link | S1 |
| `mrpvynsdsnimuisyhkow.supabase.co` | **observed** as `SupabaseURL`; **inferred** auth | R1, S1 |
| `farzaa.github.io` | **observed** as Sparkle `SUFeedURL` (update feed) | R1 |

**Model providers**

| Host | Status | Evidence |
|------|--------|----------|
| `api.anthropic.com` | **observed** as `AnthropicMessagesURL` | R1 |
| `api.openai.com` | **observed** as `OpenAIChatCompletionsURL`, also in harness | R1, S1, S3 |
| `generativelanguage.googleapis.com` | **observed**; **inferred** Gemini transcription/TTS | S1 |
| `api.search.brave.com` | **observed** in harness; **inferred** web search tool | S3 |

**Telemetry and media**

| Host | Status | Evidence |
|------|--------|----------|
| `us.i.posthog.com`, `us-assets.i.posthog.com` (EU variants also present) | **observed** analytics | R1, S1 |
| `o4511254886154240.ingest.us.sentry.io` | **observed** crash reporting | R1 |
| `stream.mux.com` | **observed**; **inferred** onboarding video streaming | S1 |
| `icons.duckduckgo.com` | **observed**; **inferred** site favicons | S1 |
| `chromewebstore.google.com` | **observed**; **inferred** extension install link | S1 |

**Integration APIs** (from bundled skills; called by the agent when a connection is used)

`api.github.com`, `uploads.github.com`, `api.linear.app`, `api.airtable.com`, `api.notion.com`, `open.spotify.com`, `mcp.facebook.com`, `codex-deploy-skills.vercel.sh` — **observed** in S1/S4; **inferred** agent-initiated. Spotify search and Google Calendar go through backend proxies (`/agent/realtime/spotify/search`, `/agent/realtime/google-calendar/events`). *S1*

**Not service hosts** — `x.com`, `www.nytimes.com`, `www.spacex.com`, `www.reddit.com`, `stackoverflow.com`, `ptable.com`, `www.bhphotovideo.com`, `bitcoin.org`, `mail.google.com`, `meet.google.com`, `chat.whatsapp.com`, `mail.zoho.eu`, `www.google.com`, `mcp.example.com`: **inferred** to be examples, demos or app-recognition patterns. *S1*

The helper's own certificate-authority, npm and Bun hosts are runtime internals, not app behaviour. *S3*

## Open questions (need runtime observation)

1. Default hotkey, and whether always-on starts on by default.
2. The transport between `ClickyBrowserHost` and the app.
3. Which document formats are parsed locally.
4. How walkthrough steps are confirmed complete.
5. The place-search provider.
6. Whether routines run while the app is quit.
7. The internal layout of `clicky-harness` (REA cannot unpack multi-graph Bun executables; R8).
