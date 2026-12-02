# The Roblox session (1 Dec 2026, 13:12–13:15 IST)

A five-step voice session that went wrong at every step after the first and ended in a crash.

**Sources:**
- Xcode's launch record for that run (`Logs/Launch/Run-Luno-2026.12.01_13-06-07…xcresult`, console via `xcresulttool get log --type console`).
- The unified log (`log show --predicate 'process == "Luno"'`).
- The local *What Luno sent* records (`Application Support/Luno/Sent requests`).

No `.ips` crash report exists: the app ran under Xcode's debugger, which catches the trap before macOS writes one.

## What the user said, and what happened

| # | Said (transcript) | Router / lane | What happened |
|---|---|---|---|
| 1 | "Hey Lumos, search about Roblox studio development updates on Chrome." | web search | Background tab, results summarised in a card ✓ |
| 2 | "Can you search it on Google and tell me about its details with a proper diagram and graph?" | `plan action · browser task` → web search | Searched Google for the literal words "its details with a proper diagram and graph". Only the card changed. No diagram. |
| 3 | "So it's on Chrome. I have opened my browser." then "Open a main tab on my current open browser about Roblox video data updates regarding new OU scripting language." | `browser task` → planner | `open_url www.youtube.com` **in a new background tab**, then clicked a video. It autoplayed with sound. |
| 4 | "A computer accessing continue" (meant: use my current window) | planner, step 4 | Two failed clicks, then a question back. Luno felt sluggish throughout. |
| 5 | "Close this video, happy." | `app task` → foreground controller on Chrome | Step 1 clicked the video's tab in Chrome's tab strip (Accessibility press), which **brought that tab to the front**. Step 2 pressed `cmd+w`, and **Luno crashed**. |

## Root causes

### Step 5: the crash

```
13:14:53.505  Luno[53941:17dc371] BUG IN CLIENT OF LIBDISPATCH: Assertion failed:
              Block was expected to execute on queue [com.apple.main-thread]
```

**Timeline:**
- Xcode's console and the unified log share events, which line them up. The same System Events check is stamped 52.191 in the log and 52.219 in the console, a 28 ms offset.
- So the trap happened at ≈53.533 console time.
- That is right after `task status → running(step: 2, activity: "Closing the video tab")` (53.527) and `thread/unsubscribe` (53.532), and nothing came after it.
- Step 2 was `key cmd+w`, the first key action of the session. The earlier steps were `open_url` and clicks.

**The line:** `KeyCombo.parse("cmd+w")` in `ComputerController.run` (`Luno/ComputerControl/ComputerController.swift`, `case .key`). Then `KeyCombo.currentLayoutMap()` calls `TISCopyCurrentKeyboardLayoutInputSource()`. `ComputerController` is an `actor`, so this ran on a cooperative-pool thread (`0x17dc371`). macOS's Text Input Sources asserts the main queue (`dispatch_assert_queue`), which trapped.

**Why only sometimes:** the assertion fires when Text Input Sources has to rebuild its input-source state on that call. A command-line repro, and an `.app` repro, calling `parse("cmd+w")` from an actor did not trap. That's why the fix removes the background call entirely rather than relying on timing.

**Not the cause:** the race the prompt suspected (tab close vs. debugger detach vs. TTS). The tab was never closed and speech wasn't running. Reviewed and ruled out:
- the browser socket (frames go to main);
- Codex stdout (goes to main);
- the AVSpeechSynthesizer delegate (hops to main);
- the TTS pong handler (built nonisolated);
- the CGEvent taps (main run loop);
- the voice gate (its own queue);
- the media ducker (detached AppleScript).

### Step 5, also: it switched tabs to close one

- "Close this video" went to the generic foreground planner (`intent app task`). That planner can only see the front window and press keys.
- To close a tab it must first make that tab current, so it activated the user's tab strip, then pressed `cmd+w`.
- Luno had opened that tab itself in step 3 (agent tab `1384281319`), but no registry of Luno's tabs existed to resolve "this video" → that tab id → `chrome.tabs.remove`.

### Step 2: no diagram, and "it" lost

- `ResponsePlanner` saw "search … on Google" and routed the turn to tools (`action · browser task`). The diagram request was dropped: no generator existed for a topic with nothing on screen to draw on.
- The search query was built from the literal words. "it" and "its details" didn't refer back to *Roblox Studio development*, the topic of step 1.

### Step 3: a new tab instead of the user's

- "My current open browser" / "main tab" had no meaning to the planner. Every browser task got a fresh background agent tab.
- Agent tabs were not muted, and nothing stopped autoplay, so the YouTube video played aloud.

### Step 4: the correction didn't stick, and Luno was sluggish

