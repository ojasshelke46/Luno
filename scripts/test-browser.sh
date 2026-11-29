#!/usr/bin/env bash
# Browser control: embedded extension up to date, service worker under Node,
# page actions in WebKit, the native-host relay, and an agent using browser_*.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/share/rea-node/bin:$PATH"
scripts/embed-browser-extension.py --check
node browser-extension/test/background.test.mjs
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/LunoDS/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/browser-e2e/BrowserHarness.swift -o "$build_dir/browser-harness"
LUNO_CODEX_EXECUTABLE="$PWD/scripts/agent-e2e/mock-codex-agent.py" "$build_dir/browser-harness"
