#!/usr/bin/env bash
# Opens LunoTestBench on its own (debug only, never shipped) for trying the
# real Luno against it: buttons, fields, a long list, and buttons that open a
# fake WhatsApp, a fake bank page and planted "AI instructions".
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/computer-e2e/LunoTestBench.swift scripts/computer-e2e/TestBenchProcess.swift scripts/computer-e2e/AgentLoopHarness.swift -o "$build_dir/luno-test-bench"
"$build_dir/luno-test-bench" --bench --manual > /dev/null