- The correction was treated as an answer to the planner's question for that step only. The next steps (and the next task) went back to agent tabs.
- **Sluggish:** while a task ran, `GhostCursors.tick()` refreshed each picture-in-picture preview every 1–1.5 s. Every refresh was a full window capture (1280 px), an Accessibility walk for secure fields (up to 6000 nodes) and a full privacy-shield pass with Vision OCR on the result. That's the capture → OCR pairs every ~2 s in the unified log from 13:14:45 on. The permission poll also asked System Events for Apple Events permission every 1.5 s (`procNotFound`, System Events not running).

## Fixes

- **FIX 5 (crash and resilience):** see *Fix 5* below.
- FIX 2 (TabTargetPolicy and session rules), FIX 3 (TabRegistry and closing tabs), FIX 1 (DiagramMaker), FIX 4 (performance and scrolling) and FIX 6 (this session as a regression test) are recorded below as they land.

### Fix 5: the crash

- **Layout reads:** `KeyCombo.currentLayoutMap()` is now `@MainActor` with a `dispatchPrecondition(.onQueue(.main))`, so the compiler rejects a call from an actor. `KeyboardLayoutCache` holds the map behind a lock: it's filled at launch, refreshed on `kTISNotifySelectedKeyboardInputSourceChanged`, and readable from any thread. Before the first refresh, a background parse uses the US layout and never Text Input Sources.
- **Force unwraps:** removed from the agent, browser, speech and overlay code. AX casts go through a type-id check, and URL and audio-format construction fall back safely.
- **Codex:** the app-server helper is supervised. If it exits on its own it is restarted after 1, 2, 4, 8 and 16 s, and the supervisor gives up after 5 deaths in 5 minutes.
- **Browser link:**
  - The extension (1.2.0) reconnects with backoff as soon as the native port drops (0.5–15 s). The 30 s alarm stays as a backstop.
  - It sends a heartbeat every 20 s.
  - App-side commands wait up to 3 s for a reconnect instead of failing.
  - `BrowserBridge.ping()` is a real 2 s round trip.
  - An older extension that doesn't know a command now produces "Reload the Luno extension in chrome://extensions" instead of "Unknown command".
- **App crashes:**
  - A per-process marker and a small shell watchdog reopen Luno if it dies. The next launch says "Luno restarted after a problem" and reopens the latest chat.
  - Runs under a debugger are excluded, and a second crash within a minute of a crash relaunch isn't relaunched again.
- **Sanitizers:** the `Luno.xctestplan` test plan adds Thread Sanitizer and Address Sanitizer configurations, and `scripts/test-sanitizers.sh` runs this crash path under both.

### Fix 2: which browser tab (`Luno/Browser/TabTargetPolicy.swift`)

- **Your tab:** "this page", "my tab", "the tab I have open", "what's open in my browser", "current window", "opened on my browser" (plus Hindi forms) mean the active tab of the front Chrome window. It applies when Chrome is in front, or when the words name the browser or a tab.
  - **Reading it:** the new `tabs.readActive` extension command returns the page text, title and URL, and nothing is claimed or opened. The answer goes through the normal voice, card and pointing pipeline, with the page in the brain prompt.
  - **Read only:** Luno acts on the tab only when the words ask it to click, type or scroll there.
- **A new tab:** a search or task that names no page gets a background agent tab in Luno's tab group, as before.
- **Session rules:**
  - "Use my current window", "don't open new tabs" and "stop playing videos" become rules for the chat, shown as chips in the notch chat. Each chip has an × to lift it, and "you can open new tabs again" lifts them by voice.
  - Luno says one apology line, stops its agent-tab tasks and redoes the last request that went to an agent tab, this time in your tab.
  - Every later browser task gets the rules in its planner context. The scheduler turns agent-tab plans into "your tab" plans while the rule holds.
  - Corrections and tab references are checked **before** a waiting task can take them as an answer. In step 3, "open a main tab on my current open browser" was swallowed as an answer.
- **Media:** an agent tab opens blank and muted, gets a script that stops every `play()` before the page's own scripts run, and only then loads the page. `agent.allowMedia` lets it play when the request asks to ("play the video"). A "no videos" rule also pauses audible tabs at once.

### Fix 3: Luno's tabs, and closing them (`Luno/Browser/TabRegistry.swift`)

- **Registry:** the extension keeps every tab Luno opened in `chrome.storage.session` (so the list survives the service worker sleeping): its task, purpose and when it opened. `agent.listTabs` returns them with title, URL and whether they're playing.
- **References:** `TabCloseCommand` parses "close the video tab you opened", "that YouTube tab", "close this video" and "close all your tabs". Resolution prefers the tab that's playing, then matches site, title and purpose words. Several matches get a small picker ("Which tab should I close?").
  - "Close my tab" and "this tab" are the user's own, and Luno doesn't resolve them.
  - "Close all your tabs" means only Luno's.
