#!/usr/bin/env bash
# The agent loop against a bench app with a scripted planner: finishing,
# invalid replies, retry-then-ask, risky steps declined/approved, limits,
# take-over overlay, and the kill switch tripped by real input from another
# process. Needs Accessibility for the terminal; don't touch the Mac (~20 s).
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/computer-e2e/LunoTestBench.swift scripts/computer-e2e/TestBenchProcess.swift scripts/computer-e2e/AgentLoopHarness.swift -o "$build_dir/agent-loop-harness"
"$build_dir/agent-loop-harness"
