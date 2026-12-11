# Luno — Agent Instructions

<!-- Single source of truth for every AI coding agent. AGENTS.md is a symlink to this file. -->

Luno is a native macOS menu bar AI buddy that lives next to the cursor. Hold a
hotkey, speak, and Luno answers out loud and can point at things on screen.
It started as a college OJT project and is being built as a startup product.
Goal: match HeyClicky's features, then go beyond them.

Read [AI_DISCUSSION.md](AI_DISCUSSION.md) at session start. Record your scope there before editing and leave the result, checks and open work for the other agent at handoff.

## Permanent rules

These rules apply to every change, by every agent, in every session.

1. **Clean room.** We may study HeyClicky's *behaviour* (what it does, how it
   feels, timings we can observe). We never copy its decompiled code, prompts,
   sounds, images, videos, backend URLs or keys. The MIT-licensed open-source
   Clicky repo is our base and is credited in `THIRD_PARTY_NOTICES.md`; its
   branding, analytics, assets and backend URLs have been removed and must not
   come back.
2. **No secrets in the app.** Every key lives on our Cloudflare Worker as a
   secret (`npx wrangler secret put`). The app binary, Info.plist, and repo
   contain no API keys or tokens. The app knows only the public Worker URL
   (which answers signed-in users only); it never holds the Supabase URL or
   key. `worker/.dev.vars` is git-ignored. `scripts/check-secrets.sh` runs as
   a pre-commit hook and must pass.
3. **Stack.** Do not swap a component without asking.
   - App: Swift 6 (language mode 6) + SwiftUI/AppKit, macOS 14.2+
   - Listening: Sarvam realtime speech-to-text (`saaras:v3-realtime`, codemix mode)
   - Speaking: Sarvam Bulbul TTS over WebSocket
   - Brain, in priority order: the user's ChatGPT plan via the Codex app-server
     (primary) → Claude on AWS Bedrock (backup) → Gemini free tier (last resort)
   - Backend: Cloudflare Worker + Supabase
   - Fallbacks: Apple Speech framework (listening). Speaking has none: **Sarvam is the only voice. No fallback voice, ever.** When Sarvam can't speak, Luno retries it twice, then stays silent with the words on screen. No AVSpeechSynthesizer, NSSpeechSynthesizer, `say` or ElevenLabs speech in the app (a unit test checks); ElevenLabs may only make sound-effect and music files.
4. **Latency matters most.** Stream everything (audio in, tokens, audio out),
   keep connections warm, and log the timing of every stage. Every push-to-talk
   turn is timed by `LunoTurnTimer`; new pipeline stages must add a `mark(...)`.
5. **Commit after each prompt.** Keep `docs/PROGRESS.md` updated with what is
   done, what is next, and blockers.
6. **Fix classes, not examples.** Every bug report describes one instance of
   a general failure. Name the general failure, fix the mechanism behind it,
   and add tests for the whole class with at least 10 varied cases (different
   sites, apps, products, languages, phrasings). Never special case a product
   name, website, app name or phrase in agent logic. A grep for product or
   site names in `Agents/`, `Brain/` and `Tools/` (here: `Luno/Agent`,
   `Luno/Planner`, `Luno/Capabilities`, `Luno/ComputerControl`, `Luno/Apps`,
   `browser-extension`) must find only test fixtures and config lists
   (`Luno/Config`). `scripts/check-hardcoded-names.sh` enforces it in the
   pre-commit hook and in CI (`.github/workflows/checks.yml`).
