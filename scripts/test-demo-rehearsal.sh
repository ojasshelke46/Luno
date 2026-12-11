#!/usr/bin/env bash
# Rehearses the whole Demo Day script outside the app (fixtures, silent stand-ins of each phrase's
# length, muted audio engine, real stage and diagram windows) and writes docs/demo/<name>.md.
#   scripts/test-demo-rehearsal.sh [report-name] [only-beat]
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/demo-e2e/DemoRehearsalHarness.swift -o "$build_dir/demo-harness" 2>&1 | grep -E "error" -A3 || true
"$build_dir/demo-harness" "${1:-rehearsal_harness}" ${2:+"$2"}
