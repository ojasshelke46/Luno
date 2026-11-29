#!/usr/bin/env bash
# Background agents end to end.
#   scripts/test-agents.sh          scripted Codex app-server: three jobs at once, approvals, decline, stop, PDF
#   scripts/test-agents.sh --live   your ChatGPT plan: "make a one page PDF comparing 3 laptops under 80k"
# Optional: --jobs DIR keeps the job folders there (default: a temp folder).
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/LunoDS/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/agent-e2e/AgentHarness.swift -o "$build_dir/agent-harness"
if [[ " $* " != *" --live "* ]]; then
    export LUNO_CODEX_EXECUTABLE="${LUNO_CODEX_EXECUTABLE:-$PWD/scripts/agent-e2e/mock-codex-agent.py}"
fi
"$build_dir/agent-harness" "$@"
