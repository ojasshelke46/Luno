#!/usr/bin/env bash
# Prompt 12E Part B: the refusal guard and intent router through the real voice pipeline (stub brain, nothing spoken).
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/intent-e2e/RefusalGuardHarness.swift -o "$build_dir/refusal-guard"
"$build_dir/refusal-guard" 2>&1 | grep -E "^(PASS|FAIL|All|[0-9]+ refusal)"
