#!/usr/bin/env bash
# Prompt 12E Part D4–D6: the task scheduler (parallel tasks, locks, stop, borrow, fallback, ghosts) with scripted surfaces.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/scheduler-e2e/SchedulerHarness.swift -o "$build_dir/scheduler"
"$build_dir/scheduler" "$@" 2>&1 | grep -E "^(PASS|FAIL|INFO|All|[0-9]+ scheduler)"