7. **Ask first** before installing anything system-wide (Homebrew packages,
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
- **Dictation** uses a separate registered Carbon hotkey, Control + Shift + Space. It shares the existing dictation manager and transcriber, skips screenshots, and optionally applies fast-lane grammar cleanup with local restoration of private spans. Cmd+V targets the original focused app. Pasteboard representations are restored unless another copy took ownership.
- **Privacy shield** inspects each captured display at native resolution, reads secure AX roles and bounds, and uses local Vision OCR for credential patterns. Only `ShieldedJPEG` can enter a brain request. Only secure fields that AX reports are blurred wholesale. Masking whole windows whose AX tree was slow or lazy made VS Code, Cursor, ChatGPT, System Settings and much of Chrome unreadable. A secure field in such a window still shows bullets, which OCR blurs. OCR blurs only the matched words. Bare numbers under 6 digits, URLs, paths and emails stay readable; shorter codes are caught next to an OTP/code/password label. If the shield cannot finish, the brain receives text only. Providers record protected input at dispatch, including Worker retries. **What Luno sent** shows up to 20 requests under Application Support/Luno/Sent requests and supports individual and bulk deletion.
- **Pipeline for one turn** (`CompanionManager`):
  hotkey down → record, capture all displays as labeled JPEGs (up to 1280 px),
  and pre-open the first available provider concurrently. Hotkey up → final
  transcript → stream the voice reply → start pointing → queue sentences.
- **Brain**: `LLMProvider` is implemented by `CodexProvider`,
  `BedrockClaudeProvider` and `GeminiProvider`. Brain settings persist their
  order and start managed ChatGPT browser login through the local Codex
  app-server. Codex owns the credentials. Voice uses ephemeral read-only
  threads, a catalog-selected vision model and low effort. Background
  agents use their own app-server (see below). Worker providers reuse `BackendClient` and authenticated SSE.
- **Pointing**: replies begin with `[POINT:x,y:label:screenN]` or
  `[POINT:none]`. `PointingStreamParser` emits the target at the closing
  bracket. The overlay maps the labeled JPEG's top-left pixels to AppKit
  display points and may snap to an Accessibility element. `VisualReplyParser`
  sends only prose to speech. A trailing `[CARD]` introduces the Markdown card body.
- **Drawing is not pointing.** It is ink on a transparent overlay and works on
  any pixel (images, PDFs, videos, code, empty space); it never touches
  Accessibility, computer control or safety tiers. Records stream after the
  header: `[DRAW:shape:screenN:x1,y1:x2,y2|options]` (arrow, curve, double,
  circle, box, underline, highlight, bracket), `label:…:x,y:text|to=x2,y2`,
  `badge:…:x,y:3`, `pulse:…:x,y` and `path:…:x,y;x,y;…`. Options: `color=`
  yellow/pink/cyan/green/red, `bend=`, `thick`, `dashed`, `for=` what it
  marks. A mark with `for=` is grounded (`Drawing/DrawingGrounder.swift`):
  snapped to an on-device OCR box that names it, otherwise a precision pass
  asks the brain for the exact point in a shielded full-resolution crop. All
  coordinate maps live in `Drawing/DrawingGeometry.swift`.
- **Teaching mode**: a spoken answer's drawings belong to the sentence being
  written when they arrive and appear when that sentence starts playing
  (with Sarvam, or at reading pace when Luno is silent); earlier steps dim to
  40%. Afterwards "next", "again", "slower", "clear" and "explain this part"
  (the mouse picks the part) work on that explanation (`TeachingMode.swift`,
  `CompanionManager+Teaching.swift`).
- **Drawing and ink** use a second transparent window on each annotated display
  so marks outlive transient cursor animations. Marks follow their window
  (`DrawingAnchors`); when it scrolls, changes title or closes they fade and a
  "Redraw?" button asks again on a fresh screenshot. Control + Shift + D toggles
  hand ink. Save ink note exports a vector PDF with one page per inked display.
  Escape and the next question clear freehand and model drawings. Luno's own
  marks also go when another app becomes active or 45 s after the explanation
  ends (walkthrough steps keep theirs until the next step); hand ink stays.
  The refusal guard holds back "nothing to draw on / only buttons" replies and
  asks again with drawing forced.
- **Cards** appear near the cursor for long or structured answers. Pin moves a
  card to that display’s scrollable stack for the current app session. Short
  spoken summaries and detailed card contents both enter turn history.
- **Pointing snap** (`PointingTargetRefiner`): as soon as the cursor starts
  flying to the raw point, Luno reads the frontmost app's Accessibility
  elements near it (read only, off the main actor, time-boxed) and runs Vision
  OCR on a native-resolution crop (from the key-down's cached
  ScreenCaptureKit filter). `PointSnapper` moves the target to the centre of
  the nearest element whose text or role matches the label within 80 pt, or
  keeps the raw point. Within 500 ms, the bezier arc bends to the snapped
  point; after landing, it makes a short hop. Raw vs snapped coordinates are
  logged as `point_snapped` and in Console category `pointing`. Accessibility
  is explained in an alert before macOS's prompt (hotkey + snapping).
- **Guided walkthroughs** (`WalkthroughSession`): a lesson pack (JSON in
  `~/Library/Application Support/Luno/lessons`, format in
  `docs/lesson-packs.md`) or a brain-written plan is shown one step at a time
  as a normal voice turn (point, draw, speak, command card). After each step a
  fresh screenshot goes to the voice lane with a DONE/NOT_DONE check prompt:
  immediately, ~1 s after any click/key (a global monitor that keeps only
  timestamps), or on a slow poll if the screen changed. Done advances; a failed
  attempt is rephrased (max 3 per step). "next/back/stop/repeat/save guide"
  (with Hinglish forms) are routed before the brain; other questions get the
  step as context. The session talks to the app only via `WalkthroughHost`
  (implemented by `CompanionManager`). Each step is kept in a
  `WalkthroughRecord`; `TutorialExporter` saves it as an annotated PDF + HTML
  guide in `~/Documents/Luno Guides/`. Stages: `walkthrough_command`,
  `walkthrough_step`, `walkthrough_check`.
- **Background agents** (`AgentCenter`, slow lane): "Luno agent, …" (or
  the sparkles button on an answer card) starts a job on a *second* Codex
  app-server process (`CodexAppServer.Configuration.agent`: shell + live web
  search on, plugins and apps off; the only MCP server is Luno's
  `luno_apps`, added per job when apps are connected). Each job is one ephemeral thread
  with `cwd` = `~/Library/Application Support/Luno/jobs/<id>/` (output/,
  tmp/, report.md, memory.md, job.json; `WORK.md` indexes all jobs),
  `workspace-write` sandbox limited to that folder with no network, approval
  policy `on-request`, effort medium and Luno's `AgentInstructions` as
  developer instructions (no invented facts; ask before deleting, sending
  or spending; deliverables in output/). Luno's dynamic tools: `render_pdf`
  (WebKit → A4 PDF in-app, `AgentPDFRenderer`) and `ask_user`. Codex
  approvals, permission requests, user-input questions and `ask_user` set the
  job to *needs you*: the HUD (`AgentHUD`, top right, many jobs) pulses, the
  knock sound plays and Luno speaks one line when it's free. Done jobs play
  the done sound and become result cards with Open/Show buttons. Sounds are
  synthesized (`AgentSounds`). The first request of each job goes to
  What Luno sent; a screenshot is attached only when the task refers to the
  screen ("this page").
- **Browser control** (`BrowserBridge`, `BrowserNativeHost`,
  `browser-extension/`): a Manifest V3 extension talks to the native
  messaging host `in.luno.browser`, which is the Luno binary itself
  (`LunoMain` runs the relay when Chrome launches it with a
  `chrome-extension://` argument). The relay joins Chrome's stdin/stdout to
  the app's Unix socket (`Application Support/Luno/browser.sock`, 0600).
  While Chrome is connected, agents get `browser_*` dynamic tools: tabs,
  open, read (text plus element refs), click, type, fill, scroll. Password,
  one-time code and card security fields are refused in the page script.
  Risky clicks and non-search form submits wait for the user's approval.
  Settings › Connections › Set up Chrome writes the extension
  (`BrowserExtensionFiles.swift`, generated by
  `scripts/embed-browser-extension.py`) and the host manifests. Wire format:
  [docs/browser-protocol.md](docs/browser-protocol.md).
- **App connections** (`AppConnections`): Gmail, Google Calendar, Notion,
  GitHub and Linear through Composio. The Worker holds `COMPOSIO_API_KEY`
  and creates a Composio tool-router session per user (`luno:<user id>`).
  The app lists, connects (Composio Connect Link in the browser, back to
  `luno://connections/callback`) and disconnects through the Worker, and
  each agent job gets the Worker's `/mcp` relay as the `luno_apps` MCP
  server, authorised by the user's Supabase token. Agent instructions name
  the connected apps and require `ask_user` before sending, creating,
  changing or deleting anything.
- **Routines** (`Routines.swift`, `RoutineSchedule.swift`): agent jobs on a
  5-field cron schedule in the user's time zone, stored in Supabase
  `routines` through the Worker (`/routines`), cached in
  `Application Support/Luno/routines.json` and run locally by
  `RoutineScheduler` (30 s timer). After wake (8 s delay) or at launch, it
  runs the latest missed time once. "Luno routine, every morning at 9, …"
  (`RoutineRequest.parse`) or Settings › Routines adds one; Settings lists,
  edits, pauses, runs now and deletes. A finished run shows a response card
  "<title> · routine".
- **Settings window** (`SettingsWindow.swift`): Connections and Routines
  tabs, opened from the panel's Settings… button or a
  `luno://connections/…` link.
- **Design system** (`Luno/LunoDS/`, Prompt 12B): neo brutal tokens
  (colours, Space Grotesk + Inter from `Luno/Fonts/`, spacing, radii, borders,
  hard shadows, motion) and components (LunoButton with the shared press feel,
  LunoCard, LunoChip, LunoInput, toggle and checkbox styles, LunoTabs,
  LunoMenu, tooltips, toasts, LunoProgressBar, LunoIconTile, LunoAvatarStack,
  LunoPanel), the mascot and the helper mascots. Every view uses only
  LunoDS; the old Clicky `DesignSystem.swift` is gone and the design lint's
  legacy list is empty. Decisions are in
  [DESIGN.md](DESIGN.md); the **Luno Gallery** (Option + Shift + click the
  menu bar icon) shows every component in light and dark.
- **Notch Hub** (`Luno/NotchHub/`, Prompt 12C): a borderless panel above
  the menu bar on the notched display (else the one with the pointer). The
  collapsed state is a black pill the size of the notch, with status wings
  for running jobs, a finished check and needs-you. During a voice turn the
  wings widen (12L) to a word on the left (Listening, Thinking, Speaking)
  and an animated indicator on the right (teal mic bars, purple dots, orange
  bars); the cream "peek" with the live transcript now shows only when
  answering Luno's question mid-task. A chip strip hangs under the pill:
  "× Clear" while drawings or ink are on screen, and up to three follow-up
  questions that go after 20 s or on the next press. Hovering the notch for 300 ms, clicking it, or a
  job needing the user morphs it into the cream hub (760×560, resizable,
  remembered), with Home and Chat tabs, pin, pop-out and settings. It
  collapses on Escape, a click outside, or 8 s idle unless pinned or popped
  out. The window is only as big as the current state, so the area around
  the pill never takes clicks. `NotchHubModel` holds view state with no
  window logic; `NotchHubController` owns the window and the triggers.
  A helper that needs the user pulses the pill red; clicking it opens Home at
  the question. A finished helper shows a 6 s notice ("<job> is ready", Open,
  ✕) under the notch. While a macOS Focus is on (`FocusMonitor`,
  INFocusStatusCenter, checked every 20 s), notices become a dot on the pill.
  `NotchHubGallery` registers every hub state in the Luno Gallery through
  `LunoGalleryContent.extraSections`, so LunoDS never references app types.
- **Computer control** (`Luno/ComputerControl/`, computer-control prompt):
  `ComputerSession` (main actor) is the one API. Each `ComputerAction` returns
  a `ComputerActionResult` (chip text, route) plus fresh shielded
  screenshots. Apps and links go through NSWorkspace; everything else goes
  through the `ComputerController` actor, which reads the front window's AX
  tree into `ScreenSummary` (element ids e1…, password fields valueless, OCR
  text redacted) and acts with AXPress / AXSetValue / AXScrollToVisible
  first, then CGEvents. Points are global CG coordinates; labelled points
  snap with `PointSnapper`. Every posted event carries
  `ComputerController.eventTag` in `eventSourceUserData`, so the kill switch
  can tell Luno's input from the user's. Text is typed as Unicode keyboard
  events (any script); shortcuts resolve letters through the current
  keyboard layout. Luno never reads or acts on its own windows: in-process
  AX calls run off the main thread and trap.
- **Agents that finish the job** (`Luno/Agent/`, Prompt 12J): every task gets a
  `TaskContract` (kind, deliverable, done criteria, defaults), shown as 2–4 plan
  lines in the notch, and a `TaskBudget` per kind, capped by the user's limits.
  `ask_user` needs a reason (`confirmation`, `sign_in` or `missing_fact`);
  `AutonomyPolicy` rejects anything else, including stuck talk and defaultable
  questions, and the planner must replan. `AgentCenter` applies the same gate
  to Codex jobs. `StuckDetector` (3 unchanged screens, a repeated action, 20 s
  without progress, "I don't know", a failed step twice) climbs a 7-rung
  `RecoveryLadder`: text, scroll, site search, back, another source, web
  search, then a partial result. Luno never asks "what should I do?". Price
  questions use `CompareSkill`: at least 5 sources (8 for "everywhere") in
  parallel, extracted JSON-LD > meta > text > cards > the brain, ranked, with
  unavailable sources listed apart. Bookings and side-by-side feature
  comparisons are research jobs. `TextInserter` puts text into the focused
  field or a named app or Chrome tab and never submits. `DoItYourselfGuard`
  removes "copy this / paste it yourself". `ArtifactRegistry` and
  `ReferenceResolver` keep what Luno made in the session, so "paste it", "send
  that" and "make it shorter" work on the next press. Each task writes a
  `TaskTrace` (Settings → Computer Control → Task details, Export trace).
  Store and site names live only in `Luno/Config/`
  (`scripts/check-hardcoded-names.sh`).
- **Brain rescue** (Prompt 12K; root causes in `docs/bugs/12K_brain_regression.md`):
  - **Model.** Computer-task steps always ask for the strongest model (`workerLane = nil`; Codex uses its catalog default), and each step logs its model, effort, output limit and context size.
  - **Clicks.** Clicks on radios, checkboxes, switches and tabs are checked (`GroundedClick`). When one doesn't change, the next method is tried: Accessibility, then a click posted to the process, then focus and Space. If none works, the click is reported as "didn't change".
  - **Set-of-marks.** When fewer than 6 controls are exposed, OCR lines become clickable marks `m1…`, drawn on the shielded screenshot.
  - **On-screen questions.** "Solve this quiz" (`OnScreenAnswering`) reads, solves, clicks and verifies each answer. The final Submit always goes behind a confirm card unless the user said "submit it".
  - **Chats.** `ChatHeader.verdict` lets only a heading name the open chat. A heading that names someone else is never sent past.
  - **Replies.** A reply to "What should I say?" can be the message, a restated request, a new request or a cancel (`MessageSlots.textAnswer`).
  - **Long documents.** `LengthTarget` sets the length. `DocumentWriter` writes an outline, then sections three at a time. `PageBreaker` paginates, and `DocumentCheck` (PDFKit) checks pages, headings, cut-off sections and split lines, and asks for at most two rewrites.
  - **Watchdog.** A 30 s watchdog covers each planning step and action: the first timeout runs the recovery ladder, the second ends the task as partial with the reason. Stop cancels a hung step at once.
  - **Browser extension.** The extension updates itself: when its version is behind, Luno rewrites the installed files and sends `extension.reload`.
- **System controls** (`ComputerAction.system(SystemCommand)`, run by
  `SystemControls`): direct APIs, with no clicking:
  - brightness: DisplayServices, then DDC/CI over IOAVService for external
    monitors, then the brightness keys
  - volume and mute: Core Audio
  - dark mode, Music and Spotify: AppleScript, which needs the
    `automation.apple-events` entitlement and `NSAppleEventsUsageDescription`
  - Wi‑Fi: CoreWLAN
  - Do Not Disturb and Bluetooth: the user's "Luno Helper" shortcut. Luno
    builds and signs it with `shortcuts sign`, and Shortcuts' own Add dialog
    is the consent. Voice "set up the Luno helper" starts it.
  - the user's own shortcuts: `shortcuts run`
  - lock (SACLockScreenImmediate), `pmset displaysleepnow`, silent
    `screencapture -x` into the user's screenshot folder, show desktop (Dock
    notification), and 40 Settings panes whose ids the tests check against
    the installed extensions
  Private symbols are looked up with `dlsym`, so a missing one falls back to
  the next route. `SystemCommandParser` recognises short requests on the
  Mac, including Hinglish and Devanagari ("brightness kam karo"), and
  `routeSystemCommand` does them before any screenshot or brain call. It
  speaks a one-line result and records it in the chat. Questions ("how do
  I…"), long requests and anything that sends or shares go to the brain
  instead.
- **Agent loop** (`ComputerTaskRunner`): `ComputerTaskTrigger` recognises
  imperative requests ("open WhatsApp and send…", "click Export…"). It runs
  after the walkthrough route and also for typed hub questions. When the hub
  is in front, Luno folds it and deactivates first, so the planner never
  reads Luno. Each step:
  - shielded screenshots plus the AX summary go to `brainRouter.complete`,
    using `plannerInstructions` and plain-text replies with the same
    failover. The fast lane is the Worker "voice" lane at low effort; the
    slow lane (multi-step goals) is the default Worker model at medium effort.
  - `ComputerPlanner.parse` turns the reply into one action and converts
    pixel coordinates via `CaptureGeometry`. An invalid reply is sent back
    with its error; three in a row fail the task.
  - each failed step is counted once. After a failure the planner must try
    another approach; after a second, Luno asks and the spoken or typed
    answer is fed back.
  - a `risk` other than `none` waits for `confirm` (by default, asked aloud);
    `credentials` always fails.
  - limits: `LunoSettings.computerMaxSteps` (40) and
    `computerTimeLimitMinutes` (3), from Settings → Computer Control. A
    watchdog cancels the task at the time limit.
  - every step is marked on the turn timer (`computer_*` stages).
  The report says what was finished and what wasn't. It lands in the chat as
  `Extras.steps` plus `.step` attachments (before and after thumbnails).
  `ClaudeComputerToolAdapter` and `GeminiComputerUseAdapter` map native
  computer-use calls onto the same actions. They are tested but not live,
  because the Worker doesn't forward tools yet.
- **Take-over mode and kill switch:**
  - `TakeOverOverlay` draws a red 8 pt border with a hard ink shadow on every
    display, plus the Operator mascot on a driving cursor at the last action
    point. The windows are click-through and left out of screenshots.
  - the notch shows `.driving` ("Luno is driving · Step 3, typing the
    message · esc to stop").
  - `KillSwitchMonitor` is a listen-only tap. It stops the task on real
    Escape, typing, clicks, scrolls or 6 pt of pointer travel within 300 ms;
    the talk shortcut stops it too. It ignores events carrying
    `ComputerController.eventTag` or posted by Luno's own process ID. It
    rests while Luno waits for an answer, when global Escape still cancels.
- **Safety tiers** (`ComputerSafety.review`, run before every action in code,
  whatever the planner says):
  - **never**: blocked apps and sites (built-in `SafetyBlocklist`; Settings
    can only add to it); unmistakable banking window titles; secure fields,
    credential-labelled fields, card (Luhn), Aadhaar or PAN text; CAPTCHAs;
    security features in System Settings; dangerous Terminal commands; macOS
    security-prompt apps. Leaving or reading stays allowed.
  - **confirm**: Enter or Send in messaging apps and sites; buy, delete,
    share and submit words on clicked controls; Finder deletes and drags;
    Enter in terminals; Privacy & Security windows; planner shortcuts not
    asked for; plus any planner `risk`. `ConfirmationCard.make` reads the
    real draft (the focused field when typing or pressing a key, otherwise
    the filled box nearest the button) and shows the recipient's name and
    number. The notch `.confirm` card resolves through
    `ComputerTaskRunner.decide`, and a spoken "yes" works too.
  - **trusted contacts** skip the card only for the user's own dictated
    words, exactly as they are in the box (never words Luno wrote or changed),
    only when both name and number match, and only with the toggle on (off by
    default).
  - **drafts never send** (12I): "draft", "write", "type", "prepare", "don't
    send" and "abhi mat bhejna" make a draft (`MessageIntent.mode`). The
    WhatsApp route stops after typing, and in the planner path any step whose
    verdict is `.send` ends the task.
  - **spoken approval** is `SpokenApproval.decide`: at most 7 words, all of
    them yes or filler words. Any no, not, why or told declines; anything else
    asks again. Never go back to word-bag matching: on 1 Dec a complaint
    approved a send.
  - **message text is verbatim**: quotes and text after "send him:" are taken
    first and never parsed. Placeholder text ("him the message") is never
    sent. `MessageReadBack` checks the box right before Send, and the planner
    can't send words that differ from the dictated ones.
  - **injection**: `InjectionGuard` drops instruction-like AX and OCR text
    from what the planner sees, then refuses typing, links or clicks taken
    from that text unless the user's goal names them. Luno warns the user
    once.
  - **WhatsApp** (`WhatsAppFlow.swift`): `WhatsAppRequest.parse` handles
    names, numbers, quotes and Hinglish. The runner tries the fixed route
    first:
    - a number opens a deep link (`whatsapp://send` or
      web.whatsapp.com/send); a name is searched and matched, with a
      `PickerCard` in the notch `.picker` mode for several matches
    - the message is typed and read back (`focusedText`), with `setValue` as
      the fallback
    - `ComputerSafety.messageVerdict` decides card or trusted skip
    - Enter sends; it then waits for an emptied box and the message bubble
      with a Sent/Delivered/Read status
    Anything unexpected returns `.handOver` to the planner. Contacts numbers
    are used only if access was already granted.
  - **App recipes**: `Recipes/recipe-*.md` (front matter `apps`, `sites`,
    `words`), loaded by `AppRecipes`. They are copied flat into the bundle;
    source builds read the folder. Up to two go into each planner step: the
    site in front, then the app in front, then the app the goal names.
  - **Operator** helper (red, cursor badge): `MascotState.operating`. The
    badge taps 1.4 times a second and the eyes jump to the next click spot,
    so it no longer uses the pen of `.drawing`. Onboarding offers Input
    Monitoring and Automation as optional cards. `ComputerTaskStats` keeps
    outcome, step count and time (never the request) in
    `computer-tasks.json`, for the real app only.
  - **web pages**: `readScreen` sets `AXManualAccessibility` and re-reads a
    nearly empty tree once, so the page URL (`ScreenSummary.url`, from
    `AXWebArea`'s `AXURL`) is there on the first step.
- **Chat history and storage** (`Luno/Hub/`): every voice turn, typed hub
  question and helper result is saved into the current chat in
  `~/Library/Application Support/Luno/luno.db` (built-in SQLite, no
  third-party code); a new chat starts after 30 quiet minutes or ⌘N. All
  user text is sealed with AES-GCM; the key lives in the Keychain
  (`in.luno.app.database`). Typed questions use `askTyped` (same brain,
  pointing and drawing; speaking optional). Test harnesses (no `in.luno.app`
  bundle id) get a throwaway database with an in-memory key: never point a
  harness at the real store or Keychain.
- **Memory**: each request carries the current chat's last 6 turns, an
  AES-sealed rolling summary of older turns, and a short "what you know about
  the user" note (`LunoBrainRequest.memoryContext`, sent in the user turn so
  prewarmed Codex threads get it). Quiet chats are mined for facts the user
  stated (through the brain, then `MemoryFilter`); "remember / forget / what
  do you remember" are handled locally. Settings → Memory edits, deletes,
  pauses and wipes.
- **Settings** live in the notch hub (gear or ⌘,; `showSettings(section:)`
  posts `.lunoOpenSettings`). `LunoSettings.shared` holds every preference;
  low-level code that can't reach it (event tap, audio, Sarvam params, the
  privacy shield) reads the same UserDefaults keys. Theme roots use
  `.lunoThemed()`.
- **Worker networking**: every app HTTP/WebSocket call goes through `BackendClient` (one long-lived
  `URLSession`) to the Worker. `AuthManager` supplies the access token and
  refreshes it; on a 401 the client refreshes once and retries.
- **Sign-in**: Google via Supabase, OAuth + PKCE. The app opens the Worker's
  `/auth/authorize` in the default browser; Supabase redirects to
  `luno://auth/callback?code=…`; `CompanionAppDelegate` hands that URL to
  `AuthManager`, which exchanges it at `/auth/token`. The session is stored in
  the Keychain (`in.luno.app.auth`).
- **Listening** (`FallbackTranscriptionProvider`): Sarvam realtime STT through
  the Worker's `WS /stt`, falling back to Apple Speech automatically (signed
  out, offline, recent failure, or a mid-press drop — the press's audio is
  replayed into Apple Speech so nothing is lost; a small "Apple Speech" pill
  shows at the cursor). Manual endpointing: key down → `speech_start` + 40 ms
  PCM16 chunks (buffered until the socket is ready), key up → `speech_end` +
  `flush`. One socket is kept warm (launch/sign-in, 10 min after each use,
  20 s pings) and reconnects with backoff. Partials appear live in the cursor
  bubble. Speech setting: **As spoken** (codemix) or **Translate to English**;
  Sarvam's detected language is remembered and passed to the brain
  (`LunoBrainRequest.replyLanguageCode`) and the voice.
