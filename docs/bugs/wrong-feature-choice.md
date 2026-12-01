# Bug: Luno only draws when told to "draw"

## Symptom

Asking Luno to explain a diagram, a chemistry structure or a chart on screen got a spoken answer or a card, with no drawing. The user had to add "draw" or "using the drawing tool". "Where is X" and "compare these" were left to the model, so pointing and cards depended on how it read the prompt.

## Reproduced (from this Mac's Sent requests log, 1 Dec 2026)

1. 06:45:47: the user circled a chemistry diagram and asked "can you explain me this organic chemistry concept right here?". The request said *"Keep the spoken part to one or two sentences; put details in the card."* There was no drawing.
2. 06:46:01, 14 s later: "Can you explain me using drawing tool?". Only then did Luno draw, with five precision passes for Nitrobenzene, Benzaldehyde and the plus signs.

## Root causes

1. **No step chose the answer type.** The code added drawing only when the words matched `DrawingRequest.wantsDrawing`, such as "draw", "circle", "show me" or "explain this". It never looked at what was on screen. "What's happening here" or "what does this equation mean" over an image gave voice only.
2. **The Circle to Search lane always said "card".** `CircleImages.prompt` ended every question with "put details in the card". That turned miss 1 above into a card.
3. **Pointing and cards were left to the model.** No code asked for them, so "where can I find the share option" or "list five breakfast ideas" depended on the model's mood.
4. **"Message" as a noun meant "send a message".** "Explain this error message" was routed to messaging. Naming an app, as in "what is WhatsApp" or "check my email", also started a message flow, because `MessageSlots` accepted any sentence with an app name in it.

Measured with `scripts/test-planner.sh --baseline`, which replays what the code chose before the planner on the same 60 sentences: **37/60 (62%)**. Only 9 of the 20 held-out sentences were right.

## Fix

- **`Luno/Planner/ResponsePlanner.swift`** runs before every answer: voice, typed and circled questions. It reads the words, the screen type and the CapabilityRegistry's live list. The screen type is image, document, code, video, app UI or empty, from the front app and window title. It picks one or more of: voice, draw (teaching), point, walkthrough, card, action, agent.
  - "No drawing", "just tell me" and "draw it" override the plan for that turn. Drawings are dropped even if the model sends them.
  - The plan goes to the model as one "Answer plan" line. The voice instructions now have the policy and six examples.
  - If a needed capability is off, the plan still routes there so the user hears the real reason.
- **Circle to Search** questions go through the planner as being about the screen. "Explain this" over a circled diagram teaches with drawings on the circled area. A bare circle with no question stays a quick card.
- **Debug panel** (Option-click the menu bar icon) shows "Plan: voice+draw · explaining a visual on screen (image)" for each turn.
- **Messaging:** the message flow now starts only on a real send request. "Message" used as a noun no longer counts.

## Tests

- `tests/planner_eval.json`: 40 sentences written before the planner, plus 20 held out. `scripts/test-planner.sh` gives 60/60. The first runs were 39/40 and 18/20 (90%) on the unseen 20.
- `LunoTests/ResponsePlannerTests.swift` (38 checks): overrides, teaching vs walkthrough, screen types, the brain line, the capability list, the circle lane, and "message" as a noun.
- `LunoTests/MessagingTests.swift` (64 checks): app names without a send request.
- These still pass: `test-messaging.sh`, `test-refusal-guard.sh`, `test-draw-anywhere.sh`, `test-circle.sh` and `test-walkthrough.sh`.
