#!/usr/bin/env bash
# Prompt 12L: Explain Mode. snapshots: 10 fixed subjects at each beat end
# beats: streamed sessions with speech, window and controls; boards: the 2D
# visuals and the retry ladder; window: the window snapshot; all: everything
# (frames in $LUNO_EXPLAIN_OUTPUT or a temp folder; final states in
# docs/evals/12L-snapshots/).
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-snapshots}"
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/explain-e2e/*.swift -o "$build_dir/explain-harness" 2>&1 | grep -E "error" -A3 || true
"$build_dir/explain-harness" "$PWD" "$mode" "${LUNO_EXPLAIN_OUTPUT:-$build_dir/out}"
