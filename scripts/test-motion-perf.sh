#!/usr/bin/env bash
# CPU budget for Luno's always-on animation: the idle cursor mascot must stay
# under 2% CPU. Shows a small window in the bottom-left corner for ~20 s.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
swiftc -O -swift-version 6 -default-isolation MainActor -parse-as-library \
    Luno/LunoDS/*.swift scripts/design-e2e/MotionPerf.swift -o "$build_dir/motion-perf"
"$build_dir/motion-perf" "$PWD"
