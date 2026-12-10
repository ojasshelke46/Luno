#!/usr/bin/env bash
# AgentEval (Prompt 12J): generated tasks in 10 categories through Luno's real
# router, compare skill, computer-task runner, insert parser, reference
# resolver and do-it-yourself guard. Compare tasks run against 12 local mock
# shops; loop tasks run in a simulated world. Writes docs/evals/12J.md and
# exits non-zero when the held-out targets are missed.
# Add --live for a smoke set that uses the signed-in ChatGPT plan (Codex).
# Touches no real app, browser, account or file outside the repo and a temp folder.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
base_port="${AGENT_EVAL_PORT:-8790}"
server_pid=""
cleanup() {
    [[ -n "$server_pid" ]] && kill "$server_pid" 2>/dev/null || true
    rm -r "$build_dir"
}
trap cleanup EXIT
python3 -I tests/AgentEval/mock_shops.py "$base_port" >"$build_dir/shops.log" 2>&1 &
server_pid=$!
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" tests/AgentEval/*.swift -o "$build_dir/agent-eval"
for _ in $(seq 1 50); do
    curl -fsS "http://127.0.0.1:$base_port/truth?q=ping" >/dev/null 2>&1 && break
    sleep 0.1
done
"$build_dir/agent-eval" "$base_port" docs/evals/12J.md "$@"
