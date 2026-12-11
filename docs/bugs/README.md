# Bug root causes (prompt 12E)

One file per bug, written for the OJT report. Each one has the symptom, the evidence, the root cause and the fix.

Evidence comes from three places:

- **Luno's own record of what it sent** (Application Support/Luno/Sent requests). This shows the lane, the instructions and the reply.
- **`computer-tasks.json`**, which records each task's outcome and time.
- **`scripts/diagnose.sh`**, which replays each request through Luno's real routing, prompt, sandbox, history and kill-switch code.

| Bug | File | Causes |
|-----|------|--------|
| "Search Whisper Flow on Google" gets "I can't" | [search-refusal.md](search-refusal.md) | (a) (b) (f) |
| "Make a PDF about X" gets "I can't" | [pdf-refusal.md](pdf-refusal.md) | (a) (b) (c) (d) |
| "Send another to him" gets "I can't" | [follow-up-refusal.md](follow-up-refusal.md) | (e) |
| Moving the mouse kills a task | [mouse-kills-task.md](mouse-kills-task.md) | (g) |
| The Mac is unusable while Luno works | [foreground-control.md](foreground-control.md) | (g) |

Causes checked:

| Cause | Description | Found in |
|-------|-------------|----------|
| (a) | Routed to the fast lane, which has no tools | bugs 1 and 2 |
| (b) | The system prompt doesn't list what Luno can do | bugs 1 and 2 |
| (c) | The Codex sandbox has network off | bug 2 (agent jobs) |
| (d) | An approval request was left unanswered | bug 2 (agent jobs) |
| (e) | Stale task state, or the stop saved into chat history | bug 3 |
| (f) | The extension tools were never registered with the model that answered | bug 1 |
| (g) | Global events and an over-eager kill switch | bugs 4 and 5 |

Verbose logging: `LunoLog` (subsystem `in.luno.app`; categories router, lane, tools, codex-rpc, browser, controller, tasks). It is on by default in Debug builds:

```
log stream --level debug --predicate 'subsystem == "in.luno.app"'
```

## Prompt 12J

| Bug | File |
|-----|------|
| Agents stop and ask ("I don't know what to do"), check one site, tell the user to paste, and forget what "it" is | [12J_agent_stuck_and_memory.md](12J_agent_stuck_and_memory.md) |

## Prompt 12K

| Bug | File |
|-----|------|
| WhatsApp send stuck, quiz not solved, a 1-page "PDF", Luno stuck on simple tasks | [12K_brain_regression.md](12K_brain_regression.md) |
