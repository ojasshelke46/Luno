#!/usr/bin/env bash
# Prompt 12G part 4: ResponsePlanner accuracy on tests/planner_eval.json (40 cases + 20 held out).
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/planner-e2e/PlannerEval.swift -o "$build_dir/planner-eval"
"$build_dir/planner-eval" "$@" 2>&1 | grep -E "^(MISS|==|cases|held_out|overall)"