- **Speaking** (`LunoSpeechOutput`): each complete sentence from the brain goes
  straight to `SarvamTTSPlayer` on the warm authenticated `/tts` socket.
  It queues 24 kHz PCM in sentence order and caches short phrases by model,
  speaker, language and text. Luno speaks with Bulbul v4 Flash using a female
  English + Hindi "companion" persona (default `ishita_enhi_companion`, picked
  in the panel's **Sarvam voice** menu). Replies in other Indian languages use
  Bulbul v3 with the same person where v3 has them (`ishita_enhi_companion` → `ishita`). Sarvam rejects v2 as deprecated.
  A failed reply is asked of Sarvam twice more; then the rest is silent (sentences still start at reading pace).
  Unsupported languages and signed-out use are silent. There is no other voice. Key down cancels queued speech and starts a new
  press. Key up plays an original synthesized two-note acknowledgment.
- **Latency log**: `LunoTurnTimer` records every stage into `LatencyLog`;
  **Option-click the menu bar icon** opens the debug panel (key down → first
  partial, key up → final with the 300 ms target, and key up → first answer audio with the 1 s target).
- **Concurrency**: the app target uses `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`
  and Swift 6 strict concurrency. Timer/AppKit callbacks that fire on the main
  run loop use `MainActor.assumeIsolated`. **Any closure an Apple API calls off
  the main thread** (audio taps, `AVCaptureDevice.requestAccess`,
  `SFSpeechRecognizer.requestAuthorization`, Network path handlers) must be
  `@Sendable` or built in a `nonisolated` function: a closure written in
  main-actor code is inferred main-actor and Swift 6 traps when it runs
  elsewhere. Microphone audio reaches providers only through the nonisolated
  `BuddyAudioBufferReceiver`.

### Current state of each stage

| Stage | Now | Target |
|-------|-----|--------|
| Listening | Sarvam realtime STT + Apple Speech fallback, built and tested end to end against a mock Sarvam; needs the real Sarvam key | Measure real latency, tune |
| Brain | Reorderable Codex app-server, Bedrock and Gemini with streamed pointing and automatic failover | Measure live Worker provider latency |
| Walkthroughs | Lesson packs + planned walkthroughs, screenshot-checked steps, rephrase, commands, PDF/HTML guides | Real-app runs of all three packs |
| Pointing | Raw point snapped to matching AX element / OCR text, flight bends to it | Real 30-case benchmark |
| Speaking | Sarvam Bulbul sentence streaming, short-phrase cache, barge-in and macOS fallback | Measure live signed-in hotkey latency |
| Backend | Deployed at `luno-worker.luno-worker.workers.dev` with Supabase and Sarvam secrets; signed-in routes not yet tested live | Live sign-in verified, rate-limited |

### Cloudflare Worker (`worker/`)

The app never calls a provider directly with a key.

| Route | Auth | Does |
|-------|------|------|
| `GET /health` | none | liveness / connection warm-up |
| `GET /auth/authorize`, `POST /auth/token`, `/auth/refresh`, `/auth/logout` | none (they issue the JWT) | Supabase Auth proxy; adds the publishable key server-side |
| `WS /stt` | Supabase JWT | relay to Sarvam realtime STT (`speech-to-text-realtime/ws`), allow-listed query params |
| `WS /tts` | Supabase JWT | relay to Sarvam Bulbul streaming TTS (`text-to-speech/ws`) |
| `POST /bedrock/chat` | Supabase JWT | Claude Messages SSE. Voice uses Bedrock Runtime with the India Haiku inference profile. Other callers use the existing Mantle route and middleware. |
| `POST /gemini/chat` | Supabase JWT | Gemini `streamGenerateContent` SSE passthrough |
| `POST /usage` | Supabase JWT | insert into `usage_events` with the user's own token (RLS applies) |
| `GET/POST /routines`, `PATCH/DELETE /routines/:id` | Supabase JWT | the user's routines in Supabase with their own token (RLS applies); validates cron and editable columns |
| `GET /connections`, `POST /connections/:app/connect`, `DELETE /connections/:app` | Supabase JWT | Composio status, Connect Link and disconnect for gmail, googlecalendar, notion, github, linear |
| `GET /connections/callback` | none | Composio's redirect target; sends the browser on to `luno://connections/callback` |
| `GET/POST/DELETE /mcp` | Supabase JWT | streamable-HTTP MCP relay to the user's Composio session; adds `COMPOSIO_API_KEY` server-side |

- JWTs are verified against the project's JWKS (issuer `<SUPABASE_URL>/auth/v1`,
  audience `authenticated`); the legacy HS256 secret is not accepted.
- `X-Luno-Ping: 1` on any protected route returns right after the JWT check
  (no provider call) with `provider_configured`. The app's **Check backend**
  button and `scripts/smoke-test-backend.sh` use it.
- Brain models are pinned server-side. The speech routes validate client model choices against their allowlists and use the defaults in `wrangler.toml` when omitted.
- Every route logs per-stage timing (`kind: "timing"`) — see `wrangler tail`.
- Still required before a public build: per-user rate limiting.

### Supabase (`supabase/`)

`supabase/migrations/` holds the schema: `profiles` (auto-created on sign-up),
`usage_events` (append-only), `routines`, `connections` (no tokens; backend
creates rows). RLS is on for every table. `scripts/test-supabase-schema.sh`
applies the migrations to a throwaway local Postgres and runs
`supabase/tests/rls-test.sql`; run it after any schema change.

## Key files

