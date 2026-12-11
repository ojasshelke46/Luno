#!/usr/bin/env bash
# Prompt 12K: grounded clicks and quizzes on real AppKit controls (the real
# controller and task runner), messaging through the real router, runner and
# safety in a simulated chat app, long documents through the real FileMaker,
# WebKit renderer and PDFKit, the step watchdog, and the ten smoke tasks.
# Writes docs/evals/12K.md. Needs Accessibility for the terminal; shows small
# fixture windows for a few seconds; never sends a message or touches user files.
# Add --live to let the signed-in ChatGPT plan solve a quiz and write a 5-page PDF.
# BRAIN_RESCUE_ONLY=grounded,quiz,… runs a subset without writing the report.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" tests/BrainRescue/*.swift -o "$build_dir/brain-rescue" 2>&1 | grep -E "error" -A3 || true
"$build_dir/brain-rescue" docs/evals/12K.md "$@"
