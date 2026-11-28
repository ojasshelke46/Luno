// End-to-end test of Luno's listening path with no cloud accounts:
//
//   Swift harness (the app's real BackendClient + Sarvam connection/session)
//     → local Worker under `wrangler dev` (the real /stt relay and JWT check)
//       → mock Sarvam realtime server (below)
//
// Checks: the Worker adds the Sarvam key, forwards the push-to-talk query
// parameters, preserves message order (speech_start → audio → speech_end →
// flush), loses no audio on a cold press (buffered before the socket was
// ready), reuses one warm socket for the next press, and the app receives
// partials and the final transcript with its language.
//
// Run: scripts/test-stt-pipeline.sh  (compiles the harness, then runs this)

import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { SignJWT, exportJWK, generateKeyPair } from "jose";
import { WebSocketServer } from "ws";

const harnessPath = process.argv[2];
if (!harnessPath) {
  console.error("usage: node test/stt-relay-e2e.mjs <path-to-compiled-harness>");
  process.exit(2);
}

const WORKER_PORT = 8798;
const TEST_SARVAM_KEY = "local-test-sarvam-key"; // check-secrets: allow
const FINAL_TEXT = "Settings में जाके dark mode on करो";
/** Pretend Sarvam needs this long to finalize after flush. */
const MOCK_FINALIZE_DELAY_MS = 60;

// --- Fake Supabase (JWKS only) -------------------------------------------

const { publicKey, privateKey } = await generateKeyPair("ES256");
const publicJwk = { ...(await exportJWK(publicKey)), kid: "e2e-key", alg: "ES256", use: "sig" };
const fakeSupabase = createServer((request, response) => {
  if (request.url === "/auth/v1/.well-known/jwks.json") {
    response.writeHead(200, { "content-type": "application/json" });
    return response.end(JSON.stringify({ keys: [publicJwk] }));
  }
  response.writeHead(404);
  response.end();
});
await new Promise((resolve) => fakeSupabase.listen(0, "127.0.0.1", resolve));
const fakeSupabaseUrl = `http://127.0.0.1:${fakeSupabase.address().port}`;
const accessToken = await new SignJWT({ role: "authenticated", email: "e2e@example.com" })
  .setProtectedHeader({ alg: "ES256", kid: "e2e-key" })
  .setSubject("11111111-2222-3333-4444-555555555555")
  .setIssuer(`${fakeSupabaseUrl}/auth/v1`)
  .setAudience("authenticated")
  .setIssuedAt()
  .setExpirationTime("1h")
  .sign(privateKey);

// --- Mock Sarvam realtime STT --------------------------------------------

const mockConnections = [];
const mockSarvam = new WebSocketServer({ host: "127.0.0.1", port: 0 });
mockSarvam.on("connection", (socket, request) => {
  const connectionRecord = {
    subscriptionKey: request.headers["api-subscription-key"],
    query: Object.fromEntries(new URL(request.url, "http://mock").searchParams),
    presses: [],
  };
  mockConnections.push(connectionRecord);

  if (connectionRecord.subscriptionKey !== TEST_SARVAM_KEY) {
    socket.send(JSON.stringify({ event: "error", code: "invalid_subscription_key", is_fatal: true, message: "bad key" }));
    return socket.close(1003, "invalid key");
  }

  let utteranceIndex = -1;
  let currentPress = null;
  // Real Sarvam sends session.begin once its own setup is done.
  setTimeout(() => socket.send(JSON.stringify({ event: "session.begin", request_id: "mock", config: connectionRecord.query })), 120);

  socket.on("message", (rawMessage) => {
    const message = JSON.parse(rawMessage.toString());
    switch (message.event) {
      case "speech_start":
        // Third press overall: simulate Sarvam dying mid-conversation.
        if (mockConnections.reduce((total, record) => total + record.presses.length, 0) === 2 && mockConnections.length === 1) {
          connectionRecord.presses.push({ events: ["speech_start", "killed"], audioBytes: 0, audioAfterSpeechEnd: 0 });
          return socket.terminate();
        }
        utteranceIndex += 1;
        currentPress = { events: ["speech_start"], audioBytes: 0, audioAfterSpeechEnd: 0 };
        connectionRecord.presses.push(currentPress);
        break;
      case "audio_input": {
        const byteCount = Buffer.from(message.audio, "base64").length;
        if (!currentPress) break;
        if (currentPress.events.includes("speech_end")) currentPress.audioAfterSpeechEnd += byteCount;
        const before = currentPress.audioBytes;
        currentPress.audioBytes += byteCount;
        if (currentPress.events.at(-1) !== "audio_input") currentPress.events.push("audio_input");
        if (before < 8_000 && currentPress.audioBytes >= 8_000) {
          socket.send(JSON.stringify({ event: "transcript.partial", utterance_idx: utteranceIndex, text: "Settings में", language: "hi-IN" }));
        }
        if (before < 24_000 && currentPress.audioBytes >= 24_000) {
          socket.send(JSON.stringify({ event: "transcript.partial", utterance_idx: utteranceIndex, text: "Settings में जाके dark mode", language: "hi-IN" }));
        }
        break;
      }
      case "speech_end":
        currentPress?.events.push("speech_end");
        break;
      case "flush":
        currentPress?.events.push("flush");
        setTimeout(() => {
          socket.send(JSON.stringify({ event: "transcript.final", utterance_idx: utteranceIndex, text: FINAL_TEXT, language: "hi-IN", language_confidence: "0.97" }));
        }, MOCK_FINALIZE_DELAY_MS);
        break;
      case "ping":
        socket.send(JSON.stringify({ event: "pong" }));
        break;
    }
  });
});
await new Promise((resolve) => mockSarvam.on("listening", resolve));
const mockSarvamUrl = `http://127.0.0.1:${mockSarvam.address().port}/speech-to-text-realtime/ws`;

