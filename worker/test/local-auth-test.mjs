// Local end-to-end test of the Worker's auth and routing, with no cloud
// accounts needed. It starts a fake Supabase (JWKS, Auth and REST endpoints)
// that signs real ES256 tokens, runs the Worker under `wrangler dev` pointed
// at it, and checks every route.
//
// Run: npm run test:local   (from worker/)

import { spawn } from "node:child_process";
import { createServer, request as httpRequest } from "node:http";
import { SignJWT, exportJWK, generateKeyPair } from "jose";

const WORKER_PORT = 8799;
const workerBaseUrl = `http://127.0.0.1:${WORKER_PORT}`;

// --- Fake Supabase -------------------------------------------------------

const { publicKey, privateKey } = await generateKeyPair("ES256");
const publicJwk = { ...(await exportJWK(publicKey)), kid: "local-test-key", alg: "ES256", use: "sig" };
const receivedUsageInserts = [];

const fakeSupabase = createServer(async (request, response) => {
  let requestBody = "";
  for await (const chunk of request) requestBody += chunk;
  const send = (status, body) => {
    response.writeHead(status, { "content-type": "application/json" });
    response.end(JSON.stringify(body));
  };

  if (request.url === "/auth/v1/.well-known/jwks.json") return send(200, { keys: [publicJwk] });
  if (request.url === "/rest/v1/usage_events" && request.method === "POST") {
    receivedUsageInserts.push({ headers: request.headers, rows: JSON.parse(requestBody) });
    response.writeHead(201);
    return response.end();
  }
  if (request.url?.startsWith("/auth/v1/token")) {
    return send(200, { forwarded_query: request.url, forwarded_body: JSON.parse(requestBody), apikey: request.headers.apikey });
  }
  send(404, { error: "fake supabase: unknown path" });
});
await new Promise((resolve) => fakeSupabase.listen(0, "127.0.0.1", resolve));
const fakeSupabaseUrl = `http://127.0.0.1:${fakeSupabase.address().port}`;

async function signToken({ issuer = `${fakeSupabaseUrl}/auth/v1`, expiresIn = "1h", role = "authenticated", key = privateKey } = {}) {
  return new SignJWT({ role, email: "tester@example.com" })
    .setProtectedHeader({ alg: "ES256", kid: "local-test-key" })
    .setSubject("11111111-2222-3333-4444-555555555555")
    .setIssuer(issuer)
    .setAudience("authenticated")
    .setIssuedAt()
    .setExpirationTime(expiresIn)
    .sign(key);
}

// --- Worker under wrangler dev ------------------------------------------

const wrangler = spawn(
  "npx",
  [
    "wrangler", "dev", "--port", String(WORKER_PORT), "--ip", "127.0.0.1",
    "--var", `SUPABASE_URL:${fakeSupabaseUrl}`,
    "--var", "SUPABASE_PUBLISHABLE_KEY:local-test-publishable-key",
  ],
  { env: { ...process.env, WRANGLER_SEND_METRICS: "false" }, stdio: ["ignore", "pipe", "pipe"] },
);
let wranglerOutput = "";
wrangler.stdout.on("data", (chunk) => (wranglerOutput += chunk));
wrangler.stderr.on("data", (chunk) => (wranglerOutput += chunk));

async function waitForWorker() {
  for (let attempt = 0; attempt < 120; attempt += 1) {
    try {
      const response = await fetch(`${workerBaseUrl}/health`);
      if (response.ok) return;
    } catch {}
    await new Promise((resolve) => setTimeout(resolve, 500));
  }
  throw new Error(`wrangler dev did not start:\n${wranglerOutput}`);
}

// --- Checks --------------------------------------------------------------

let failures = 0;
function check(description, condition, detail = "") {
  console.log(`${condition ? "PASS" : "FAIL"}  ${description}${condition ? "" : `  ${detail}`}`);
  if (!condition) failures += 1;
}

