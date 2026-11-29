#!/usr/bin/env bash
# System controls on this Mac: volume, mute, brightness (all restored), the
# Shortcuts tool and helper signing, timeouts, screenshots, Settings panes.
# --all also flips dark mode and back.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/system-e2e/SystemControlsHarness.swift -o "$build_dir/system-controls-harness"
"$build_dir/system-controls-harness" "$@"
