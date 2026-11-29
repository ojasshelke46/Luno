#!/usr/bin/env bash
# Computer control, action layer: drives a local test bench window with real
# Accessibility actions and real mouse/keyboard events. Needs Accessibility
# access for the terminal running it. Don't use the mouse while it runs (~20 s).
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/computer-e2e/ActionLayerHarness.swift -o "$build_dir/action-layer-harness"
"$build_dir/action-layer-harness"
