#!/usr/bin/env bash
# LunoDS: design-token lint, then the gallery and components rendered in light
# and dark and compared with docs/design/snapshots/.
#   scripts/test-design.sh           verify against the recorded snapshots
#   scripts/test-design.sh --record  re-record them after an intended change
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/check-design-tokens.sh
mode=verify
[[ "${1:-}" == "--record" ]] && mode=record
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    Luno/LunoDS/*.swift scripts/design-e2e/GallerySnapshots.swift -o "$build_dir/gallery-snapshots"
"$build_dir/gallery-snapshots" "$PWD" "$mode" "${LUNO_DESIGN_OUTPUT:-$build_dir/out}"
