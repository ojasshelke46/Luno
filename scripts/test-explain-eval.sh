#!/usr/bin/env bash
# Prompt 12L slice L8: ExplainEval. 44 subjects in 10 domains streamed into a
# real explainer session and window; writes docs/evals/12L.md and the eval
# snapshots in docs/evals/12L-snapshots/.
#   --live      also send the 10 snapshot subjects to the signed-in ChatGPT plan
#               (LUNO_EXPLAIN_EVAL_LIVE=id,id picks others)
#   --with-12k  then run the 12K smoke set (scripts/test-brain-rescue.sh)
# LUNO_EXPLAIN_EVAL_ONLY=id,id runs only those subjects.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
pass_through=()
with_12k=0
for argument in "$@"; do
    case "$argument" in
        --live) pass_through+=("--live") ;;
        --with-12k) with_12k=1 ;;
        *) echo "unknown option $argument"; exit 2 ;;
    esac
done
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" tests/AgentEval/ExplainEval/*.swift -o "$build_dir/explain-eval" 2>&1 | grep -E "error" -A3 || true
status=0
"$build_dir/explain-eval" "$PWD" docs/evals/12L.md ${pass_through[@]+"${pass_through[@]}"} || status=$?
if [[ $with_12k == 1 ]]; then
    scripts/test-brain-rescue.sh || status=1
fi
exit $status
