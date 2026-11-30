#!/usr/bin/env bash
# Writes docs/ojt-report-data.md: success rate and steps per task from the
# agent-loop suite (real loop, real events, scripted planner), plus this
# Mac's own totals if the app has recorded any (outcomes and counts only).
set -euo pipefail
cd "$(dirname "$0")/.."
json="$(mktemp)"
trap 'rm -f "$json"' EXIT
LUNO_REPORT_JSON="$json" scripts/test-agent-loop.sh > /dev/null 2>&1 || true
python3 - "$json" "$HOME/Library/Application Support/Luno/computer-tasks.json" <<'PY'
import json, sys, datetime, os, statistics
bench = json.load(open(sys.argv[1])) if os.path.getsize(sys.argv[1]) else {"tasks": [], "passed": 0, "failed": 0}
tasks = bench["tasks"]
lines = ["# OJT report data: computer control", "",
         f"_Generated {datetime.date.today().isoformat()} by `scripts/ojt-report.sh`._", "",
         "## Test bench (LunoTestBench)", "",
         "The real agent loop, real Accessibility actions and real keyboard and mouse events against the debug-only LunoTestBench. "
         "The brain is replaced by a scripted planner, so the numbers measure Luno's own machinery (routes, safety, kill switch), not a model.", "",
         "| Task | Expected | Outcome | Steps | Failed steps | Time | Route |", "|---|---|---|---|---|---|---|"]
for t in tasks:
    mark = "✓" if t["outcome"] == t["expected"] else "✗"
    lines.append(f"| {t['goal']} | {t['expected']} | {t['outcome']} {mark} | {t['steps']} | {t['failedSteps']} | {t['ms']} ms | {t['route']} |")
matched = sum(t["outcome"] == t["expected"] for t in tasks)
meant = [t for t in tasks if t["expected"] == "done"]
completed = [t for t in meant if t["outcome"] == "done"]
lines += ["", "| Measure | Value |", "|---|---|",
          f"| Tasks run | {len(tasks)} |",
          f"| Ended as expected (finished, stopped, declined or refused) | {matched}/{len(tasks)} ({(100*matched//max(len(tasks),1))}%) |",
          f"| Success rate, tasks meant to finish | {len(completed)}/{len(meant)} ({(100*len(completed)//max(len(meant),1))}%) |",
          f"| Average steps per finished task | {statistics.mean([t['steps'] for t in completed]):.1f} |" if completed else "| Average steps per finished task | – |",
          f"| Average time per finished task | {statistics.mean([t['ms'] for t in completed])/1000:.1f} s |" if completed else "| Average time per finished task | – |",
          f"| Checks passed | {bench['passed']}/{bench['passed'] + bench['failed']} |", ""]
live_path = sys.argv[2]
lines += ["## Real use on this Mac", ""]
if os.path.exists(live_path):
    live = json.load(open(live_path))
    done = [r for r in live if r["outcome"] == "done"]
    ran = [r for r in live if r["outcome"] in ("done", "failed", "timedOut", "stepLimit")]
    lines += ["From Luno's own log (outcomes and counts only, never what was asked).", "", "| Measure | Value |", "|---|---|",
              f"| Tasks | {len(live)} |",
              f"| Success rate (finished ÷ ran to an end) | {len(done)}/{len(ran)} ({(100*len(done)//max(len(ran),1))}%) |",
              f"| Average steps per finished task | {statistics.mean([r['steps'] for r in done]):.1f} |" if done else "| Average steps per finished task | – |",
              f"| Average time per finished task | {statistics.mean([r['seconds'] for r in done]):.1f} s |" if done else "| Average time per finished task | – |",
              f"| WhatsApp route / planner | {sum(r['route']=='whatsapp' for r in live)} / {sum(r['route']=='planner' for r in live)} |",
              f"| Stopped by you / declined / refused | {sum(r['outcome']=='stopped' for r in live)} / {sum(r['outcome']=='declined' for r in live)} / {sum(r['outcome']=='refused' for r in live)} |", ""]
else:
    lines += ["No tasks recorded yet. Run the demo list in `docs/computer-control-demo.md` with the real app, then run `scripts/ojt-report.sh` again.", ""]
# Keep the sections other scripts write (scripts/test-12e.sh).
import re
previous = open("docs/ojt-report-data.md").read() if os.path.exists("docs/ojt-report-data.md") else ""
# Keep every prompt's own section (12E, 12F, …) that its test script wrote.
kept = re.search(r"\n## Prompt \d+[A-Z]?:.*", previous, re.S)
open("docs/ojt-report-data.md", "w").write("\n".join(lines).rstrip() + "\n" + (kept.group(0) if kept else ""))
print("\n".join(lines[-14:]))
PY
