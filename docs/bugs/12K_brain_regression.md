# 12K: "Luno's brain got worse"

## Symptom (10 Dec)

- A WhatsApp message to Parth never got sent; the task waited and then gave up.
- "Solve this quiz" got a spoken answer; no option was clicked.
- "Make a PDF" made a 1-page PDF.
- Simple tasks (notes in Notes, an email in Mail) stalled or were answered by voice.

## Was it a regression?

No. The Luno process that ran these tests (pid 97090) started at 18:04 IST. Work on 12J started at 18:41 and was committed at 20:47. The binary predates every 12J change, so 12J did not cause these failures. The failures have older causes, all in the same few classes listed below.

## Root causes, by failure

| Failure | What happened | Class |
|---|---|---|
| WhatsApp | Luno asked "What should I say?". The user restated the whole request ("can you message Parth saying when are you coming?"), and that sentence was taken word for word as the message. The model typed the right text ("When are you coming?"), but the exact-match check refused it at every step until the task ran out. | A reply to a question was never checked for being a restated request |
| WhatsApp | The goal named the contact as `પાર્થ` (Gujarati). The contact matcher transliterated only Devanagari, so Gujarati, Bengali, Tamil and the other Indic scripts scored 0 against every contact. | Indic scripts other than Devanagari not normalised |
| WhatsApp | The next press ("and tell me … today's mail") went to the waiting task as its answer. | Every press while a task waits was taken as its answer |
| Mail | "tell me … mail" parsed as a message request ("tell" is a messaging verb). | A request addressed to Luno ("tell me", "batao mujhe") looked like a message to someone |
| Quiz | "solve this quiz" matched no app-task rule and went to the voice lane. | No skill for answering on-screen questions |
| Notes | "write notes … in Notes" went to the voice lane. | Writing into a named Mac app wasn't an app task |
| All tasks | Every computer-task step used Codex's fast voice model with low effort. Worker replies were capped at 1,536 tokens. | Tasks didn't ask for the strongest model; limits weren't logged |
| PDF | `FileMaker` made one call that asked for "3 to 6 short sections", with the voice reply limit. | No length target; no sectioned writing |
| PDF | The renderer sliced one tall page into pages. Lines were cut in half across page breaks, and each page held the whole document's text, clipped. | No real pagination |
| Quiz (web) | `AXPress` on a web radio button "succeeds" and changes nothing. The click was never checked, and the model saw the value as `= 1`, not as selected. | Actions on controls weren't verified |
| Messaging (found by the 12K eval) | The chat-header check counted every label on screen. The right contact in the sidebar chat list passed the check while another person's chat was open. After two holds the send went through anyway. | The chat-header check didn't know which label names the open chat |
| Messaging (found by the 12K eval) | The parser removed "in", "the", "at" and other connector words from the whole message: "reaching in 10 mins" became "reaching 10 mins". | Connectors were stripped from the message, not only around the name |

## Fixes

- **Replies.** `MessageSlots.textAnswer` sorts a reply into one of four kinds:
  - the words of the message;
  - a restated request, which is re-parsed;
  - a new request, which goes to normal routing;
  - a cancel.

  `WaitingReply.isNewRequest` keeps a new request from being swallowed by a waiting task or a confirm card. `addressedToLuno` keeps "tell me…" out of messaging.
- **Indic scripts.** `ContactMatcher` maps the Bengali, Gurmukhi, Gujarati, Oriya, Tamil, Telugu, Kannada and Malayalam blocks onto Devanagari before transliterating. "પાર્થ" now matches "Parth" (score 0.92).
- **Ambiguous contacts.** Luno no longer stops to ask. It picks the contact the user messaged before, or else the best match, and the confirm card names that person.
- **Routing.** `OnScreenAnswering` adds a skill for answering on-screen questions, with a `goal(for:)` that spells out the steps:
  - read every question and option, and scroll;
  - solve;
  - click;
  - check that the option is now selected;
  - press the final Submit only behind a confirm card, unless the user said "submit it".

  Writing into Notes, Pages, TextEdit, Reminders or Calendar is now an app task. So is any request that names a Mac app after "in" and isn't a question.
- **Strongest model.**
  - Computer-task steps set `workerLane = nil`. Codex picks the catalog's default (strongest) model for these steps, and Gemini thinks at medium.
  - `maxOutputTokens` is now set per request.
  - Each step logs its limits: model, effort, maximum output, approximate context and images.
- **Long documents.**
  - `LengthTarget`: a report is 4–8 pages, notes 2–4, a summary 1. An explicit N pages means N to N+1. Word counts are converted at 440 words a page.
  - `DocumentWriter` writes an outline, then the sections three at a time, each with enough tokens. A section that was cut off is trimmed to its last full sentence.
  - `AgentPDFRenderer` captures each page band on its own. `PageBreaker` moves every cut above lines, images and table rows, and keeps headings with what follows.
  - `DocumentCheck` (PDFKit) checks the page count, missing headings, missing section endings and split lines. `FileMaker` then rewrites the cut-off or shortest sections and renders again, at most twice.
- **Grounded actions.**
  - Radios, checkboxes, switches, tabs and similar controls are checked after each click. If one didn't change, the next method is tried: Accessibility, then a real click to the process, then focus and Space. If none works, the click is reported as "didn't change".
  - Element lines show `[selected]` and `[not selected]`.
  - When few controls are exposed, OCR text becomes clickable set-of-marks (`m1`…) drawn on the shielded screenshot.
  - A debug toggle shows each click target.
- **Messaging.**
  - `ChatHeader.verdict`: a heading on screen decides which chat is open, and chat-list rows never do. A heading that names someone else is never sent past; after three holds the task ends, saying which chat was open.
  - When the app exposes no chat name at all, there are two holds and then the confirm card, which names the recipient.
  - `messageWords` keeps every word of the message and strips routing words only from its front.
  - `recipe-chat.md` gives generic steps for Telegram, Slack, Messages, Discord, Signal, Teams and their web versions.
- **Never silently stuck.**
  - A 30-second watchdog covers each planning step and each action.
  - The first timeout runs the recovery ladder. The second ends the task as partial and names the reason.
  - Stop and Escape cancel a hung step at once.

## Evidence that it works

See [docs/evals/12K.md](../evals/12K.md). Clicks and quizzes are tested on real AppKit controls in a separate process, driven through Accessibility and posted events by the real controller. Messaging runs through the real router, runner and safety code in a simulated chat app. Long documents go through the real FileMaker, WebKit and PDFKit.
