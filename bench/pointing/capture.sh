#!/usr/bin/env bash
# Guided capture of the labelled pointing cases listed in cases.tsv.
# Usage: bench/pointing/capture.sh            (captures every case not yet saved)
#        bench/pointing/capture.sh --retake 07-safari-reload
# Your terminal needs Accessibility and Screen Recording (see README.md).
set -euo pipefail
cd "$(dirname "$0")/../.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    Luno/PointSnapping.swift Luno/AccessibilityElementLocator.swift \
    bench/pointing/tools/PointingBenchCase.swift bench/pointing/tools/CaptureTool.swift \
    -o "$build_dir/capture-pointing-cases"
"$build_dir/capture-pointing-cases" bench/pointing "$@"
