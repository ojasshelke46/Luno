# The brain makes bad decisions (Prompt 12I bug 3)

**Evidence:** "research on Chrome" about flights, and the Browser helper card said "Running /bin/zsh".

**Sources:**
- Xcode's launch record of 1 Dec 15:42 (every router decision: intent, lane, and the tools offered to agent threads).
- Luno's local record of the 20 requests it sent on 2 Dec.
- The job folders in Application Support/Luno/jobs.
- The 60-case eval, `tests/brain_eval.jsonl`.

## What the logs show: 13 voice requests on 1 Dec, plus the 2 Dec requests

| Said | Router chose | Lane / model | Should be |
|---|---|---|---|
| "Can you check cheapest flight on browser to New York?" | answer | voice lane, **no tools**, low effort | research in Chrome |
| "Hey Luno, can you make my New York trip? Plan my New York trip." | **app task** (computer control) | planner | a research job |
| "Plan my New York trip … just use the browser extension … make a really cool PDF of it" | make file (pdf) | file maker, no web | research in Chrome, then a PDF |
| "Can you do some research on Chrome using browser control and make a PDF…" | multi-step job → Browser helper | agent thread, tools offered: make_file, render_pdf, ask_user and browser_*; **plus Codex's built-in shell** | Chrome tools only |
| "And use browser control and see and find me the best hotel in New York also." | **message someone** ("use" read as a pronoun) | tool lane | hotel research (pronoun bug fixed in bug 2) |
| "Show me the cheapest PS5 I can buy online" (2 Dec) | point/explain ("show me…") | voice lane | web research |
| "Hello WhatsApp" (2 Dec) | message → **a computer task with the goal "Hello WhatsApp"** | planner | a reply |
| "You paste it. I will not paste it." (2 Dec) | app task → **a computer task** | planner | a reply |

The "Running /bin/zsh" activity is Codex's own shell. Every agent thread had it, whatever the helper. Commands inside the job's sandbox run without any approval, so Luno never saw them. The Browser helper researched by running shell commands instead of using the Chrome tools.

## Root causes

1. **Tools weren't scoped per helper.** Every Codex thread got the same tools plus Codex's shell. The helper type was only a mascot.
2. **Routing gaps:**
   - "browser" wasn't a web word;
   - travel and shopping research (flights, hotels, trips, "cheapest", "buy online") had no rule, so these fell to answer, app task or file;
   - "show me…" was always pointing;
   - any app name counted as a message (so "Hello WhatsApp" was one);
   - a bare "paste it" became a computer task.
3. **Too little context and no plan or sources rules:** helpers weren't told which tools were theirs or to cite where numbers came from, and the result card had nowhere to show sources.

## The fix

| Part | What |
|---|---|
| **Tools per helper, in code** (`Luno/Planner/AgentRoles.swift`) | **Browser:** the Chrome tools and files, no shell. **Research:** the Chrome tools and summarising into files, no shell (files are saved with make_file or render_pdf). **Writer:** files plus read-only Chrome. **Coder:** the shell, inside the job folder's sandbox. **Operator:** computer control. Codex's shell is switched off in the thread config (`features.shell_tool` and `features.unified_exec` = false) for every helper except the Coder, and the dynamic tools are filtered. A tool call outside the helper's list is refused, logged (`blocked … for the Browser helper`) and shown on the card. A shell approval request from a helper without the shell is declined. A command that somehow starts anyway interrupts the turn. |
| **Model per role** | Settings → Brain sets the reasoning per role. **Spoken answers and pointing:** low (fast). **Planning computer tasks:** medium. **Helpers:** medium. All run on the ChatGPT plan through Codex. |
| **Routing** (`IntentRouter`) | "browser" is a web word. Travel and shopping research is a job, handled by the Browser helper when Chrome is named and the Research helper otherwise. Diagram requests stay on the voice lane's diagram planner. "open WhatsApp" opens the app. A message needs a send or draft word, or the app used as a verb. A command whose only object is a pronoun ("paste it") is a reply, not a task. |
| **Richer context** | Every helper gets its own rules (tools, plan first, sources). The voice lane already sends the capability list, memories, history and the planner's choice. Bug 2 already passes session rules and the current tab. |
| **Plan before acting** | Browser and Research helpers write a 2–4 step plan first. The Helpers card ticks it off, and the pill shows "2/4 · step". |
| **Sources** | Browser and Research helpers must cite the tab URL after each figure and end with "Sources". The result card lists the cited sites as links, and flags "No sources given: check these numbers" when the result has prices or figures but no URLs. |

**Checked against the real Codex (ChatGPT app's codex-cli 0.171, 2 Dec).** Two ephemeral, read-only threads were each asked to "run exactly: echo hi" with the shell tool, one tiny low-effort turn each:

| Thread | What happened |
|---|---|
| `features.shell_tool` and `features.unified_exec` false | No command item; the model replied "NO_SHELL" |
| Default | A `commandExecution` item ran `echo hi` |

Codex accepts unknown feature names silently, so this live check, not the thread starting, is the proof.

## The eval (`tests/brain_eval.jsonl`, `scripts/test-brain-eval.sh`)

There are 60 cases:
- 14 real requests from the 1 and 2 Dec logs;
- the flights search, WhatsApp drafts and sends, explaining with a diagram, using the current tab, closing a tab, brightness, Circle to Search, and stop;
- research, files, the Writer, the Coder, routines, apps, answers, pointing, and what isn't a message.

Each case checks the intent, which helper runs it, which tools that helper is allowed (shell included), draft or send and the exact words, tab commands, the diagram plan, and stop. The before and after numbers are in [ojt-report-data.md](../ojt-report-data.md).
