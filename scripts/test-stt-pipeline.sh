#!/usr/bin/env bash
# End-to-end test of the listening path, with no cloud accounts:
# compiles a harness from the app's real networking/STT Swift files, then
# runs it against the local Worker (wrangler dev) and a mock Sarvam server.
#
# Usage: scripts/test-stt-pipeline.sh

set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT

swiftc -swift-version 6 -default-isolation MainActor -parse-as-library -O \
  "$repo_root/Luno/SarvamRealtimeProtocol.swift" \
  "$repo_root/Luno/SarvamRealtimeTranscriptionProvider.swift" \
  "$repo_root/Luno/BuddyTranscriptionProvider.swift" \
  "$repo_root/Luno/BuddyAudioConversionSupport.swift" \
  "$repo_root/Luno/Voice/LiveTranscript.swift" \
  "$repo_root/Luno/LunoLog.swift" \
  "$repo_root/Luno/BackendClient.swift" \
  "$repo_root/Luno/AuthManager.swift" \
  "$repo_root/Luno/KeychainStore.swift" \
  "$repo_root/Luno/AppBundleConfiguration.swift" \
  "$repo_root/scripts/stt-e2e/STTPipelineHarness.swift" \
  -o "$build_dir/stt-pipeline-harness"

cd "$repo_root/worker"
node test/stt-relay-e2e.mjs "$build_dir/stt-pipeline-harness"
