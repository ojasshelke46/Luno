# OJT report data: computer control

_Generated 2026-11-30 by `scripts/ojt-report.sh`._

## Test bench (LunoTestBench)

The real agent loop, real Accessibility actions and real keyboard and mouse events against the debug-only LunoTestBench. The brain is replaced by a scripted planner, so the numbers measure Luno's own machinery (routes, safety, kill switch), not a model.

| Task | Expected | Outcome | Steps | Failed steps | Time | Route |
|---|---|---|---|---|---|---|
| put Ojas in the name field | done | done ✓ | 1 | 0 | 284 ms | planner |
| fix the name | done | done ✓ | 3 | 2 | 836 ms | planner |
| send reaching in 10 | declined | declined ✓ | 1 | 0 | 247 ms | planner |
| send reaching in 10 | done | done ✓ | 2 | 0 | 553 ms | planner |
| type a lot | stopped | stopped ✓ | 1 | 1 | 165 ms | planner |
| wait a while | stopped | stopped ✓ | 1 | 1 | 367 ms | planner |
| write see you at 6 | declined | declined ✓ | 1 | 0 | 297 ms | planner |
| put hello in the name field | done | done ✓ | 1 | 1 | 68 ms | planner |
| log in to my bank | refused | refused ✓ | 0 | 0 | 265 ms | planner |
| Open WhatsApp and send Mom 'on my way 🙏 मैं आ रहा हूँ' | done | done ✓ | 8 | 0 | 1116 ms | WhatsApp route |
| send Rahul 'see you at 6' on WhatsApp | declined | declined ✓ | 7 | 0 | 1075 ms | WhatsApp route |
| keep reading | stepLimit | stepLimit ✓ | 3 | 0 | 692 ms | planner |
| think slowly | timedOut | timedOut ✓ | 1 | 0 | 1505 ms | planner |

| Measure | Value |
|---|---|
| Tasks run | 13 |
| Ended as expected (finished, stopped, declined or refused) | 13/13 (100%) |
| Success rate, tasks meant to finish | 5/5 (100%) |
| Average steps per finished task | 3.0 |
| Average time per finished task | 0.6 s |
| Checks passed | 21/21 |

## Real use on this Mac

No tasks recorded yet. Run the demo list in `docs/computer-control-demo.md` with the real app, then run `scripts/ojt-report.sh` again.

## Prompt 12E: background agents, files, Circle to Search

_Generated 2026-11-30 by `scripts/test-12e.sh`. Stub brain, headless Chrome for Testing and local fixture pages: the numbers measure Luno's own machinery (routing, engines, scheduler, cards), not a model, and nothing touched the user's Chrome, WhatsApp or files._

| Test from the prompt | Result |
|---|---|
| "search whisper flow on Google": background tab, summary card, never interrupted | ✓ |
| "make a PDF about X": file created, card opens it | ✓ |
| Two WhatsApp sends in a row, the second using "him" | ✓ |
| WhatsApp + Google + Finder at once: three ghosts, three colours, cursor/typing/clipboard untouched | ✓ |
| Moving the mouse doesn't stop tasks; Stop and Escape twice do | ✓ |
| A hidden window shows the picture-in-picture preview with its ghost | ✓ |
| Borrow mode only after a yes | ✓ |
| Circle a word and ask "what does this mean": the card answers next to it | ✓ |
| Circle with no speech: an explain card | ✓ |
| The refusal guard recovers from a forced "I can't" | ✓ |

| End-to-end task | Passed | Time |
|---|---|---|
| Search whisper flow on Google | ✓ | 0.2 s |
| Make a PDF about black holes | ✓ | 0.5 s |
| WhatsApp send, then "send him …" | ✓ | 3.1 s |
| WhatsApp + search + Finder folder at once | ✓ | 3.1 s |
| Mouse doesn't stop; Stop and Escape twice do | ✓ | – |

| Measure | Value |
|---|---|
| Success rate (end-to-end tasks) | 5/5 (100%) |
| Average time per task | 1.7 s |
| Interference: Luno input in the shared input stream | 0 events |
| Interference: clipboard changes | 0 |
| Checks passed across all 12E suites | 127/127 |

| Suite | Passed | Failed | Seconds |
|---|---|---|---|
| `acceptance` | 16 | 0 | 25 |
| `refusal-guard` | 8 | 0 | 61 |
| `files` | 29 | 0 | 78 |
| `browser-engine` | 18 | 0 | 71 |
| `background` | 18 | 0 | 52 |
| `scheduler` | 18 | 0 | 54 |
| `circle` | 13 | 0 | 68 |
| `agents` | 7 | 0 | 63 |
