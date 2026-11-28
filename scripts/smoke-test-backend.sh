#!/usr/bin/env bash
# Smoke-tests the deployed Worker.
#
#   scripts/smoke-test-backend.sh <worker-url> [access-token] [--live]
#
# Without a token: checks /health and that every protected route refuses
# unauthenticated requests (401).
# With a token (Debug app → Account → "Copy token"): pings every protected
# route with it. Pings stop right after the token check, so they cost nothing.
# With --live as well: makes one tiny real call to each configured provider
# (Bedrock, Gemini, Sarvam STT/TTS handshakes, a usage insert).
#
# The token is read from the argument and never written anywhere.

set -uo pipefail

worker_url="${1:?usage: smoke-test-backend.sh <worker-url> [access-token] [--live]}"
worker_url="${worker_url%/}"
access_token="${2:-}"
run_live=false
[[ "${3:-}" == "--live" || "${2:-}" == "--live" ]] && run_live=true
[[ "$access_token" == "--live" ]] && access_token=""

protected_routes=(/stt /tts /bedrock/chat /gemini/chat /usage)
failures=0

pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; failures=$((failures + 1)); }

status_of() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

health_status="$(status_of "$worker_url/health")"
[[ "$health_status" == "200" ]] && pass "/health answers 200" || fail "/health answered $health_status"

for route in "${protected_routes[@]}"; do
  unauthenticated_status="$(status_of -H 'X-Luno-Ping: 1' "$worker_url$route")"
  [[ "$unauthenticated_status" == "401" ]] && pass "$route refuses requests without a token" || fail "$route answered $unauthenticated_status without a token"
done

if [[ -z "$access_token" ]]; then
  echo
  echo "No access token given: skipped authenticated pings."
  echo "Debug app → panel → Account → Copy token, then re-run with it as the second argument."
  exit $(( failures > 0 ))
fi

for route in "${protected_routes[@]}"; do
  ping_body="$(curl -s -w '\n%{http_code}' -H "Authorization: Bearer $access_token" -H 'X-Luno-Ping: 1' "$worker_url$route")"
  ping_status="${ping_body##*$'\n'}"
  ping_json="${ping_body%$'\n'*}"
  if [[ "$ping_status" == "200" ]] && [[ "$ping_json" == *'"ok":true'* ]]; then
    configured="$([[ "$ping_json" == *'"provider_configured":true'* ]] && echo "provider configured" || echo "provider key NOT added yet")"
    pass "$route authenticated ping ($configured)"
  else
    fail "$route authenticated ping answered $ping_status: $ping_json"
  fi
done

if $run_live; then
  echo
  echo "Live provider calls:"

  bedrock_output="$(curl -s -N --max-time 60 -X POST "$worker_url/bedrock/chat" \
    -H "Authorization: Bearer $access_token" -H 'content-type: application/json' \
    -d '{"max_tokens":32,"messages":[{"role":"user","content":"Reply with just: ok"}]}')"
  [[ "$bedrock_output" == *"message_stop"* ]] && pass "/bedrock/chat streamed a full reply" || fail "/bedrock/chat: ${bedrock_output:0:300}"

  gemini_output="$(curl -s -N --max-time 60 -X POST "$worker_url/gemini/chat" \
    -H "Authorization: Bearer $access_token" -H 'content-type: application/json' \
    -d '{"contents":[{"role":"user","parts":[{"text":"Reply with just: ok"}]}],"generationConfig":{"maxOutputTokens":32}}')"
  [[ "$gemini_output" == *'"candidates"'* ]] && pass "/gemini/chat streamed a reply" || fail "/gemini/chat: ${gemini_output:0:300}"

  usage_status="$(status_of -X POST "$worker_url/usage" -H "Authorization: Bearer $access_token" \
    -H 'content-type: application/json' -d '{"events":[{"kind":"ping","route":"smoke-test"}]}')"
  [[ "$usage_status" == "201" ]] && pass "/usage inserted a row" || fail "/usage answered $usage_status"

  # WebSocket handshakes: Node's built-in WebSocket can send custom headers.
  for route in "/stt?language_code=en-IN&mode=codemix" "/tts"; do
    handshake_result="$(WORKER_WS_URL="${worker_url/https:/wss:}$route" ACCESS_TOKEN="$access_token" node --input-type=module -e '
      const socket = new WebSocket(process.env.WORKER_WS_URL, { headers: { authorization: `Bearer ${process.env.ACCESS_TOKEN}` } });
      const done = (result) => { console.log(result); try { socket.close(1000); } catch {} process.exit(0); };
      socket.addEventListener("open", () => setTimeout(() => done("open"), 1500));
      socket.addEventListener("message", (event) => done(`open+message ${String(event.data).slice(0, 120)}`));
      socket.addEventListener("error", () => done("error"));
      setTimeout(() => done("timeout"), 10000);
    ' 2>&1)"
    [[ "$handshake_result" == open* ]] && pass "WS ${route%%\?*} connected through to Sarvam ($handshake_result)" || fail "WS ${route%%\?*}: $handshake_result"
  done
fi

echo
(( failures == 0 )) && echo "All smoke checks passed." || echo "$failures smoke check(s) failed."
exit $(( failures > 0 ))
