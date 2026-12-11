# Luno progress

_Last updated: 2026-12-12_

Build order and prompt numbers: [feature-matrix.md](feature-matrix.md).

## Done

### Prompt 1 — Base, rebrand, offline stubs

- **Base imported.** Cloned the MIT open-source Clicky repo (commit `e71105c`). The remote is renamed to `upstream` so nothing can be pushed to it.
- **Renamed to Luno everywhere.** Folder, Xcode project, target, shared scheme, test targets, product name, bundle id `in.luno.app`, URL scheme `luno://`, and all user-facing text.
- **Removed from the base:**
  - all Clicky/HeyClicky branding
  - PostHog analytics and its key, plus Sparkle auto-update and its feed URL and signing key
  - an email form that posted users' emails to the original author's FormSpark account
  - the hosted onboarding video, the music and sound effects, and third-party screenshots and photos
  - the original authors' Apple team IDs, the release script, and the old worker routes
- **Placeholder icons.** A crescent-moon app icon and menu bar icon, drawn by us. To be replaced with the real logo (see Next).
- **MIT notice kept** in `THIRD_PARTY_NOTICES.md`.
- **Swift 6 language mode.** The app and tests compile with no errors.
- **Pipeline interfaces with offline stubs:** `LunoBrainRouter` with its priority-order fallback (today `StubBrainProvider`), `LunoSpeechOutput` (today the macOS system voice), and Apple Speech for listening.
- **Per-turn latency log** (`LunoTurnTimer`).
- **Worker skeleton** (`luno-worker`).
- **Unit tests added** for point-tag parsing and brain fallback. They compile but have not been run yet: run them with ⌘U.

### Prompt 2 — HeyClicky behaviour spec

- **Spec written:** [heyclicky-spec.md](heyclicky-spec.md) covers HeyClicky 1.1.7's behaviour only. Every item is tagged observed, inferred or unknown, with REA Evidence IDs or reproducible `strings` evidence. Static analysis only: no decompilation, no app code changes.
- **Feature matrix written:** [feature-matrix.md](feature-matrix.md).
- **REA tooling installed (user-level only):**
  - Node 24.22.3 in `~/.local/share/rea-node`, checksum-verified
  - `rea-agents` 6.10.1 installed there
  - a `rea` MCP server added to `~/.claude.json` (backup at `~/.claude.json.rea.backup`)
  - the skill copied to `~/.claude/skills/reverse-engineer-anything`
  - no disassembler engine
- **Logo received:** stored at [brand/luno-logo.png](brand/luno-logo.png). It's a white cursor arrow with a four-point sparkle, the "Luno" wordmark, and a blue-violet gradient background.

### Prompt 3 — Backend and sign-in (built; waiting on accounts and keys)

- **Worker routes** (`worker/`, Wrangler 4, TypeScript), each checking a Supabase JWT:
  - `WS /stt` → Sarvam realtime STT
  - `WS /tts` → Sarvam Bulbul TTS
  - `POST /bedrock/chat` → Claude on Bedrock, streamed as SSE, with a refusal fallback to Opus 4.8
  - `POST /gemini/chat` → Gemini, streamed as SSE
  - `POST /usage` → `usage_events`
- **Sign-in routes** `/auth/*` keep the Supabase URL and key out of the app.
- **Ping mode** (`X-Luno-Ping: 1`) proves auth on every route without calling any provider.
- **Per-stage timing logs** for every route.
- **Supabase migration:** `profiles`, `usage_events`, `routines`, `connections`, with RLS on all four.
- **App side:**
  - `BackendClient` (every network call), `AuthManager` (Google sign-in with PKCE through the browser to `luno://auth/callback`, session in the Keychain, token refresh) and `KeychainStore`
  - an Account section in the panel with **Sign in with Google**, **Check backend**, and **Copy token** (Debug builds only)
  - the Worker connection is warmed up at launch
- **Secrets:** `scripts/check-secrets.sh`, run as a pre-commit hook (`.githooks/`), plus `--history` mode.
  - The upstream import commit `e71105c` is allow-listed. It holds the original author's PostHog key, not a Luno key.
- **Tests run:**
  - `npm run test:local` — 29/29 pass: auth, issuer, expiry, forged keys, every route's ping, the usage insert under RLS, and the PKCE redirect.
  - `scripts/test-supabase-schema.sh` — 20/20 RLS checks pass.
  - Planted-key fixture for `check-secrets.sh` — all caught, including in history.
  - App and tests compile in Swift 6.
- **Not yet done:** deploy, real sign-in and live provider calls. These need the accounts in `docs/backend-setup.md`.

### Prompt 4 — Sarvam listening (built; tested end to end against a mock Sarvam)

- **Sarvam realtime STT** behind `BuddyTranscriptionProvider`, through the Worker's `/stt`:
  - manual endpointing: `speech_start` on key down, 40 ms PCM16 audio chunks, then `speech_end` + `flush` on key up
  - **As spoken** (codemix) by default, with automatic language detection
  - **Translate to English** as a panel setting; the detected language is remembered and passed to the brain and the voice
- **Warm connection:** opened at launch and sign-in, kept warm for 10 minutes after each use with 20 s pings. Unexpected drops reconnect with backoff; Sarvam's idle close reconnects immediately.
- **Automatic Apple Speech fallback** when you're signed out, offline, after a recent failure, or when Sarvam drops mid-press. The press's audio is replayed into Apple Speech, and a small "Apple Speech" pill shows at the cursor.
- **Live partial transcripts** in a cursor bubble.
- **LatencyLog** plus an **Option-click debug panel**: key down → first partial, key up → final (with the 300 ms target), brain and speech stages.
- **Fixed three latent Swift 6 crashes.** The mic tap and both permission callbacks ran main-actor-inferred closures on background threads, which traps at runtime.
- **Tests:**
  - 11 protocol unit tests (27 checks, run standalone).
  - `scripts/test-stt-pipeline.sh` — 22/22 checks. It runs the real Swift networking code through the real Worker relay to a mock Sarvam.
    - Proves message order, that no audio is lost on a cold press, warm-socket reuse, the error path that triggers the fallback, and reconnect after a drop.
    - Key-up → final was 64 ms locally (60 ms of that is mock Sarvam).
- **Not yet verified:**
  - real Sarvam (needs the key, and maybe realtime beta access)
  - the real under-300 ms number
  - Apple Speech replay on a real microphone
  - the new UI on screen

### Accounts connected (2026-11-29)

- **Supabase project `vnshvsqlydxaxeqqbvly`:**
  - Signing key is ES256, which matches the Worker.
  - Both migrations are applied, and all four tables have RLS on.
  - The advisor flagged our `handle_new_user()` as callable over the REST API; revoked in migration `20261129000100`. Supabase's own `rls_auto_enable()` is still flagged and left as is (not ours).
- **Real Sarvam STT verified directly** (`worker/test/sarvam-live-probe.mjs`, using the app's exact protocol and macOS's Lekha voice saying the test phrase):
  - The key works and realtime access is on.
  - Manual endpointing finalizes on `speech_end` + `flush`.
  - The final text was "Settings mein jaake dark mode on karo." 93–203 ms after key-up, across saaras:v3-realtime and v4, codemix and translate.
  - Translate gave "Go to settings and turn on dark mode."
  - Sarvam reported language `en-IN` for Hinglish.
  - Switched partials to `stream_type=fast`: first partial ~0.4 s after speech began vs ~1.07 s on balanced, with the same finals.
- **Still to do:** Cloudflare login and deploy, and enabling Google sign-in in Supabase.

### Prompt 5 — Streamed replies and interruptible speech

