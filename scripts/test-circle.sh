#!/usr/bin/env bash
# Prompt 12E Part E: Circle to Search through the real pipeline (stub brain, nothing spoken).
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/circle-e2e/CircleHarness.swift -o "$build_dir/circle"
"$build_dir/circle" "$@" 2>&1 | grep -E "^(PASS|FAIL|INFO|All|[0-9]+ circle)"
