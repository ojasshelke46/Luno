# Bug: "I can only draw on buttons"

## Symptom

On 30 Nov at 16:39 IST, the user had an image open (an organic chemistry page, then a project task board shared in WhatsApp) and asked "can you explain this photo with drawing feature?". Luno explained it in words and said:

> "The board is a flat image in WhatsApp, so there aren't any controls inside it for me to mark with arrows."

Asked again ("Use drawing feature", "Draw on the screen to explain me"), it pointed at WhatsApp's own drawing tool instead and drew nothing.

## Evidence

From Luno's own record of what it sent the brain (Application Support/Luno/Sent requests, 11:07–11:10 UTC), all three turns carried the voice instructions with:

> "For visual walkthroughs, immediately draw a path between **visible controls** … Only **annotate controls** visible in that screen's JPEG. If the next step is hidden, explain it aloud."

The code was checked against each suspect in the prompt:

| Suspect | Finding |
|---|---|
| (a) [DRAW] targets resolved through the Accessibility element lookup | **No.** `ScreenMark(instruction, capture:)` maps JPEG pixels straight to display points. Pointing (`[POINT]`) snaps to AX elements; drawing never did. |
| (b) The prompt or capability text describes drawing as annotating UI elements | **Yes: the root cause.** The voice instructions tie drawing to "visible controls" and say "only annotate controls". The model read a flat image as having nothing it may mark. The 12E capability block didn't mention drawing at all. |
| (c) The drawing schema only accepts an element id | **No.** `[DRAW:kind:screenN:x1,y1:x2,y2]` takes raw pixel coordinates. But it has only five shapes (arrow, circle, box, highlight, label): no curved arrows, underline, freehand, step badges, colours or emphasis, so a chemistry explanation couldn't be drawn well anyway. |
| (d) The refusal guard doesn't treat drawing as a capability | **Yes, a gap.** The reply has no "I can't" ("there aren't any controls for me to mark"), so `RefusalGuard` let it through. Nothing classifies "draw / show me / mark" as a drawing request to retry with. |

Two smaller issues found on the way:

- **The whole mark is dropped silently.** If either end of a mark falls outside the screenshot, `ScreenMark` returns nil. One bad coordinate loses the mark with no retry.
- **Drawings belong to the screen, not the content.** They stay put when the window moves or scrolls, which would leave marks floating over the wrong thing.

## Root cause

The prompt taught the model that drawing means pointing at controls. Images, PDFs, videos and empty space have no controls, so the model concluded it couldn't draw on them. Nothing contradicted it: the capability block left drawing out, and the refusal guard only knew the phrase "I can't".

## Fix (prompt 12F)

- **Pointing and drawing are separate.** Drawing is overlay graphics on screen coordinates for any pixel, and its prompt says so.
- **A drawing toolkit:** curved and double arrows, underline, bracket, freehand, numbered badges, labels with pointers, colours, dashes and a pulse. Marks are grounded by a precision pass on full-resolution crops and snapped to on-device OCR boxes.
- **Teaching mode:** each sentence's drawings appear when that sentence starts playing, and earlier ones dim.
- **Anchoring:** drawings follow their window and fade with a "redraw?" when the content changes.
- **Capability block:** says drawing works everywhere, with no element needed.
- **Refusal guard:** catches "only draw on buttons / no controls to mark" and retries with drawing forced.

## Result

- The original request ("can you explain this photo with drawing feature?") on an image now draws. If a reply still says there is nothing to mark, it is held back and asked again with drawing forced (tested).
- Numbers and what wasn't tested are in `docs/ojt-report-data.md`, under Prompt 12F.
