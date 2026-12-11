# Every overlay Luno shows (Prompt 12I bug 4)

**The rule:** nothing Luno shows may be stuck. Every floating surface is in `OverlayRegistry` (`Luno/Overlays/Overlays.swift`), with an owner, a lifetime and a way to dismiss it.

**What every overlay follows:**
- **Escape twice** (within 0.6 s) clears everything that isn't essential. Jobs and computer tasks keep running; stop them with their Stop button or "stop everything". One Escape clears drawings and collapses the Helpers card.
- **Clicks pass through** an overlay unless the pointer is on its visible part, or it's asking for input. This is `OverlayClickThrough` on the Helpers card, the pill and the toasts.
- **Nothing covers what Luno is showing, or your work.** `WindowLayoutManager` (`Luno/Overlays/WindowLayoutManager.swift`, 12G part 5) owns every surface's window level and placement.
  - **Z order:** drawings and ink are always above every card and panel (`WindowLayoutManager.level(for:)`).
  - **The busy region:** Luno's drawings, the circled area, the pointed target and the field you're typing in are never covered. The focused window is avoided when there's a free spot outside it.
  - **Cards** (answer, diagram, file, Circle to Search, walkthrough step) are placed when they register: where they were going if that covers nothing, else the corner or side dock with the most room, else a slim 300 pt panel docked along a side. When a drawing appears or a teaching step is revealed, cards move off it (not while the pointer is on one).
  - **The Helpers card, toasts and previews** move above, below or beside anything busy (the Helpers card re-checks twice a second while it's open and not hovered).
  - **At most 2 floating cards:** when a third appears, the oldest shrinks into the notch. Its answer is in the chat.
  - **Apps don't jump in front of a drawing or an explanation** (switching apps wipes drawings). Background tasks never activate apps. "Open Spotify" during a drawing opens it behind, and it comes forward when the drawing is cleared. The foreground session waits up to 20 s, then reports that it would cover the drawing, so the planner asks you.
- **Settings → Cursor → "Reset overlay positions"** forgets every remembered spot.

| Kind | Name in code | Owner | Appears | Moves | Hides | Time-out | Essential |
|---|---|---|---|---|---|---|---|
| Helpers card | `helpers` | agents | A background job or computer task starts, or a job needs you | Drag the header. It snaps to screen edges within 24 pt, and the spot is remembered. | ✕ or Escape (collapses to the pill while jobs run); Escape twice | Collapses to the pill after 6 s without hover while jobs run. When all are done, the result shows for 4 s and the card fades. | No |
| Helpers pill | `helpersPill` | agents | The card collapses while jobs run | Docked to the right of the notch | Hover or click to expand. Escape twice. Gone when no job runs. | Until its tasks end | No |
| Answer card | `responseCard` | answers | A long or structured answer | Drag anywhere; remembered for the session; double-click the title to follow the cursor again | ✕; the next question; Escape twice | Until the next question | No |
| Pinned card | `pinnedCard` | answers | Pin on an answer card | Drag the stack | ✕ on each card; Escape twice | Until closed | No |
| Diagram card | `diagramCard` | diagrams | "Explain it with a diagram" | Drag | ✕; the next question (unless pinned); Escape twice | Until the next question | No |
| File card | `fileCard` | files | A file Luno made | Drag | ✕, Open or Show; Escape twice | 15 s | No |
| Circle to Search card | `circleCard` | circle | A circled area | Drag | ✕; Escape twice | Until the next question | No |
| Walkthrough step card | `walkthroughCard` | walkthrough | A walkthrough or lesson runs ("Step 2 of 5", Back / Next / Stop) | Drag anywhere | Stop, or the lesson ends; Escape twice hides it until the next step (the lesson goes on) | Until the lesson ends | No |
| Task preview (picture in picture) | `preview` | tasks | A task works out of sight (background window or tab) | Drag; the stack's spot is remembered | Its task ends; Escape twice (until that task ends) | Until its task ends | No |
| Toast | `toast` | toasts | Notices ("Sent ✓, Undo (5s)", "Stopped"…) | Fixed top right, moved off a focused field | ✕; by itself | 4 s (6 s with Undo); held while hovered | No |
| Response bubble | `responseBubble` | voice | The spoken answer streams | Follows the cursor | By itself; Escape twice | 6 s after the answer ends | No |
| Live transcript bubble | `transcriptBubble` | voice | While the hotkey is held | Follows the cursor | When the answer starts, or "didn't catch that" | While listening | No |
| Confirm card (notch) | `confirmCard` | tasks | A send, delete, buy or run needs your OK | In the notch | Send or Cancel; a spoken yes or no | 90 s, then declined | **Yes** (it asks for input) |
| Dictation pill | `dictationPill` | dictation | While dictating | Fixed by the cursor | When dictation ends | While listening | No |
| Ghost cursors | `ghostCursor` | tasks | A computer task acts | Follow the task | When the task ends | Until its task ends | **Yes** (shows what's being driven) |
| Take-over border | `takeOverBorder` | tasks | Luno borrows your real cursor | Full screen, click-through | When the borrowed step ends; moving your mouse stops it | Until its task ends | **Yes** |
| Drawings and ink | `drawing` | voice | Visual walkthroughs, hand ink | Click-through layer | Escape; the next question | Until the next question | No |
| Explainer window | `explainer` | explain | "How does this work?" about something on screen (Explain Mode) | On the emptiest half of the screen; drag the title bar | ✕; Escape twice; the next explanation replaces it | Until closed | No |

## Tests

- **`LunoTests/OverlayTests.swift`:**
  - the Helpers card's rules (6 s collapse, 4 s result, hover, ✕, needs-you);
  - edge snapping and remembered spots;
  - the click-through rule and moving off the focused field;
  - Escape and Escape twice, with essential surfaces staying;
  - every kind has a lifetime and is listed in this file.
- **`scripts/test-window-layout.sh`** (12G part 5): a 4-step teaching explanation is drawn while a fake WhatsApp send runs in the background and an answer card appears. It checks that the drawings are the top layer, that no card or preview covers them, that no app comes to the front, that a third card sends the oldest into the notch, and that apps may come forward once the drawings are cleared. 14 checks, with real windows.
- **`scripts/test-overlays.sh`:** real windows and controllers, a scripted pointer (the real mouse is never moved) and the scripted Codex app-server.
  - The Helpers card appears; it can be dragged by its header, is remembered and snaps to an edge.
  - Clicks pass through it unless the pointer is on it.
  - It collapses to the pill after 6 s; hovering expands it; ✕ and Escape collapse it without stopping the job.
  - Escape twice hides it while the job keeps running and a confirm card stays.
  - When the job is done, the result shows and fades after 4 s.
  - A toast auto-hides, and its empty space passes clicks.
  - The answer card and the file card can be dragged and are cleared by Escape twice.
  - Reset forgets every spot, and an overlay moves off the focused field.
