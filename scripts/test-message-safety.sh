#!/usr/bin/env bash
# Prompt 12I bug 2: drafts never send, sends show the card with the exact words, a
# long complaint never approves, the box is read back before Send, and the
# general planner can't send a draft or change the words. Drives a fake
# WhatsApp (the bench, a child process) with real Accessibility and keyboard
# input: needs Accessibility for the terminal; don't touch the Mac (~2 min).
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
# The binary's name has "whatsapp" in it so the bench counts as a messaging app, like WhatsApp itself.
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" LunoTests/MessagePhrasings.swift scripts/computer-e2e/LunoTestBench.swift scripts/computer-e2e/TestBenchProcess.swift \
    scripts/computer-e2e/MessageSafetyHarness.swift -o "$build_dir/whatsapp-safety-harness"
# Real keyboard and mouse: only when nobody is using the Mac (the kill switch would stop each task).
idle_seconds() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {print int($NF/1000000000); exit}'; }
waited=0
until [[ "$(idle_seconds)" -ge 20 ]]; do
    (( waited == 0 )) && echo "INFO  waiting until the Mac has been idle for 20 s…"
    sleep 5; waited=$((waited + 5))
    (( waited < 1800 )) || { echo "SKIP  the Mac was in use for 30 minutes"; exit 2; }
done
caffeinate -i "$build_dir/whatsapp-safety-harness" 2>&1 | grep -E "^(PASS|FAIL|SKIP|INFO|DEBUG|      |All)"
