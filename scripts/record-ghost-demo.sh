#!/usr/bin/env bash
# Records the three-ghost test (WhatsApp, a Google search and a Finder folder at once, while
# you keep working) to docs/demo/three-ghosts.mov. Run it from Terminal after giving Terminal
# Screen Recording (System Settings, Privacy and Security). It uses a throwaway Chrome for
# Testing window and local fixture pages: nothing is sent and your Chrome isn't touched.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p docs/demo
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source"); done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library "${sources[@]}" scripts/acceptance-e2e/AcceptanceHarness.swift -o "$build_dir/demo"
screencapture -v -V 75 -k docs/demo/three-ghosts.mov &
recorder=$!
sleep 2
LUNO_DEMO=1 "$build_dir/demo" | grep -E "^(PASS|FAIL|All)" || true
wait "$recorder" || true
echo "Saved docs/demo/three-ghosts.mov"