- **Closing:** `agent.closeTabs` detaches the debugger first, then calls `chrome.tabs.remove`, and never activates a tab. It refuses any tab Luno didn't open. A task working in the tab is stopped first, then Luno says "Closed it."
- **Clean-up:** `onRemoved` and `onDetach` clean up without errors, and a tab that's already gone counts as closed.
- **Routing:** close commands are checked first (with corrections), so step 5 never reaches the foreground planner that clicked through the user's tab strip.

### Fix 1: generated diagrams (`Luno/Diagrams/`)

- **Planner:** a request for a diagram ("diagram", "flowchart", "draw it out", "show me visually", "mind map") is decided before the "doing" branch.
  - When the words point at the screen ("this", "here"), Luno draws on it (12F).
  - Otherwise the new `.diagram` modality generates one. A diagram request is never answered with text only.
- **Spec:** the brain returns a `DiagramSpec`: boxes, arrows, labels, a colour group per box, and steps that each pair one spoken sentence with the boxes it reveals. Sequence and timeline diagrams may come as raw Mermaid. Luno repairs the spec (safe ids, unknown arrows dropped, every box in some step) and writes Mermaid itself. If the spec is unusable, Luno falls back to a spoken answer with a card.
- **Rendering:** the bundled Mermaid 12.4.1 (MIT, offline) runs in a `WKWebView` themed to LunoDS: cream, 3 px ink outlines, hard ink shadows and the six helper colours.
- **Teaching:** boxes appear step by step in sync with each spoken sentence. The current step pulses and earlier ones dim. "Next", "again" and "slower" work.
- **The card:** it can be pinned, opened large in its own window, exported as PNG or PDF, saved into the chat and dragged.
- **Follow-ups:** the request carries the conversation's topic and last turns. `ConversationReferents.lastTopic` is set from real questions and searches. "Search it on Google" becomes a search for the topic, not for "it".

### Fix 4: sluggishness and scrolling

**Measured:** `scripts/test-performance.sh` runs a browser task in a background tab of a throwaway Chrome for Testing, with its preview showing, on a text-heavy article page. It runs 20 s of planner-like page reads, then 10 s idle. Instruments' Time Profiler (`xctrace record --template 'Time Profiler'`) recorded the same run before and after.

**Found:**
- **Previews:** every 1–1.5 s, each preview took a full `agent.snapshot`: page text, all elements, and a screenshot. It then ran the privacy shield's Vision text recognition on it.
  - For browser tabs this ran *synchronously on the main thread* (`BrowserTabSurface` is main-actor), blocking it while Vision worked. Vision used 493 ms of CPU on worker threads in the 20 s run.
  - Snapshot parsing (the label and line redaction) and JPEG decoding were on the main thread too, at 127 ms.
  - Main-thread busy time was 1,334 ms. Stalls reached 292 ms, 11 of them over 100 ms. CPU was 13.3%, over the 10% budget.
- **The preview placeholder:** its animated dots in that floating card can cost a full core. This surfaced when a first picture was slow.
- **Scrolling:** a synthetic wheel event in a background tab wasn't checked. If the page ignored it, the step reported success anyway.

**Changed:**
- **Previews:** a new `agent.thumbnail` takes one small screenshot (40% scale, JPEG quality 50). It does no page read and no text recognition: a preview is shown only on the user's screen and never sent to a model. Previews refresh every 5 s and only while visible, decode off the main thread, and show a static placeholder.
- **Planner screenshots:** these still get the full privacy shield, but off the main thread. Snapshot parsing and redaction also run off main.
- **Extension frames:** JSON is decoded on the socket's reader thread.
- **The debugger:** it detaches from tabs no task has used for 90 s and re-attaches on the next command.
- **`agent.scroll`:** it compares the scroll position before and after. It falls back from the wheel to scrolling the scrollable element under the point (and the reverse), and reports `not_scrolled` instead of a false success.
- **Debug panel:** it shows CPU, memory, the slowest recent browser action and the worst main-thread stall against the budget, sampled only while the panel is open.

### Fix 6: the session as a regression test

`scripts/test-sessions.sh` runs the real `CompanionManager` with a scripted brain, the real extension in a throwaway Chrome for Testing (autoplay allowed, so muting is really tested), and local pages. It runs `tests/e2e/session_roblox.swift`: the five steps above, with the user's tab open on a fake Roblox Studio article that autoplays a clip, and a video tab Luno opened earlier. It also runs five more sessions in `tests/e2e/sessions_more.swift`:
- a follow-up search ("search it on Google" after black holes);
- a correction mid-search;
- tab references ("that video tab", "the tab you opened", and a picker when unclear);
- the "stop playing videos" rule;
- diagram follow-ups ("draw it out", "slower", "next").

Building it found three more bugs, now fixed:
- Rules, and the request to redo, were filed under "no chat" when the correction was the first thing said. The turn's chat is only created when it's recorded.
- "Close that video tab" fell through to the foreground planner when Luno hadn't started a task this session. Naming a tab now always goes to Luno's own tab list.
- A new question didn't close an unpinned diagram card.
