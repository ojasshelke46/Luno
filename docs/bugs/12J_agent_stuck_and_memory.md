# Bug: agents that stop and ask, and forget what "it" is (Prompt 12J)

## Symptoms

Reported on 10 Dec:

1. "Show me the cheapest PS5 I can buy online": the task got stuck on a console filter on one site and said, in effect, "I don't know what to do now".
2. "Compare the PS5 everywhere" should check many Indian sites, rank the prices and name the cheapest. Luno had no way to do that.
3. Luno wrote a prompt and told the user to copy and paste it into the Claude chat themselves.
4. On the next press, "paste it" got "what should I paste?".

## Evidence

**`computer-tasks.json`, 10 Dec.** The log records statistics only (lane, outcome, seconds, route, steps), not goals or steps. That gap is why Phase 6 adds per-task traces.

- 12:36:42 UTC (18:06 IST): `planner · browser`, **fast lane**, `stopped` after **17.9 s**, **2 steps, both failed**. This matches the PS5 run: one site, two filter clicks that didn't work, then the run ended.
- 12:38:09: `planner · background`, `declined` after 75.5 s, 5 steps, 2 failed.

**Code read at the start of 12J (commit 9cd4e07):**

| Where | What it did |
|---|---|
| `ComputerTaskRunner.run` | After 2 consecutive failures it spoke "I tried twice and it didn't work. What should I do?" and waited for the user. |
| `ComputerPlanner.instructions` | "If an action fails, try another way; if that fails too, use ask_user." Asking was the documented next step after any second failure. |
| `ComputerPlanner` `ask_user` | Took only a question: no reason, no policy. Any question reached the user. |
| `AgentWorkspace` rule 3 (Codex jobs) | Allowed `ask_user` whenever something was "ambiguous", which covers almost every web task. |
| `AgentCenter` `item/tool/requestUserInput` | Codex's own question tool went straight to the user. |
| `IntentRouter.classify` | "paste it" (an objectless pronoun) routed to `.answer`. The voice lane has no tool that inserts text, so the model could only describe how to paste. |
| Refusal guard | The voice reply "I can't paste for you" was escalated to a `.job`. The Codex job "Uh, can you paste it here?" had no paste tool and no idea what "it" was, and stopped after about 5 s. |
| `CompanionManager+Situation` | The situation block carried the last 6 turns cut to 240 characters. Nothing recorded what Luno had *made* (a draft, a table), so "it" had nothing to resolve to. |
| No compare mechanism | A price question became one browser task on one site, driven by clicks. Nothing visited several sources, read structured price data or ranked them. |
| Screen reading | The browser snapshot already included page text, but the planner saw it only when the model asked. Apps were Accessibility-only. A filter panel that ignores clicks looked the same on every step, and nothing noticed. |

**Suspects ruled out:**

- **Sessions.** `ChatStore` already starts a new chat after 30 minutes idle, so "forgetting" was not session loss. What was missing was a record of the things Luno made.
- **Missing page text.** It existed for the browser; the loop just never switched to it when stuck.

## Root causes

1. **Asking was built in as the fallback.** Three separate places (runner, planner prompt, Codex workspace rules) told the agent to ask when unsure, and no gate checked why it asked.
2. **No notion of being stuck.** An unchanged screen, the same failing click and a "don't know" reply were not detected, so there was no ladder of other approaches: read as text, scroll, site search, go back, another source, web search, partial result.
3. **Tasks had no contract or budget.** Nothing said what "done" meant, what defaults to assume (region, currency, new vs used) or how long the task could take. So a task either asked or stopped.
4. **One site per task.** Comparing prices needs a skill that visits several sources in parallel and reads JSON-LD or meta prices before the screen. A click-driven browser task can't do that.
5. **No insert tool and no artifact memory.** Luno could write text but not put it anywhere, and it didn't remember what it had written. So it handed the work back to the user ("copy this…") and couldn't resolve "it" on the next turn.

## Fixes (classes, not examples)

