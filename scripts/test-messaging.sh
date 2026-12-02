#!/usr/bin/env bash
# Prompt 12G part 3 and 12I bug 2: message requests, drafts vs sends and app names through the real router (nothing is sent or opened).
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" LunoTests/MessagePhrasings.swift scripts/apps-e2e/MessagingHarness.swift -o "$build_dir/messaging"
"$build_dir/messaging" 2>&1 | grep -E "^(PASS|FAIL|      |All|[0-9]+ messaging)"