| File | Lines | Purpose |
|------|-------|---------|
| `Luno/LunoApp.swift` | ~80 | Entry point. `CompanionAppDelegate` creates the menu bar panel, starts `CompanionManager`, handles `luno://` URLs, registers the login item (Release only). |
| `Luno/CompanionManager.swift` | ~880 | Central state machine: permissions, hotkey transitions, live transcript, spoken language, the response pipeline, pointing, transient overlay, onboarding hint. |
| `Luno/LunoBrain.swift` | ~110 | Voice instructions, lane and provider order, streaming router and failover. |
| `Luno/CodexAppServer.swift` | ~170 | Helper discovery and lifecycle, ordered stdio JSON-RPC, request deadlines and disconnect handling. |
| `Luno/CodexProvider.swift` | ~240 | ChatGPT sign-in, ephemeral thread prewarming, model selection, multimodal turns and interruption. |
| `Luno/WorkerBrainProviders.swift` | ~105 | Bedrock and Gemini message formats, authenticated warm-up and streaming text decoders. |
| `Luno/VisualReplyParser.swift` | ~205 | Streamed drawing records (12 shapes and options), quick actions and the speech/Markdown boundary. |
| `Luno/ScreenDrawing.swift` | ~580 | Every mark shape, teaching reveal and dimming, hand ink and vector PDF saving. |
| `Luno/Drawing/DrawingGeometry.swift` | ~55 | Screenshot pixels ↔ display points ↔ global points, precision crops (Retina, several displays). |
| `Luno/Drawing/DrawingGrounder.swift` | ~205 | OCR anchors and the zoomed precision pass that place each mark on what it names. |
| `Luno/Drawing/DrawingAnchors.swift` | ~165 | Marks follow their window; scroll or content change fades them and offers "Redraw?". |
| `Luno/Drawing/TeachingMode.swift` | ~110 | Drawing requests, teaching voice commands and the last explanation's record. |
| `Luno/Drawing/CompanionManager+Teaching.swift` | ~130 | "Next", "again", "slower", "clear", "explain this part" and redraw. |
| `Luno/Browser/TabTargetPolicy.swift` | ~180 | The user's tab vs. an agent tab, session rules from corrections, media allowance. |
| `Luno/Browser/CompanionManager+Tabs.swift` | ~150 | Corrections → rules + one apology + redo; reading the active tab into the answer pipeline. |
| `LunoTests/TabTargetPolicyTests.swift` | ~100 | Phrases, Chrome-in-front guard, rules, plans under rules, the tab prompt. |
| `Luno/Browser/TabRegistry.swift` | ~140 | Luno's tabs (from the extension), "the video tab"/"close all your tabs" resolution, background closing. |
| `LunoTests/TabRegistryTests.swift` | ~75 | Close-command parsing, resolution, when "close the video" is Luno's. |
| `Luno/Diagrams/DiagramSpec.swift` | ~190 | The brain's diagram JSON, repair, Mermaid source, instructions. |
| `Luno/Diagrams/DiagramRenderer.swift` | ~230 | Offline Mermaid (`mermaid.min.js`, bundled) in a WKWebView: LunoDS theme, step reveal, PNG/PDF. |
| `Luno/Diagrams/DiagramCard.swift` | ~230 | The DiagramCard: pin, expand, export, save to chat, drag. |
| `Luno/Diagrams/CompanionManager+Diagrams.swift` | ~150 | Generate a diagram for the topic and teach it in sync with speech. |
| `LunoTests/DiagramTests.swift` and `scripts/test-diagrams.sh` | | Spec repair, Mermaid, planner rule, topic follow-ups; the whole flow with a scripted brain. |
| `Luno/PerformanceMonitor.swift` | ~130 | CPU, memory, browser action times and main-thread stalls against the budget, for the debug panel. |
| `scripts/test-performance.sh` + `scripts/perf-e2e/` | | A browser task with its preview on a text-heavy page: CPU, memory, stalls, action times against the budget. |
| `tests/e2e/` + `scripts/test-sessions.sh` | | The 1 Dec Roblox session and five more, end to end: real manager, scripted brain, real extension in a throwaway Chrome for Testing, local pages. |
| `Luno/CrashRecovery.swift` | ~130 | Per-run marker, shell watchdog that reopens Luno after a crash (never under a debugger, no loops), "restarted after a problem" + last chat. |
| `LunoTests/CrashResilienceTests.swift` | ~170 | Off-main key parsing, crash markers and watchdog, Codex restart policy, browser reconnect/ping/outdated extension. |
| `scripts/test-sanitizers.sh` + `scripts/sanitizer-e2e/` | | The crash path under Thread and Address Sanitizer. `Luno.xctestplan` runs the unit tests in Default, Thread Sanitizer and Address Sanitizer configurations. |
| `Luno/ResponseCards.swift` | ~445 | Markdown and pipe-table viewers, cursor-side panels, per-display pin stacks, and drag-to-move with a remembered spot (`CardPanelDragger`, `CardPlacement`). |
| `LunoTests/CardPlacementTests.swift` | ~90 | Drag maths, keeping a dropped card grabbable, reopening at the user's spot. |
| `LunoTests/VisualReplyTests.swift` | ~100 | Fragmented records, malformed tags, display scaling, Markdown tables and PDF export. |
| `Luno/WalkthroughSession.swift` | ~470 | Step loop, completion checks, rephrasing, commands, prompts, plan parsing, change detection, input monitor. |
| `Luno/WalkthroughRecord.swift` | ~65 | Per-step screenshot, pointer, drawings and guidance: the engine ↔ export contract. |
| `Luno/LessonPack.swift` | ~115 | Lesson pack JSON model, folder loader (writes missing samples), request → pack matching. |
| `Luno/LessonPackSamples.swift` | ~190 | The three shipped packs: Set up Git, first VS Code project, Google Sheets basics. |
| `Luno/TutorialExporter.swift` | ~300 | Annotated step images, PDF (cover + page per step) and self-contained HTML. |
| `Luno/LessonsSectionView.swift` | ~140 | Panel: lessons with Start/Stop, open folder, save/open the last guide. |
| `Luno/CompanionManager+WalkthroughExport.swift` | ~45 | Save guide → export, open the PDF, confirm aloud. |
| `scripts/walkthrough-e2e/GitPackHarness.swift` + `scripts/test-walkthrough.sh` | ~260 | Git pack start to finish on a rendered Terminal (typo → rephrase, "go back"), then save guide; scripted or `--live` brain. |
| `LunoTests/WalkthroughTests.swift` | ~95 | Packs, folder loading, commands, requests, check verdicts, plan parsing, prompts. |
| `Luno/AgentCenter.swift` | ~735 | Jobs on the agent app-server: start, plan/activity events, approvals and questions, render_pdf, stop, finish, report fallback; dynamic tool specs; browser tools with risky-click and submit approvals; `luno_apps` MCP config; "Luno agent" trigger. |
| `Luno/AgentWorkspace.swift` | ~170 | Job folders, job.json records, WORK.md index, interrupted-job cleanup, and Luno's agent instructions. |
| `Luno/AgentHUD.swift` | ~280 | Floating multi-job panel: live plan, activity, pulsing needs-you answers, result cards with files. |
| `Luno/AgentPDFRenderer.swift` | ~230 | Self-contained HTML → A4 PDF via WebKit, one band per page; `PageBreaker` keeps lines, images, rows and headings whole. |
| `Luno/Files/LongDocument.swift` | ~300 | `LengthTarget`, `DocumentWriter` (outline, then sections three at a time) and the PDFKit `DocumentCheck`. |
| `Luno/ComputerControl/GroundedClick.swift` | ~80 | Before/after state of checkable controls and the method ladder. |
| `Luno/ComputerControl/ClickTargetOverlay.swift` | ~60 | Debug ring on each click target (latency panel toggle). |
| `tests/BrainRescue/` + `scripts/test-brain-rescue.sh` | | The 12K eval: child-process AppKit fixtures, chat simulator, document and slow-brain stubs. |
| `scripts/test-unit-direct.sh` + `scripts/unit-direct/` | | Runs `LunoTests` with Swift Testing directly, without an app host. |
| `Luno/AgentSounds.swift` | ~80 | Original synthesized launch, done and needs-you sounds. |
| `scripts/agent-e2e/` + `scripts/test-agents.sh` | | Scripted app-server (3 concurrent jobs, approve/decline/stop, escape attempt) or `--live` laptop PDF. |
| `Luno/LunoDS/LunoDS.swift` | ~300 | Tokens: colours, light/dark palette roles, fonts and type scale, spacing, radii, borders, shadows, motion, contrast maths. |
| `Luno/LunoDS/LunoSurface.swift` | ~185 | Outlined surface with hard shadow, the press feel, pointer cursor, pop-in transition, list stagger. |
| `Luno/LunoDS/LunoControls.swift` | ~560 | Buttons, cards, chips, input, toggle and checkbox, tabs, menu, tooltip, progress, counting numbers, icon tile, avatar stack, sparkle. |
| `Luno/LunoDS/LunoToastAndPanel.swift` | ~180 | Toasts with their center and stack, and `LunoPanel` (floating NSPanel with the panel chrome). |
| `Luno/LunoDS/LunoMascot.swift` | ~520 | The mascot (body traced from ref-4), ten blended states plus "shy", the menu bar template icon. |
| `Luno/LunoDS/LunoSubagents.swift` | ~260 | Helper kinds, badges with working animations, launch/needs-you/done/failed phases, job classification. |
| `Luno/OnboardingWindow.swift` | ~200 | First-run panel: welcome, permission cards with the mascot acting each out, start. |
| `Luno/WalkthroughStepCard.swift` | ~100 | Floating step card during lessons: Step N of M, progress, instruction, Back/Next/Stop. |
| `Luno/DictationPill.swift` | ~110 | Bordered pill with mic level bars by the field being dictated into. |
| `Luno/UsageCounter.swift` | ~50 | Today's questions and jobs (local) for the panel. |
| `Luno/LunoDS/LunoGallery.swift` | ~330 | The Luno Gallery window. |
| `Luno/NotchHub/NotchGeometry.swift` | ~95 | Notch rect from the menu bar halves, display choice, hub sizing and window frames (pure, tested). |
| `Luno/NotchHub/NotchHubModel.swift` | ~150 | Hub view state: mode, tab, voice status, job summaries, size; the actions the views call. |
| `Luno/NotchHub/NotchHubView.swift` | ~920 | The morphing shape, collapsed status wings, voice word and indicator, the Clear and follow-up chip strip, needs-you pulse, peek, notice, the hub's top bar, Home and Chat tabs, resize grip. |
| `Luno/NotchHub/FocusMonitor.swift` | ~40 | Whether a macOS Focus is on (asked only from the real app bundle). |
| `Luno/NotchHub/NotchHubGallery.swift` | ~75 | Every hub state, with sample content, registered in the Luno Gallery. |
| `Luno/NotchHub/NotchHubController.swift` | ~460 | The window, open/close rules, hover/idle/outside-click/Escape, pop-out, resize, companion and job observation. |
| `Luno/ComputerControl/ComputerAction.swift` | ~190 | Actions, targets, wait conditions, results, `ScreenElement` and `ScreenSummary` (the planner's text). |
| `Luno/ComputerControl/ComputerController.swift` | ~470 | The actor: AX tree reading, AX actions, CGEvent click/type/key/scroll/drag, waits, window OCR. |
| `Luno/ComputerControl/ComputerSession.swift` | ~150 | Main-actor API: apps (find/open/quit/focus), links, screenshots after each step. |
| `Luno/ComputerControl/KeyCombo.swift` | ~120 | "cmd+shift+s" parsing; letters via the current keyboard layout. |
| `Luno/ComputerControl/SystemCommand.swift` | ~390 | System commands, level maths, the Settings pane catalogue and the spoken-request parser. |
| `Luno/ComputerControl/SystemControls.swift` | ~485 | Runs each command; AppleScript, process and Shortcuts runners; the Luno Helper shortcut builder. |
| `Luno/ComputerControl/DisplayBrightness.swift` | ~275 | DisplayServices, DDC/CI packets over IOAVService, brightness and media key events. |
| `Luno/ComputerControl/SystemVolume.swift` | ~85 | Core Audio output volume and mute. |
| `Luno/ComputerControl/ComputerPlanner.swift` | ~330 | Planner instructions, JSON schema and parser, step input, `CaptureGeometry`, lanes, `ComputerTaskTrigger`. |
| `Luno/ComputerControl/ComputerTaskRunner.swift` | ~825 | The observe → decide → act → check loop: contract and budget, stuck detection and recovery ladder, policed asks, unmet criteria, risk gate, send read-back, trace, report and closing line. |
| `Luno/Agent/TaskContract.swift` | ~235 | Task kinds, contracts (deliverable, done criteria, defaults), notch plan lines and budgets per kind. |
| `Luno/Agent/AutonomyPolicy.swift` | ~190 | The ask gate (three reasons, stuck talk, defaultable questions) and the do-it-yourself reply guard. |
| `Luno/Agent/AgentLoop.swift` | ~155 | `StuckDetector`, the 7-rung `RecoveryLadder` and the partial-result line. |
| `Luno/Agent/ResearchCompare.swift` | ~650 | Compare requests (subject, budget, region, source count), page data and HTML extraction, offer extraction and normalisation, ranking. |
| `Luno/Agent/CompareSkill.swift` | ~325 | Finds sources, visits them in parallel through the extension or by fetching, and reads offers. Also the web-search recovery rung. |
| `Luno/Agent/TextInserter.swift` | ~275 | Inserts into the focused field (AX, then paste with clipboard restore) or a named app or Chrome tab; never submits. |
| `Luno/Agent/SessionMemory.swift` | ~315 | Session artifacts, insert and draft-and-insert parsing, reference resolution. |
| `Luno/Agent/TaskTrace.swift` | ~175 | Per-task traces (steps, asks with their verdicts, stop reason), the store and export. |
| `Luno/Config/SourceDirectory.swift` | ~80 | Regional store lists, search engines, non-stores and known site names: the only place product sites are named. |
| `Luno/Capabilities/CompanionManager+Agent.swift` | ~310 | Draft writing, the artifact registry per chat, reference routing, insert and draft-and-insert, the compare job and its card. |
| `Luno/Hub/TaskDetailsView.swift` | ~100 | Task details: recent traces, steps and asks, Export trace. |
| `LunoTests/AgentAutonomyTests.swift` | ~390 | Ask policy, stuck detection, ladder, contracts, budgets, insert and reference parsing, compare parsing and extraction, matcher, draft cleaning, planner keys. |
| `scripts/test-agent-eval.sh` + `tests/AgentEval/` | | AgentEval: 242 generated tasks in 10 categories (30% held out) through the real router, compare skill (12 local mock shops), runner (a simulated world and a flawed model), insert and reference code. `--live` adds a smoke set planned by the signed-in ChatGPT plan. Writes `docs/evals/12J.md`. |
| `scripts/check-hardcoded-names.sh` | | Fails on product, store and app names outside tests and `Luno/Config`. Pre-commit hook and CI (`.github/workflows/checks.yml`). |
| `Luno/ComputerControl/ComputerUseAdapters.swift` | ~150 | Claude computer tool and Gemini computer-use calls → `ComputerAction`s. |
| `Luno/ComputerControl/ComputerSafety.swift` | ~430 | Tiers, blocklist, messaging, terminal and Finder contexts, confirm cards, trusted contacts, injection guard. |
| `Luno/ComputerControl/WhatsAppFlow.swift` | ~370 | WhatsApp requests, deep links, picker matching, chat and message-box finding, the fixed route with handover. |
| `Luno/ComputerControl/AppRecipes.swift` + `Recipes/` | ~75 | Nine app recipes and how they're chosen for the planner. |
| `Luno/ComputerControl/ComputerTaskStats.swift` | ~105 | Per-task outcome, steps and time (never the request) for Settings and the OJT report. |
| `Luno/ComputerControl/ComputerPermissions.swift` | ~55 | Optional Input Monitoring and Automation (System Events) checks and requests for onboarding. |
| `Luno/ComputerControl/KillSwitchMonitor.swift` | ~130 | Listen-only tap that tells the user's input from Luno's and stops a task. |
| `Luno/ComputerControl/TakeOverOverlay.swift` | ~150 | Red border with hard shadow on every display and the Operator driving cursor. |
| `scripts/computer-e2e/LunoTestBench.swift` | ~240 | Debug-only bench app (never shipped): buttons, fields, a 60-row list, fake chat and WhatsApp, fake NetBanking page, planted AI text. `scripts/open-test-bench.sh` opens it for manual demos. |
| `scripts/ojt-report.sh` | | Runs the loop suite and writes `docs/ojt-report-data.md`, plus this Mac's aggregate task stats if any. |
| `scripts/test-agent-loop.sh` + `scripts/computer-e2e/AgentLoopHarness.swift` | | The real loop against a bench app with a scripted planner: kill switch tripped by another process, code-enforced confirm card, injected instructions, a fake NetBanking page, a fake WhatsApp (name search, picker, Hindi, tick). |
| `scripts/test-system-controls.sh` + `scripts/system-e2e/` | | Real volume, mute and brightness changes, all restored; Shortcuts signing; timeouts; Settings pane ids (`--all` flips dark mode). |
| `scripts/test-computer.sh` + `scripts/computer-e2e/` | | Real actions and events against a separate test bench app (needs Accessibility for the terminal). |
| `Luno/Hub/LunoDatabase.swift` | ~210 | luno.db (system SQLite): schema (chats, messages, attachments, memories, ideas, jobs), AES-GCM sealing of all user text with a Keychain key. |
| `Luno/Hub/ChatStore.swift` | ~260 | Chat history: 30-minute split, titles, paging, encrypted search, pin/rename/delete, turn and helper-result recording. |
| `Luno/Hub/MemoryStore.swift` | ~230 | Memories (sealed, with on-device NLEmbedding vectors), the never-store `MemoryFilter`, recall ranking, `MemoryCommand` parsing. |
| `Luno/Hub/MemoryService.swift` | ~200 | Request context (recent turns, rolling summary, recalled facts, "yesterday"), fact extraction from quiet chats, voice commands. |
| `Luno/Hub/Ideas.swift` | ~200 | Today's ideas: store (dismiss, never this kind), the morning quiet-job generator, starter ideas, reply parsing. |
| `Luno/Hub/IdeaDeck.swift` | ~140 | The swipeable deck of idea cards on Home. |
| `Luno/Hub/LunoSettings.swift` | ~270 | Every preference (UserDefaults, published), shortcut bindings with conflict checks, the theme modifier. |
| `Luno/Hub/HubSettingsView.swift` | ~640 | Settings inside the notch: sidebar (Account, Luno, Work), 16 pages, version footer. |
| `Luno/Hub/MicrophoneDevices.swift` | ~75 | Core Audio input list; points the mic engine at the chosen device, noise suppression. |
| `Luno/SettingsPages.swift` | ~420 | Integrations, Routines and Memory pages (shown in the hub's Settings); `SettingsTab`. |
| `Luno/Hub/ChatTabView.swift` | ~380 | The hub's Chat tab: rail, conversation with rich results, input bar with hold-to-talk. |
| `scripts/test-notch.sh` + `scripts/notch-e2e/` | | Notch state snapshots and the real window's behaviour (hover, idle, pin, voice wings, chip strip, needs-you pulse, notice, Focus dot, pop-out, resize). |
| `scripts/test-design.sh` + `scripts/design-e2e/` | | Design lint, then gallery/toast/panel snapshots in light and dark against `docs/design/snapshots/`. |
| `Luno/BrowserNativeHost.swift` | ~160 | Native messaging host mode of the Luno binary: framing, socket path, stdin/stdout ⇄ socket relay with reconnect. |
| `Luno/BrowserBridge.swift` | ~330 | App-side socket server and `send(command, params)` with ids and timeouts. A quiet connection gets a real 2 s ping; two misses make `isAlive` false until the extension speaks (12G part 6). Records reconnects. |
| `Luno/BrowserSelfTest.swift` | ~330 | 12G part 6: Settings → Browser → "Run self test": the browser matrix in the user's Chrome through `BrowserTabSurface`, on Luno's own pages served on 127.0.0.1 (`SelfTestPageServer`). It sends nothing and closes its tabs. |
| `Luno/Hub/BrowserSettingsPage.swift` | ~150 | Settings → Browser: extension version, connection, live ping, Luno's agent tabs, reconnects, and the self test's pass/fail rows. |
| `scripts/test-browser-selftest.sh` (`scripts/browser-engine-e2e/SelfTestHarness.swift`) | | The self test in a throwaway headless Chrome for Testing (never the user's Chrome), a Chrome restart, and a frozen Chrome flagged as not answering. `LUNO_SELFTEST_INTERNET=1` adds Google, WhatsApp Web and the Web Store. |
| `Luno/BrowserExtensionSetup.swift` | ~85 | Writes the bundled extension and the Chrome/Chromium host manifests. |
| `Luno/BrowserExtensionFiles.swift` | generated | The extension's files, embedded by `scripts/embed-browser-extension.py` (`--check` verifies). |
| `browser-extension/` | ~350 | MV3 extension: `background.js` (commands), `page-actions.js` (read/click/type/fill, password refusal), `test/`. |
| `Luno/AppConnections.swift` | ~95 | Composio connections through the Worker; the `luno_apps` MCP server for agent jobs. |
| `Luno/RoutineSchedule.swift` | ~225 | `CronSchedule` (next/previous fire in a time zone, summaries) and spoken schedules → cron. |
| `Luno/Routines.swift` | ~325 | `Routine`, Worker remote, cached `RoutineStore`, `RoutineScheduler` (timer, wake catch-up). |
| `Luno/SettingsWindow.swift` | ~285 | Settings window: Connections and Routines tabs. |
| `worker/src/composio.ts` | ~180 | Composio sessions, connections, callback page and the `/mcp` relay. |
| `worker/src/routines.ts` | ~90 | `/routines` CRUD against Supabase with the user's token. |
| `LunoTests/RoutineAndBrowserTests.swift` | ~110 | Cron, spoken schedules, missed runs, scheduler, triggers, risky clicks, MCP config, routine cards. |
| `scripts/test-browser.sh` + `scripts/browser-e2e/` | | Page actions in WebKit, relay through the host, scripted agent with approvals, reconnect. |
| `scripts/test-routines.sh` + `worker/test/routine-e2e.mjs` | | Fake Supabase + fake Composio + `wrangler dev` + `RoutineHarness`: the 9 am Gmail routine, missed on sleep, run on wake, card shown. |
| `LunoTests/AgentTests.swift` | ~105 | Trigger, workspace and index, instructions, path containment, answer mapping, sounds. |
| `Luno/PointingStreamParser.swift` | ~50 | Fragment-safe parser for the leading pointing header. |
| `Luno/PointSnapping.swift` | ~240 | Pure snap logic: candidates, label/role matching, radius, ranking. Shared with the benchmark. |
| `Luno/AccessibilityElementLocator.swift` | ~170 | Read-only AX tree walk of one app inside a rect (pruned, node and time limits). |
| `Luno/ScreenTextLocator.swift` | ~70 | Vision OCR → line and word-phrase candidates with boxes. |
| `Luno/PointingTargetRefiner.swift` | ~170 | Runs AX + OCR in parallel under a deadline for one point; logs raw vs snapped. |
| `bench/pointing/` | | Capture tool, 30-case list, raw vs snapped runner, synthetic self-test; results in `docs/pointing-benchmark.md`. |
| `LunoTests/PointSnappingTests.swift` | ~85 | Snapper matching, radius, containers, Vision box conversion. |
| `Luno/LunoLog.swift` | ~60 | Verbose diagnostic logging (router, lane, tools, codex-rpc, browser, controller, tasks); on in Debug. |
| `Luno/Capabilities/IntentRouter.swift` | ~240 | Intent classification for every request (answer, point, system, make file, browser, app, message, job, circle), `RefusalGuard`, `ConversationReferents` ("send another to him"). |
| `Luno/Capabilities/CapabilityRegistry.swift` | ~150 | Live "What you can do right now" block sent on every lane every turn; the real reason when something is unavailable. |
| `Luno/Capabilities/CompanionManager+Intents.swift` | ~230 | Dispatches intents to tool lanes, runs `[DO:]` quick actions, escalates held-back refusals. |
| `Luno/Files/FileMaker.swift` | ~170 | "Make a PDF/deck/sheet about X" without any app GUI: brain → `LunoDocument` JSON → file, saved to the Desktop or the named folder. |
| `Luno/Files/LunoDocument.swift` | ~170 | One content model for every format, plus Markdown, CSV and XML escaping. |
| `Luno/Files/OfficeWriters.swift` | ~300 | Word, PowerPoint and Excel written as Office Open XML (Devanagari font, tables, charts). |
| `Luno/Files/ZipArchive.swift` | ~95 | Stored-entry ZIP writer for the Office packages (no Python, no library). |
| `Luno/Files/ChartRenderer.swift` | ~100 | Bar/line/pie PNGs via Swift Charts. |
| `Luno/Files/FileCard.swift` | ~120 | The "Saved on your Desktop" card with Open and Show in Finder. |
| `scripts/test-files.sh` | | Every format checked by PDFKit, textutil, XML parsing and Quick Look; "make a PDF about X" end to end. |
| `Luno/ComputerControl/ComputerSurface.swift` | ~230 | What a task drives: the `ComputerSurface` protocol, `BackgroundAppSurface` (one app's window, never activated) and `ComputerSession`'s borrow-mode conformance. |
| `Luno/ComputerControl/BackgroundDriver.swift` | ~300 | Background input: AX actions and insert-at-caret, per-process events with the window number and window-relative location, window lookup, occlusion and single-window capture. |
| `Luno/ComputerControl/BrowserTabSurface.swift` | ~280 | A task's own background Chrome tab through the extension's `agent.*` (CDP) commands; page elements become AX-like elements. |
| `Luno/ComputerControl/TaskScheduler.swift` | ~470 | Up to 3 (1–5) tasks at once: engine choice (direct → browser → background → borrow), locks, queue, stop one/all, borrow mode, WhatsApp Web → app fallback. |
| `Luno/ComputerControl/GhostCursors.swift` | ~380 | Ghost cursors (colour, mini mascot, label, arc glide, ripple/shimmer/wobble) and picture-in-picture previews for hidden windows. |
| `Luno/ComputerControl/AppCapabilityTable.swift` | ~110 | Which background method works per app (seeded, learned at run time). |
| `Luno/Capabilities/WebSearch.swift` | ~110 | "Search X on Google": background tab, then a summary card. |
| `browser-extension/agent-engine.js` | ~270 | Agent tabs: tab groups, chrome.debugger input, snapshots, screenshots, in-page ghost, one task per tab. |
| `scripts/test-background.sh`, `test-browser-engine.sh`, `test-scheduler.sh` | | 12E Part D: the background engine against a covered app, the browser engine in a throwaway Chrome for Testing profile, the scheduler. |
| `Luno/Circle/CircleGesture.swift` | ~140 | Circle to Search: the gesture path (`CirclePath`), crop and small whole-screen captures (shielded), on-device OCR, the prompt. |
| `Luno/Circle/CircleUI.swift` | ~330 | The red marker trail (drawn with `InkTrail`) and the highlight; the answer card (Search on Google, Explain, Translate, Copy text, Ask follow up, Save to chat). Keeps the last press's stroke, circle or not, for Explain Mode. |
| `Luno/Explain/InkTrail.swift` | ~105 | 12L: the 4 pt trail's Catmull-Rom smoothing, the 1.2 s per-point fade and opacity runs. |
| `Luno/Explain/ExplainPhrases.swift` | ~25 | 12L: fixed on-screen sentences in the last spoken language (English, Hindi, Marathi). |
| `Luno/Explain/CompanionManager+ExplainChrome.swift` | ~65 | 12L: follow-up chips (clean-up, 20 s lifetime, click asks out loud) and the Clear chip's action. |
| `LunoTests/ExplainChromeTests.swift` | ~140 | 12L: trail fade and smoothing, notch window sizing for voice wings and chips, follow-ups, translated hint. |
| `Luno/Explain/ExplainJSON.swift` | ~265 | 12L: lenient `JSONValue` and the streaming decoder that emits fields and array elements as they close. |
| `Luno/Explain/SceneSpec.swift` | ~865 | 12L: the scene spec (parts, labels, flows, beats, marks, 2D visuals), parsing, repair, validation and the streaming assembler. |
| `Luno/Explain/ExplainInstructions.swift` | ~160 | 12L: the spec's JSON Schema, the composition instructions and the narration language. |
| `Luno/Explain/ExplainMeshes.swift` | ~295 | 12L: lathe with cut wedge, spline tube and metaball blob meshes (pure math). |
| `Luno/Explain/ClayLook.swift` | ~190 | 12L: clay materials, hatched cut faces, lights, shadow floor, camera and the cutaway shader. |
| `Luno/Explain/SceneBuilder.swift` | ~720 | 12L: `ExplainScene` builds the spec in SceneKit and runs reveal, hide, cutaway, highlight, flow and camera actions. Lathed shells turn their opening to the camera; after each beat a ray test against the triangles opens or ghosts whatever hides a named part. |
| `Luno/Explain/FlowArrows.swift` | ~110 | 12L: flow guides and movers animated along a spline. |
| `Luno/Explain/LabelLayer.swift` | ~180 | 12L: `LabelLayout` (no overlaps, inside the window) and the handwritten label view. |
| `Luno/Explain/ExplainRender.swift` | ~85 | 12L: offscreen frames with labels, for snapshots and saving. |
| `Luno/Explain/BeatPlayer.swift` | ~255 | 12L: narration queue (next beat prefetched), actions when a sentence becomes audible, pause/next/previous/replay/speed, and a watch that finishes or pauses when another line takes the shared voice. |
| `Luno/Explain/ExplainSession.swift` | ~425 | 12L: one explanation from the streamed reply to the last beat: window, spoken intro while parts stream, preview, scene, marks, pointer, text fallback, sound cues. |
| `Luno/Demo/DemoScript.swift` | ~300 | Demo Day: `demo/config.json` and `demo/demo_day.json` as data (beats, lines, cues), `{{variable}}` filling, word timing, the loose "what can you do" trigger. |
| `Luno/Demo/DemoDirector.swift` | ~1410 | Demo Day orchestrator: prewarm checklist (green/red rows with the exact fix, live start held until green), beats performed by `DemoConductor`, rehearsal fixtures, merge wait, hidden ⌃⌥⌘ hotkeys plus the presenter key (→ / Page Down), run logs in `demo/logs`, rehearsal reports, ledger of what it made (for reset). |
| `Luno/Demo/DemoConductor.swift` | ~260 | Performs one beat on a clock: phrases with their pauses, word and time cues, visuals that gate the next phrase (`settle_ms`, reveals), holds ended by the presenter key, pauses (never speech) shortened over budget; a timeline of every event. |
| `Luno/Demo/DemoPacing.swift` | ~200 | The rhythm (gaps after sentences, colons, lines, reveals), `[pause N]` phrase splitting, word location, speech estimates and beat budgets. |
| `Luno/Demo/DemoProfiler.swift` | ~125 | Display-link frame timing, signposts and hitch attribution (beat, steps running, main-thread work). |
| `Luno/Demo/DemoReports.swift` | ~80 | Rehearsal report markdown: per-beat timelines, overlaps, cut-offs, hitches. |
| `Luno/Demo/DemoAudio.swift` | ~300 | Demo Day mixer: voice, effects and music buses, preloaded buffers, ducking under the voice, pitch-stepped effects, output device choice, level meter. |
| `Luno/Demo/DemoVoice.swift` | ~170 | Pregenerated Sarvam speech (one model and speaker for every line and language) through a second player with a recording output; cached in `demo/.cache/tts` with a provenance sidecar; non-Sarvam cache purged; two retries, else a caption. |
| `Luno/Demo/DemoStage.swift` | ~770 | Demo Day stage window: blob (mascot body and pill eyes), helpers with badges and props, cursor with trail, circle and underline marks, email and quiz cards, fallback video card, confetti, final card, timer. |
| `Luno/Demo/DemoDiagram.swift` | ~150 | The "this is me" 3D diagram on Explain Mode's scene: blocks drop on their words, arrows draw, a pulse runs, the cursor spins it. |
| `Luno/Demo/DemoServices.swift` | ~420 | gh CLI (comments, labels, commits, PRs), the Worker's Composio MCP relay client, Chrome tabs / Terminal / Preview, OCR of text on screen, deadlines. |
| `Luno/Demo/DemoCoder.swift` | ~240 | The live Coder: Codex in a worktree of the bug branch, compile-only build, branch, PR into the bug branch; the backup PR. |
| `Luno/Demo/DemoSupport.swift` | ~300 | Lecture text and quiz, fallback recording (ScreenCaptureKit, macOS 15+) and silence trimming, Stage Mode and permission checks. |
| `Luno/Demo/DemoControl.swift` | ~280 | Right-click menu on the menu bar icon and the Demo Day window. |
| `demo/` | | Demo Day data and tools: config example, beats, sounds (`tools/make_audio.swift`), fixtures (crashy_api, PR files, lecture), `setup.sh`, `reset.sh`, `DEMO_DAY.md` runbook. |
| `LunoTests/DemoDayTests.swift` | ~240 | Script validity (every cue can fire), trigger, timing, mixer maths, Composio decoding, backup fix, diagram, stage snapshot. |
| `LunoTests/DemoPacingTests.swift` | ~165 | Pauses keep word cues on their word, the default rhythm, holds and the presenter key, no line cut by a deadline, speech waits for visuals, beat budgets. |
| `scripts/test-demo-rehearsal.sh` and `scripts/demo-e2e/` | | Whole-show rehearsal outside the app (fixtures, silent stand-ins for speech, real stage and diagram windows); writes `docs/demo/<name>.md`. |
| `scripts/make-dmg.sh` and `scripts/dmg/` | | Release DMG: archives a universal Release build in its own scratch folder, signs with the best identity found (Developer ID, else Apple Development, else ad hoc), optional notarization, drag-to-Applications window with our background; writes `releases/Luno-<version>.dmg` (git-ignored). |
| `Luno/Explain/ExplainSounds.swift` | ~370 | 12L: original effects synthesized from sines and filtered noise (open, pencil sketching loop, part pop, label tick, flow whoosh, highlight bell, cutaway, quiz, shutter, finish, close) and the player on its own `AVAudioEngine`. `explainSoundEffectsEnabled` = false in UserDefaults mutes them. |
| `Luno/Explain/ExplainSoundtrack.swift` | ~170 | 12L: the saved MP4's sound: each beat's narration (Sarvam audio as heard, else silence; never another voice), the same effects, and beat lengths the frames follow. |
| `Luno/Explain/ExplainerWindow.swift` | ~330 | 12L: placement on the emptiest half, the window's model and view (title, live view, labels, pointer, captions, controls, sources). |
| `Luno/Explain/ExplainScreenMarks.swift` | ~150 | 12L: hand-drawn outline, spiral target, arrow, underline and label as drawing instructions. |
| `Luno/Explain/ExplainScreenPointer.swift` | ~95 | 12L: the click-through ghost pointer that glides to the mark on the real screen. |
| `Luno/Explain/ExplainRouter.swift` | ~90 | 12L: which questions open the explainer (mechanism, visual and explain-with-ink classes in four languages) and the visual hint. |
| `Luno/Explain/ExplainRequest.swift` | ~245 | 12L: resolving "this" (ink, element under the pointer, front window, screen), `[ink]` alignment, and the brain request with the inked screenshot and the enlarged target. |
| `Luno/Explain/ExplainVerifier.swift` | ~110 | 12L: structure issues, when to fact-check or web-check, the checker's prompt and reply, spoken corrections. |
| `Luno/Explain/CompanionManager+Explain.swift` | ~170 | 12L: routes a question to Explain Mode, streams the spec into a session, records the turn and runs the check. |
| `Luno/Explain/ExplainFollowUp.swift` | ~210 | 12L: part questions merged onto the built scene, simpler/deeper instructions, the quiz and its scoring, the chat record of an explanation. |
| `Luno/Explain/ExplainSave.swift` | ~315 | 12L: captioned export frames, PNG, GIF, H.264 MP4 with an interleaved AAC soundtrack, and the Notes HTML and AppleScript. |
| `Luno/Explain/CompanionManager+ExplainFollowUp.swift` | ~250 | 12L: click a part, Simpler, Deeper, Quiz me, Save, and Play again from the chat. |
| `Luno/Explain/Explain2D.swift` | ~470 | 12L: the 2D board (what beats have shown and the current step), the diagram layout, and the diagram, math, chart, code and timeline views. |
| `Luno/LunoDS/LunoExplainTokens.swift` | ~50 | 12L: the explainer's canvas, lights, label ink and handwritten face. |
| `LunoTests/ExplainSpecTests.swift`, `ExplainMeshTests.swift`, `ExplainPlaybackTests.swift`, `ExplainRoutingTests.swift`, `ExplainFollowUpTests.swift`, `ExplainBoardTests.swift`, `ExplainSoundTests.swift`, `ExplainVisibilityTests.swift` | | 12L: inner parts opened or ghosted into view, and the speaking state following playback; 12L: effects, the session's sound cues and the MP4 soundtrack; 2D boards, the spoken intro and the retry ladder; follow-ups, saving and history; routing, resolving "this", the checker; spec repair, streaming and malformed input; meshes and label layout; marks, placement, beat player, streaming scene. |
| `scripts/explain-e2e/ExplainHarness.swift`, `scripts/test-explain.sh` | | 12L: renders the fixed subjects in `tests/ExplainEval/fixtures/` at every beat end and grades the frames. |
| `tests/AgentEval/ExplainEval/`, `scripts/test-explain-eval.sh` | | 12L ExplainEval: 44 subjects in 10 domains (12 Hindi or Hinglish, 2 Marathi) and 12 routing controls; reference replies with model slips and the retry ladder stream into a real session and window; graders and snapshots; `--live` uses the signed-in ChatGPT plan. Writes `docs/evals/12L.md`. |
| `Luno/Circle/CompanionManager+Circle.swift` | ~150 | Circling on the talk shortcut: question or silence → crop, OCR, brain → card, chat and memory; VoiceOver warning. |
| `scripts/test-circle.sh` | | Circle to Search through the real pipeline with a stub brain. |
| `Luno/Apps/` | | `AppResolver` (installed apps and aliases; app names never become web searches), `MessageSlots` (app, contact, text, draft/send and whose words, from speech), `MessageIntent` (draft vs send, placeholders, "Luno wrote this", `SpokenApproval`, `MessageReadBack`, `SentMessage` for Undo), `MessagingPreferences` (app → web → ask, Settings → Apps), `ContactMatcher` (Devanagari and fuzzy matching, Contacts). |
| `scripts/test-messaging.sh` (`scripts/apps-e2e/`) | | 20 message phrasings through the real router, the "Which Rahul?" picker, app opening; 12I: 15 drafts, 16 sends, the 1 Dec replay, "Luno wrote this". Phrasings in `LunoTests/MessagePhrasings.swift`. |
| `Luno/Voice/LiveTranscript.swift` | ~280 | Live transcript (12I bug 1): `TranscriptStabilizer` (LocalAgreement-2, committed words never change), `LanguageLock`, `ListeningDebugRecorder` (debug panel "Save what Luno hears"), `AudioFormatReport`, `WordErrorRate`. Only real finals are submitted (`BuddyDictationManager`); `FailoverTranscriptionSession` replays into Apple Speech on no final or a stuck socket. |
| `scripts/test-listening-clips.sh` (`scripts/listening-e2e/`) | | 20 synthesized clips through the real converter and batching (format), then stability and WER with Apple's on-device recognizer (runs as a tiny app for Speech Recognition) or `--sarvam` live. |
| `Luno/Overlays/Overlays.swift` | ~390 | 12I bug 4: `OverlayRegistry` (every floating surface, owner, lifetime, dismiss; Escape twice clears non-essential ones; jobs keep running), `OverlayPositions` (snap, remember, reset), `OverlayClickThrough`, `OverlayPanicKey`, `HelpersPresentation` (the Helpers card's pill/expand/fade rules). Audit: `docs/overlays.md`. New overlays must register here. |
| `Luno/Overlays/WindowLayoutManager.swift` | ~330 | 12G part 5: every surface's window level (drawings on top), the busy region (drawings, circled area, pointed target, focused field; the focused window when there's room), card placement (clear spot, else the corner or side with most room, else a side dock), at most 2 floating cards (older ones shrink into the notch), and no app comes to the front over a drawing. Registering with `OverlayRegistry` places a card. |
| `scripts/test-window-layout.sh` (`scripts/overlay-e2e/LayoutHarness.swift`) | | 12G part 5's test: a 4-step drawing, a background WhatsApp send and an answer card at once; nothing covers the drawing and no app comes forward. |
| `scripts/test-overlays.sh` (`scripts/overlay-e2e/`) | | Real windows and controllers: the Helpers card drags, snaps, collapses to the pill, fades after results; toasts, answer and file cards move and clear; Escape twice keeps jobs running. |
| `Luno/Planner/AgentRoles.swift` | ~150 | 12I bug 3: `AgentToolPolicy` (tools per helper, enforced: shell only for the Coder via `features.shell_tool`/`unified_exec`, filtered dynamic tools, other calls refused and logged; sources required for Browser and Research), `BrainRole` (Settings → Brain reasoning per role). |
| `Luno/Planner/CompanionManager+Situation.swift` | ~85 | The situation block every helper job gets: front app and window, active Chrome tab, last 6 turns, chat rules, memories, the planner's choice. |
| `tests/brain_eval.jsonl` + `scripts/test-brain-eval.sh` | | 60 routing cases (14 real ones from the 1–2 Dec logs): intent, helper, allowed tools, message mode and text, tabs, diagram, stop. Must stay at 90% or better. |
| `scripts/test-message-safety.sh` (`scripts/computer-e2e/MessageSafetyHarness.swift`) | | Fake WhatsApp, real runner and input: drafts never send, cards show exact words, complaints never approve, read-back, planner can't send drafts or changed words. Waits for an idle Mac. |
| `Luno/Planner/ResponsePlanner.swift` | ~210 | Picks each answer's modalities (voice, draw, point, walkthrough, card, action, agent) from the words, the screen type and the CapabilityRegistry; "no drawing" / "just tell me" / "draw it" override it; shown in the debug panel. |
| `scripts/test-planner.sh` (`scripts/planner-e2e/`, `tests/planner_eval.json`) | | Planner accuracy on 60 labelled requests; `--baseline` replays the pre-planner choice. |
| `Luno/BuddyAutoHide.swift` | ~100 | The cursor buddy tucks away after idle seconds or while typing, pops back on mouse movement, never while Luno is busy. |
| `Luno/Voice/` | | Listening only to the user: `VoiceGate` (energy gate, speaker check, music), `SpeakerVerifier` + `KaldiFbank` + `WeSpeakerResNet34.mlpackage` (on-device voiceprint), `TranscriptFilter`, `MediaDucker` (other sounds at 20% while talking), `HeldKeysWatchdog` (closes the mic if a key-up is lost), `VoiceEnrollment` (Settings → Microphone). |
| `scripts/test-voice.sh` (`scripts/voice-e2e/`) | | Mixed recordings (me, other voices, a song, noise) through the real gate and model; the filterbank against torchaudio; the volume duck. `convert.py` rebuilds the Core ML model. |
| `scripts/test-draw-anywhere.sh` (`scripts/draw-e2e/`) | | 12F: drawing on an NCERT page, a chart, a real PDF page, a paused video and an empty desktop; OCR and precision grounding with pixel error; teaching reveal timed by silent reading pace (no backend, so no Sarvam); voice commands; the drawing refusal guard; marks following another process's window. `--live` uses the signed-in ChatGPT plan. |
| `LunoTests/DrawAnywhereTests.swift` | ~210 | Drawing format, Retina and multi-display maps, OCR matching, commands, drawing refusals. |
| `scripts/test-12e.sh`, `scripts/record-ghost-demo.sh` | | 12E acceptance: every 12E suite plus `acceptance-e2e` (search, PDF, WhatsApp twice, three tasks at once, Escape twice); writes the 12E section of `docs/ojt-report-data.md`. The demo recording needs Screen Recording for Terminal. |
| `scripts/diagnose.sh`, `scripts/test-refusal-guard.sh` | | 12E Part A diagnosis replay; the refusal guard through the real voice pipeline. |
| `LunoTests/BrainTests.swift` | ~205 | Parser, routing, image payloads and Worker SSE regression tests. |
| `scripts/brain-e2e/` and `scripts/test-brain-pipeline.sh` | | Controlled Canva-style editor, real overlay and system speech, local RPC login/stream fixture or live ChatGPT. |
| `scripts/tts-e2e/StubBrainProvider.swift` | ~30 | Deterministic word stream used by the standalone TTS harness. |
| `Luno/LunoSpeechOutput.swift` | ~185 | Speaks streamed sentences with Sarvam only: two retries after a failure, then silent at reading pace (`SilentReadingClock`); cancellation. |
| `Luno/SarvamTTSPlayer.swift` | ~665 | Warm WebSocket, ordered synthesis and playback, a 3 s first-audio timeout with one retry on a fresh socket, bounded phrase cache, and the last ~24 MB of long sentences for saved videos. |
| `Luno/SarvamVoiceCatalog.swift` | ~180 | Model-specific speakers and saved settings, language mapping, wire frames and cache keys. |
| `Luno/SpeechAudioOutput.swift` | ~205 | Core Audio playback, first rendered audio notification and the original release chime. |
| `Luno/SpeechSentenceChunker.swift` | ~75 | Incremental sentence boundaries and split pointing-tag suppression. |
| `Luno/LunoTurnTimer.swift` | ~70 | Per-turn stage timing, logged under subsystem `in.luno.app`, category `latency`, and recorded in `LatencyLog`. |
| `Luno/LatencyLog.swift` | ~70 | Last 30 turns' stage offsets for the debug panel. |
| `Luno/LatencyDebugPanel.swift` | ~150 | Option-click debug panel (listening engine + per-turn latency). |
| `Luno/SarvamRealtimeProtocol.swift` | ~220 | Pure Sarvam protocol: speech modes, query params, client messages, event decoding, transcript assembly, reconnect backoff. |
| `Luno/SarvamRealtimeTranscriptionProvider.swift` | ~600 | Warm `/stt` connection (network monitor, pings, backoff), ordered outbox, audio receiver, per-press session. |
| `Luno/FallbackTranscriptionProvider.swift` | ~305 | Sarvam → Apple Speech failover with audio replay; `ListeningStatus`. |
| `Luno/MenuBarPanelManager.swift` | ~275 | Status item (crescent moon icon), the floating panel lifecycle, Option-click → latency panel. |
| `Luno/CompanionPanelView.swift` | ~750 | Panel UI: intro copy, permissions, Start button, brain/voice/listening status, Speech mode setting, account, footer. |
| `Luno/OverlayWindow.swift` | ~900 | Cursor overlay: cursor following, welcome text, waveform, spinner, live transcript bubble + fallback pill, bezier flight to pointed elements, multi-monitor. |
| `Luno/CompanionResponseOverlay.swift` | ~220 | Response bubble and waveform views. |
| `Luno/DictationInsertion.swift` | ~150 | Dictation hotkey, AX focus checks, reversible clipboard paste and private cleanup placeholders. |
| `Luno/PrivacyShield.swift` | ~120 | Sensitive-text patterns, OCR, geometry conversion, regional blur and protected JPEG encoding. |
| `Luno/SecureFieldLocator.swift` | ~95 | Bounded, on-device traversal of visible apps for secure fields (6000 nodes / 750 ms per app). |
| `Luno/SentRequestLog.swift` | ~125 | Local request storage, inspection panel and deletion. |
| `LunoTests/PrivacyShieldTests.swift` and `DictationInsertionTests.swift` | | Pattern, coordinate, clipboard and cleanup regression tests. |
| `scripts/brain-e2e/PrivacyLoginFixture.swift` | | Local HTML login with a real secure field, provider payload receipt and focused WebKit paste. |
| `Luno/CompanionScreenCaptureUtility.swift` | ~130 | Multi-display JPEG screenshots via ScreenCaptureKit. |
| `Luno/BuddyDictationManager.swift` | ~895 | Microphone capture (nonisolated tap), push-to-talk sessions, partial forwarding, transcript finalization, audio levels. |
| `Luno/BuddyTranscriptionProvider.swift` | ~65 | STT provider/session protocols and the audio-thread `BuddyAudioBufferReceiver`. |
| `Luno/AppleSpeechTranscriptionProvider.swift` | ~175 | Apple Speech provider (fallback listener). |
| `Luno/BuddyAudioConversionSupport.swift` | ~125 | PCM16 conversion (audio thread) and WAV helpers. |
| `Luno/GlobalPushToTalkShortcutMonitor.swift` | ~145 | Listen-only CGEvent tap for the hotkey. |
| `Luno/WindowPositionManager.swift` | ~265 | Permission checks/prompts and window placement helpers. |
| `Luno/AppBundleConfiguration.swift` | ~30 | Reads values from the app's Info.plist. |
| `Luno/BackendClient.swift` | ~335 | The only network client: Worker URL config, authorized requests with 401 refresh-retry, SSE streaming, WebSockets, usage, route pings, warm-up. |
| `Luno/AuthManager.swift` | ~300 | Google sign-in (PKCE via browser + `luno://auth/callback`), Keychain session, single-flight token refresh, sign-out. |
| `Luno/KeychainStore.swift` | ~80 | Generic-password Keychain wrapper. |
| `Luno/AccountSectionView.swift` | ~180 | Panel account block: sign in/out, Check backend results, Debug-only Copy token. |
| `worker/src/index.ts` | ~105 | Router, ping handling, error envelope. |
| `worker/src/auth.ts` | ~60 | Supabase JWT verification via JWKS. |
| `worker/src/supabaseAuthProxy.ts` | ~105 | `/auth/*` routes. |
| `worker/src/sarvamRelay.ts` | ~160 | WebSocket relay for `/stt` and `/tts`. |
| `worker/src/bedrock.ts` | ~115 | `/bedrock/chat`. |
| `worker/src/gemini.ts` | ~50 | `/gemini/chat`. |
| `worker/src/usage.ts` | ~85 | `/usage`. |
| `worker/test/local-auth-test.mjs` | ~215 | `npm run test:local`: fake Supabase + `wrangler dev`, checks every route's auth. |
| `worker/test/stt-relay-e2e.mjs` | ~160 | Listening e2e orchestrator: fake Supabase + mock Sarvam + `wrangler dev` + the Swift harness. |
| `scripts/stt-e2e/STTPipelineHarness.swift` | ~120 | Swift harness compiled with the app's STT/networking files; simulates cold, warm, dropped and reconnected presses. |
| `worker/test/relay-harness.mjs` | ~80 | Shared local Worker, fake Supabase JWKS and Swift harness runner. |
| `worker/test/tts-relay-e2e.mjs` | ~80 | Mock synthesis, per-model rejection and assertions on the relay traffic. |
| `scripts/tts-e2e/TTSPipelineHarness.swift` | ~125 | Exercises release latency, playback, barge-in, cached repeats and the native fallback. |
| `scripts/test-tts-pipeline.sh` | ~10 | Builds the speaking harness from every app source except `LunoApp.swift` and runs it on a Mac with audio output. |
| `worker/test/sarvam-tts-probe.mjs` | ~50 | Live signed-in Worker probe measuring synthesis frames after flush. |
| `scripts/test-stt-pipeline.sh` | ~30 | Builds the harness and runs the listening e2e test. |
| `LunoTests/SarvamRealtimeProtocolTests.swift` | ~120 | Unit tests for decoding, assembly, messages, backoff. |
| `supabase/migrations/20261129000000_init.sql` | ~185 | Tables + RLS. |
| `scripts/check-secrets.sh` | ~100 | Fails on key-shaped strings or `.dev.vars`/`.env` in git; `--history` scans commits. |
| `scripts/smoke-test-backend.sh` | ~95 | Tests the deployed Worker (unauth 401s, authenticated pings, `--live` provider calls). |
| `scripts/test-supabase-schema.sh` | ~40 | Schema + RLS test on a throwaway local Postgres. |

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
  as long as they never launch that build, **and** afterwards unregister it
  from Launch Services and delete it
  (`lsregister -u <scratch>/Build/Products/Debug/Luno.app`): a registered
  stray copy can claim `luno://` links and swallow the sign-in callback.
- Listening path end to end (Swift harness built from the app's real STT and
  networking files → local Worker → mock Sarvam): `scripts/test-stt-pipeline.sh`.
- Point-before-speech test on a controlled editor image: `scripts/test-brain-pipeline.sh` or `scripts/test-brain-pipeline.sh --live` for the user’s signed-in ChatGPT plan.
- Privacy and dictation fixture: `scripts/test-brain-pipeline.sh --privacy` uses a local WebKit login page, actual AX and OCR, a mock provider and real keyboard delivery. Requires Accessibility access.
- Drawing and cards on the controlled settings fixture: `scripts/test-brain-pipeline.sh --drawing`. Add `--live` to use the signed-in ChatGPT plan.
- Explain Mode: `scripts/test-explain.sh all` renders the fixed subjects offscreen and grades each beat, streams each into a real session (speech sync, window, controls, clicking parts, drag, zoom and the PNG/GIF/MP4 saves, one run with Sarvam unavailable, silent at reading pace), streams the 2D fixtures in `tests/ExplainEval/fixtures-2d/` and checks the retry ladder and writes the window snapshot. Modes `snapshots`, `beats`, `boards`, `window` run one part. No app launch. ExplainEval: `scripts/test-explain-eval.sh` (add `--live` for the signed-in ChatGPT plan, `--with-12k` to also run the 12K smoke set) writes `docs/evals/12L.md`.
- Pointing accuracy: `bench/pointing/capture.sh` (labelled screenshots), then
  `bench/pointing/run.sh` (raw vs snapped hit rate → `docs/pointing-benchmark.md`);
  `bench/pointing/run.sh --self-test` needs no captures.
- Guided walkthrough end to end (Git pack, typo + rephrase, "go back", save guide → PDF/HTML):
  `scripts/test-walkthrough.sh` (scripted brain) or `--live` (ChatGPT judges each rendered screen).
- Background agents: `scripts/test-agents.sh` (scripted app-server) or `--live` (your ChatGPT plan makes the laptop PDF).
- Browser control: `node browser-extension/test/background.test.mjs` and `scripts/test-browser.sh`. After editing `browser-extension/`, run `python3 scripts/embed-browser-extension.py`.
- Computer control: `scripts/test-computer.sh` (takes focus for ~20 s; don't use the mouse meanwhile).
- System controls: `scripts/test-system-controls.sh` (changes volume and brightness for a moment, then restores them).
- Agent loop: `scripts/test-agent-loop.sh` (drives a bench window and posts input from a second process for ~20 s; don't touch the Mac).
- Notch Hub: `scripts/test-notch.sh` (`--record` after an intended visual change).
- Motion CPU budget (idle cursor mascot under 2%): `scripts/test-motion-perf.sh`.
- Design system: `scripts/test-design.sh` (lint + snapshots; `--record` after an intended visual change). `scripts/check-design-tokens.sh` alone is fast.
- Routines and app connections: `cd worker && npm run test:apps`, then `scripts/test-routines.sh`.
- Speaking path through a local Worker and mock Sarvam with real macOS playback: `scripts/test-tts-pipeline.sh`.
- Brain rescue (Prompt 12K): `scripts/test-brain-rescue.sh` drives real AppKit fixtures in a child process (clicks, quizzes, a form, a notes box) with the real controller and runner. It also runs messaging in a simulated chat app, long documents through FileMaker, WebKit and PDFKit, the watchdog, and the ten smoke tasks, then writes `docs/evals/12K.md`. It needs Accessibility; `--live` adds a quiz and a 5-page PDF on the signed-in ChatGPT plan.
- Unit tests without an app host: `scripts/test-unit-direct.sh [LunoTests/*.swift] [-- --filter Name]` (Swift Testing, built as a library; no Xcode).
- Agents (Prompt 12J): `scripts/test-agent-eval.sh` runs AgentEval against local
  mock shops and a simulated world, and writes `docs/evals/12J.md`. The targets are
  ≥90% held out, 100% safety, 0 disallowed asks and 0 copy-paste replies. Add
  `--live` for the smoke set on the signed-in ChatGPT plan.
- Backend checks: `cd worker && npm run typecheck && npm run test:local`;
  schema: `scripts/test-supabase-schema.sh`; secrets: `scripts/check-secrets.sh`
  (also the pre-commit hook — enable per clone with
  `git config core.hooksPath .githooks`). Setup and keys: `docs/backend-setup.md`.
- Sessions (12H regression): `scripts/test-sessions.sh [Session] [/abs/results.md]`; needs Playwright's Chrome for Testing (chromium-1243), never the user's Chrome.
- Sanitizers: `scripts/test-sanitizers.sh`; in Xcode, ⌘U runs the `Luno` test plan (Default, Thread Sanitizer, Address Sanitizer).
- **Performance budget:** CPU < 10% with a task running and < 2% idle, memory < 400 MB, each browser action < 800 ms (`scripts/test-performance.sh`, Option-click debug panel). Preview pictures never run text recognition; never parse snapshots or run Vision on the main thread.
- **Keyboard layout:** only `KeyboardLayoutCache` reads Text Input Sources, on the main actor. Never call TIS from an actor or background queue (it crashed Luno on 1 Dec).
- Latency logs: Xcode console, or Console.app filtered to subsystem `in.luno.app`.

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
