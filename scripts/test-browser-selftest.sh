#!/usr/bin/env bash
# Prompt 12G part 6: Settings → Browser's self test against a throwaway headless Chrome for
# Testing profile (never the user's Chrome), then a Chrome restart and a second run.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/browser-engine-e2e/SelfTestHarness.swift -o "$build_dir/browser-selftest" 2>&1 | grep -E "error" -A3 || true
"$build_dir/browser-selftest" "$@" 2>&1 | grep -E "^(PASS|FAIL|SKIP|INFO|All)"
