# WhatsApp sent a message the user only asked to draft (1 Dec 2026, 15:45–15:48 IST)

**Severity:** safety. Luno sent a message without a real approval, and the text wasn't the user's.

**Sources:**
- Xcode's launch record for that run (`Logs/Launch/Run-Luno-2026.12.01_15-42-04…xcresult`, console via `xcresulttool get log --type console`, 26,480 lines). Luno prints every router decision, task status and latency stage there.
- `computer-tasks.json`: `whatsapp · background · done · 4 steps · 51.2 s` at 10:18 UTC (15:48 IST).

## What happened, turn by turn

| Turn | Time | What the log shows | Meaning |
|---|---|---|---|
| 5 | 15:45:50–15:46:01 | Hotkey held 10.7 s, "speech 10.6 s, sent 10.6 s". **No `first_partial`, no `transcript_final`, no router line.** | The request to draft (by the user's account) never reached Luno. Sarvam returned nothing, and Luno said nothing about it. See [live-transcript.md](live-transcript.md). |
| 6 | 15:46:50 | `voice → brain, voice lane` · "Hey, listen, I told you to draft the message. It was already past its deadline. I told you." | Answered as a chat question. |
| 7 | 15:47:10 | `intent app or message` · "Send him the message" | `MessageSlots.parse` took "him the message" as **the text**. No contact, so Luno asked "Who should I send it to?". |
| 8 | 15:47:19 | "Ravi Kishan Paliwal on WhatsApp" → `message via WhatsApp (background) · to Ravi Kishan` → `queued … send Ravi Kishan "him the message" on WhatsApp` | The answer was parsed as a new message: the contact became "Ravi Kishan" (the last name was lost) and the text stayed "him the message". |
| 8 | 15:47:25–15:47:34 | WhatsApp route, 1 step, handed to the planner; the planner clicked "Ravi Kishan Paliwal" and typed 15 characters | "him the message" is 15 characters. |
| 8 | 15:47:39 | `computer_safety · key: confirm(send)` → `confirming("Send “him the message” to Ravi Kishan Paliwal on WhatsApp? Say yes to send.")` | The card did appear and was spoken. |
| 9 | 15:47:50–15:48:04 | Hotkey held 13.7 s, `transcript_final · 139 chars`, then **18 ms later** `running(step: 4, "sending WhatsApp message")` → `pressed enter` | The user's 139-character reply was taken as "yes". |

## Root causes

1. **"Yes" was a bag of words.**
   - `ComputerTaskRunner.isYes` approved any answer that contained one of `send, do, go, ok, okay, sure…` and none of `no, dont, stop, cancel, wait…`.
   - A long complaint such as "…I told you to draft it, not send it… okay?" contains "send" and "okay", and "not", "told" and "why" weren't on the no-list. So the complaint approved the send.
2. **Drafting wasn't a thing.**
   - No code path could type a message and stop. "write" was a *send* verb, and "draft", "type", "prepare" and "don't send" weren't recognised at all.
   - The only protection was the card, and (1) defeated it.
3. **Words that point at an earlier message became the message.** "Send him the message" → text "him the message". Nothing checked whether the text was real words or just a reference.
4. **The answer to "Who?" was re-parsed as a whole new message.** "Ravi Kishan Paliwal on WhatsApp" became "message Ravi Kishan Paliwal on WhatsApp". The first two capitalised words became the name, and the rest would have become text.
5. **The original request was lost silently** (turn 5, no transcript). That is a listening bug, fixed in bug 1.
6. **The confirm card showed the planner's text.** The general planner path built the card from what the planner *said* it typed, and nothing compared it with the user's words before or after approval.
7. **Related, same session (15:56:11):** "And use browser control and see and find me the best hotel in New York also" was rewritten as "And Ravi Kishan browser control … on WhatsApp" (`intent message someone (resolved a pronoun)`). The pronoun resolver treated the English word "use" as the Hindi pronoun "use" (him/her).

## The fix

| Rule | Where it's enforced |
|---|---|
| **Draft and send are different intents.** "draft", "write", "type", "prepare", "compose", "likh do", "don't send", "keep it ready", "abhi mat bhejna" and "I'll send it myself" all mean draft. Only a draft verb with no explicit "send" counts as a draft. | `MessageIntent.mode(of:)`. It reads the instruction only, so "send Mom: don't send the files yet" is a send. |
| A draft is typed and read back, and the task stops before any send. | WhatsApp route: `runWhatsApp` returns "It's typed… I didn't send it." Planner path: any step whose safety verdict is `.send` ends the task in code, whatever the planner asked. |
| **The card is mandatory** for every send, with the app, the name, the number (or "number not shown") and the exact text. Trusted contacts may skip it only for the user's own dictated words, word for word. | `ComputerSafety.messageVerdict(isVerbatimDictation:)`. The planner path also checks that the box holds the dictated words. |
| **Only a short, plain yes approves.** At most 7 words, all yes or filler words, and at least one yes. Any "no", "not", "don't", "why", "told" or "draft" declines. Anything else is unclear: Luno asks again ("Say yes, send it or cancel") up to twice, then gives up. | `SpokenApproval.decide`. `ComputerTaskRunner.isYes` now uses it. |
| **Verbatim by default.** Quoted words and everything after "send him:" are taken word for word and kept out of instruction parsing, so app names and "don't send" inside them don't count. The speech full stop is dropped, but "?" and "!" are kept. Trailing instructions ("…, but don't send it yet") are cut off and turn the request into a draft. | `MessageSlots.parse` |
| **Words that only point at an earlier message are never sent** ("him the message", "the same message", "it"). Luno asks "What exactly should I say to Ravi Kishan Paliwal? I'll use your words as they are." Text is never pulled from older chat. | `MessageIntent.isPlaceholder`, `handleMessage`, and the follow-up path in `routeIntent` |
| The answer to "Who?" is the whole name plus an app, never a new message. | `MessageSlots.recipientAnswer` |
| **Luno writes only when asked** ("a polite message saying…", "rephrase it"). The words come from one brain call, the card shows a "Luno wrote this" chip, and those words can never skip the card. | `MessageIntent.asksLunoToWrite`, `composeMessage`, `ConfirmationCard.writtenByLuno` |
| **Final transcript only.** The router runs only on `transcript_final`. Partials never reach routing; bug 1 adds utterance ids so a stale event can't either. | `CompanionManager` (final-only routing, unchanged), plus bug 1 |
| **Read back right before Send.** After approval, Luno reads the box again. If it doesn't hold exactly the approved text, nothing is sent and Luno says what differs. | `MessageReadBack.mismatch`, used in `runWhatsApp` and the planner path |
| **The planner can't change the words.** If the box differs from the dictated words when a send step comes up, the step is held back and the planner is told to fix the box. | `ComputerTaskRunner` planner path |
| **Undo for 5 s:** "Sent to Mom ✓" with "Undo (5s)". Undo runs a small task that deletes the message using "Delete for everyone". The Undo click is the approval for that one delete. | `LunoToastMessage.Action`, `SentMessage.undoGoal`, `computerTaskFinished` |
| The English "use" is not a pronoun, and pronouns are resolved only in message requests. The app goes next to the name, never after the message. | `ConversationReferents.resolve` |

## Tests

- **`LunoTests/MessagingTests.swift`** (224 checks):
  - 15 draft phrasings: all drafts, exact words, and the goal carries the "never press Enter" note.
  - 15 send phrasings plus Hinglish: all sends, word for word.
  - Placeholders, the answer to "Who?", "Luno wrote this", and the trusted contact shortcut, which never covers Luno's words.
  - Yes, no and unclear answers, including the 1 Dec sentence and a 134-character complaint.
  - The read-back check.
- **`scripts/test-messaging.sh`**, through the real `CompanionManager` router:
  - 15/15 drafts and 16/16 sends routed correctly.
  - The 1 Dec replay: "Send him the message" → "Ravi Kishan Paliwal on WhatsApp". Nothing is sent, the whole name is kept, and Luno asks for the exact words.
  - "the same message" still asks.
  - The hotel sentence stays a hotel request.
  - "A polite message…" is marked as Luno's words.
- **`scripts/test-message-safety.sh`**, which drives the fake WhatsApp bench with the real runner, Accessibility reads and keyboard input:
  - 15 drafts are typed and never sent.
  - 16 sends show the card with the exact words, then send exactly those.
  - The 1 Dec complaint declines; "hmm" asks again; "yes, send it" sends.
  - If the box changes after approval, nothing is sent.
  - The general planner's Enter on a draft is refused.
  - A reworded message is held back until it matches.
  - It only runs when the Mac has been idle for 20 s, because real input trips the kill switch.
