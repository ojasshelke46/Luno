#!/usr/bin/env bash
# Prompt 12H FIX 6: the 1 Dec Roblox session and five more as end-to-end tests: the real manager with a
# scripted brain, the real extension in a throwaway Chrome for Testing, local test pages. No audio, no network.
# Usage: scripts/test-sessions.sh [Session] [/abs/path/results.md]
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" tests/e2e/*.swift -o "$build_dir/sessions"
"$build_dir/sessions" "$@" 2>&1 | grep -E "^(PASS|FAIL|SKIP|INFO|All|[0-9]+ session)"
