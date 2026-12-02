#!/usr/bin/env bash
# Prompt 12E Part F: runs every 12E check and writes the "Prompt 12E" section of docs/ojt-report-data.md.
# Headless Chrome for Testing and local fixture pages; never the user's Chrome, never real messages.
# The background engine test needs Accessibility for the terminal (Screen Recording for window capture).
set -uo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
run() {  # name, command…
    local name="$1"; shift
    local start=$SECONDS
    "$@" > "$work/$name.txt" 2>&1
    local pass fail
    pass=$(grep -c '^PASS' "$work/$name.txt" || true)
    fail=$(grep -c '^FAIL' "$work/$name.txt" || true)
    echo "$name|$pass|$fail|$((SECONDS - start))" >> "$work/summary.txt"
    printf '%-22s %3s passed  %s failed\n' "$name" "$pass" "$fail"
}
build() {  # name, harness file → binary
    local sources=()
    for source in Luno/*.swift Luno/*/*.swift; do [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source"); done
    swiftc -swift-version 6 -default-isolation MainActor -parse-as-library "${sources[@]}" "$2" -o "$work/$1" 2>/dev/null
}
build acceptance scripts/acceptance-e2e/AcceptanceHarness.swift
run acceptance env LUNO_12E_JSON="$work/acceptance.json" "$work/acceptance"
run refusal-guard scripts/test-refusal-guard.sh
run files scripts/test-files.sh "$work/files"
run browser-engine scripts/test-browser-engine.sh
run background scripts/test-background.sh
run scheduler scripts/test-scheduler.sh "$work/scheduler"
run circle scripts/test-circle.sh "$work/circle"
run agents scripts/test-agents.sh
python3 - "$work" <<'PY'
import json, pathlib, sys, datetime, re
work = pathlib.Path(sys.argv[1])
rows = [line.split("|") for line in (work / "summary.txt").read_text().splitlines()]
acceptance = json.loads((work / "acceptance.json").read_text()) if (work / "acceptance.json").exists() else {"results": []}
tests = [r for r in acceptance["results"] if "passed" in r]
interference = next((r for r in acceptance["results"] if r.get("test") == "interference"), {})
def check(name, file):
    text = (work / f"{file}.txt").read_text() if (work / f"{file}.txt").exists() else ""
    return "✓" if re.search(rf"^PASS .*{name}", text, re.M) else "✗"
listed = [
    ("\"search whisper flow on Google\": background tab, summary card, never interrupted", "acceptance", "summary card"),
    ("\"make a PDF about X\": file created, card opens it", "acceptance", "PDF is on the Desktop"),
    ("Two WhatsApp sends in a row, the second using \"him\"", "acceptance", "two sends in a row"),
    ("WhatsApp + Google + Finder at once: three ghosts, three colours, cursor/typing/clipboard untouched", "acceptance", "three ghost colours"),
    # 12I bug 4 changed the rule: Escape twice clears overlays and tasks keep running; Stop and "stop everything" stop them.
    ("Moving the mouse doesn't stop tasks; Stop and \"stop everything\" do (12I: Escape twice clears overlays, tasks keep running)", "acceptance", "Escape and Escape twice leave tasks running"),
    ("A hidden window shows the picture-in-picture preview with its ghost", "scheduler", "hidden window shows as a preview"),
    ("Borrow mode only after a yes", "scheduler", "yes: that one step runs"),
    ("Circle a word and ask \"what does this mean\": the card answers next to it", "circle", "answer is in the card next to the circle"),
    ("Circle with no speech: an explain card", "circle", "with no question"),
    ("The refusal guard recovers from a forced \"I can't\"", "refusal-guard", "retried on the browser tool lane"),
]
lines = ["## Prompt 12E: background agents, files, Circle to Search", "",
         f"_Generated {datetime.date.today().isoformat()} by `scripts/test-12e.sh`. Stub brain, headless Chrome for Testing and local fixture pages: the numbers measure Luno's own machinery (routing, engines, scheduler, cards), not a model, and nothing touched the user's Chrome, WhatsApp or files._", "",
         "| Test from the prompt | Result |", "|---|---|"]
lines += [f"| {label} | {check(pattern, file)} |" for label, file, pattern in listed]
lines += ["", "| End-to-end task | Passed | Time |", "|---|---|---|"]
lines += [f"| {t['test']} | {'✓' if t['passed'] else '✗'} | {str(t['seconds']) + ' s' if 'seconds' in t else '–'} |" for t in tests]
passed = sum(1 for t in tests if t["passed"])
timed = [t["seconds"] for t in tests if "seconds" in t and t["passed"]]
lines += ["", "| Measure | Value |", "|---|---|",
          f"| Success rate (end-to-end tasks) | {passed}/{len(tests)} ({100 * passed // max(len(tests), 1)}%) |",
          f"| Average time per task | {sum(timed) / max(len(timed), 1):.1f} s |",
          f"| Interference: Luno input in the shared input stream | {interference.get('taggedEvents', '–')} events |",
          f"| Interference: clipboard changes | {1 if interference.get('clipboardChanged') else 0} |",
          f"| Checks passed across all 12E suites | {sum(int(r[1]) for r in rows)}/{sum(int(r[1]) + int(r[2]) for r in rows)} |", "",
          "| Suite | Passed | Failed | Seconds |", "|---|---|---|---|"]
lines += [f"| `{r[0]}` | {r[1]} | {r[2]} | {r[3]} |" for r in rows]
section = "\n".join(lines) + "\n"
report = pathlib.Path("docs/ojt-report-data.md")
text = report.read_text() if report.exists() else "# OJT report data\n"
# Replace only the 12E section (up to the next prompt's section), in place.
pattern = re.compile(r"\n## Prompt 12E:.*?(?=\n## Prompt |\Z)", re.S)
if pattern.search(text):
    text = pattern.sub(lambda _: "\n" + section.rstrip() + "\n", text, count=1)
else:
    text = text.rstrip() + "\n\n" + section
report.write_text(text)
print("wrote the Prompt 12E section of docs/ojt-report-data.md")
PY
