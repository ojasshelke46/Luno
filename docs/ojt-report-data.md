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
