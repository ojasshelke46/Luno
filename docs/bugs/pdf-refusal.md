# Bug: "Make a PDF about X" gets "I can't"

## Symptom

On 30 Nov at 11:52 IST, the user asked: "Can you do one research about which is the best laptop under 80k and make a PDF of it?" Luno answered: *"I can draft a PDF-ready buying guide, but I can't verify live prices, attach a PDF…"*

## Evidence

- In the Sent requests log, the turn went to provider **ChatGPT** on the voice lane, with the "Never use tools" instructions.
- `scripts/diagnose.sh`:
  - The full sentence routes to `brain, voice lane (no tools)`. It begins "Collaborator mein daal do…", so the first word isn't a verb.
  - The short form "make a PDF about black holes" routes to `computer task (planner)`. That is a screen-clicking loop, so it would try to make a PDF by driving apps.
  - `agent jobs only start on a "Luno agent …" prefix: PDF request → nil`.
- In `AgentCenter.run` (a job that does reach an agent), the turn's sandbox is `workspaceWrite`, `networkAccess: false`, and the only writable root is the job folder.
- Codex approval requests (`item/commandExecution/requestApproval`, `item/fileChange/requestApproval`, `item/permissions/requestApproval`) put the job in "needs you" and wait **with no timeout**.

## Root cause

1. **(a)** A PDF request reaches a lane that can make files only if the user starts with "Luno agent".
2. **(b)** The voice prompt forbids tools, so the model says it can't attach a PDF.
3. **(c)** Agent jobs have network off and can write only their job folder. Saving to ~/Desktop or fetching a page needs an approval.
4. **(d)** That approval waits forever if the user misses the HUD. The turn stalls, and the user later hears a failure.

## Fix (Parts B and C)

- The router sends "make file" intents to the file maker, which needs no GUI and no Codex. It renders PDF/DOCX/PPTX/XLSX/CSV/PNG/Markdown in-process, and research comes from the tool lane.
- Agent threads:
  - Network on for agent jobs.
  - Writable roots: the job folder, ~/Desktop, ~/Documents and ~/Downloads.
  - Every server request is answered: auto-approved inside the safe roots, a notch confirm card otherwise, and a 60 s timeout with a clear report.
