#!/usr/bin/env bash
# --live exercises the installed Codex and the user's signed-in ChatGPT plan.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/LunoDS/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/brain-e2e/*.swift -o "$build_dir/brain-harness"
if [[ " $* " != *" --live "* ]]; then
    export LUNO_FIXTURE_RECEIPT="$build_dir/request-receipt.json"
    export LUNO_CODEX_EXECUTABLE="$PWD/scripts/brain-e2e/mock-codex.py"
    "$build_dir/brain-harness" --mock "$@"
else
    "$build_dir/brain-harness" "$@"
fi