async function call(path, { method = "GET", token, ping = false, body, headers = {} } = {}) {
  const response = await fetch(`${workerBaseUrl}${path}`, {
    method,
    redirect: "manual",
    headers: {
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      ...(ping ? { "x-luno-ping": "1" } : {}),
      ...(body ? { "content-type": "application/json" } : {}),
      ...headers,
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await response.text();
  let json = null;
  try { json = JSON.parse(text); } catch {}
  return { status: response.status, json, text, location: response.headers.get("location") };
}

try {
  await waitForWorker();
  const validToken = await signToken();
  const protectedRoutes = ["/stt", "/tts", "/bedrock/chat", "/gemini/chat", "/usage"];

  check("GET /health is public", (await call("/health")).status === 200);

  for (const path of protectedRoutes) {
    const noToken = await call(path, { ping: true });
    check(`${path} rejects a request without a token`, noToken.status === 401 && noToken.json?.error?.code === "missing_token", noToken.text);
  }

  const expired = await call("/stt", { token: await signToken({ expiresIn: "-1m" }), ping: true });
  check("expired token is rejected", expired.status === 401 && expired.json?.error?.code === "token_expired", expired.text);

  const wrongIssuer = await call("/stt", { token: await signToken({ issuer: "https://evil.example/auth/v1" }), ping: true });
  check("token from another issuer is rejected", wrongIssuer.status === 401, wrongIssuer.text);

  const otherKey = (await generateKeyPair("ES256")).privateKey;
  const forged = await call("/stt", { token: await signToken({ key: otherKey }), ping: true });
  check("token signed with an unknown key is rejected", forged.status === 401, forged.text);

  const anonRole = await call("/stt", { token: await signToken({ role: "anon" }), ping: true });
  check("anon-role token is rejected", anonRole.status === 401, anonRole.text);

  for (const path of protectedRoutes) {
    const ping = await call(path, { token: validToken, ping: true });
    check(`${path} authenticated ping works`, ping.status === 200 && ping.json?.ok === true && ping.json?.route === path, ping.text);
  }
  const usagePing = await call("/usage", { token: validToken, ping: true });
  check("/usage ping reports its provider configured", usagePing.json?.provider_configured === true, usagePing.text);
  const sttPing = await call("/stt", { token: validToken, ping: true });
  check("/stt ping reports Sarvam not configured yet", sttPing.json?.provider_configured === false, sttPing.text);

  const bedrockWithoutKey = await call("/bedrock/chat", { method: "POST", token: validToken, body: { messages: [{ role: "user", content: "hi" }] } });
  check("/bedrock/chat without a Bedrock key answers 503 not_configured", bedrockWithoutKey.status === 503 && bedrockWithoutKey.json?.error?.code === "not_configured", bedrockWithoutKey.text);

  const geminiWithoutKey = await call("/gemini/chat", { method: "POST", token: validToken, body: { contents: [{ role: "user", parts: [{ text: "hi" }] }] } });
  check("/gemini/chat without a Gemini key answers 503 not_configured", geminiWithoutKey.status === 503, geminiWithoutKey.text);

  // fetch() refuses Upgrade headers, so send the WebSocket handshake by hand.
  const sttUpgradeStatus = await new Promise((resolve, reject) => {
    const handshake = httpRequest(`${workerBaseUrl}/stt`, {
      headers: {
        authorization: `Bearer ${validToken}`,
        connection: "Upgrade",
        upgrade: "websocket",
        "sec-websocket-version": "13",
        "sec-websocket-key": "dGhlIHNhbXBsZSBub25jZQ==",
      },
    });
    handshake.on("response", (response) => {
      response.resume();
      resolve(response.statusCode);
    });
    handshake.on("upgrade", (response, socket) => {
      socket.destroy();
      resolve(response.statusCode);
    });
    handshake.on("error", reject);
    handshake.end();
  });
  check("/stt WebSocket without a Sarvam key answers 503 not_configured", sttUpgradeStatus === 503, `got ${sttUpgradeStatus}`);

  const sttPlainGet = await call("/stt", { token: validToken });
  check("/stt without a WebSocket upgrade answers 426", sttPlainGet.status === 426, sttPlainGet.text);

  const usage = await call("/usage", {
    method: "POST",
    token: validToken,
    body: { events: [{ kind: "turn", route: "/bedrock/chat", provider: "bedrock", latency_ms: 812, input_tokens: 10, output_tokens: 20 }] },
  });
  check("/usage inserts and answers 201", usage.status === 201, usage.text);
  const insert = receivedUsageInserts.at(-1);
  check("/usage forwards the user's own token to Supabase (RLS applies)", insert?.headers.authorization === `Bearer ${validToken}`);
  check("/usage writes the verified user id, not one from the body", insert?.rows?.[0]?.user_id === "11111111-2222-3333-4444-555555555555");

  const badKind = await call("/usage", { method: "POST", token: validToken, body: { events: [{ kind: "rm -rf" }] } });
  check("/usage rejects unknown event kinds", badKind.status === 400, badKind.text);

  const authorize = await call(`/auth/authorize?provider=google&code_challenge=${"a".repeat(43)}`);
  const redirect = authorize.location ? new URL(authorize.location) : null;
  check(
    "/auth/authorize redirects to Supabase with luno://auth/callback and the PKCE challenge",
    authorize.status === 302 &&
      redirect?.origin === fakeSupabaseUrl &&
      redirect.searchParams.get("redirect_to") === "luno://auth/callback" &&
      redirect.searchParams.get("code_challenge_method") === "s256",
    authorize.location ?? authorize.text,
  );
  const badChallenge = await call("/auth/authorize?provider=google&code_challenge=short");
  check("/auth/authorize rejects a malformed code challenge", badChallenge.status === 400, badChallenge.text);

  const tokenExchange = await call("/auth/token", { method: "POST", body: { auth_code: "code-123", code_verifier: "v".repeat(43) } });
  check(
    "/auth/token forwards a PKCE exchange to Supabase with the publishable key",
    tokenExchange.json?.forwarded_query === "/auth/v1/token?grant_type=pkce" && tokenExchange.json?.apikey === "local-test-publishable-key",
    tokenExchange.text,
  );

  check("unknown route answers 404", (await call("/nope")).status === 404);
} catch (error) {
  failures += 1;
  console.error(error);
} finally {
  wrangler.kill("SIGINT");
  fakeSupabase.close();
}

console.log(failures === 0 ? "\nAll local Worker checks passed." : `\n${failures} check(s) failed.`);
process.exit(failures === 0 ? 0 : 1);
