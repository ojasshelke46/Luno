#!/usr/bin/env bash
# Prompt 12H FIX 1: generated diagrams through the real manager with a scripted brain (no audio, no network).
# Usage: scripts/test-diagrams.sh [output-dir]   (writes 12h-diagram-card.png there)
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/diagram-e2e/DiagramHarness.swift -o "$build_dir/diagram-harness"
"$build_dir/diagram-harness" "${1:-$build_dir}" 2>&1 | grep -E "^(PASS|FAIL|INFO|All|[0-9]+ diagram)"