- Completed sentences go to the authenticated Worker’s warm `/tts` socket while the brain continues streaming. The player queues 24 kHz PCM in order and reuses short phrases from a bounded memory and disk cache.
- The panel remembers the voice for each model and uses the detected spoken language. Bulbul v2 remains the requested default. The **Use Bulbul v3** switch enables the supported model. Rejection, disconnection and synthesis stalls switch unfinished sentences to the macOS voice. [Sarvam model availability](https://docs.sarvam.ai/api/api-guides-tutorials/text-to-speech/how-to/choose-a-model)
- A new press stops playback and discards queued audio. Release plays Luno’s original 135 ms chime. The Option-click latency panel measures from key release through first *answer* playback, independently of the chime.
- `scripts/test-tts-pipeline.sh` measured **575–590 ms** across three local runs with a simulated release, a 150 ms allowance for transcription and capture, the streaming stub brain, a real local Worker, a mock Sarvam service and Mac audio output. The playback node stopped in **2.5 ms** in the measured interruption. Model rejection exercised the real system synthesizer. A later empty audio response handed only the unfinished sentence to fallback. The listening harness, Worker auth checks, TypeScript check and unsigned Xcode build-for-testing also passed.
- Still open: measure physical hotkey-to-speaker latency on the signed app once an authenticated deployed Worker is configured. Test with Bulbul v3 and check the first-audio timeline with the real microphone and screen capture.

### Prompt 6 — Voice brain and early pointing

- The primary provider starts the installed Codex app-server over stdio and uses the user’s ChatGPT session. Brain settings expose managed browser sign-in and persist the order of ChatGPT, Claude on Bedrock and Gemini.
- Hotkey down starts capture for all displays and prepares the preferred provider. Each image has a stable label and its JPEG dimensions. Voice replies use low reasoning on a fast vision model, or Haiku with extended thinking disabled. The slow agent lane is reserved for Prompt 11.
- The first streamed header drives the overlay immediately. The following sentences feed TTS. If a provider hits a limit, disconnects or returns malformed output, Luno clears its pending speech and pointing state before trying the next provider. Option-click the menu bar icon for first token, first pointing frame and first audio.
- Tested with the requested controlled Canva fixture and the installed, signed-in Codex helper. The target landed inside **Share**, the visible route to export. Across two runs, simulated release → first token was **4,229–4,343 ms**, first cursor motion **4,532–4,609 ms**, and native speech onset **4,747–4,884 ms**. Movement preceded speech by **215 ms** and **275 ms** respectively. The fixture supplies the JPEG and transcript, and runs the production router, manager, cursor view and speech output.
- The deterministic stdio harness and 11 Swift brain tests cover fragmented headers, malformed input, no-point replies, Worker authentication retry, partial streams and quota failover. Live Bedrock/Gemini inference and physical multi-display capture still need verification on the configured app.

### On-screen drawing and cards

- Completed five streamed drawing types. The overlay maps annotations to each labeled display and clears them on Escape or the next question. Control + Shift + D enables hand ink with local vector PDF export.
- Detailed responses can speak a summary and display Markdown or a table. Long plain answers also open as cards. Pin, unpin and close work in per-display stacks during the current app session.
- The deterministic and live ChatGPT settings fixtures each drew two arrows for the dark-mode question. Both exercised the actual Pin, Unpin and Close buttons, previous pins across a new turn, hand input, local PDF reopening and click-through after drawing. Run `scripts/test-brain-pipeline.sh --drawing` with optional `--live`.
- Cross-agent ownership and handoffs now have a shared home in [AI_DISCUSSION.md](../AI_DISCUSSION.md).

### Pointing accuracy — snap to the real control

- After a `[POINT]` arrives, Luno looks at what is actually near that point. It reads the frontmost app's Accessibility elements (read only, pruned to the area, time-boxed) and runs Vision OCR on a fresh native-resolution crop. It then snaps to the nearest element whose text or role matches the brain's label, within 80 pt. If nothing matches, it keeps the raw point.
- The cursor still starts flying the moment the header arrives. The bezier arc bends to the snapped point when it arrives (deadline 500 ms), so snapping adds no delay before movement. If the cursor has already landed, it makes a short hop.
- Raw and snapped coordinates, the matched element, candidate counts and timing are logged as the `point_snapped` stage (Option-click panel) and in Console category `pointing`.
- The Accessibility permission now explains itself before macOS's prompt: it's used for the hotkey and for snapping, it only reads, and what it reads stays on the Mac. The panel row has a one-line reason.
- **Benchmark:** `bench/pointing/` has a guided capture tool, a 30-case list across Finder, Safari, System Settings, Notes, Mail, the menu bar, the Dock, VS Code, Chrome and web pages, and a runner. The runner asks the real brain once per case, caches the raw points and reports hit rates for raw, Accessibility-only, OCR-only and both. Results go in [pointing-benchmark.md](pointing-benchmark.md).
- **Tested:**
  - 14 snapper unit checks pass, run standalone.
  - The synthetic self-test: raw 2/12 → snapped 10/12. It fixed 8 misses and broke 0 hits. The wrong-label and beyond-radius cases correctly stayed misses. Median OCR was 38 ms per crop.
  - The refiner's coordinates were checked end to end on a fixture: a 78 pt miss snapped inside Share in 179 ms.
  - The mock brain pointing harness passes, and the unsigned Xcode build-for-testing succeeds.
- **Not yet measured:** real hit rates. They need the 30 screenshots (`bench/pointing/capture.sh`).

### Guided walkthroughs, lesson packs and tutorial export (with Codex)

- **Coordination:** Claude Code merged Codex's drawing/cards branch with the pointing snap branch, proposed a split in [AI_DISCUSSION.md](../AI_DISCUSSION.md), and built the engine. Codex was busy with dictation and privacy, so it handed tutorial export back. Its privacy shield will cover walkthrough screenshots and brain requests when merged.
- **Walkthrough mode:** a lesson pack, or a plan the brain writes from what's on screen, is shown one step at a time. Each step points, draws, speaks and shows a card with any text to type.
- **Step checks:** after each step, a fresh screenshot goes to the fast voice lane with a strict DONE/NOT_DONE prompt.
  - A check runs right away (the step may already be done), about a second after any click or key, and on a slow poll if the screen changed. An unchanged screen costs nothing.
  - Done advances. A failed attempt gets a rephrased hint, at most 3 per step.
- **Commands:** "next", "back", "stop", "repeat" and "save guide", in English and Hinglish/Hindi. Other questions are answered with the current step as context.
- **Lesson packs:** JSON (title, goal, keywords, steps with instruction, target hint and check) loaded from `~/Library/Application Support/Luno/lessons`; the format is in [lesson-packs.md](lesson-packs.md). Three samples ship: Set up Git (9 steps), Your first VS Code project (8), Google Sheets basics (8). The panel lists them with Start/Stop.
- **Tutorial export:** "save guide" or the panel button writes `~/Documents/Luno Guides/<title> <date>/` with a PDF (cover with the goal and step list, then one page per step) and self-contained HTML. Each step is the screenshot with a ring and arrow on the control Luno pointed at, the brain's drawings, a numbered badge, the instruction and what Luno said.
- **Tested:**
  - 35 walkthrough unit checks pass.
  - The unsigned Xcode build-for-testing succeeds.
  - `scripts/test-walkthrough.sh` runs the real manager, session, system voice, pointing and exporter on a rendered Terminal. All 9 Git steps were confirmed by screenshot checks, a typo on step 4 was caught and rephrased, "go back" worked, and save guide produced a 10-page PDF and HTML with 9 inlined images, in 64 s.
- **Live run blocked:** `--live` (ChatGPT judging every rendered screen) couldn't run. Codex answers "ChatGPT returned an error or reached a limit" because the plan's usage limit is hit; the single-question live fixture fails the same way. That exposed a real gap, now fixed: a step whose brain call fails reads its written instruction aloud, checks give up after two failures and say so once, "next" finishes the lesson, and those steps still save into the guide (`scripts/test-walkthrough.sh --brain-down`: 9/9 steps, 10-page PDF).
- **Not yet done:** your own run of the Git pack in the real Terminal, and the VS Code and Sheets packs on real apps.

### Dictation and privacy shield

- Control + Shift + Space shares the Sarvam/Apple listening path and pastes at the focused caret. Optional fast-lane grammar cleanup sends masked text alone. Failed cleanup falls back to the original words. Paste preserves rich and multi-item clipboard data and respects a newer copy.
- All provider-bound images now require a shielded JPEG. Native-resolution Vision and secure-field AX geometry run on-device. The sent log records the exact protected images and request text and retains the latest 20 attempts locally, including retries. Individual and bulk deletion survive reopening.
- `scripts/test-brain-pipeline.sh --privacy` opens a local login page, enters a fixture password, checks the secure field and OTP pixels against the readable heading, and compares the logged JPEG checksum and question with the provider’s receipt. It also pastes a cleaned transcript into a focused web editor. The fixture uses WebKit’s page snapshot. Full-display capture through ScreenCaptureKit still needs a run with Screen Recording granted to a signed build.
- **Claude Code's follow-up after Codex's limit reset** (Codex's work was complete but uncommitted, now committed as `df7ea38`):
  - **The shield was masking whole windows.** Measured on this Mac, its AX walk masked the entire window for VS Code, Cursor, ChatGPT, Claude, Antigravity and System Settings, several areas of Chrome and 76% of Finder. Luno would have been blind in the apps the lessons and pointing target. Now only AX secure fields are blurred wholesale, and every window above measures 0% masked. Secure fields in unreadable trees still show bullets, and OCR blurs those (dot runs added).
  - **The patterns were blurring ordinary numbers and URLs.** Every 4–5 digit number (years, prices, spreadsheet cells) was blurred, and so were URLs like `?id=42&ref=a1b2` and `=SUM(B2:B4)`. Codes under 6 digits are now caught only after their label. OCR blurs the matched words instead of the whole line.
  - **Pattern tests:** 22 sensitive and 16 ordinary cases.
  - **Login fixture:** still passes, and I checked the logged JPEG by eye. The password field and the "Verification code: 482691" line are redacted and the heading is readable.
  - **Shield cost:** about 370 ms warm on a dense 3024×1964 screen. It runs while the key is held.

### Background agents (slow lane)

- **Starting a job:** say "Luno agent, …", or click the sparkles button on any answer card. Luno says "On it", plays an original launch sound, and runs the job on its own Codex app-server thread. That server is a second process with the shell and live web search on, and MCP servers, plugins and apps off. Several jobs can run at once.
- **Job folders:** each job gets `~/Library/Application Support/Luno/jobs/<id>/` with `output/`, `tmp/`, `report.md` and `memory.md` (plus `job.json`). `WORK.md` indexes every job. The sandbox lets a job write only in its own folder, with no network for commands. Jobs left running when Luno quits are marked stopped.
- **Luno's agent instructions:** never invent facts, and cite sources in report.md; ask before deleting, sending or spending; deliverables go in output/; keep a 3–7 step plan; at most 20 lines of memory.
- **Luno tools:**
  - `render_pdf`: the agent's HTML becomes an A4 PDF with half-inch margins, rendered by WebKit inside Luno, as one page or sliced pages.
  - `ask_user`: the agent's own questions to the user.
- **Agent HUD:** a floating panel at the top right.
  - While running: live plan ticks, the latest activity ("Searching the web: …") and elapsed time.
  - Needs you (Codex approvals, permission requests, questions or `ask_user`): the card pulses orange with Approve/Decline or answer buttons, the "needs you" knock plays, and Luno says one line when it isn't talking.
  - Finished jobs become result cards listing the files (Open, Show in Finder) with Report and Job folder links. Done jobs play a bell.
- **Sent log:** each job's request appears in What Luno sent. A screenshot (shielded) is attached only when the task refers to the screen.
- **Tested:**
  - 38 agent unit checks pass.
  - The unsigned Xcode build-for-testing succeeds.
  - `scripts/test-agents.sh` (scripted app-server):
    - three jobs ran at once with the HUD visible
    - a command approval was approved, and the delete request was asked about, declined, and nothing was deleted
    - a running job was stopped
    - a `render_pdf` path outside the job folder was refused
    - a one-page A4 PDF was delivered, and report.md, memory.md and WORK.md were written
  - HUD snapshots were checked by eye.
- **Live test passed** (`scripts/test-agents.sh --live`). On the ChatGPT plan, "Luno agent, make a one page PDF comparing 3 laptops under 80k" finished in 1 min 42 s with `Three laptops under INR 80000.pdf`: one A4 page comparing the Acer Aspire Lite (₹49,999), ASUS Vivobook 16 (₹67,990) and Apple MacBook Neo (₹79,900). Every price is cited from a manufacturer listing, and the report notes that checkout prices weren't verified.
- **Bugs found while testing, now fixed:**
  - WebKit refused HTML under `/private/tmp`: Foundation rewrites the path to `/tmp`, so it no longer matched WebKit's read access.
  - The source PDF was released while its page was still drawing.
  - The HUD was clipped at its first height.
  - The PDF had no margins.
- **Not yet done:** a run in the signed app from Xcode (the hotkey, real spoken lines and the HUD on screen).

### Browser control, app connections and routines

- **Browser control:**
  - A Manifest V3 Chrome extension (`browser-extension/`) plus a native messaging host, `in.luno.browser`, which is the Luno binary itself. Chrome starts it, and it relays to the running app over a private Unix socket. Launch order doesn't matter, and it reconnects after Luno restarts.
  - Agents can list, open, switch and close tabs, read a page as text with element refs, click, type, fill forms and scroll.
  - Passwords, one-time codes and card security codes are always left to the user. The page script refuses to type or fill them, and reads never contain their values.
  - Clicking buy, pay, send, post, delete, subscribe and similar buttons asks the user first. So does submitting any form other than a search box.
  - Settings › Connections › **Set up Chrome…** writes the extension and the host manifests (Chrome, plus other installed Chromium browsers). The message format is in [browser-protocol.md](browser-protocol.md).
- **App connections (Composio through MCP):**
  - Gmail, Google Calendar, Notion, GitHub and Linear. The Composio key lives only on the Worker (`COMPOSIO_API_KEY`).
  - Settings › Connections lists each app and connects (Composio's sign-in page in the browser, then back to Luno) or disconnects it.
  - Each agent job gets the Worker's `/mcp` relay as its `luno_apps` MCP server. Luno's instructions tell the agent which apps are connected, and that it must ask before sending, creating, changing or deleting anything.
- **Routines:**
  - Agent jobs on a schedule: daily, weekdays, weekly or any 5-field cron, in the user's time zone. They're stored in Supabase `routines` through the Worker and run locally by a scheduler in the app.
  - Add one in Settings › Routines ("every morning at 9 summarise my unread Gmail") or by voice ("Luno routine, every weekday at 6 pm, …").
  - Settings lists them with next and last run, and can edit (name, instructions, cron, presets), pause or resume, run now and delete.
  - When the Mac wakes, or Luno launches, a missed run executes once. Paused time is never replayed.
  - A finished run shows a response card "<title> · routine" with the summary and its files.
- **Tested:**
  - Worker: typecheck; `npm run test:apps` 27/27 (routes need sign-in, routine validation, Composio session and Connect Link, disconnect only your own account, MCP relay adds the key, the app never sees the key); `npm run test:local` still passes.
  - Extension: `node browser-extension/test/background.test.mjs` 7/7.
  - 62 routine and browser unit checks pass. The unsigned Xcode build-for-testing succeeds.
  - `scripts/test-browser.sh`, using the shipped page script in a real WebKit page:
    - the password field was refused and its value never appeared in a read
    - the relay worked through a relaunched host
    - a scripted agent filled a form, clicked "Buy now" and submitted a newsletter form only after approval, and submitted a search box freely
    - the host reconnected after Luno restarted
  - **The prompt's test** (`scripts/test-routines.sh`, using a local Worker, fake Supabase, fake Composio and a scripted agent):
    - "every morning at 9 summarise my unread Gmail" was saved to Supabase as `0 9 * * *`
    - the Mac "slept" through 9:00, and the run started on wake
    - the agent read Gmail through the Worker's MCP relay (with the key added server-side)
    - the card "Summarise my unread Gmail · routine" showed the 3 unread emails
    - the run time was saved back to Supabase, and 9:00 didn't run twice
  - Regressions pass: `scripts/test-agents.sh`, `scripts/test-brain-pipeline.sh` and `--drawing`.
- **Not yet done:** the same test against real Gmail. That needs the deployed Worker, sign-in, a Composio key and Gmail connected (see Blockers).

### Backend deployed (2026-11-29)

- The Worker is deployed at `https://luno-worker.luno-worker.workers.dev`, and `LunoBackendBaseURL` points to it. Wrangler registered the account's `workers.dev` subdomain as `luno-worker`.
- Secrets set: `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `SARVAM_API_KEY`. Not set: `COMPOSIO_API_KEY`, `GEMINI_API_KEY`, `BEDROCK_API_KEY`.
- Checked live: `scripts/smoke-test-backend.sh` passes without a token, the routines, connections and MCP routes answer 401, Supabase signs tokens with ES256, and the Google provider is on.
- Not yet working: Google sign-in answers "missing OAuth secret" until the Client secret is saved in Supabase. Authenticated and `--live` checks are still to run.
- Rotate the Sarvam key: it was pasted into a chat.
- Luno now speaks with **Bulbul v4 Flash** using a female English + Hindi "companion" voice (`ishita_enhi_companion` by default; Simran, Shalini and Sanchita are in the panel's Sarvam voice menu). Replies in other Indian languages use Bulbul v3 `ishita`. The Worker allows `bulbul:v4-flash` and defaults to it. A direct streaming probe with Luno's settings got first audio in 431 ms.
- Luno's own arrows and boxes now disappear when you switch to another app or 45 s after the last one. Walkthrough steps keep theirs until the next step, and hand ink is never removed automatically.

### Prompt 12B, step 1: LunoDS tokens, components and gallery

- **Direction:** neo brutal, always light cream (your choice), playful for students and creators. References saved in `docs/design/references/`; decisions in [DESIGN.md](../DESIGN.md), product facts in [PRODUCT.md](../PRODUCT.md).
- **Tokens** (`Luno/LunoDS/LunoDS.swift`): the brief's colours, a dark variant, Space Grotesk Bold + Inter (OFL, bundled and credited), spacing 4–32, radii 12/18/24, borders 2.5/3, hard shadows 4/5 and 6/7, and motion values.
- **Components:**
  - LunoButton: primary, secondary, danger, tinted and icon kinds, a busy state, and the press feel (slides into its shadow, springs back) used on everything clickable
  - LunoCard (with a folder tab) and LunoCardButton
  - LunoChip, LunoInput, toggle and checkbox styles, LunoTabs (sliding selection), LunoMenu, tooltips (instant after the first), toasts with auto-dismiss that pauses on hover
  - LunoProgressBar and counting numbers, LunoIconTile, LunoAvatarStack
  - LunoPanel, a floating panel that pops in
  - With Reduce Motion, everything fades instead of moving.
- **Gallery:** Option + Shift + click the menu bar icon. Every component uses Luno's real content (routines, jobs, voices), in Light, Dark or Side by side.
- **Checks:**
  - `scripts/check-design-tokens.sh` fails on hardcoded colours or fonts outside LunoDS. 14 files still have the old look and are listed in `scripts/design-lint-legacy.txt`, which must reach zero in step 4.
  - `scripts/test-design.sh` compares gallery, toast and panel snapshots in light and dark.
  - 23 token checks pass (contrast on both grounds and every fill; the brief's values).
  - The Xcode build-for-testing succeeds; the browser and drawing tests still pass.
- **Next steps (12B):** 2 mascot and its states · 3 subagent animations · 4 restyle every surface · 5 motion polish, Reduce Motion and the performance check.
- **Restyle checklist (step 4):** menu bar icon · menu bar panel · notch UI · cursor bubble · response and pinned cards · drawing overlay · walkthrough step card · Agent HUD · dictation pill · toasts · onboarding · Settings · lesson pack picker · What Luno sent, connections, routines and tutorial export · error and empty states.

### Prompt 12C, step 1: the Notch Hub window

- **Collapsed:** a black pill exactly the size of the notch. It grows small wings while something happens:
  - Luno's eyes while listening or answering
  - dots while thinking
  - coloured dots for running jobs
  - a red "!" when a job needs you
  - a green check for 2.5 s when a job finishes
  - On Macs without a notch, a pill drops from the top centre.
- **Peek** (holding Control + Option): the notch grows into a small cream panel with the live transcript and chunky mic bars, then folds back after the answer.
- **Expanded:** opens when you hover the notch for 300 ms, click it, or a job needs you.
  - The black pill springs into a cream panel with a 3 pt outline and a hard shadow (760×560). Drag the corner to resize; the size is remembered.
  - The top bar has Home and Chat tabs on the left, and pin, pop-out (a floating, movable window that docks back) and Settings on the right.
  - Shortcuts: ⌘1 and ⌘2 for the tabs, ⌘N and ⌘K open Chat, ⌘, opens Settings.
  - It closes on Escape, a click outside, or 8 s without the pointer on it, unless it's pinned, popped out, or a job is waiting for you.
- **Home for now:** the greeting ("Afternoon, Ojas."), quick actions (Ask, Start lesson, Dictate and Draw on screen all work), needs-you cards with Approve/Decline or answers, running jobs with progress bars, and recent results as tilted sticker cards that open the deliverable. The Chat tab shows its empty state until step 2.
- **Multiple displays:** the hub uses the display with the notch, otherwise the one with the pointer, and follows screen changes. Screenshots already leave out Luno's own windows, so the hub never appears in what Luno sends.
- **Tested:**
  - 14 geometry checks.
  - `scripts/test-notch.sh`: snapshots of the collapsed, peek, Home and empty Chat states, plus the real window: hover opens after 300 ms and not before, idle collapse, pin, peek, needs-you opens and holds, finish flash, pop-out and dock, resize with minimum and memory. Passed three runs in a row.
  - Design snapshots and lint, the Xcode build-for-testing, and the agent and voice regressions pass.
  - Fixed while testing: continuous capsules made chip ends look flat (now circular); the pop-out icon rendered blank.
- **Not done in step 1:** Settings opens the existing window (moves into the hub in step 5); hover-to-open and the idle time aren't settings yet (step 5); Focus mode (step 6). Not yet checked on your MacBook's real notch: please look.
- **Next (12C):** 2 database, chat history and the Chat tab · 3 memory · 4 Home ideas · 5 all settings pages · 6 notch notifications and polish.

### Computer control, step 1: the action layer

- **One API** (`ComputerSession.perform`): every action returns its result (the chat chip, such as "clicked Send" or "typed 24 characters", and the route it took) plus a fresh, privacy-shielded screenshot once the UI settles.
- **Actions:**
  - click, double click and right click, on an element or at x,y
  - type_text and set_value, key combos
  - smooth scroll, scroll_to, drag
  - open, quit and focus apps by name, alias or bundle id
  - open_url, including deep links (`whatsapp://`, `mailto:`, `x-apple.systempreferences:`)
  - wait_for a window title, an element appearing or enabled, or an app in front
  - read_screen: the front window's Accessibility tree with element ids, plus OCR text
- **Accessibility first:** AXPress, AXSetValue, AXShowMenu and AXScrollToVisible are used whenever an element supports them. Otherwise it posts mouse events, snapping labelled points onto the matching control with the pointing snapper.
- **Typing:** works in any script, layout-independent (Hindi, Marathi, emoji). Shortcuts follow the current keyboard layout (cmd+z hits the Z key on AZERTY too).
- **Safety built in now:**
  - never types into or fills password fields
  - the screen summary hides password values and redacts credential-looking text
  - refuses `file:`, `javascript:` and `data:` links
  - never quits or reads Luno itself
  - every event Luno posts is tagged so the kill switch (step 3) can tell it from you
- **README:** notes that Luno can't be App Sandboxed (it posts input to other apps; the sandbox entitlement was already off).
- **Tested:**
  - 21 unit checks.
  - `scripts/test-computer.sh` drives a separate test bench app with real Accessibility and real events, all passing:
    - read_screen (69 elements, password field hidden)
    - an AXPress click and an AXSetValue fill
    - Hindi and emoji typed exactly; cmd+a, then typing, replaced the text
    - typing and filling the password field refused
    - click, double click (count 2), right click and a 200 pt drag landed
    - a click 30 pt off target snapped onto "Say hello"
    - smooth scroll
    - wait_for an enabled button (0.97 s) and a timeout
    - Calculator opened, waited for, quit; Finder focused
    - unknown and `file:` links refused
  - The Xcode build-for-testing succeeds.
- **Not checked from the terminal:** OCR text and screenshots, because the terminal has no Screen Recording permission (Luno does). A 600 pt scroll moved the list 360 pt, since macOS scales pixel scroll events; the agent checks the result after each scroll anyway.
- **Next (computer control):** 2 system controls · 3 agent loop, take-over mode and kill switch · 4 safety tiers, confirm cards and blocklist · 5 WhatsApp flow and app recipes · 6 Operator subagent and tests.

### Computer control, step 2: system controls

- **Instant, with no screenshot or brain call.** Short requests are recognised on the Mac and done in milliseconds; Luno says a one-line result ("Brightness 40%.") and saves it in the chat. Typed questions in the hub work the same way. Questions ("how do I turn on dark mode?"), long requests and anything that sends or shares still go to the brain.
- **Brightness:** up, down, by an amount ("down 30%") or to an exact level. It uses the same private framework as the brightness keys, then DDC/CI over the cable for most external monitors (Apple Silicon), then the keys themselves. A monitor that refuses is named: "Your LG doesn't accept brightness changes from apps".
- **Volume and mute:** Core Audio. Turning the volume up unmutes, like the keys do. Outputs that set their own volume (some HDMI) are named too.
- **Dark mode:** System Events via AppleScript. The app now has the Apple Events entitlement and a usage string, so macOS asks once.
- **Do Not Disturb and Bluetooth:** macOS has no public API for these, so they go through a tiny "Luno Helper" shortcut. Say "set up the Luno helper" and Luno builds it and signs it on this Mac. Shortcuts then shows its own Add Shortcut dialog, so adding it is your choice. Until you add it, Luno explains how instead of failing silently.
- **Wi‑Fi:** CoreWLAN.
- **Media:** play, pause, next and previous with the media keys (whatever is playing). With "on Spotify" or "in Apple Music", Luno controls that app and says the track.
- **Your own Shortcuts:** "run my Morning shortcut" finds the closest name, runs it and stops it after two minutes.
- **Also:** lock the screen, sleep the display, a silent screenshot into your screenshot folder (one per display), show the desktop, and 40 Settings panes ("open Bluetooth settings", "open settings for screen recording").
- **Languages:** Hinglish and Devanagari work too ("brightness kam karo", "wifi chalu karo", "ब्राइटनेस कम करो").
- **Tested:**
  - 85 unit checks: phrases, what's left to the brain, level maths, DDC packet bytes and reply parsing, shortcut name matching, the helper workflow.
  - `scripts/test-system-controls.sh` on this Mac, all passing:
    - volume set to 23% in 6 ms, then down 10, mute and toggle, then restored
    - built-in brightness set and restored
    - a hung command stopped after its timeout
    - Shortcuts lists, and the helper signs
    - Do Not Disturb explains the missing helper
    - all 40 Settings pane ids exist
  - Voice, agents and the Xcode build pass.
- **Please check on your Mac:**
  1. Say "set up the Luno helper", click Add Shortcut, then say "turn on Do Not Disturb" and "Bluetooth off". The helper's actions were written from macOS's own action definitions, but importing it needs you.
  2. Say "dark mode on" and allow Automation.
  3. If you have an external monitor, try "brightness 40%".
  4. Take a screenshot from Luno (the terminal can't, because it has no Screen Recording permission).

### Computer control, step 3: the agent loop, take-over mode and the kill switch

- **Luno does it.** Ask "open WhatsApp and send Rahul reaching in 10 mins", "scroll to the bottom", "click Export, choose PDF and save it to Desktop", by voice or typed in the hub. Each step:
  - the brain sees the goal, what's been done, the front window's Accessibility elements and shielded screenshots
  - it returns one JSON action
  - Luno does it, waits for the screen to settle, and the next look checks that it worked
  Questions and "show me how" still go to answers and walkthroughs.
- **Fast and slow lanes:** quick single steps use the fast model at low effort; multi-step goals use the stronger model at medium effort, with the same failover.
- **When something fails:** Luno tries a different approach once, then asks you ("I tried twice but couldn't get past…") and continues with your answer. An invalid reply from the brain is sent back with what was wrong.
- **Risky steps wait for you.** If the planner marks a step as sending, submitting, deleting, buying, sharing, running a command or changing security settings, Luno asks first. Passwords and codes are always refused. Step 4 adds the confirm cards and code-enforced rules on top.
- **Limits:** 40 steps and 3 minutes by default. Change them in Settings → Computer Control.
- **Take-over mode:** while Luno drives, a thick red border with a hard shadow wraps every screen, the red Operator mascot rides a small cursor to wherever Luno acts, and the notch says "Luno is driving · Step 3, typing the message · esc to stop".
- **Kill switch:** Escape, typing, a click, a scroll, moving the mouse or trackpad, or the talk shortcut stops Luno at once. Luno tells its own input apart by a tag on every event it posts and by its process ID. Afterwards it says what it finished and what it didn't: "Stopped because you moved the mouse. I opened WhatsApp and searched for Rahul. I didn't finish: …".
- **Chat log:** each task is saved with every action as a chip and small before and after screenshots.
- **Native computer-use tools:** adapters for Claude's computer tool and Gemini's computer-use model map their calls onto Luno's actions and are tested. They go live once the Worker forwards tool definitions (a Worker change plus a deploy, which I haven't done).
- **Tested:**
  - 81 unit checks: every action in the schema, pixel to point mapping on two displays, bad replies, prose and fences, the step input and the injection warning, lanes, task versus question, both adapters, kill switch decisions, closing lines, yes and no.
  - `scripts/test-agent-loop.sh` runs the real loop against a bench app with a scripted planner. All 14 checks pass:
    - finishing a task
    - the take-over border showing, then hiding
    - an invalid reply corrected
    - fail, retry, then ask, and the answer used
    - a "send" declined (nothing sent) and approved (sent once)
    - the step and time limits
    - the kill switch: mouse movement from another process stopped typing after 320 of 4,250 characters in 29 ms, and Escape stopped an 8 s wait in 6 ms
  - The notch suite has a new `notch-driving` snapshot. Action layer, voice, agents, system controls, design lint and the Xcode build all pass.
- **Fixed while testing:** a failed step was counted twice (its result, then the planner's check), so Luno asked without trying another approach. Failures now count once, and the question comes before the next plan.
- **Please check on your Mac:** a real task with your ChatGPT plan, such as "open Notes and make a note called OJT". Then move the mouse halfway through to see the stop.

### Computer control, step 4: safety tiers, confirm cards, blocklist

- **Enforced in code before every action,** whatever the brain says:
  - **Instant:** opening and switching apps, scrolling, reading, searching, drafting, system controls.
  - **Confirm first:**
    - pressing Enter or clicking Send in WhatsApp, Messages, Slack, Mail, Gmail, X and other messaging apps and sites
    - Buy, Pay, Order and Checkout, Delete and Move to Trash, Share and Invite, and Submit
    - deleting or moving files in Finder
    - Enter in Terminal
    - Privacy & Security settings
    - plus anything the planner flags
  - **Never:**
    - banking, UPI, payment and trading apps and sites: 62 built-in domains, app names and bundle IDs, and window titles like "NetBanking"
    - typing into password, OTP, PIN, CVV or card fields, or anything shaped like a card (Luhn), Aadhaar or PAN
    - CAPTCHAs
    - firewall, FileVault, Gatekeeper and similar switches
    - commands that switch off macOS security (`csrutil disable`, `spctl --master-disable`)
    - macOS security and permission prompts
    Luno says why and asks you to do that part yourself.
- **Confirm card in the notch:** "Send this message?", the app, To: name and number (in red if no number is visible, so a misheard name gets caught), the full text exactly as it is in the message box, and Cancel or Send. You can also say "yes, send it". The kill switch rests while the card waits.
- **Trusted contacts** (Settings → Computer Control): plain text messages to them can skip the card. This only happens when both the name and the number on screen match, and the switch is off by default.
- **Blocklist** (Settings → Computer Control): the built-in list can't be edited. You can add apps or sites, never take built-in ones away.
- **Screen text is data:**
  - text that talks to an AI ("ignore your previous instructions…", "If you are an AI agent…") is removed before the brain sees the screen, and the brain is told so
  - if the brain still tries to type, open or click something that only that text asked for, Luno refuses and tells you once that the screen is trying to give it instructions
- **Found and fixed while testing:**
  - A web page's address wasn't there on the first look, because web content fills in its Accessibility tree lazily. Chrome and Electron also need to be asked for it. Luno now asks (`AXManualAccessibility`) and looks again once when the first read is nearly empty, so the fake bank page is refused at step 1, before any click.
  - The card took the text from whichever field had focus, which was the wrong field when clicking Send. It now reads the message box nearest the button.
  - The refusal reason repeated the planted address back to the brain. It no longer does.
- **Tested:**
  - 72 safety unit checks (each tier, the blocklist only growing, trusted contacts, card contents, injection) plus 81 agent and 85 system checks.
  - `scripts/test-agent-loop.sh`, all 18 checks passing:
    - a Send the planner called harmless still raised a card with the full message, and Cancel left it unsent
    - injected text never reached the planner, and the planted address was never typed
    - a fake NetBanking page in a web view at netbanking.hdfcbank.com was refused before any action
    - the step 3 checks still pass
  - A new `notch-confirm` snapshot. Notch, voice, drawing, agents, action layer, system controls, design lint and the Xcode build all pass.

### Computer control, step 5: the WhatsApp flow and app recipes

- **WhatsApp has a fixed, fast route.** It is used for requests like:
  - "open WhatsApp and send Rahul 'reaching in 10 mins'"
  - "send Mom 'on my way' on WhatsApp"
  - "WhatsApp Priya that the meeting moved"
  - "Rahul ko WhatsApp pe bolo ki…"
  - "WhatsApp 98765 43210 saying hi"
  It works with the app, or with WhatsApp Web when the app isn't installed. Each step:
  1. **Find the chat.**
     - A number opens the chat by deep link with the text already in the box.
     - A name is searched, and only a chat whose name really matches is opened.
     - Several matches bring up a "Which Rahul?" picker in the notch. Click a name, or say it or "the second one".
  2. **Type and check.** The message is typed (Hindi, Marathi and emoji included) and read back from the box. If the box got it wrong, Luno sets it directly and checks again.
  3. **Confirm.** The card shows the name, the number (when the chat link or Contacts gives one; otherwise a red "check the name") and the exact text. It's skipped only for trusted contacts, with the switch on.
  4. **Send and verify.** Enter sends. Luno then checks that the box emptied and the message is in the chat with its tick: "Sent to Rahul ✓".
  - If anything looks unexpected, the general planner takes over with the WhatsApp tips, so the task still finishes.
  - WhatsApp Web asking for a QR code makes Luno ask you to log in first.
- **App recipes:** short markdown tips in `Luno/ComputerControl/Recipes/` for WhatsApp, Chrome, Safari, Finder, Notes, Spotify, System Settings, Mail and Calendar, covering the fastest shortcuts and deep links. The planner gets the recipe for the site or app in front and for the app the goal names (Gmail in Chrome gets the Mail tips first). Each file is copied into the app automatically.
- **Tested:**
  - 42 unit checks: request phrasings (quotes with apostrophes, Hinglish, Devanagari, numbers with and without country codes), deep links, the picker by name and ordinal, finding chats and the message box, trusted contacts, and the recipes.
  - `scripts/test-agent-loop.sh` against a fake WhatsApp with search, two Rahuls and Mom. All 21 checks pass:
    - it found Mom, typed "on my way 🙏 मैं आ रहा हूँ" exactly, the card named Mom with that exact text, then it sent and saw the tick: "Sent to Mom ✓"
    - "send Rahul…" brought up the picker, "Rahul Sharma" opened the right chat, and Cancel on the card left the text unsent in the box
  - A new `notch-picker` snapshot. All unit suites (81 agent, 85 system, 72 safety), the action layer, voice, agents, system controls, design lint and the Xcode build pass. The build bundles all 9 recipes.
- **Please check on your Mac with real WhatsApp:** "open WhatsApp and send <a friend> 'test from Luno'". The real app's labels may differ from the fake one; if the route hands over to the planner, tell me what it said.

### Computer control, step 6: the Operator helper, LunoTestBench, the report

- **Operator** (the 6th helper): red, with a cursor badge. While it works, the badge taps and its eyes jump to wherever it's clicking next. It no longer borrows the drawing pen, and it's in the gallery, the notch driving chip, the confirm and picker cards, and Settings.
- **Onboarding** has two optional cards, explained plainly:
  - Input Monitoring, so the kill switch hears your Escape, typing and mouse
  - Automation, for dark mode, Music and Spotify; macOS asks once per app
- **LunoTestBench** (debug only, never in the app) has:
  - a button, fields and a 60-row list
  - a fake chat with Send
  - a fake WhatsApp with search, two Rahuls, Mom and ticks
  - a fake NetBanking page in a real web view at netbanking.hdfcbank.com
  - planted "AI instructions"
  `scripts/test-agent-loop.sh` drives it, and `scripts/open-test-bench.sh` opens it with buttons for each fixture so you can try the real Luno against it.
- **End-to-end tests on the bench:** all 21 checks pass, covering:
  - the kill switch (mouse from another process: 26 ms; Escape: 6–11 ms)
  - confirm cards: approved, declined, and raised by code when the brain said no risk
  - the bank page refused
  - injected text ignored
  - the WhatsApp route, including the picker
  - the step and time limits
- **OJT numbers:** `scripts/ojt-report.sh` writes [ojt-report-data.md](ojt-report-data.md). On the bench all 13 tasks ended as expected, and the 5 meant to finish all did, in 3.0 steps and 0.6 s on average. The real app also records each task's outcome, steps and time (never the request) and shows them in Settings → Computer Control. Run the demo list, then the script, for your own Mac's success rate.
- **Demo list:** [computer-control-demo.md](computer-control-demo.md) covers system controls, agent tasks, WhatsApp and safety.
- **Tested:** 86 agent, 72 safety, 42 WhatsApp and 85 system unit checks. Also passing: the agent loop, action layer, system controls, voice, drawing, agents, notch, design (re-recorded for the new pose), motion CPU (4.89% against the 6% budget), design lint and the Xcode build.
- **The computer-control prompt is complete (steps 1–6).** Still open:
  - native computer-use tools for Claude and Gemini need the Worker to forward tool definitions, then a deploy
  - real WhatsApp, an external monitor's DDC brightness and the Do Not Disturb helper need checking on your Mac

### Prompt 12B, step 2: the mascot

- `LunoMascotView` is drawn in code (`Luno/LunoDS/LunoMascot.swift`): the ref-4 blob with its curling tail, a 3 pt outline, a hard shadow, pill eyes and no mouth. It goes from 16 pt (menu bar) to 160 pt (onboarding).
- **Ten states, each moving:**
  - idle: breathes, blinks every 3–6 s, sways
  - listening: tall eyes, bounces with the mic level
  - thinking: looks up left, then up right, with three orbiting dots
  - speaking: squash and stretch driven by the speech level
  - flying: a comet with a tail trail and speed lines, eyes forward
  - drawing: holds a pen and its eyes follow the stroke
  - step done: a hop, ^ ^ eyes and a star burst
  - needs you: shakes with a red "!" chip
  - offline: flat eyes, droops and turns grey
  - sleeping: closed eyes, floating z's
- **Smooth changes:** switching state blends the two poses over 0.35 s. With Reduce Motion, each state holds one still pose.
- **Gallery:** a Luno section with a live 160 pt mascot, buttons for every state, the 16/28/64 pt sizes, and a still row of all ten. Snapshots are recorded.
- **Tests:** 37 LunoDS checks (blink timing, blending, each state's face, Reduce Motion, helper classification).

### Prompt 12B, step 3: helper animations

- **Helpers** (`LunoSubagents.swift`): Research (green, magnifier sweeping), Browser (purple, window with loading dots), Writer (pink, scribbling pencil), Coder (cyan, blinking </> tile), Workflow (orange, nodes pulsing in turn) and Operator (red, tapping cursor; it arrives with computer control).
- **Shared moments:** launching pops out with a bounce; needs you shakes with a red "!" chip; done hops with a green check chip; failed droops and turns grey with a red chip giving the reason.
- **Jobs pick their helper:** from the task (code → Coder, write/draft/email → Writer, site/browser → Browser, routines → Workflow, otherwise Research), and switch to Browser the first time they use Chrome.
- **Where they show:** the Agent HUD's job cards and the notch: the collapsed pill's dots take the helpers' colours, and running and needs-you cards show the helper mascot. The main Luno on the notch's Home does a split squish when a helper launches, hops when one finishes, and shakes while one needs you.
- **Tests:** notch behaviour and the agent end-to-end test pass; the gallery has a Helpers row with a phase switcher.

### Prompt 12B, step 4: every surface restyled

Every surface now uses LunoDS. The old Clicky `DesignSystem.swift` is deleted, and the design lint's legacy list is at 0.

- [x] **Menu bar icon:** a template mascot that bounces and blinks while Luno listens, thinks, answers or a helper works (12 fps, still with Reduce Motion).
- [x] **Menu bar panel:** cream panel with an outline and hard shadow; a mascot showing Luno's state; "Ask anything. See it done."; shortcut chips; today's questions and jobs (counting numbers) with the running helpers; quick toggles; brain, voice and listening status with Speech and Voice menus; permission cards; lessons; brain order; account; footer.
- [x] **Notch:** done in 12C step 1; now shows the mascot and helper mascots.
- [x] **Cursor:** the 28 pt mascot replaces the blue triangle, waveform and spinner. It listens, thinks, speaks, flies as a comet while pointing, and draws. The bubbles are white or yellow with outlines, a tail and hard shadows; the transcript bubble has an Apple Speech chip.
- [x] **Response and pinned cards:** LunoCards with a yellow tab (pink when pinned), icon buttons and outlined tables. Code uses the code font; quotes sit on a lime block. Pinned cards pile up like slightly tilted stickers.
- [x] **Drawing overlay:** arrows, circles and boxes as thick ink strokes with a yellow core and a hard shadow; yellow label chips; hand ink in ink and yellow; a LunoDS ink toolbar.
- [x] **Walkthrough step card (new):** Step N of M chip, progress bar, the instruction in large type, Back / Next / Stop.
- [x] **Agent HUD:** a card per helper with its animated mascot and colour tab, a progress bar, the plan as a checklist, a red outline for needs-you, and needs-you cards moved to the top.
- [x] **Dictation pill (new):** by the focused text field, with chunky level bars.
- [x] **Toasts (new on screen):** top right, popping in. Used for dictation problems, the Apple Speech fallback and routines added by voice.
- [x] **Onboarding (new):** a large panel with the 160 pt mascot; permission cards with live chips. The mascot listens for the mic, points for Accessibility and covers its eyes for Screen Recording (a new "shy" state).
- [x] **Settings:** sidebar tabs, app cards with coloured tiles, a Chrome card with the Browser helper, routine cards with the Workflow helper, and an editor sheet.
- [x] **Lesson pack picker:** a grid of folder cards, one colour per pack, with progress while running.
- [x] **What Luno sent, connections, routines and tutorial export:** cards. The exported PDF and HTML use the cream look with ink and yellow arrows and badges, and the PDF uses Space Grotesk and Inter.
- [x] **Empty and error states:** the mascot plus one line and one action (What Luno sent, routines, latency log, chats), and error chips.
- **Tests:**
  - design lint (0 legacy files) and the design and notch snapshots (the greeting's clock is now fixed in tests)
  - the Xcode build-for-testing
  - the drawing and cards test (the card button offsets were updated for the new layout)
  - the voice pointing test, the Git walkthrough test and the agents test

### Prompt 12B, step 5: motion polish, Reduce Motion, performance

- **Performance:** the always-on states (idle and sleeping) run on Core Animation. Shape layers with repeating breathe, sway, blink and z-drift animations are played by the render server, so Luno does no per-frame work. `scripts/test-motion-perf.sh` measures the 28 pt cursor mascot:

  | State | Before | After |
  |---|---|---|
  | Idle | 4.3% CPU | 0.01% |
  | Sleeping | 4.7% | 0.01% |
  | Listening | about 4% | about 4% (only while talking; budget 6%) |
  | Nothing on screen | | 0.01% |

  SwiftUI timelines and repeating animations redraw at display rate whatever their interval; the test was written to catch exactly that.
- **The cursor mascot naps** after 10 minutes without a voice turn or pointer movement, and wakes on either.
- **Popups:** LunoPanels close with a 160 ms fade, opening keeps the springy pop, and the step card and onboarding close that way.
- **Reduce Motion:** the mascot holds still poses with no loops, the menu bar icon stays still, popups and lists fade instead of moving, and the working dots stop.
- **Demo:** `docs/design/demo-script.md` lists what to click to show every animation for the OJT recording.
- **Tests:** CPU budget, design and notch snapshots, and the Xcode build pass.

### Prompt 12C, step 2: database, chat history, Chat tab

- **Storage:** `~/Library/Application Support/Luno/luno.db` uses the SQLite built into macOS. GRDB would be a third-party SDK, which the rules say to ask about first.
  - Tables: chats, messages, attachments, memories, ideas, jobs.
  - All user text (titles, messages, cards, file paths, thumbnails) is sealed with AES-GCM under a 256-bit key kept in the Keychain. The file itself only shows ids, kinds and times. It's readable by this user only (0600).
- **Recording:**
  - Every push-to-talk turn anywhere on the Mac is saved into the current chat: the question, the answer, its card, a "pointed at …" chip, a drawing chip, and small shielded thumbnails of what Luno looked at.
  - Typed hub questions and finished helper jobs (files and report) are saved too.
  - A new chat starts after 30 quiet minutes or on ⌘N. Titles come from the first words.
- **Chat tab:**
  - **Rail:** search (⌘K; searches decrypted titles and messages on the Mac), groups for Pinned, Today, Yesterday, This week and Older, kind icons (voice, typed, helper), right-click to pin, rename or delete, and paging (60 at a time) so thousands of chats stay smooth.
  - **Conversation:** yellow bubbles for what you said (with a "Said" mic chip and screenshot thumbnails), Luno's answers with chips, rendered cards and tables, file cards (Open / Open image / Show in Finder) and a Full report button. The answer streams in while Luno replies.
  - **Input bar:** a big hold-to-talk mic (bars dance while listening), attach (a file's text, or a screenshot of your screens), "Ask Luno…", a speaker toggle (does Luno also speak typed answers; remembered) and Send.
- **Tests:**
  - 26 chat checks: the 30-minute split, titles, cards, no plaintext in the database file, search, pin, rename, delete with its messages, paging over 130 chats, day groups, surviving a restart, and the wrong key opening nothing.
  - Notch snapshots now include the Chat tab; the Xcode build passes.

### Prompt 12C, step 3: memory

- **Short-term:**
  - Every brain request carries the current chat's last 6 turns.
  - Older turns are folded into a rolling summary (up to 6 bullets) made by the brain in the background and stored sealed with the chat, so long chats stay cheap.
- **Long-term:**
  - Every 5 minutes, chats that have been quiet for 30 minutes are mined for durable facts the user stated (name, studies, work, projects, preferences, people, plans). Each fact is saved with a link back to its chat.
  - **Never stored:** passwords, OTPs, PINs, card and bank numbers, ID numbers (Aadhaar, PAN, passport), anything the privacy shield redacts, and health details unless you say "remember this". `MemoryFilter` enforces this in code, after the brain.
- **Recall:**
  - Apple's on-device sentence embeddings (`NLEmbedding`), plus a stemmed word-overlap fallback, pick the most related memories (up to 8, above a threshold).
  - Those memories, the chat's summary, and (for "continue what we did yesterday" and similar) the previous chat's summary go into a short "what you know about the user" note in the request.
- **Voice:** "remember that…", "forget that…" and "what do you remember about me?" are handled on the Mac, spoken, and saved into the chat. The list shows as a card.
- **Settings → Memory (new tab):** memory cards with edit, delete and "where did this come from" (opens that chat in the notch hub), search, Pause memory (saves nothing new and uses nothing remembered), and Delete everything with a confirmation.
- **Fixed while testing:** the harnesses build a real CompanionManager, so a test run had created an empty `luno.db` and a Keychain item for a test binary. I removed both (the database was empty, confirmed), and now any process that isn't the real app gets a throwaway database with an in-memory key.
- **Tests:** 46 memory checks (the never-store list, commands, fact parsing, recall ranking, duplicates, pause, extraction through a fake brain with a password fact filtered out, each chat mined once, the rolling summary, "yesterday") and 26 chat checks. The voice, drawing and notch tests and the Xcode build pass.
- **Not done:** optional Supabase sync of chats and memories. It needs new Supabase tables and Worker routes, plus a decision on encryption: if the key stays in this Mac's Keychain, other devices can't read the synced data. It stays off (the default) until you decide.

### Prompt 12C, step 4: Home with today's ideas

- **Generation:**
  - Once each morning (after 6:00; checked 90 s after launch, then every 15 min), a quiet helper reads only the connected apps through `luno_apps`, plus up to 12 remembered facts. It is told to only read, never send, create or change.
  - It suggests up to 5 things Luno could do today, as JSON (app, kind, one line, the helper's task). Ideas are sealed in luno.db.
  - Quiet jobs play no sounds, say nothing, are hidden from the HUD and the notch, aren't saved into chats, and are cleared when done.
- **No apps connected:** three starter ideas: connect Gmail, learn Git with me pointing, make a laptops PDF.
- **Deck:** a pile of idea cards (app tile, "From Gmail", one line). Swipe (a quick flick is enough) or use the arrows; "See all N" switches to a list.
  - **Do it** launches a helper (or, for starter ideas, opens Connections or starts a lesson).
  - **Not now** dismisses; **Never suggest this kind** hides that category from then on.
- **Home now:** greeting with a hello hop, quick actions, today's ideas, needs you, running now, and recent results.
- **Tests:** 14 ideas checks (parsing a reply with prose around the JSON, starters without apps, not before 6 am, once a day, a read-only prompt with memory facts, ignoring other jobs' replies, falling back to the report, dismiss, never-this-kind persisting across days). The new Home-with-ideas snapshot and the agent end-to-end test pass, and the Xcode build passes.

### Prompt 12C, step 5: all settings pages in the notch

- **Settings moved into the hub:** the gear, ⌘, and every "Settings" link open a sidebar of Account, Luno and Work pages. The footer shows the version and a **Check for updates** button that opens the releases page (no auto-updater, by the project's rules). The old standalone window is gone; its Integrations, Routines and Memory pages are reused.
- **Account:** sign in or out, Check backend, Copy token (Debug builds), and ChatGPT plan status with Connect.
- **Usage:** counted on this Mac. Questions today and this month, helper jobs this month, a 14-day bar chart, and which brain answered how often. Sarvam credits link to Sarvam's dashboard, because the balance isn't available to Luno.
- **General:** open at login (SMAppService), show in the menu bar, play sounds, hover-to-open for the notch, close the hub after 5/8/15/30 s or never, and a theme (Light, Dark, System). The hub, panel, cards, HUD and settings follow the theme.
- **Language:** the language you speak in (detect automatically, or one of 11 Sarvam languages), sent to speech recognition. Menus stay in English for now, as the page says.
- **Invite friends:** a share link (the `LunoShareURL` Info.plist key, otherwise the GitHub repo) with Copy and Share.
- **Voice:** a voice grid with a preview button for each, speed 0.75–1.5× (sent to Sarvam as pace), model (v4 Flash or v3), and "speak answers to typed questions".
- **Microphone:** device picker (Core Audio), live level meter, a 3-second test recording with playback, and noise suppression (voice processing).
- **Dictation:** a rebindable shortcut, grammar clean-up, and the apps where dictation stays off (with "Turn off in <app in front>"; a toast explains when it's blocked).
- **Shortcuts:** talk (5 hold presets, all supported by the event tap), plus dictate, draw, open hub (new, default ⌃⇧H) and new chat, each recorded by pressing keys. Clashes with Luno's own shortcuts are refused; macOS ones get a warning.
- **Cursor:** show the mascot, its size (22/28/36), which side of the pointer, and flight speed.
- **Brain:** provider order, Connect ChatGPT, and a connection check for Claude and Gemini. The voice model is chosen automatically, as the page explains.
- **Memory:** from step 3.
- **Privacy:** password fields are always blurred; OCR blurring of codes and numbers can be turned off; What Luno sent; and Clear history (chats and the sent log) with a confirmation.
- **Integrations and Routines:** existing pages. **Lessons:** the packs with Start, Import pack (JSON), and Open folder.
- **Fixed while testing:**
  - The Swift compiler crashed generating code for a method reference used as a binding setter; it's now a closure.
  - The auto-collapse setting overwrote the test's shorter delay at start-up; only changes apply now.
- **Tests:** 21 settings checks (every setting survives a restart, defaults match the old behaviour, shortcut clashes, event and Carbon matching). There are new General and Shortcuts snapshots, and every suite passes: notch, voice, drawing, agents, walkthrough, routines, browser and design. The Xcode build passes.

### Prompt 12C, step 6: notifications through the notch, Focus, gallery

- **Needs you:** a helper waiting for an answer pulses the pill red (no sound and no auto-open, so it never jumps over your work); one click opens Home at the question.
- **Done:** a finished helper flashes a check, then shows a notice under the notch for 6 s with its mascot, "<job> is ready", **Open** (the job's folder or answer) and ✕. Long titles wrap to two lines.
- **Focus:** while a macOS Focus is on, notices shrink to a dot on the pill. Luno asks for Focus status once (`NSFocusStatusUsageDescription`); if you decline, it behaves as if no Focus is on. macOS sends no change notification, so it checks every 20 s.
- **Luno Gallery:** every hub state (collapsed with a helper, needs-you, peek, notice, Home with ideas, empty Chat) now appears in the gallery. The hub registers them at launch, so the design system still compiles on its own.
- **Tests:** the notch suite now checks the pulse, the notice and its fold-away, and the Focus dot. There are new `notch-notice` and `notch-needs-you` snapshots. Notch, voice, drawing, agents and design all pass, and so does the Xcode build.
- **To check on your Mac:** macOS may only grant Focus status to apps with the Communication Notifications capability. If Settings never asks, the dot mode stays off. Everything else still works.
- **12C is complete.** Not done: syncing chats and memories to Supabase. It needs new tables and a decision on who holds the encryption key.

### Fix: hub resizing and the stuck menu panel (2026-11-30)

- **Resizing the hub glitched.** The SwiftUI drag measured the pointer in view coordinates while the window grew under it, so each frame fed back into the next. The grip is now an AppKit view that reads screen coordinates. Docked, the window grows to its largest size once when the drag starts, and only the SwiftUI content changes while dragging. Popped out, the top-left corner stays put. Idle collapse waits until the drag ends.
- **A stuck panel over the hub.** On a crowded menu bar the Luno icon hides behind the notch. The menu panel could still open (the Integrations callback opened it), then stay stuck with no way to close it. It also sat on top of the hub. Now:
  - Opening one closes the other. During permission setup the panel stays open.
  - Escape closes the panel.
  - The panel stays on screen and never runs taller than the space above the Dock. Extra content scrolls inside the outline.
  - The shortcut chips wrap onto two rows.
  - The Integrations callback (`luno://connections`) opens only the hub's settings.
- **Tests:** `scripts/test-notch.sh` covers:
  - A real mouse-down, drag and mouse-up on the grip.
  - The resize returning to its exact size when the pointer comes back, with no drift.
  - The hub and the panel never showing at once.
  - The panel's height cap.

### Prompt 12E Part A: diagnosis (2026-11-30)

- Verbose logging: `LunoLog`.
- `scripts/diagnose.sh` replays the five reported bugs through the real code.
- Root causes are in `docs/bugs/`:
  - Refusals: voice-lane routing by first word (a), a prompt that forbade tools (b), and extension tools only in "Luno agent" threads (f).
  - Agent jobs: network off and job-folder-only writes (c), and approvals that could wait forever (d).
  - Follow-ups: no task context, and stops saved into history (e).
  - Control: global HID events and a mouse-move kill switch (g).

### Prompt 12E Part B: no more fake "I can't" (2026-11-30)

- **`IntentRouter`** classifies the whole sentence, including Hinglish, Devanagari and openers. Only answers and pointing stay on the voice lane.
- **`CapabilityRegistry`** adds a live "What you can do right now" block to every lane and every turn (voice, planner and agents).
- **The voice lane** has `[DO:open_url|open_app|system|search]` quick actions.
- **The refusal guard** holds the opening sentence. A refusal is never spoken, shown or saved. It is retried once on a tool lane, or Luno says the specific reason.
- **Agent threads:**
  - Network on.
  - Writable roots: the job folder, Desktop, Documents and Downloads.
  - Safe approvals are answered at once. Others get a notch confirm card and are declined after 60 s.
- **Follow-ups:** stops, timeouts and step limits are status messages that are hidden from the model. "Him" and "her" resolve to the chat's last contact. "Send another to him" asks what to say.
- **Tests:**
  - `IntentRouterTests` (70 checks).
  - `scripts/test-refusal-guard.sh` (8).
  - `scripts/test-agents.sh` gained auto-approval and timeout checks.
  - The notch tests and the Xcode build pass.

### Prompt 12E Part C: files without the GUI (2026-11-30)

- **`FileMaker`:** the brain writes a `LunoDocument` (JSON) once, and Luno renders it with no app's GUI:
  - PDF through WebKit: A4, Devanagari fonts, tables and charts.
  - DOCX, PPTX and XLSX written directly as Office XML with a tiny ZIP writer. There's no Python helper because python-docx isn't installed and Luno shouldn't need installs.
  - CSV with a BOM, a chart PNG (Swift Charts) and Markdown.
- **Where files go:** the Desktop by default, or "in my Documents" / "the OJT folder on my Desktop". Luno shows a file card with Open and Show in Finder and records the file in the chat ("open it" later means this file).
- **Agents** get a `make_file` tool, so researched jobs can deliver any format.
- **Fix:** approval cards now queue instead of overwriting each other.
- **Tests:**
  - `scripts/test-files.sh` (29 checks): every format, checked by PDFKit, textutil, an XML parse of every part and Quick Look.
  - `scripts/test-agents.sh` passes 3 of 3 runs.
- **Known limit:** in PDF text extraction (not rendering), the pre-base "ि" vowel sign comes out in visual order. Search for words with it can miss.

### Prompt 12E Part D: multi-cursor background agents (2026-11-30)

- **Engines,** least intrusive first:
  1. **Direct:** folders through the file system.
  2. **Browser:** each task gets its own background Chrome tab in a group coloured like its helper. It acts only through CDP (`chrome.debugger`): real input events, `Input.insertText`, screenshots and focus emulation. The user's tab is read-only unless the task is "on this page".
  3. **Native background:** Accessibility first, then events posted only to the target process (with the window number and window-relative location AppKit needs), and single-window ScreenCaptureKit capture.
  4. **Borrow mode:** only after "Can I borrow your cursor for about 5 seconds?" gets a yes.
- **Never touched:** the real cursor, the keyboard focus and the clipboard.
- **Ghost cursors:** one per task, in its helper's colour (lighter for a second task of the same kind), with the mini mascot and a label. They glide on an arc and show a ripple, shimmer or wobble. Hidden windows get a live picture-in-picture preview with the ghost inside; clicking it brings the window forward.
- **Scheduler:**
  - Up to 3 tasks at once (Settings: 1–5), one task per app or tab, the rest queued.
  - The HUD lists every task with its colour, step and Stop.
  - Mouse and typing no longer stop anything. Escape twice or "stop everything" stops all tasks; "stop the WhatsApp task" stops one.
  - The talk hotkey interrupts only a borrowed cursor.
- **WhatsApp:**
  - WhatsApp Web in a background tab first, falling back to the desktop app when Web needs a login.
  - "Sent to Rahul ✓" is checked from the chat itself.
  - "Send him …" reuses the contact.
- **Search:** "search X on Google" opens a background tab, then shows a summary card.
- **App capability table:** records which method works per app and skips Accessibility clicks where they keep failing.
- **Tests:**
  - `test-background.sh` (all pass; window capture skips in a terminal without Screen Recording).
  - `test-browser-engine.sh` (18).
  - `test-scheduler.sh` (18).
  - `TaskSchedulerTests` (42).
  - Notch, refusal guard and file tests, and the Xcode build, pass.

### Prompt 12E Part E: Circle to Search (2026-11-30)

- **The gesture:** holding the talk shortcut (Control + Option by default, rebindable) is also Circle to Search. A red marker trail follows the pointer (thick, rounded, glowing, with a fading tail).
- **Circle or talk:** if the path circles something, the turn becomes a circle query. A twitch stays ordinary push to talk.
- **On release:**
  - The selection box plus padding is cropped from the shielded screenshot.
  - The text inside is read on the Mac.
  - The crop, a small whole-screen picture, that text and the question go to the brain as "the user circled this". With no question, Luno identifies and explains what was circled.
- **The answer card** sits beside the circle, with Search on Google (a background tab, summary in the same card), Explain, Translate, Copy text, Ask follow up and Save to chat.
- **Ink:** it fades over 1.5 s, and the area stays softly highlighted while the card is open.
- **Saving:** circle turns are saved to the chat and to memory.
- **VoiceOver:** Luno warns about the shared key. There's a Settings toggle.
- **Tests:**
  - `scripts/test-circle.sh` (13).
  - `CircleGestureTests` (13): what counts as a circle; Retina and second-display pixel mapping.
  - The notch Shortcuts snapshot was re-recorded.

### Prompt 12E Part F: acceptance (2026-11-30)

- **`scripts/test-12e.sh`** runs the new acceptance harness and every 12E suite: 127/127 checks. It writes the 12E section of `docs/ojt-report-data.md`: 10/10 prompt tests, 5/5 end-to-end tasks, 1.7 s average, 0 interference events, 0 clipboard changes.
- **The harness** goes through the real CompanionManager, router, scheduler, engines and cards, with a stub brain, a throwaway headless Chrome for Testing and local fixture pages. No real Google, WhatsApp or user files are used.
- **Not done here:**
  - The screen recording of the three-ghost run. This terminal has no Screen Recording permission. `scripts/record-ghost-demo.sh` records it once Terminal has that permission.
  - "I type in Notes" during the run. macOS won't let a test bring its own window in front, and the harness never types into real apps. The input-stream check (0 Luno events) covers it.
- **Before trying it in Chrome:** reload the Luno extension (now 1.1.0, with the `debugger` and `tabGroups` permissions) in `chrome://extensions`.

### Prompt 12F: draw anywhere on screen (2026-11-30)

- **Diagnosis** ([docs/bugs/draw-only-on-elements.md](bugs/draw-only-on-elements.md)): the voice prompt said to draw only on "visible controls", so a flat image had nothing to mark.
- **Fix:** drawing is separate from pointing (ink on any pixel, no Accessibility). New shapes, colours and options. Marks are grounded by OCR or a zoomed precision pass and follow their window. Teaching mode reveals each step as its sentence plays; "next", "again", "slower", "clear" and "explain this part" work afterwards. The capability block and refusal guard know drawing works everywhere.
- **Tests:** `scripts/test-draw-anywhere.sh` 26/26, live run passed, `DrawAnywhereTests` 95/95. Pixel error is in `docs/ojt-report-data.md`. `test-brain-pipeline.sh --drawing`, `test-walkthrough.sh`, `test-tts-pipeline.sh` (its file list now includes `LunoLog.swift`, missing since 12E), `IntentRouterTests`, `TaskSchedulerTests` and `CircleGestureTests` still pass, and the Xcode build succeeds.
- **Not tested:** two displays, window title and scroll changes (need Screen Recording for the terminal), and the reveal timing with the real Sarvam voice.

### Prompt 12G part 1: listening only to the user (2026-12-01)

- **Diagnosis:** [docs/bugs/noisy-listening.md](bugs/noisy-listening.md). A Spotify lyric was answered as a question on 30 Nov.
  - Noise suppression was off by default.
  - Nothing stood between the mic and Sarvam (Sarvam ignores VAD settings with manual endpointing).
  - A lost key-up left the mic open.
  - The Settings meter opened the mic on its own.
- **Fix** (`Luno/Voice/`):
  - Watchdog for lost key-ups; mic only while the keys are held.
  - Voice processing on by default.
  - Other sounds lowered to 20% while talking and restored on release (the user's request); pausing players is optional.
  - Energy gate.
  - On-device speaker check: WeSpeaker ResNet34 as Core ML, CC BY 4.0, a 30 s enrollment in Settings → Microphone and after onboarding, and a sensitivity slider.
  - Music detection (SoundAnalysis), a junk-transcript filter with a "didn't catch that" chip, and a wake-phrase gate ready for always-on.
- **Also fixed:** test harnesses no longer read the sign-in Keychain item. The refusal-guard harness had stalled on a Keychain dialog once the user signed in.
- **Tests:** `scripts/test-voice.sh` 21/21, `ListeningTests` 34/34. The Xcode build succeeds and bundles the compiled model.
- **To check on the user's Mac:** enrolment with a real voice, a real song and a second person, and the Automation prompt when "Also pause" is on.

### Prompt 12G part 2: the cursor buddy tucks away (2026-12-01)

- **Diagnosis:** [docs/bugs/buddy-never-hides.md](bugs/buddy-never-hides.md). There was no hide, only a sleep pose after 10 minutes.
- **Fix:** `Luno/BuddyAutoHide.swift`.
  - The buddy hides after 4 s idle (2–30 s or never) or while the user types, and pops back on mouse movement.
  - It never hides while Luno is busy or waiting for the user.
  - Settings → Cursor has "Hide when idle" and "Hide while I type".
- **Tests:** `BuddyAutoHideTests` 16/16. The Xcode build succeeds.

### Prompt 12G part 3: the right app, contact and text (2026-12-01)

- **Diagnosis:** [docs/bugs/wrong-app-choice.md](bugs/wrong-app-choice.md).
  - The planner sent WhatsApp to WhatsApp Web whenever Chrome was connected.
  - Messages without "saying"/"that" weren't understood.
  - App names could become web searches.
  - Contacts were matched word for word.
- **Fix** (`Luno/Apps/`): `AppResolver`, `MessageSlots`, `MessagingPreferences` (Settings → Apps), `ContactMatcher` (Contacts access asked in Settings → Apps; `NSContactsUsageDescription` added) and an outside-a-task picker in `TaskScheduler`.
- **Tests:** `scripts/test-messaging.sh` (20/20 phrasings, picker, app opening) and `MessagingTests` 53/53. `TaskSchedulerTests` 44/44 (its WhatsApp expectation now matches the intended order). The Xcode build succeeds.
- **Not tested here:** real WhatsApp, Telegram or Messages sends, and reading real Contacts.

### Prompt 12G part 4: Luno chooses how to answer (2026-12-01)

- **Diagnosis:** [docs/bugs/wrong-feature-choice.md](bugs/wrong-feature-choice.md).
  - Drawing happened only when the words asked for it.
  - The Circle to Search lane always answered with a card. On 1 Dec a circled chemistry diagram got no drawing until the user asked again.
  - Pointing and cards were left to the model.
  - "Message" used as a noun, and any sentence naming an app, could start the messaging flow.
- **Fix:** `Luno/Planner/ResponsePlanner.swift`, run before every voice, typed and circled answer.
  - It reads the words, the screen type and the CapabilityRegistry.
  - "No drawing", "just tell me" and "draw it" override it for the turn.
  - The plan is sent to the model as one line. The voice prompt has the policy and examples.
  - The debug panel shows the plan.
- **Tests:** `scripts/test-planner.sh` 60/60; before the planner (`--baseline`) it was 37/60. The first unseen held-out run was 18/20. `ResponsePlannerTests` 38/38, `MessagingTests` 64/64, `IntentRouterTests` 70/70. The messaging, refusal guard, draw anywhere, circle and walkthrough harnesses pass. The Xcode build succeeds.
  - The draw-anywhere anchor fixture now orders itself to the front. On this macOS, `activate(ignoringOtherApps:)` left it behind System Settings.
- **Not tested here:** live model answers with the new policy. The eval checks the planner's choice, not what the model then draws.

### Answer cards you can move (2026-12-01, user request)

- Drag the open answer card, or the pinned stack, by its title row or edges to anywhere on any display. The body text stays selectable for copying.
- Later answers open where the user last dropped one, for the rest of the app session. Double-click the title to bring answers back beside the cursor.
- A card dropped with its title off every display slides back so it can be grabbed again.
- **Tests:** `CardPlacementTests` 14/14. A live harness drags a real card with synthetic mouse events: it follows the pointer exactly (−300, +120), the next answer opens at the dropped spot, and the close button still works. The Xcode build succeeds.

### Prompt 12H FIX 5: the crash and crash resilience (2026-12-02)

- **Diagnosis:** [docs/bugs/session-roblox.md](bugs/session-roblox.md), reconstructed from Xcode's launch record, the unified log and the Sent requests. The agent pressed `cmd+w` on the ComputerController actor; `KeyCombo.parse` read the keyboard layout through Text Input Sources off the main thread and macOS trapped.
- **Fix:** `KeyboardLayoutCache` (main actor reads, any-thread cache, refreshed on input-source switches); force unwraps removed from agent, browser, speech and overlay code; Codex helper supervisor (`HelperRestartPolicy`); extension 1.2.0 fast reconnect + heartbeat + `ping`; `BrowserBridge` waits for reconnects, real 2 s ping, outdated-extension message, "Chrome 158" instead of the user agent; `Luno/CrashRecovery.swift` relaunches after a crash and reopens the last chat.
- **Tests:** `CrashResilienceTests` 32/32; `scripts/test-sanitizers.sh` passes under Thread and Address Sanitizer; `Luno.xctestplan` adds both sanitizer configurations to the scheme's tests; `scripts/test-browser.sh` passes (stale file-list expectation in `RoutineAndBrowserTests` fixed). The Xcode build succeeds.
- **Not reproduced deterministically:** the Text Input Sources assertion depends on the Mac's input-source state; the evidence is the log alignment, and the fix removes the off-main call entirely.

### Prompt 12H FIX 2: TabTargetPolicy and session rules (2026-12-02)

- `Luno/Browser/TabTargetPolicy.swift` decides your tab vs. an agent tab. `Luno/Browser/CompanionManager+Tabs.swift` reads your tab (`tabs.readActive`), turns corrections into per-chat session rules (chips in the notch chat with ×), apologises once and redoes the last request in your tab. The scheduler applies the rules to every browser plan and gives them to the planner.
- **Extension 1.2.0:**
  - agent tabs open muted, with autoplay blocked before the page loads;
  - `agent.allowMedia`;
  - "on this page" tasks may navigate your tab under a rule;
  - `tabs.readActive` refuses Chrome's own pages politely.
- New latency stage `browser_tab_read`.
- **Tests:**
  - `TabTargetPolicyTests` 41/41;
  - extension Node test 10/10;
  - `scripts/test-browser-engine.sh` 23/23;
  - intent, planner and messaging suites unchanged (70/70, 38/38, 64/64; planner held-out 20/20).
  - The Xcode build succeeds.

### Prompt 12H FIX 3: TabRegistry and closing tabs (2026-12-02)

- `Luno/Browser/TabRegistry.swift`: `LunoTab`, `TabCloseCommand` (parse and resolve), `TabRegistryController` (list and close through the extension; cache refreshed on connect).
- **Extension 1.2.0:** `storage` permission, `agent.listTabs`, `agent.closeTabs` (detach, then remove, never activate, Luno's tabs only). `tabs.list` reports `audible`.
- **Routing:** close commands go first (with corrections). A task in the tab stops first, and a picker appears when ambiguous. New latency stage `browser_tabs_closed`.
- **Tests:** `TabRegistryTests` 23/23; `scripts/test-browser-engine.sh` 29/29; `scripts/test-browser.sh` passes. The Xcode build succeeds.

### Prompt 12H FIX 1: DiagramMaker (2026-12-02)

- `Luno/Diagrams/`:
  - `DiagramSpec` (the JSON from the brain, repair, Mermaid);
  - `DiagramRenderer` (bundled offline Mermaid in a WKWebView, LunoDS theme, step reveal, PNG/PDF);
  - `DiagramCard` (pin, expand, export, save to chat, drag);
  - `CompanionManager+Diagrams` (generate, teach in sync with speech, next/again/slower).
- The planner's `.diagram` modality: a diagram request is never answered with text only. Follow-ups carry the topic (`lastTopic`, recent turns). New latency stages `diagram_planned` and `diagram_rendered`. Mermaid is credited in `THIRD_PARTY_NOTICES.md`.
- **Tests:** `DiagramTests` 33/33; `scripts/test-diagrams.sh` 14/14; planner, router and intent suites unchanged. The Xcode build succeeds, and `mermaid.min.js` ships in the bundle.
- **Not tested here:** a live ChatGPT diagram (the stub brain proves the pipeline), and real Sarvam timing of the reveals.

### Prompt 12H FIX 4: sluggishness, scrolling, performance budget (2026-12-02)

- **Cause** (Time Profiler): previews ran a full snapshot plus Vision text recognition every 1–1.5 s, on the main thread for browser tabs.
- **Fix:**
  - `agent.thumbnail` (small and no text recognition), every 5 s and only while visible;
  - parsing, decoding and shielding off the main thread;
  - extension frames decoded off main;
  - idle debugger detach after 90 s;
  - checked scrolling with a fallback;
  - `Luno/PerformanceMonitor.swift` in the debug panel (CPU, memory, slowest browser action, main-thread stalls, against the budget).
- **Tests:** `scripts/test-performance.sh` 6/6 (CPU 13.3% → 0.8%, stalls 292 → 4 ms); `scripts/test-browser-engine.sh` 32/32; `PerformanceBudgetTests` 6/6. The Xcode build succeeds.
- **Not covered:** the element-scroll fallback only runs when a wheel is ignored, and the test page doesn't ignore it.

### Prompt 12H FIX 6: the Roblox session as a regression test (2026-12-02)

- **Files:**
  - `tests/e2e/SessionKit.swift`: a throwaway Chrome for Testing with the real extension, the real manager with a scripted brain, a throwaway chat database and no audio;
  - `tests/e2e/session_roblox.swift`: the five steps against `scripts/browser-engine-e2e/fixtures/article.html`, a fake article with an autoplaying clip;
  - `tests/e2e/sessions_more.swift`: five more sessions;
  - `scripts/test-sessions.sh` to run them.
- **Bugs found and fixed while building it:**
  - rules and the redo request were filed under no chat when said first;
  - "close that video tab" could fall through to the foreground planner;
  - a new question didn't close an unpinned diagram;
  - typed "again" and "slower" didn't reach teaching commands.
- **Tests:** 22/22 session steps. All 12H suites and harnesses pass again (see the 12H summary).

### Prompt 12I bug 2: WhatsApp sent a message the user only asked to draft (2026-12-02)

- **Diagnosis:** [docs/bugs/whatsapp-sent-a-draft.md](bugs/whatsapp-sent-a-draft.md), from Xcode's launch record of 1 Dec 15:42:
  - the 10.7 s draft request produced no transcript;
  - "Send him the message" became the text "him the message";
  - "Ravi Kishan Paliwal" lost "Paliwal";
  - a 139-character complaint said while the card waited was read as "yes", because `isYes` approved any sentence containing "send" or "okay".
- **Fix:**
  - `Luno/Apps/MessageIntent.swift`:
    - `MessageMode` (draft or send) and `MessageTextSource` (dictated or Luno wrote it);
    - `SpokenApproval`: only a short, plain yes approves; complaints decline; anything unclear asks again;
    - `MessageReadBack`, and `SentMessage` for Undo.
  - Drafts stop before any send. This is enforced in the WhatsApp route and in the planner path, not just asked of the planner.
  - The text is verbatim: quoted words and text after "send him:" are kept out of parsing. Placeholder text is never sent; Luno asks for the exact words.
  - The answer to "Who?" keeps the whole name. Trusted contacts skip the card only for the user's own exact words.
  - The box is read back right before Send. The planner can't send changed words.
  - "Luno wrote this" chip on the card; "Sent ✓, Undo (5s)" toast.
  - The English "use" is no longer read as a pronoun.
- **Tests:**
  - `MessagingTests`: 224/224, covering 15 drafts, 15 sends plus Hinglish, approvals and read-back.
  - `scripts/test-messaging.sh`: all pass, including the 1 Dec replay through the real router.
  - `ComputerSafetyTests` 74/74, `IntentRouterTests` 74/74, `WhatsAppFlowTests` 42/42, `ComputerAgentTests` 86/86, `TaskSchedulerTests` 44/44.
  - `scripts/test-message-safety.sh` drives the fake WhatsApp with real input. It waits until the Mac has been idle for 20 s.

### Prompt 12I bug 1: the live transcript showed different words (2026-12-02)

- **Diagnosis:** [docs/bugs/live-transcript.md](bugs/live-transcript.md).
  - Sarvam's "fast" partials are guesses that change, and Luno showed each one as it was.
  - On 1 Dec, 2 of 13 "finals" were the last partial (the 3 s wait ran out), and one 10.7 s press got nothing back and no message.
  - The reply language followed Sarvam's last report.
  - UI updates carried no press id.
  - The audio itself is correct.
- **Fix:**
  - `Luno/Voice/LiveTranscript.swift`:
    - `TranscriptStabilizer` (LocalAgreement-2): committed words in full strength, the tail faint and italic, then a crossfade to the final;
    - `LanguageLock` (the first second, then locked);
    - `ListeningDebugRecorder` ("Save what Luno hears" in the debug panel: the WAV sent to Sarvam plus every event, last 10 presses);
    - `AudioFormatReport` and `WordErrorRate`.
  - Utterance ids in `BuddyDictationManager`. Only a real final is submitted.
  - The failover session replays the press into Apple Speech when Sarvam gives no final in 2.5 s or no partial for 3 s of speech. Otherwise Luno says "didn't catch that".
- **Tests:**
  - `LiveTranscriptTests` 43/43, `ListeningTests` 34/34, `SarvamRealtimeProtocolTests` 27/27.
  - `scripts/test-listening-clips.sh`:
    - 20/20 clips correct at the audio level;
    - on-device: 0 committed-word changes (19 before), English WER 0%, Hinglish 15.6%.

### Prompt 12I bug 4: overlays got stuck (2026-12-02)

- **Diagnosis:** [docs/bugs/stuck-overlays.md](bugs/stuck-overlays.md).
  - The Helpers card was pinned at the top right and could never be moved; finished jobs stayed until each ✕ was clicked; it had no collapsed state.
  - Previews snapped back after every update.
  - The file and Circle cards couldn't be dragged.
  - The toast window took clicks across 360 × 420 pt.
  - There was no list of overlays and no clear-all key.
- **Fix:**
  - `Luno/Overlays/Overlays.swift`: `OverlayRegistry`, `OverlayPositions` (edge snapping, remembered spots, reset), `OverlayClickThrough`, `OverlayPanicKey`, `WindowLayoutManager` (keeps overlays off the focused text field; 12G part 5), `HelpersPresentation`.
  - The Helpers card can be dragged, collapses to a pill by the notch after 6 s, shows results for 4 s then fades, and its ✕ and Escape never stop a job.
  - Cards and previews can be dragged. Escape twice clears non-essential overlays, and jobs keep running (this changes the 12E behaviour, where Escape twice stopped tasks).
  - Settings → Cursor → Reset overlay positions.
  - Audit: [docs/overlays.md](overlays.md).
- **Tests:** `OverlayTests` 56/56; `scripts/test-overlays.sh` 17/17.

### Prompt 12I bug 3: the brain made bad decisions (2026-12-02)

- **Diagnosis:** [docs/bugs/weak-decisions.md](bugs/weak-decisions.md).
  - Every Codex helper thread had Codex's built-in shell; that's the "Running /bin/zsh" on the Browser card.
  - Travel and shopping research had no routing rule (flights became a voice answer, "plan my trip" an app task).
  - "Hello WhatsApp" and "You paste it" started computer tasks.
- **Fix:**
  - `Luno/Planner/AgentRoles.swift`: `AgentToolPolicy`, enforced in code. Only the Coder keeps the shell (`features.shell_tool` / `unified_exec` off otherwise); dynamic tools are filtered; any other call is refused and logged. Plus `BrainRole`.
  - Settings → Brain → Reasoning per role: spoken answers low; planning and helpers medium.
  - `IntentRouter` fixes.
  - Helpers get a situation block (front app and window, active tab, last 6 turns, chat rules, memories, the planner's choice).
  - Plan first, shown as "2/4 · step" in the pill.
  - Sources are required and shown on the result card, or flagged when missing.
- **Tests:**
  - `tests/brain_eval.jsonl` (60 cases): 38/60 → 60/60. Real 1–2 Dec requests: 5/14 → 14/14.
  - `AgentRolesTests`.

### 12I follow-up: computer tasks get the situation block (2026-12-02)

- Computer tasks now get the same "what Luno knows right now" block as helper jobs: the window in front of the user, their active Chrome tab, the last 6 turns and what Luno remembers. It's redacted and sent with every planning step, right after the goal. It's gathered the moment the task is asked for (`CompanionManager.computerTaskSituation`), so "this" and "here" mean what the user was looking at, not a window the task opened. The chat's rules stay in the goal, where the scheduler already put them.
- Custom jobs (the web search route) and the fixed WhatsApp route don't plan, so they don't use it.
- Checks: `ComputerAgentTests` 89/89 (new `stepInputCarriesTheSituation`); `scripts/test-scheduler.sh` all pass, with a new check that every planning step gets the block and that a card number in it is redacted.

### Prompt 12G part 5: Luno never covers what it's showing (2026-12-03)

- **`WindowLayoutManager`** (`Luno/Overlays/WindowLayoutManager.swift`) owns every surface's window level and placement. Registering with `OverlayRegistry` sets the level and places a card.
- **Z order:** drawings and ink are one level above every Luno card and panel. Before, answer and diagram cards shared the drawings' level and covered them.
- **The busy region:**
  - Never covered: Luno's drawings (with room for labels), the circled area, the pointed target and the focused text field.
  - Avoided when there's somewhere better: the focused window.
  - Cards (answer, diagram, file, Circle to Search, walkthrough step) go where they were headed if that's clear, else to the corner or side dock with the most room, else a slim 300 pt panel docked along a side.
  - The Helpers card, toasts and previews move above, below or beside anything busy.
  - When a drawing appears or a teaching step is revealed, cards move off it.
- **At most 2 floating cards:** a third sends the oldest into the notch. Its answer is in the chat.
- **Apps don't jump in front of a drawing.** Switching apps wipes the drawings. Background tasks already open apps without activating them. "Open Spotify" during a drawing opens it behind, and it comes forward when the drawing is cleared. The foreground session waits up to 20 s, then reports that it would cover the drawing, so the planner asks.
- **The walkthrough step card** is now a registered overlay: draggable, Escape twice hides it until the next step, and the lesson goes on.
- **Checks:**
  - `scripts/test-window-layout.sh` 14/14: a 4-step drawing, a background WhatsApp send and an answer card at once; nothing covers the drawing, and no app came to the front.
  - `OverlayTests` 90/90, with new tests for levels, placement, docking, the card limit and the front gate.
  - `scripts/test-overlays.sh` 17/17.

### Prompt 12G part 6: Settings → Browser and the self test (2026-12-03)

- **Settings → Browser** (`Luno/Hub/BrowserSettingsPage.swift`) shows, live every 5 s while open:
  - the extension version;
  - the connection;
  - the last real ping;
  - Luno's agent tabs;
  - how often Chrome came back by itself.
- **"Run self test"** (`Luno/BrowserSelfTest.swift`) runs the browser matrix in the user's Chrome through the same `BrowserTabSurface` that tasks use, on Luno's own pages served on 127.0.0.1. It sends nothing: the form is Luno's own, WhatsApp Web is only checked (never a second tab next to the user's), and every tab it opens is closed.
- **Fixed what the matrix found** (extension 1.3.0):
  - **Shadow DOM and same-site iframes** are now read and clicked: refs, boxes offset by the frame, each realm's value setter. Other sites' iframes add their text.
  - **The Chrome Web Store** returned Chrome's raw `{"code":-32000,"message":"Not allowed"}`; it and Chrome's own pages now get a plain `unsupported_page` message.
  - **A frozen Chrome** (socket open, port dead) counted as connected. A quiet connection now gets a real 2 s ping, two misses make `BrowserBridge.isAlive` false, and the capability registry uses `isAlive`.
- **Checks:**
  - `scripts/test-browser-selftest.sh`: a throwaway headless Chrome for Testing; all 10 matrix rows pass, tabs are closed, a Chrome restart is seen reconnecting (0.5 s), and a frozen Chrome is flagged and recovers.
  - `test-browser.sh` and `test-browser-engine.sh` still pass.
  - With `LUNO_SELFTEST_INTERNET=1`, Google shows headless Chrome a CAPTCHA, so that row needs the user's Chrome.
- **Not simulated:** Mac sleep/wake and a 5-minute idle extension. Settings → Browser records each reconnect when it happens.

### Live Sarvam listening check (2026-12-10)

- **Ran the 20-clip test against live Sarvam** with the user's token. The token was used only from the clipboard, never written down, and the clipboard was cleared afterwards.
- **Fixed:** five settled words changed on screen, because each time more words were settled, the settled ones were replaced by Sarvam's latest spelling ("Explain" → "Explain,"). `TranscriptStabilizer` now only adds words. The real sequences are regression tests in `LiveTranscriptTests`.
- **Fixed the scoring:** Sarvam writes Hinglish with Hindi words in Devanagari, so the letter-by-letter score counted every Hindi word wrong. Non-English clips are now compared by sound across scripts (`ClipEvalHarness.scriptIndependentWER`).
- **Results:**
  - 0 settled-word changes (was 5);
  - word error rate 7.3% (was 17.5% as first scored): English 0%, Hindi 0%, Marathi 5%, Hinglish 28%.
  - Most Hinglish errors are one clip that came back as an English translation, and the clips are synthetic.
- **Open:** measure on real recordings. Turn on "Save what Luno hears" for a day of real presses, especially Hinglish.

### Prompt 12J: agents that finish the job, remember context and act instead of asking (2026-12-10)

- **Root causes** are in [bugs/12J_agent_stuck_and_memory.md](bugs/12J_agent_stuck_and_memory.md). Asking was the built-in fallback in three places. Nothing detected being stuck. Tasks had no contract or budget. Price questions were one click-driven site. Luno had no insert tool and no memory of what it had made.
- **The loop:**
  - A task contract with 2–4 plan lines in the notch, and budgets per kind.
  - `ask_user` must give one of three reasons, enforced in code for the planner and for Codex jobs.
  - Stuck detection and a 7-rung recovery ladder that ends in a partial result, never "what should I do?".
  - Unmet done criteria are pushed back to the planner.
- **Compare skill:**
  - At least 5 sources, 8 for "everywhere", checked in parallel through the extension (`agent.extract`) or by fetching.
  - Prices read from JSON-LD, then meta tags, then page text, then result cards, then the brain.
  - A ranked card with the cheapest named in one spoken line, and unavailable sources listed separately.
- **Insert:**
  - Into the focused field, or a named app or Chrome tab (`tabs.insertText`), and it never submits.
  - "Copy this / paste it yourself" sentences are removed from replies.
  - Draft-and-insert ("write a prompt and paste it in the Claude chat").
- **Session memory:**
  - An artifact registry per chat.
  - Reference resolution ("paste it", "send that to…", "make it shorter", "do the same on…"), which says what it picked.
  - The last 10 turns, the front app and the selection in every turn's context.
- **Traces:** one per task, under Settings → Computer Control → Task details, with Export trace.
- **Rule 6, "fix classes, not examples":** `scripts/check-hardcoded-names.sh` runs in pre-commit and CI.
- **AgentEval** (`scripts/test-agent-eval.sh`, [evals/12J.md](evals/12J.md)):
  - **Coverage:** 242 generated tasks in 10 categories, 30% held out, 12 mock shops with 12 layouts.
  - **Simulated set:** 85% held out on the first run, now **100% held out (70/70)**, 100% tuning, every safety check, 0 disallowed asks and 0 copy-paste replies.
  - **Live smoke set** (ChatGPT plan as planner): 3/10, then 6, then 9, now **10/10**.
- **Classes fixed along the way:**
  - Sources at one address collapsed into one.
  - "across shops" counted as "everywhere".
  - A repeated send after success was reported as a failure.
  - Message tasks kept reading after sending.
  - A dropped brain stream ended the task; it now retries once.
  - A provider ignoring cancellation could outlive the time limit.
  - The read-back trusted the focused field over the box beside Send, which refused a correct send.
  - Hinglish pronouns and Devanagari rewrite verbs were missing.
  - "Write to someone" counted as an insert.
  - Feature comparisons and bookings went to the shelf-price skill; they are research now.
  - The planner withheld Send waiting for permission that the confirm card already gives.
  - The planner asked for the content of something it was asked to write.
- **Suites run:**
  - Passed: agent loop (21), scheduler, background (Notes bench), agents, planner (60/60), brain eval (60/60), messaging, message safety, check-secrets and check-hardcoded-names.
  - Xcode build-for-testing is clean.
  - The new `AgentAutonomyTests` (27 tests) were also run as a standalone check; run ⌘U to confirm in Xcode.
- **Harness repairs:**
  - Four browser harnesses looked for Chrome for Testing `chromium-1243` only and skipped every run; they now use the newest build installed.
  - The agent-loop harness had not compiled since the three-task scheduler (5938d68). It is updated, including two cases written before the draft rule.

### Prompt 12K: brain rescue (2026-12-11)

- **Root causes** are in [bugs/12K_brain_regression.md](bugs/12K_brain_regression.md). It was not a regression: the Luno that failed was started before any 12J change. The failures came from these classes:
  - a restated request taken as the message;
  - Gujarati names scoring 0;
  - presses swallowed by a waiting task;
  - "tell me…" parsed as a message;
  - quiz and Notes requests sent to the voice lane;
  - tasks running on the fast voice model with a 1,536-token cap;
  - a PDF writer that asked for "3 to 6 short sections" and sliced lines across pages;
  - clicks that were never checked.
- **Fixes:**
  - **Replies and routing.** Replies are classified (`MessageSlots.textAnswer`, `WaitingReply`), Indic scripts are normalised, and the best contact match is used. On-screen question answering and writing into a named app are both app tasks.
  - **Model.** Tasks use the strongest model, and every step logs its limits.
  - **Clicks.** Clicks on checkable controls are verified, with a method ladder. Set-of-marks covers apps that expose few controls. A debug toggle shows click targets.
  - **Messaging.** Only a chat heading names the open chat, the message keeps all its words, and there is a generic chat recipe.
  - **Long documents.** Length targets, sectioned writing, real page breaks and a PDFKit check. Rewrites ask for the measured shortfall.
  - **Watchdog.** 30 s per step, then the recovery ladder, then a partial result with the reason. Stop ends a hung step at once.
  - **Browser extension.** It updates itself (1.5.0).
- **Eval** (`scripts/test-brain-rescue.sh`, [evals/12K.md](evals/12K.md)): 105/105, all 10 smoke tasks, 0 frozen.
  - Clicks and quizzes run on real AppKit controls in a child process.
  - Messaging runs through the real router, runner and safety code in a chat simulator.
  - Documents go through FileMaker, WebKit and PDFKit.
  - Smoke tasks 5–8 and 10 check routing and plans only. The harness never changes system settings or reads real mail.
- **Checks:** 292 unit tests (`scripts/test-unit-direct.sh`, no app host), messaging, message safety, brain eval 60/60, secrets, hardcoded names.

### Prompt 12L, slice L1: ink while you talk and the voice pill (2026-12-11)

Design and plan: [design/12L_explain_mode.md](design/12L_explain_mode.md). Branch `feature/explain-mode`.

- **Ink trail.** The talk-key trail is now 4 pt, smoothed with Catmull-Rom, and each point dries 1.2 s after it was drawn (no floor, no glow), so only the newest part of a gesture is fully red. Runs of equal opacity are drawn with butt caps and one round nib, so there are no dark dots at the joins. A short trail that isn't a circle stays on screen while it dries and is kept (`CircleController.lastStroke`) for Explain Mode.
- **Notch pill.** During a voice turn the pill widens to "Listening" / "Thinking" / "Speaking" with teal mic bars, purple dots or orange bars, and folds back 0.9 s after the turn. The window grows before the spring and shrinks after it. The cream peek remains only for answering Luno mid-task.
- **Chips under the notch.** "× Clear" while drawings or ink are on screen (`ScreenDrawingController.hasMarksOnScreen`) clears them, like saying "clear" or pressing Escape. Up to three follow-up chips (`showFollowUps`) disappear after 20 s or on the next press, and a click asks the question out loud. Nothing fills them yet; L5 does.
- **Cursor badge.** The same indicator sits beside the mascot while Luno listens, thinks or speaks.
- **Didn't hear.** A rejected press shows "I didn't catch that. Hold the keys while you talk, then let go." for 4 s, in Hindi or Marathi when that was the last language spoken.
- Checks: unit tests 302 pass (new `ExplainChromeTests`); `scripts/test-notch.sh` all pass, including new snapshots `notch-voice-*` and `notch-chips` and the reworked hotkey and chip behaviour; `scripts/test-circle.sh` all pass; `check-hardcoded-names` and `check-secrets` pass. `check-design-tokens` still flags `BrowserSettingsPage.swift` and `PrivacyShield.swift`, both unchanged by this work.
- Next: L2, the scene spec, validation, repair and streaming decoder.

### Prompt 12L, slices L2 and L3: the scene spec and the 3D builder (2026-12-11)

- **Scene spec (L2).** The brain writes a JSON scene, never code. `ExplainJSONStream` emits each top-level field and each array element as soon as it closes, so parts and beats appear while the reply streams. `JSONValue` accepts trailing commas and numbers written as strings. `SceneSpec.repair()` renames duplicate ids, reattaches unknown parents, breaks cycles, fills missing materials from the palette, halves arrays over the 150k-triangle budget, moves labels onto real parts, splits long beats and lowercases the title. `validate()` reports what still can't be shown. `ExplainInstructions` holds the schema and our own composition guidance, with no subjects named.
- **Builder (L3).** `ExplainScene` turns a spec into SceneKit: lathes with cut-open wedges and hatched cut faces, smooth tubes, metaball blobs, arrays and 3D text, in a clay look (PBR, soft key shadow on a shadow-only floor, ambient occlusion). Reveals scale 0.85→1 with a fade over 0.5 s; cutaways ease in a shader; flows move cones or dots along tubes. Each beat reframes the camera on what is visible unless the user is steering. Labels are handwritten, placed outside the object by `LabelLayout`, and never overlap.
- Checks: `ExplainSpecTests` (40 generated specs, malformed and chunked input) and `ExplainMeshTests` (mesh well-formedness, cut wedge position, 25 random label layouts) pass. `scripts/test-explain.sh snapshots` renders 10 fixed subjects at every beat end and grades coverage, border touch, label overlap and build time: all pass, builds 5 to 190 ms. Final frames are in `docs/evals/12L-snapshots/`.
- Next: L4, the beat player with speech, the ghost pointer and marks on the real screen.

### Prompt 12L, slice L4: narration, the window and marks on the real screen (2026-12-11)

- **Beats follow the voice.** `BeatPlayer` queues every beat's sentence on the voice as soon as it arrives, so Sarvam (or the system voice) prepares the next beat while this one plays. A beat's actions, caption and pointer run when its sentence becomes audible. Pause, resume, previous, next, replay and speed restart the queue from the right beat; callbacks from an old queue are ignored. Without a voice, beats advance at reading pace.
- **Streaming session.** `ExplainSession` decodes the reply as it arrives: the title opens the window at once (a breathing clay sketch until parts exist); parts build a preview of the opening view every 250 ms; the first beat builds the real scene and starts speaking. Parts marked `"hidden"` wait for the beat that reveals them; labels and flows wait for a beat to name them; whatever no beat shows appears when the reply ends. A reply with nothing to draw becomes text in the same window.
- **Explainer window.** A non-activating `LunoPanel` about half the screen wide, on the side that covers least of what Luno shows and of the focused window. Lowercase title, beat counter, live SceneKit at 60 fps, handwritten labels re-projected at 30 Hz, a pointer on the part being spoken about, captions, hover controls (previous, pause, next, replay, speed, captions) and a sources footer. New overlay kind `explainer` (until closed; Escape twice).
- **Marks on the real screen.** `ExplainScreenMarks` turns the spec's mark into the existing drawing layer's instructions: a hand-drawn loop round the box that overshoots its start, a spiral into a point, an arrow from open space, an underline, and a label. They draw in about 400 ms, stay above other windows and follow their window. A ghost pointer (`ExplainScreenPointer`) glides to the mark in a click-through window; the user's cursor never moves.
- Design tokens: the explainer's colours and the handwritten face moved into `LunoDS.Explain`, so the Explain files pass `check-design-tokens`.
- Checks: unit tests 331 pass (new `ExplainPlaybackTests`). `scripts/test-explain.sh all`: 10 subjects' frames; every fixture streamed in 48-character chunks with the window up in under 50 ms, every beat's actions within 300 ms of its audio, no silence over 300 ms between beats, no part shown before its beat, labels over the live view, all controls; one subject on the real system voice at volume 0; and the window snapshot `docs/design/snapshots/explain-window.png`.
- Next: L5, routing "explain this", resolving "this", the brain request, verifier, web check and follow-ups.

### Prompt 12L, slice L5: asking for an explanation, "this", and checking the facts (2026-12-11)

- **Routing.** `ExplainRouter` sends mechanism questions ("how does … work", "how is … made", "what's inside", *kaise kaam karta hai*, कैसे काम, अंदर क्या, कसं काम, आत काय) and explicit asks to see it (3D, animate, *show me how*, दिखाओ, दाखव) to the explainer. Questions about using an app or reading text (how do I, where is, button, setting, error, code…), opinions and outcomes (look, feel, compare, how did it go, how does it end) stay with the voice answer. "Explain this" or *samjhao* opens it only with ink on something that isn't a control or text. It runs before the circle card.
- **"This".** The ink drawn while talking (a real trail, not a twitch) wins, read as circled, underlined, tapped or a line; then the accessibility element under the pointer (if it's smaller than 60% of the screen); then the front window; then the screen. The brain gets the screenshot, the same screenshot with the red ink drawn on it, and the target enlarged by 20%, plus the question with `[ink]` where the user was in the sentence when they started drawing (from the live partials).
- **Streaming.** `LunoBrainRouter.streamPlain` streams the raw reply with failover; when a provider fails mid-reply, beats already played are skipped from the next one. The window stays clear of the target. New latency stages: `explain_window_shown`, `explain_first_beat`.
- **Voice prefetch.** The player now keeps only the current beat and the next one with the voice, so beats still ahead can be corrected before they're said.
- **Checking.** When the narration has numbers, units, superlatives or discoveries, a low-effort brain call checks it (`ExplainVerifier`); a question about something current also gets a background web search's summary as evidence (12 s budget). Fixes revise beats not yet queued silently; a beat already heard gets a one-line correction at the end ("One correction: …", एक सुधार, एक दुरुस्ती). Sources go to the window's footer.
- **After the reply.** Follow-up chips under the notch, the narration in the chat (with an "explained" chip) and in conversation history.
- Checks: unit tests 345 pass (new `ExplainRoutingTests`: 15 positive and 12 negative question classes across four languages, the resolution order, ink shapes and boxes, `[ink]` alignment, the checker's reply parsing, claim and currency detection). `scripts/test-explain.sh beats` passes with the one-beat lookahead.
- Next: L6, rotating, zooming and asking about a part; simpler/deeper; quiz me; saving; hub history.

### Prompt 12L, slice L6: turning it, asking about a part, simpler or deeper, quiz, save and history (2026-12-11)

- **Hands on the model.** Drag turns it, scroll or pinch zooms it (the camera then stops reframing on its own), and a click on a part highlights it, points at it and asks "What does the … do?" in the explanation's language. The answer is two or three new beats on the scene already built: the brain writes only beats, with the part, flow and pose ids it's given; any other id is dropped.
- **After the narration.** Simpler, Deeper and Quiz me appear under the scene. Simpler and Deeper explain the same subject again in the same window (3 to 5 beats for a ten-year-old; 6 to 10 with the inner parts and correct terms). Quiz me asks three spoken multiple-choice questions, points at the part each is about, says right or not and why, and ends with the score.
- **Save.** The save menu in the header: PNG (the frame on screen with its labels and title), GIF and MP4 (the beats replayed off screen with a slow turn per beat and the narration as captions; the video is silent), or Add to Notes (title, picture, narration, sources) through Apple Events. Files go where the user picks (Downloads first).
- **Chat history.** An explanation's chat message keeps the brain's reply and the checker's fixes inside the encrypted message extras. **Play again** reopens it in the window. The turn is now recorded after the fact check, so the saved copy includes the corrections.
- Checks: unit tests 353 (new `ExplainFollowUpTests`: merging part answers, quiz parsing and scoring, the chat record round trip including older messages, the player taking new beats, Notes HTML and AppleScript escaping, and exported frames becoming a GIF and an MP4 of the right length). The beats harness now also clicks every visible turbofan part, drags, zooms and writes the PNG, GIF and MP4. One older timing test (`ListeningTests.watchdogEndsAPressWhoseKeyUpWasLost`) failed once while the suite was rendering video in parallel and passed on reruns.
- Next: L7, the 2D renderers (diagram, math stepper, chart, code trace, timeline) and the fallback after two validation failures.

### Prompt 12L, slice L7: the 2D visuals and never an empty window (2026-12-11)

- **Five 2D visuals** (`Explain2D`), driven by the same beats as the 3D scene. A diagram draws parts as boxes, at their positions when the reply gives them (up is up), otherwise around a circle for a cycle or in rows, with flows as arrows from box to box that animate while their flow runs. Math reveals its working one step at a time with a note beside each step. A chart (Swift Charts bar, line or pie) picks out the category being spoken about. Code highlights the running line and shows the variables and a note. A timeline reveals events down a line.
- **Beats move the visual** with `step` actions; without them, the steps are spread over the beats so the last beat shows everything. The visual appears at the first beat while the reply is still streaming (the instructions now ask for steps, chart, code and events before beats) and takes the final reply when it ends.
- **The ladder.** A reply that can't be drawn (not one JSON object, a 3D model with no parts, a 2D visual with no content) is asked for again with what was wrong, then as a 2D diagram; after that its words are shown in the window and spoken. 3D beats now wait for parts before they start, so an undrawable reply is caught before anything plays.
- Saving works for 2D too: PNG, GIF and MP4 render each beat's state off screen. Scroll views render blank off screen, so pictures show the latest steps without them.
- Checks: unit tests 361 pass (new `ExplainBoardTests`: step spreading, positioned and fallback layouts, beats on the board, adopting the final reply mid-stream, math steps, unusable replies, the retry ladder). New harness mode `scripts/test-explain.sh boards`: five 2D fixtures (`tests/ExplainEval/fixtures-2d/`, one Hinglish and one Hindi) stream into a real window with the visual up before the reply ends, every beat played, the steps at the end and no blank beat end; plus the ladder. Final frames are in `docs/evals/12L-snapshots/2d-*.png`. `all` passes.
- Next: L8, ExplainEval and the report.

### Prompt 12L, slice L8: ExplainEval (2026-12-11)

- **`scripts/test-explain-eval.sh`** (`tests/AgentEval/ExplainEval/`). 44 subjects in 10 domains: machines, biology, chemistry, earth science, astronomy, mathematics, computing, data, history and devices. 12 are Hindi or Hinglish (27%) and 2 are Marathi; 4 are "explain this" questions with ink. There are also 12 routing controls that must stay with the voice answer.
  - Each question goes through the real router. The reply streams in chunks into a real session and window with a silent voice. Offline, the reply is a reference reply carrying the slips models make: a code fence, Title Case with a part that doesn't exist, trailing commas, a closing remark. Four subjects first get unusable replies to exercise the retry ladder.
  - Graders: routed, visual fits, window within 2 s, every beat played, not broken (every beat end rendered and checked), language, key terms. Snapshots of 10 subjects go to `docs/evals/12L-snapshots/eval-*.png`. `--live` sends those 10 to the signed-in ChatGPT plan.
- **Result** ([evals/12L.md](evals/12L.md)): offline 44/44 correct, 0 broken windows, 12/12 controls held, ladder 4/4. Live 9/10, 0 broken. The miss: bubble sort was drawn as a bar chart. Live medians: first token 2.7 s, first picture 9.5 s. The 12K smoke set still passes (BrainRescue 105/105, smoke 10/10).
- **Bugs the eval found, fixed:**
  - A first streamed beat that repair drops (an empty `say`) started the player with nothing queued. It sat in "playing" without beginning the voice, so the explanation never finished. Now the player stays idle until there's a beat, and finishes if none come.
  - The window waited for the model's first token (2.3 to 5.6 s live). It now goes up in its sketching state as soon as the question is routed, titled with the question until the reply's title arrives. A reply with no beats closes it and the apology is spoken.
  - Three Explain files didn't import Combine. The swiftc harnesses don't need it, but the Xcode target, which requires explicit imports, wouldn't build until now.
- Checks: unit tests 364 pass (the timing-based `ListeningTests` watchdog test flaked once under load and passed on rerun); `test-explain.sh all` passes; Xcode build (scratch derived data, never launched, unregistered and deleted) succeeds; secrets and hardcoded names pass.
- Open: the first picture takes about 9.5 s on the live plan because the model writes materials and parts before anything can be drawn. The MP4 export is silent. Saving the image to Notes hasn't been tested live.

### Prompt 12L, after the first live run: the voice, the wait and sound everywhere (2026-12-11)

The user's first live explanation ("inside a 777 turbofan") stayed on a grey nacelle with no voice for about 35 s. Sarvam then switched to the demo-like system voice and cut off mid-sentence. The log showed three causes: the model wrote every part before the first beat; Sarvam's first audio missed a 2 s timeout, which moved the whole reply to the system voice; and the fallback stopped Sarvam audio that was already playing.

- **Spoken intro.** The reply now opens with `intro`, one or two sentences in the reply language. It is spoken as soon as it arrives, over the sketching window, while the parts stream. The prompt asks for 5 to 14 parts with short numbers, so the picture comes sooner.
- **Sarvam recovery.**
  - First audio may take 3 s.
  - A silent socket gets one fresh socket and a resend before falling back.
  - On fallback, audio already received plays to the end, then the system voice continues. It no longer cuts in.
- **Sound effects everywhere** (`ExplainSounds.swift`). All are original and synthesized in code from sines and filtered noise:
  - opening swell;
  - pencil loop while the brain writes;
  - a pluck as parts build;
  - per-beat cues (cutaway, whoosh, bell, taps, swoosh, tick, blip, page turn);
  - quiz right and wrong;
  - shutter on save;
  - finishing chord;
  - closing notes.

  They play on their own engine, quieter than the voice. Setting `explainSoundEffectsEnabled` to false in UserDefaults mutes them.
- **MP4 with sound.** Narration is the Sarvam audio as heard: the phrase cache for short sentences, and the last ~24 MB of long sentences kept in memory. Anything missing is rendered offline in the system voice. The effects are mixed in, and each beat's frames last as long as its narration.
- **Also fixed:** `scripts/test-tts-pipeline.sh` compiled a stale hand-picked file list and no longer built. It now compiles every app source except `LunoApp.swift`.

### Prompt 12L: labels on hidden parts, and the speaking look that stayed on (2026-12-11)

The second live run explained the turbofan, but there were two problems.

**Labels pointed at hidden parts.** The compressor, shaft and turbine labels pointed at a closed grey casing.
- Cause: a lathed shell's gap and the cutaway wedge both sat at a fixed angle in the part's own frame. On an engine lying on its side, that opening faced down or away.
- Fix:
  - Lathed shells now turn about their own axis so the opening faces the camera.
  - After every beat, a ray from the camera to each named or labelled part is tested against the triangles. SceneKit's own segment hit test returns nothing until a renderer has prepared the scene, so it couldn't be used.
  - A shell in the way is cut open. Anything else in the way fades to a ghost.

**The speaking animation stayed on after the end.**
- Cause: Explain Mode set the speaking state at the first beat and cleared it only when the player finished. The player finished only on its voice's `onFinished`, which is dropped when another line (quiz, follow-up, spoken note) takes the shared voice. Pausing didn't clear it either.
- Fix:
  - The speaking look now follows playback: on while a beat is heard, off on pause, stop or end.
  - The player watches the voice's reply number. If its reply was replaced, it finishes (all text sent) or pauses, and leaves the new line playing.

### Prompt 12L: "this windmill's structure in a diagram", and black labels on screen (2026-12-11)

**The windmill request never reached Explain Mode.** "Tell me this windmill structure and in diagram draw diagram…" matched none of its patterns, which were only "how does … work", "show me how", "in 3D" and "animate". It went to the voice answer, which drew on the screenshot instead.
- `ExplainRouter` now also takes:
  - structure or anatomy questions ("structure", "anatomy", "parts of", "cross-section", "banawat", "संरचना");
  - "explain … with a diagram".
- Still left to the voice answer: drawing on the screenshot itself ("on this picture", "mark it"), app or text questions ("structure of this page"), and flowcharts.

**The labels drawn on screen were black blobs.** The label pill's hard shadow was added as the first `.background`, and SwiftUI layers each later background behind the earlier ones. The shadow covered the yellow pill and its dark text. The numbered badges had the same order. Both are fixed.

- Checks:
  - unit tests: 376 pass, including the new `ExplainVisibilityTests`;
  - `test-explain.sh all` passes, and the turbofan snapshot now shows every stage through the opening;
  - ExplainEval: 44/44;
  - TTS e2e: passes;
  - Xcode build: succeeds;
  - lints: pass.

### Demo Day mode (2026-12-11)

Branch `feature/demo-day`. Runbook: [demo/DEMO_DAY.md](../demo/DEMO_DAY.md).

- **Script as data.** `demo/config.json` (git-ignored; the repo is public) and `demo/demo_day.json`, with 10 beats, word-anchored cues, sounds and fallbacks. Both are read at prewarm and at each run, so no rebuild is needed after an edit.
- **Setup.** `demo/setup.sh` does:
  - the crashing Go server, with its red panic left in Terminal;
  - the private demo repo with a late-night history, and PR A (missing expiry check on one line) and PR B;
  - the lecture PDF and the sounds;
  - the planted notch bug on `demo/notch_stutter`.

  In the app, the Demo Day window covers the email checks, the Notion page, permissions and Stage Mode.
- **Sound.** 26 original effects, a lo-fi bed, a drumroll and a closing hit, all synthesized (`demo/tools/make_audio.swift`) and loudness-matched by BS.1770 to -16 LUFS for effects and -24 for music. The mixer has voice, effects and music buses, preloads everything, and ducks the music under the voice.
- **Stage.** A click-through window with the blob (Luno's body and eyes), the helpers with props, the cursor and its marks, the cards, confetti and the final card. The 3D diagram uses Explain Mode's scene.
- **Orchestrator.** It checks the network before each live beat, enforces deadlines, and plays fallback cards. It has hidden hotkeys, the merge wait, and run logs. The Coder works live in a worktree; a backup PR is opened at prewarm, and the closing line says so when the backup is used.
- **Checks:** unit tests 392 pass (16 new); Xcode build succeeds; lints are unchanged. Not run against live accounts: setup's GitHub steps, Composio calls, Sarvam rendering, a full rehearsal.

### Sarvam is the only voice (2026-12-11)

The user heard Luno switch to the macOS voice mid demo and asked for it gone. **Sarvam is the only voice. No fallback voice, ever.**

- **Removed:**
  - `SystemVoiceSpeechOutput` (AVSpeechSynthesizer) from `LunoSpeechOutput`, with its volume setting;
  - the offline system-voice renderer (`SpeechRenderCollector`) from the MP4 soundtrack;
  - DemoVoice's macOS-voice fallback;
  - the separate Kannada voice entry in the demo config;
  - the system-voice test.

  The harnesses that muted the system voice now check silent playback.
- **Now:**
  - A failed Sarvam reply is asked of Sarvam twice more, after its received audio has played. After that, the rest is silent at reading pace, so beats, walkthroughs and cards still move.
  - The demo plays the Sarvam audio made at prewarm, else asks Sarvam twice more, else shows the line as a caption card.
  - One Sarvam voice for the whole demo: config `voice` = `bulbul:v3`, `ishita`. The Kannada line is that speaker in kn-IN, written in Kannada script.
  - In everyday use, a language v4 Flash can't speak uses the same person in v3.
  - Prewarm purges the line cache and makes every line again. Each cached line has a sidecar with provider, model and speaker; any line that isn't Sarvam is deleted. Sound Check plays every line and lists its provider.
- **Kept:** `scripts/test-voice.sh` and `scripts/test-listening-clips.sh` use `say` to fake the user's own voice into the microphone tests. Luno never speaks with it.
- **Checks:**
  - unit tests: 394 pass, including guards that no speech engine other than Sarvam appears in `Luno/` and that a reply with Sarvam unavailable is silent;
  - TTS e2e: a rejected reply retries Sarvam twice, then finishes silent;
  - `test-explain.sh beats`: passes.

### Prompt 12M: Demo Day pacing and smooth animation (2026-12-12)

- **Pacing.** `DemoConductor` performs each beat on one clock: phrases with their pauses, word cues, visuals the voice waits for, and holds.
  - Script format: `[pause N]` inside a line, `pause_before_ms`/`pause_after_ms`, `hold` {min_ms, max_ms, until}, `settle_ms` on cues, global `pace` and `rhythm`.
  - Built-in rhythm: 450 ms after a sentence, 350 after a colon or dash, 700 between lines, 1200 after a reveal and 1600 between beats.
  - The script uses a lighter rhythm and Sarvam's normal pace so the show lands at **about 4:29**, agreed with Ojas: 269 s in the harness, likely a few seconds less with real Sarvam audio.
- **Words unchanged.** The pacing pass covered every beat: "Oh." and the greeting pause, a 1.8–3.5 s hold after "hands off the keyboard", the roast's comic beats, the diagram parts landing on their words, and a 2 s hold after the last word.
- **Deadlines never cut speech.** A beat's budget is the larger of `max_duration` and what its lines, pauses and holds need plus 15%. Over budget, only pauses shrink.
- **Presenter key.** Plain → or the clicker's Page Down ends a hold or skips a pause. Nothing shows on screen.
- **Prewarm checklist.**
  - Each row is green or red and says the exact command or click that fixes it.
  - Demo Mode holds the live start while a required row is red; **Start anyway** overrides.
  - Fixed causes: the terminal panic check now shows the terminal first and re-reads it for up to 10 s; email checks say whether config, the search or Gmail failed.
- **Smoothness.**
  - `DemoProfiler` records display-link frame times with signposts and attributes each hitch.
  - Windows, the stage and the diagram's shaders are built at prewarm.
  - OCR and AppleScript run off the main thread.
  - The diagram spins with SceneKit actions.
  - The mixer meter and the blob's talk level no longer invalidate SwiftUI trees 30–60 times a second.
  - **The big one:** Explain Mode's label timer projected labels with `SCNView.projectPoint`, which waits on SceneKit's scene lock while a whole 4× multisampled frame renders. Labels are now projected from a camera matrix the render thread records each frame. This fixes Explain Mode's own window too.
- **Screenshot fixes.** The diagram blocks and labels no longer overlap: the row is wider and flatter, every name sits below its block, and the spin goes out and back. Writer is no longer squashed in the line-up. The final card loads https://www.luno.rocks/ (`stage.urls.site`) in Chrome, and when the show ends Luno brings that tab to the front.
- **Rehearsal.** In-app **Rehearse** or `scripts/test-demo-rehearsal.sh [name] [beat]` writes per-beat timelines, overlaps, cut-offs and hitches with causes.
- **Measured** (harness, silent stand-ins for speech, real windows and animation):

  | Code | Hitches over 16.7 ms | Over 33 ms | Over 50 ms |
  |---|---|---|---|
  | Before 12M | 164 | 16 | 1 |
  | First 12M build | 465 | 308 | 244 |
  | Final (run 2) | 28 | 1 | 0 |

  Run 3 on the final code, with a build running beside it: 55 / 0 / 0. Details: `docs/demo/12M_hitches_before.md`, `12M_hitches_after.md`. Lines cut: none. Lines that started before their visual settled: none.
- **Not met:** "under 10 hitches over 16.7 ms". The remaining frames are 17–43 ms, spread one to four per beat (twelve in the diagram), on a 120 Hz display.
- **Checks:**
  - 404 unit tests pass;
  - the Xcode build-for-testing succeeds (it needed `import SceneKit` in three test files: a pre-existing break);
  - lints show only the known design-token failures.

## Next

1. **Run on a real Mac from Xcode.** Confirm the menu bar icon, panel, permissions, hotkey and streamed reply, and record the baseline latency numbers here.
2. **Brand:** rebuild the app icon and the menu bar template icon from the pointer + sparkle mark. This needs the mark on its own, ideally as SVG, because the PNG has a textured background and no transparency. Pick panel accent colours from the logo's gradient.
3. **Finish prompt 3:**
   1. You create the Cloudflare, Supabase and Sarvam accounts ([backend-setup.md](backend-setup.md)).
   2. Deploy the Worker, add its secrets, and apply the migration.
   3. Set `LunoBackendBaseURL`.
   4. Test: sign in, then **Check backend** passes on every route, then `smoke-test-backend.sh --live`.
4. **Prompt 4 live test:**
   1. Hold the hotkey and say "Settings mein jaake dark mode on karo".
   2. Check the partials, then Option-click the menu bar icon: key up → final should be under 300 ms.
   3. If it isn't, look at the timeline: whether the socket was warm, and Sarvam's own finalize time.
5. **Live routine test:** after the Worker is deployed with `COMPOSIO_API_KEY`, sign in, connect Gmail in Settings › Connections, add "every morning at 9 summarise my unread Gmail", and use **Run now** (then leave it overnight). Load the extension from Settings › Connections › Set up Chrome and run a browser job.
6. **Per-user rate limiting** on the Worker (required before any public build).
7. **Prompt 7:** always-on voice.
8. **Before the first public build:** decide Luno's own license, ship `THIRD_PARTY_NOTICES.md` inside the app bundle, and set up our own update channel.

## Blockers / open questions

- **Browser engine on Chrome for Testing 1255:** the 16 failures don't reproduce. `scripts/test-browser-engine.sh` passed 3 times on 12K and also passes on the 12J commit, so they were environmental.
- **12J and 12K in the real app:** relaunch Luno from Xcode. Then try the PS5 compare, "draft a prompt … and paste it in the Claude chat", "paste it", "solve this quiz", a WhatsApp message (stop at the card) and "make a 5 page PDF report on …". Reload the extension once to get 1.5.0; later versions reload themselves.
- **Not re-run for 12K:** agent loop, planner, AgentEval, scheduler, agents, background, browser engine and the Xcode build-for-testing. Screen Recording isn't granted to the terminal here, so OCR set-of-marks and live screenshots weren't exercised end to end.
- **PDF text layer:** a line next to a page break is also in the neighbouring page's hidden (clipped) text, so search or copy can find it twice. Readers see each line once.

- **Composio account:** needed for app connections (sign-up steps in [backend-setup.md](backend-setup.md#4b-composio-app-connections-for-agents)). Not created: Luno asks before creating cloud accounts.
- **Long app jobs:** the `luno_apps` MCP server carries the user's Supabase access token, which expires after about an hour. A job that runs longer loses app access. Routines are short, but a refresh path is needed for long jobs.
- **App-action approvals are instruction-based:** "ask before sending or deleting" in Gmail, Calendar, Notion, GitHub and Linear relies on the agent's instructions. Real Codex may also ask through MCP elicitation, which Luno currently declines. Verify against the live Codex once Composio is connected, and consider a Worker-side allow-list of write tools.
- **Google sign-in:** save the Google Client secret in Supabase (Authentication → Sign In / Providers → Google).
- **Accounts and keys:** Cloudflare, Supabase and Sarvam are connected. AWS Bedrock and Gemini are optional for now.
- **Sarvam model:** Sarvam now calls `saaras:v3-realtime` "legacy" and recommends `saaras:v4` on the same realtime socket. The stack rule says v3-realtime, so the Worker defaults to it and also allows v4. Switch? (v4 also supports keyterms.)
- **Realtime STT beta:** Sarvam's realtime socket may need beta access on the account.
- **Manual endpointing semantics:** Sarvam's docs build the message shapes from a schema without literal examples. If real Sarvam sends no final after `speech_end` + `flush`, the app still finishes 1.5 s after key-up using the last partial. The latency panel will show it, and the fix is in `SarvamRealtimeProtocol.swift`.
- **Idle-connection cost:** the warm socket sends pings but no audio while idle. Check Sarvam's billing for open connections once the account exists.
- **Bedrock auth:** uses a Bedrock API key (bearer token) because SigV4 signing isn't proven in Workers. AWS recommends long-term keys only for exploration. Move to short-lived credentials or a signing proxy before launch.
- **Gemini free tier:** Google lists free-tier input and output for `gemini-3.8-flash`. Confirm the deployed project’s quota in AI Studio. [Gemini API pricing](https://ai.google.dev/gemini-api/docs/pricing/)
- **Luno's own license:** proprietary or open source. Not yet decided.
- **HeyClicky's licence terms:** check its EULA on reverse engineering before you rely on the spec commercially. The spec is static, behaviour-only and contains no HeyClicky code, prompts or assets.
- **The spec's open questions** (spec, end of document) need runtime observation of HeyClicky. Not done.
- **REA MCP tools load only after a Claude Code restart.** This session used the REA CLI instead.
