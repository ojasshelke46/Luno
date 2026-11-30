# Bug: "Send another to him" gets "I can't"

## Symptom

In one chat, "send Rahul … on WhatsApp" works, then "send another to him" fails.

## Evidence

- `computer-tasks.json` on 30 Nov:
  - 10:56 `whatsapp` done (6 steps, 58 s).
  - 11:00 `planner` **stopped** after 1.2 s with 0 steps.
- `scripts/diagnose.sh`:
  - `"send another to him" → computer task (planner)`, and the WhatsApp parser returns nil (no "WhatsApp" in the sentence).
  - The planner's whole input is `Goal: send another to him / Step 1 of at most 40 / Nothing done yet.` with no recipient.
  - A stopped task is saved to chat as Luno's own answer: "Stopped because you moved the mouse. I hadn't done anything yet. I didn't finish: send another to him."

## Root cause

**(e) A task carried no context, and a cancelled task polluted the chat:**

1. Each task started from the bare sentence. Nothing remembered the last contact, so "him" meant nothing to the planner.
2. The kill switch (see [mouse-kills-task.md](mouse-kills-task.md)) stopped the task within 1.2 s.
3. `recordComputerTask` saved the stop as Luno's answer, and `MemoryService` feeds recent answers back as history. The next turn showed the model Luno saying it couldn't finish, which it then copied.
4. Only one task could run, so a second request during a task got "I'm still working on the last task".

## Fix (Parts B and D)

- A fresh `TaskContext` per task.
- Stop and cancel are UI events and are never written as answers the model reads.
- Pronouns resolve from the chat's last contact or object.
- A scheduler runs up to three tasks.
- "Send another to him" reuses the contact from the last WhatsApp send.
