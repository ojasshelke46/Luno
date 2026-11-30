#!/usr/bin/env bash
# Prompt 12E Part A: replays the reported bugs through the real code and prints the cause of each.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/diagnose-e2e/DiagnoseHarness.swift -o "$build_dir/diagnose"
"$build_dir/diagnose" 2>&1 | grep -v "^🔎"
