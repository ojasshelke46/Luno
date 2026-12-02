#!/usr/bin/env bash
# Prompt 12H FIX 4: Luno's CPU, memory, main-thread stalls and browser action times while a
# browser task runs with its preview visible (throwaway Chrome for Testing), then idle.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library -O \
    "${sources[@]}" scripts/perf-e2e/PerfHarness.swift -o "$build_dir/perf-harness"
# caffeinate: a Mac that sleeps mid-run shows the sleep as a 15-minute "stall".
caffeinate -i "$build_dir/perf-harness" "$@" 2>&1 | grep -E "^(PASS|FAIL|SKIP|INFO|All)"
