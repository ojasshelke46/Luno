#!/usr/bin/env bash
# Prompt 12H FIX 5: the crash path under Thread Sanitizer, then Address Sanitizer.
# In Xcode, the Luno test plan (Luno.xctestplan) runs the unit tests in the same three configurations.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
for sanitizer in thread address; do
    echo "INFO  -sanitize=$sanitizer"
    swiftc -swift-version 6 -default-isolation MainActor -parse-as-library -Onone -g -sanitize=$sanitizer \
        "${sources[@]}" scripts/sanitizer-e2e/ResilienceSanitizerHarness.swift -o "$build_dir/harness-$sanitizer"
    TSAN_OPTIONS="halt_on_error=1" ASAN_OPTIONS="halt_on_error=1:detect_leaks=0" "$build_dir/harness-$sanitizer" 2>&1 \
        | grep -E "^(PASS|FAIL|INFO|All|[0-9]+ sanitizer)|WARNING: ThreadSanitizer|ERROR: AddressSanitizer|SUMMARY"
done
