#!/usr/bin/env bash
# Prompt 12I bug 3: tests/brain_eval.jsonl (60 cases) through Luno's real routing, helper choice,
# tool policy, message parsing, tab commands and planner. Deterministic; passes at 90%.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/brain-eval/EvalAdapter.swift scripts/brain-eval/BrainEvalHarness.swift -o "$build_dir/brain-eval" 2>&1 | grep -E "error" -A3 || true
"$build_dir/brain-eval" tests/brain_eval.jsonl
