#!/usr/bin/env bash
# Prompt 12E Part C: every file format, validated by independent readers, and "make a PDF about X" end to end (stub brain).
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/files-e2e/FileMakerHarness.swift -o "$build_dir/file-maker"
"$build_dir/file-maker" "$@" 2>&1 | grep -E "^(PASS|FAIL|INFO|All|[0-9]+ file)"
