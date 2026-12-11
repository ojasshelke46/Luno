#!/usr/bin/env bash
# Prompt 12F: drawing on any pixel (images, a PDF, a paused video, an empty desktop),
# grounding, teaching mode with silent speech (no other voice than Sarvam), voice commands, the
# drawing refusal guard and window anchoring. Add --live to use the signed-in ChatGPT plan.
# Usage: scripts/test-draw-anywhere.sh [--live] [output dir]
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 scripts/draw-e2e/AnchorWindowFixture.swift -o "$build_dir/anchor-window"
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/draw-e2e/DrawFixtures.swift scripts/draw-e2e/DrawAnywhereHarness.swift -o "$build_dir/draw-anywhere"
LUNO_ANCHOR_WINDOW="$build_dir/anchor-window" "$build_dir/draw-anywhere" "$@" 2>&1 | grep -E "^(PASS|FAIL|INFO|All|[0-9]+ (live )?draw)"
