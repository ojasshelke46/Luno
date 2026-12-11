#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
# Every app source but the entry point: a hand-picked list went stale as the brain grew.
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library -O \
    "${sources[@]}" scripts/tts-e2e/{StubBrainProvider,TTSPipelineHarness}.swift -o "$build_dir/tts-harness"
cd worker
node test/tts-relay-e2e.mjs "$build_dir/tts-harness"
