#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library -O \
    Luno/{AppBundleConfiguration,BackendClient,SarvamRealtimeProtocol,SarvamVoiceCatalog,SpeechAudioOutput,SpeechSentenceChunker,SarvamTTSPlayer,LunoSpeechOutput,LunoBrain,PointingStreamParser,VisualReplyParser,CompanionScreenCaptureUtility,PrivacyShield,SecureFieldLocator,LunoTurnTimer,LatencyLog,LunoLog}.swift \
    scripts/tts-e2e/{StubBrainProvider,TTSPipelineHarness}.swift -o "$build_dir/tts-harness"
cd worker
node test/tts-relay-e2e.mjs "$build_dir/tts-harness"
