#!/usr/bin/env bash
# The LunoTests suites (Swift Testing) without Xcode's app host: the app's
# sources are built as a testable module, the chosen test files are linked
# against it and run with Swift Testing's own entry point. Nothing launches
# Luno, so the real database, Keychain and permission grants are untouched.
# Usage: scripts/test-unit-direct.sh [LunoTests/File.swift ...] [-- --filter Name]
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
platform="$(xcode-select -p)/Platforms/MacOSX.platform/Developer"
frameworks="$platform/Library/Frameworks"
macros="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/testing"
tests=()
while [[ $# -gt 0 && "$1" != "--" ]]; do tests+=("$1"); shift; done
[[ "${1:-}" == "--" ]] && shift
[[ ${#tests[@]} -gt 0 ]] || tests=(LunoTests/AgentAutonomyTests.swift LunoTests/BrainRescueTests.swift)
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library -enable-testing \
    -emit-library -emit-module -module-name Luno -emit-module-path "$build_dir/Luno.swiftmodule" \
    "${sources[@]}" -o "$build_dir/libLuno.dylib" 2>&1 | grep -E "error" -A3 || true
swiftc -swift-version 6 -parse-as-library -enable-upcoming-feature InferIsolatedConformances -enable-upcoming-feature NonisolatedNonsendingByDefault \
    -plugin-path "$macros" -I "$build_dir" -L "$build_dir" -lLuno -F "$frameworks" -framework Testing \
    -Xlinker -rpath -Xlinker "$build_dir" -Xlinker -rpath -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$platform/usr/lib" \
    "${tests[@]}" scripts/unit-direct/main.swift -o "$build_dir/unit-tests" 2>&1 | grep -E "error" -A3 || true
"$build_dir/unit-tests" "$@"
