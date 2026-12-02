#!/usr/bin/env bash
# Prompt 12G part 5: during a 4-step drawing explanation, a WhatsApp send (fake, in the
# background) and an answer card both happen; the drawings stay on top and uncovered, no
# app comes to the front, and a third card sends the oldest into the notch. Real windows.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/overlay-e2e/LayoutHarness.swift -o "$build_dir/layout-harness" 2>&1 | grep -E "error" -A3 || true
"$build_dir/layout-harness" 2>&1 | grep -E "^(PASS|FAIL|All)"
