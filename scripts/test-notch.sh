#!/usr/bin/env bash
# Notch Hub: state snapshots (docs/design/snapshots/notch-*.png) and the real
# window's behaviour. --record re-records the snapshots.
set -euo pipefail
cd "$(dirname "$0")/.."
mode=verify
[[ "${1:-}" == "--record" ]] && mode=record
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/notch-e2e/NotchHubHarness.swift -o "$build_dir/notch-hub-harness"
"$build_dir/notch-hub-harness" "$PWD" "$mode" "${LUNO_NOTCH_OUTPUT:-$build_dir/out}"