| Cause | Fix | Files |
|---|---|---|
| 1 | `ask_user(reason, question)` with reason exactly `confirmation`, `sign_in` or `missing_fact`. `AutonomyPolicy.review` rejects any other reason, stuck talk, reversible "confirmations" and defaultable questions (which site, continue?, new or used, the content of something Luno was asked to write). A rejection becomes a replan note. The same gate polices Codex jobs, including Codex's own question tool. The "tried twice" question is gone. | `Agent/AutonomyPolicy.swift`, `ComputerTaskRunner.swift`, `ComputerPlanner.swift`, `AgentCenter.swift`, `AgentWorkspace.swift` |
| 2 | `StuckDetector` (3 unchanged screens, a repeated action, 20 s without progress, the model saying it doesn't know, a disallowed ask, a step failing twice) and a 7-rung `RecoveryLadder`. The last rung always finishes with the best partial result. | `Agent/AgentLoop.swift`, `ComputerTaskRunner.swift` |
| 3 | `TaskContract` (kind, deliverable, done criteria, defaults) is shown as 2–4 plan lines in the notch. A `TaskBudget` per kind is capped by the user's limits. The planner returns `unmet` criteria; Luno pushes back twice, then reports a partial result. | `Agent/TaskContract.swift`, notch files |
| 4 | `CompareSkill` finds stores through web search and the regional source directory, then visits at least 5 sources (8 for "everywhere") in parallel. It extracts JSON-LD > meta > text > result cards > the brain, normalises the records, ranks in-stock offers in the same currency, and lists unavailable sources separately. The extension gained `agent.extract`. | `Agent/ResearchCompare.swift`, `Agent/CompareSkill.swift`, `Config/SourceDirectory.swift`, `browser-extension/agent-engine.js` |
| 5 | `TextInserter` inserts into the focused field through Accessibility, or pastes and restores the clipboard. It can also target a named app or Chrome tab (`tabs.insertText`). It never submits, and sending still needs a confirm card. `DoItYourselfGuard` removes "copy this / paste it yourself" sentences. `ArtifactRegistry` records drafts, tables, prices, pages and task results. `ReferenceResolver` maps "paste it", "send it to…", "make it shorter" and "do the same on…" to the newest matching artifact, or to the one whose summary the words describe, and says which one it picked. Each turn's context carries the last 10 turns, the registry, the front app and window, and the selection. | `Agent/TextInserter.swift`, `Agent/SessionMemory.swift`, `Capabilities/CompanionManager+Agent.swift`, `Planner/CompanionManager+Situation.swift` |
| — | Per-task traces (steps, asks with their verdicts, stop reason) and **Task details** in the hub, with **Export trace**. | `Agent/TaskTrace.swift`, `Hub/TaskDetailsView.swift` |

## Found while measuring (AgentEval, `docs/evals/12J.md`)

- **Sources at an address collapsed into one.** Discovered stores were named from the host without its port, so `127.0.0.1:8791` and `:8792` both became "0". Sites are now named by host plus port, and an address is never cut down to a fragment.
- **"across shops" counted as "everywhere".** Only "across all/every" now raises the minimum to 8.
- **A repeated send after success was reported as a failure.** The read-back blocked the second send (correct) but ended the task as *failed*. It now ends as done. A message task also finishes as soon as the user's exact words are sent.
- **A dropped brain stream ended the task.** It now retries once.
- **A provider that ignores cancellation could outlive the time limit.** The planner call now returns when the task is cancelled.
- **Hinglish gaps.** "isse" was read as part of a target name, and Devanagari rewrite verbs (छोटा करो) were missing.
- **Contract kind.** A send with quoted words in any app was not classified as a message, so the message rules did not apply.

## Rule added

CLAUDE.md rule 6, **Fix classes, not examples**: `scripts/check-hardcoded-names.sh` fails on product, store and app names hardcoded outside tests and `Luno/Config`. It runs in the pre-commit hook and in CI (`.github/workflows/checks.yml`).
