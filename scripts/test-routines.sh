#!/usr/bin/env bash
# Routines end to end: "every morning at 9 summarise my unread Gmail" through
# the local Worker (fake Supabase + fake Composio), a missed run caught up on
# wake, the agent reading Gmail via the MCP relay, and the result card.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/share/rea-node/bin:$PATH"
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/LunoDS/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/agent-e2e/RoutineHarness.swift -o "$build_dir/routine-harness"
cd worker
node test/routine-e2e.mjs "$build_dir/routine-harness" "$PWD/../scripts/agent-e2e/mock-codex-agent.py"
