#!/usr/bin/env bash
# Prompt 12I bug 4: every overlay kind opens, registers, moves and goes away (lifetime, ✕ or
# Escape twice); essential ones stay and jobs keep running. Real windows and controllers, a
# scripted pointer (the real mouse isn't touched) and the scripted Codex app-server.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/overlay-e2e/OverlayHarness.swift -o "$build_dir/overlay-harness" 2>&1 | grep -E "error" -A3 || true
export LUNO_CODEX_EXECUTABLE="$PWD/scripts/agent-e2e/mock-codex-agent.py"
"$build_dir/overlay-harness" 2>&1 | grep -E "^(PASS|FAIL|SKIP|All)"
