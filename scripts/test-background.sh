#!/usr/bin/env bash
# Prompt 12E Part D3: the native background engine drives an app behind the user's window while the "user" types in front.
# Needs Accessibility and Screen Recording for the terminal. Don't touch the keyboard for ~10 s.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/background-e2e/BackgroundHarness.swift -o "$build_dir/background-harness"
"$build_dir/background-harness" 2>&1 | grep -E "^(PASS|FAIL|INFO|All|[0-9]+ background)"