// --- Worker ----------------------------------------------------------------

const wrangler = spawn(
  "npx",
  [
    "wrangler", "dev", "--port", String(WORKER_PORT), "--ip", "127.0.0.1",
    "--var", `SUPABASE_URL:${fakeSupabaseUrl}`,
    "--var", "SUPABASE_PUBLISHABLE_KEY:local-test-publishable-key",
    "--var", `SARVAM_API_KEY:${TEST_SARVAM_KEY}`,
    "--var", `SARVAM_STT_UPSTREAM_URL:${mockSarvamUrl}`,
  ],
  { env: { ...process.env, WRANGLER_SEND_METRICS: "false" }, stdio: ["ignore", "pipe", "pipe"] },
);
let wranglerOutput = "";
wrangler.stdout.on("data", (chunk) => (wranglerOutput += chunk));
wrangler.stderr.on("data", (chunk) => (wranglerOutput += chunk));

let failures = 0;
function check(description, condition, detail = "") {
  console.log(`${condition ? "PASS" : "FAIL"}  ${description}${condition ? "" : `  ${detail}`}`);
  if (!condition) failures += 1;
}

try {
  let workerReady = false;
  for (let attempt = 0; attempt < 120 && !workerReady; attempt += 1) {
    try { workerReady = (await fetch(`http://127.0.0.1:${WORKER_PORT}/health`)).ok; } catch {}
    if (!workerReady) await new Promise((resolve) => setTimeout(resolve, 500));
  }
  if (!workerReady) throw new Error(`wrangler dev did not start:\n${wranglerOutput}`);

  // --- Run the Swift harness ---
  const harnessOutput = await new Promise((resolve, reject) => {
    const harness = spawn(harnessPath, [], {
      env: { ...process.env, LUNO_E2E_BASE_URL: `http://127.0.0.1:${WORKER_PORT}`, LUNO_E2E_ACCESS_TOKEN: accessToken },
    });
    let output = "";
    harness.stdout.on("data", (chunk) => (output += chunk));
    harness.stderr.on("data", (chunk) => (output += chunk));
    harness.on("close", () => resolve(output));
    harness.on("error", reject);
    setTimeout(() => { harness.kill(); reject(new Error(`harness timed out:\n${output}`)); }, 30_000);
  });
  const pressResults = harnessOutput.split("\n").filter((line) => line.startsWith("{")).map((line) => JSON.parse(line));
  const [coldPress, warmPress] = [pressResults.find((r) => r.press === "cold"), pressResults.find((r) => r.press === "warm")];
  const droppedPress = pressResults.find((r) => r.press === "dropped");
  const reconnect = pressResults.find((r) => r.press === "reconnect");
  const afterReconnectPress = pressResults.find((r) => r.press === "after_reconnect");

  // --- Worker → Sarvam side ---
  const connection = mockConnections[0];
  check("one Sarvam connection served the first two presses (warm socket reused)", mockConnections[0]?.presses.filter((p) => !p.events.includes("killed")).length === 2, `connections: ${mockConnections.length}`);
  check("Worker added the Sarvam key server-side", connection?.subscriptionKey === TEST_SARVAM_KEY);
  check(
    "push-to-talk parameters reached Sarvam (codemix, auto language, manual endpointing, 16 kHz PCM16, default model)",
    connection?.query.mode === "codemix" && connection.query.language_code === "auto" && connection.query.endpointing === "manual" &&
      connection.query.encoding === "linear16" && connection.query.sample_rate === "16000" && connection.query.model === "saaras:v3-realtime",
    JSON.stringify(connection?.query),
  );

  const expectedAudioBytes = Math.floor(1.2 * 16_000 * 2);
  for (const [index, pressName] of ["cold", "warm"].entries()) {
    const press = connection?.presses[index];
    check(
      `${pressName} press: messages in order speech_start → audio → speech_end → flush`,
      JSON.stringify(press?.events) === JSON.stringify(["speech_start", "audio_input", "speech_end", "flush"]),
      JSON.stringify(press?.events),
    );
    check(
      `${pressName} press: no audio lost (${press?.audioBytes} of ~${expectedAudioBytes} bytes of 16 kHz PCM16)`,
      press && Math.abs(press.audioBytes - expectedAudioBytes) / expectedAudioBytes < 0.06,
    );
    check(`${pressName} press: no audio sent after speech_end`, press?.audioAfterSpeechEnd === 0);
  }

  // --- App side ---
  for (const result of [coldPress, warmPress]) {
    check(`${result?.press} press: received live partials`, (result?.partials?.length ?? 0) >= 2, JSON.stringify(result?.partials));
    check(`${result?.press} press: final transcript is exact`, result?.final === FINAL_TEXT, `${result?.final} / error: ${result?.error}`);
    check(`${result?.press} press: spoken language detected as hi-IN`, result?.language === "hi-IN");
  }
  check("cold press started before the socket was ready (so buffering was exercised)", coldPress?.connection_state_at_key_down !== "ready", coldPress?.connection_state_at_key_down);
  check("warm press started on a ready socket", warmPress?.connection_state_at_key_down === "ready", warmPress?.connection_state_at_key_down);

  // --- Sarvam dying mid-press ---
  check(
    "dropped press: the session reports an error (this is what switches the app to Apple Speech)",
    typeof droppedPress?.error === "string" && droppedPress.final === null,
    JSON.stringify(droppedPress),
  );
  check(`connection came back on its own with backoff (ready after ${reconnect?.milliseconds} ms)`, reconnect?.state === "ready", JSON.stringify(reconnect));
  check("a second Sarvam connection was opened for the reconnect", mockConnections.length === 2, `connections: ${mockConnections.length}`);
  check(
    "press on the reconnected socket transcribes correctly",
    afterReconnectPress?.final === FINAL_TEXT && afterReconnectPress?.connection_state_at_key_down === "ready",
    JSON.stringify(afterReconnectPress),
  );

  const localOverheadMilliseconds = (warmPress?.key_up_to_final_ms ?? 9999) - MOCK_FINALIZE_DELAY_MS;
  check(
    `warm press key-up → final in ${warmPress?.key_up_to_final_ms} ms locally (mock Sarvam finalize ${MOCK_FINALIZE_DELAY_MS} ms + ${localOverheadMilliseconds} ms app/relay overhead) — under 300 ms`,
    (warmPress?.key_up_to_final_ms ?? 9999) < 300,
  );
  console.log(`      cold press: key-down → first partial ${coldPress?.key_down_to_first_partial_ms} ms, key-up → final ${coldPress?.key_up_to_final_ms} ms`);
  console.log(`      warm press: key-down → first partial ${warmPress?.key_down_to_first_partial_ms} ms, key-up → final ${warmPress?.key_up_to_final_ms} ms`);
} catch (error) {
  failures += 1;
  console.error(error);
} finally {
  wrangler.kill("SIGINT");
  mockSarvam.close();
  fakeSupabase.close();
}

console.log(failures === 0 ? "\nAll listening-path checks passed." : `\n${failures} check(s) failed.`);
process.exit(failures === 0 ? 0 : 1);
