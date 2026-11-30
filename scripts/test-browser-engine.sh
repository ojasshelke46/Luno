#!/usr/bin/env bash
# Prompt 12E Part D2: the browser engine in a throwaway Chrome for Testing profile (headless). Never touches the user's Chrome.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/browser-engine-e2e/BrowserEngineHarness.swift -o "$build_dir/browser-engine"
"$build_dir/browser-engine" "$@" 2>&1 | grep -E "^(PASS|FAIL|SKIP|INFO|All|[0-9]+ browser)"
