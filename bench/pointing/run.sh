#!/usr/bin/env bash
# Pointing benchmark: raw [POINT] vs snapped hit rate on the captured cases.
# Usage: bench/pointing/run.sh                 (cached raw points; asks the brain for new or recaptured cases)
#        bench/pointing/run.sh --refresh-raw   (ask the brain again for every case)
#        bench/pointing/run.sh --self-test     (generated cases; no captures or brain needed)
#        bench/pointing/run.sh --radius 60
# Writes the result table into docs/pointing-benchmark.md.
set -euo pipefail
cd "$(dirname "$0")/../.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
sources=()
for source in Luno/*.swift Luno/LunoDS/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" bench/pointing/tools/PointingBenchCase.swift \
    bench/pointing/tools/SyntheticPointingCases.swift bench/pointing/tools/BenchRunner.swift \
    -o "$build_dir/pointing-bench"
"$build_dir/pointing-bench" --bench bench/pointing --doc docs/pointing-benchmark.md "$@"
