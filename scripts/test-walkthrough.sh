#!/usr/bin/env bash
# The Git lesson pack from start to finish, then "save guide" → PDF + HTML.
# Usage: scripts/test-walkthrough.sh [--live] [--output DIR]
#   default  scripted brain (deterministic, ~1 min, silent: Sarvam is the only voice)
#   --live   the installed Codex app-server on your ChatGPT plan judges every screen
#   --brain-down  every brain call fails: steps are read as written and "next" finishes the lesson
# Runs silent (Sarvam is the only voice and needs the backend) and writes the sample lesson packs to
# ~/Library/Application Support/Luno/lessons (as the app does).
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/walkthrough-e2e/GitPackHarness.swift -o "$build_dir/walkthrough-harness"
mode=(--mock)
args=()
for argument in "$@"; do
    if [[ "$argument" == "--live" ]]; then mode=(); else args+=("$argument"); fi
done
"$build_dir/walkthrough-harness" "${mode[@]+"${mode[@]}"}" "${args[@]+"${args[@]}"}"
