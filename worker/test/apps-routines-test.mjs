// Local test for /routines, /connections and /mcp: a fake Supabase (JWKS +
// an in-memory routines table that filters by the caller's token, like RLS)
// and a fake Composio, with the Worker under `wrangler dev`.
// Run: npm run test:apps
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { SignJWT, exportJWK, generateKeyPair } from "jose";

const WORKER_PORT = 8797;
const COMPOSIO_KEY = "local-test-composio-key"; // check-secrets: allow
const USER_A = "11111111-2222-3333-4444-555555555555";
const USER_B = "99999999-8888-7777-6666-555555555555";

const { publicKey, privateKey } = await generateKeyPair("ES256");
const publicJwk = { ...(await exportJWK(publicKey)), kid: "apps-key", alg: "ES256", use: "sig" };

function readBody(request) {
  return new Promise((resolve) => {
    let body = "";
    request.on("data", (chunk) => (body += chunk));
    request.on("end", () => resolve(body));
  });
}

function subjectOf(authorization) {
  const token = (authorization ?? "").replace(/^Bearer /, "");
  try { return JSON.parse(Buffer.from(token.split(".")[1], "base64url").toString()).sub; } catch { return null; }
}

// --- Fake Supabase: JWKS and /rest/v1/routines with per-user rows ---------
const routines = [];
const supabaseCalls = [];
const fakeSupabase = createServer(async (request, response) => {
  const url = new URL(request.url, "http://localhost");
  if (url.pathname === "/auth/v1/.well-known/jwks.json") {
    response.writeHead(200, { "content-type": "application/json" });
    return response.end(JSON.stringify({ keys: [publicJwk] }));
  }
  if (url.pathname === "/rest/v1/routines") {
    const user = subjectOf(request.headers.authorization);
    supabaseCalls.push({ method: request.method, user, apikey: request.headers.apikey });
    const idFilter = url.searchParams.get("id")?.replace(/^eq\./, "");
    const mine = routines.filter((row) => row.user_id === user && (!idFilter || row.id === idFilter));
    const body = await readBody(request);
    response.writeHead(request.method === "POST" ? 201 : 200, { "content-type": "application/json" });
    if (request.method === "GET") return response.end(JSON.stringify(mine));
    if (request.method === "POST") {
      const row = { id: crypto.randomUUID(), timezone: "Asia/Kolkata", enabled: true, last_run_at: null, next_run_at: null,
                    instructions: "", ...JSON.parse(body), created_at: new Date().toISOString() };
      if (row.user_id !== user) { response.writeHead(403); return response.end("[]"); }
      routines.push(row);
      return response.end(JSON.stringify([row]));
    }
    if (request.method === "PATCH") { mine.forEach((row) => Object.assign(row, JSON.parse(body))); return response.end(JSON.stringify(mine)); }
    if (request.method === "DELETE") {
      for (const row of mine) routines.splice(routines.indexOf(row), 1);
      return response.end(JSON.stringify(mine.map(({ id }) => ({ id }))));
    }
  }
  response.writeHead(404);
  response.end();
});

// --- Fake Composio v3.1 ---------------------------------------------------
const composioCalls = [];
const deletedAccounts = [];
let fakeComposioUrl = "";
const fakeComposio = createServer(async (request, response) => {
  const url = new URL(request.url, "http://localhost");
  const body = await readBody(request);
  composioCalls.push({ method: request.method, path: url.pathname, key: request.headers["x-api-key"], body, session: request.headers["mcp-session-id"] });
  if (request.headers["x-api-key"] !== COMPOSIO_KEY) { response.writeHead(401); return response.end("{}"); }
  const json = (status, value) => { response.writeHead(status, { "content-type": "application/json" }); response.end(JSON.stringify(value)); };
  if (url.pathname === "/tool_router/session" && request.method === "POST") {
    const { user_id: userId } = JSON.parse(body);
    return json(200, { session_id: `trs_${userId.slice(5, 13)}`, mcp: { url: `${fakeComposioUrl}/mcp/trs_${userId.slice(5, 13)}` } });
  }
  if (/^\/tool_router\/session\/trs_\w+\/toolkits$/.test(url.pathname)) {
    return json(200, { items: [
      { slug: "gmail", name: "Gmail", connected_account: { id: "ca_gmail_1", status: "ACTIVE" } },
      { slug: "github", name: "GitHub", connected_account: { id: "ca_github_1", status: "INITIATED" } },
      { slug: "notion", name: "Notion", connected_account: null },
    ] });
  }
  if (/^\/tool_router\/session\/trs_\w+\/link$/.test(url.pathname)) {
    return json(200, { redirect_url: "https://connect.composio.dev/link/ln_fixture", connected_account_id: "ca_new" });
  }
  if (url.pathname.startsWith("/connected_accounts/") && request.method === "DELETE") {
    deletedAccounts.push(url.pathname.split("/").pop());
    return json(200, { success: true });
  }
  if (url.pathname.startsWith("/mcp/")) {
    const message = JSON.parse(body || "{}");
    response.writeHead(200, { "content-type": "text/event-stream", "mcp-session-id": "mcp-session-1" });
    response.write(`event: message\ndata: ${JSON.stringify({ jsonrpc: "2.0", id: message.id, result: { tools: [{ name: "GMAIL_FETCH_EMAILS" }] } })}\n\n`);
    return response.end();
  }
  json(404, {});
});

await new Promise((resolve) => fakeSupabase.listen(0, "127.0.0.1", resolve));
await new Promise((resolve) => fakeComposio.listen(0, "127.0.0.1", resolve));
const fakeSupabaseUrl = `http://127.0.0.1:${fakeSupabase.address().port}`;
fakeComposioUrl = `http://127.0.0.1:${fakeComposio.address().port}`;

const sign = (subject) => new SignJWT({ role: "authenticated", email: `${subject.slice(0, 4)}@example.com` })
  .setProtectedHeader({ alg: "ES256", kid: "apps-key" }).setSubject(subject)
  .setIssuer(`${fakeSupabaseUrl}/auth/v1`).setAudience("authenticated").setIssuedAt().setExpirationTime("1h").sign(privateKey);
const tokenA = await sign(USER_A);
const tokenB = await sign(USER_B);

const wrangler = spawn(process.execPath, [
  "node_modules/wrangler/bin/wrangler.js", "dev", "--port", String(WORKER_PORT), "--ip", "127.0.0.1",
  "--var", `SUPABASE_URL:${fakeSupabaseUrl}`, "--var", "SUPABASE_PUBLISHABLE_KEY:local-test-publishable-key",
  "--var", `COMPOSIO_API_KEY:${COMPOSIO_KEY}`, "--var", `COMPOSIO_BASE_URL:${fakeComposioUrl}`,
], { env: { ...process.env, WRANGLER_SEND_METRICS: "false" }, stdio: ["ignore", "pipe", "pipe"] });
let wranglerOutput = "";
wrangler.stdout.on("data", (chunk) => (wranglerOutput += chunk));
wrangler.stderr.on("data", (chunk) => (wranglerOutput += chunk));

let passed = 0;
let failed = 0;
function check(description, condition, detail = "") {
  if (condition) { passed += 1; console.log(`PASS  ${description}`); }
  else { failed += 1; console.log(`FAIL  ${description} ${detail}`); }
}
const base = `http://127.0.0.1:${WORKER_PORT}`;
async function call(path, { method = "GET", token, body, headers = {} } = {}) {
  const response = await fetch(base + path, {
    method,
    headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...(body ? { "content-type": "application/json" } : {}), ...headers },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await response.text();
  let json = null;
  try { json = JSON.parse(text); } catch {}
  return { status: response.status, json, text, headers: response.headers };
}

try {
  let ready = false;
  for (let attempt = 0; attempt < 120 && !ready; attempt += 1) {
    try { ready = (await fetch(`${base}/health`)).ok; } catch {}
    if (!ready) await new Promise((resolve) => setTimeout(resolve, 500));
  }
  if (!ready) throw new Error(`wrangler dev did not start:\n${wranglerOutput}`);

  for (const [method, path] of [["GET", "/routines"], ["POST", "/routines"], ["PATCH", `/routines/${USER_A}`], ["GET", "/connections"],
                                ["POST", "/connections/gmail/connect"], ["DELETE", "/connections/gmail"], ["POST", "/mcp"]]) {
    check(`${method} ${path} without a token → 401`, (await call(path, { method })).status === 401);
  }
  const ping = await call("/connections", { token: tokenA, headers: { "x-luno-ping": "1" } });
  check("ping /connections reports Composio configured", ping.status === 200 && ping.json?.provider_configured === true);

  // Routines
  check("invalid cron is refused", (await call("/routines", { method: "POST", token: tokenA, body: { title: "x", schedule_cron: "every day" } })).status === 400);
  const created = await call("/routines", { method: "POST", token: tokenA,
    body: { title: "Morning Gmail", instructions: "Summarise my unread Gmail", schedule_cron: "0 9 * * *", timezone: "Asia/Kolkata", user_id: USER_B } });
  const routine = created.json?.routine;
  check("create routine → 201 owned by the token's user, not the body's", created.status === 201 && routine?.user_id === USER_A && routine?.schedule_cron === "0 9 * * *");
  check("Supabase saw the user's own token and the publishable key", supabaseCalls.every((entry) => entry.user && entry.apikey === "local-test-publishable-key"));
  const listA = await call("/routines", { token: tokenA });
  const listB = await call("/routines", { token: tokenB });
  check("user A lists their routine", listA.json?.routines?.length === 1);
  check("user B can't see A's routine", listB.json?.routines?.length === 0);
  const paused = await call(`/routines/${routine.id}`, { method: "PATCH", token: tokenA, body: { enabled: false, last_run_at: "2026-11-29T03:30:00Z", owner: "x" } });
  check("pause + last run update", paused.json?.routine?.enabled === false && paused.json?.routine?.last_run_at === "2026-11-29T03:30:00Z" && !("owner" in (paused.json?.routine ?? {})));
  check("B can't update A's routine", (await call(`/routines/${routine.id}`, { method: "PATCH", token: tokenB, body: { enabled: true } })).status === 404);
  check("bad routine id → 404", (await call("/routines/not-a-uuid", { method: "DELETE", token: tokenA })).status === 404);

  // Connections
  const connections = await call("/connections", { token: tokenA });
  const byApp = Object.fromEntries((connections.json?.apps ?? []).map((app) => [app.app, app]));
  check("lists all five apps", Object.keys(byApp).sort().join() === "github,gmail,googlecalendar,linear,notion", JSON.stringify(connections.json));
  check("Gmail connected, GitHub pending, Notion not", byApp.gmail?.connected === true && byApp.github?.connected === false && byApp.github?.status === "INITIATED" && byApp.notion?.connected === false);
  const sessionCall = composioCalls.find((entry) => entry.path === "/tool_router/session");
  const sessionBody = JSON.parse(sessionCall?.body ?? "{}");
  check("Composio session uses luno:<user id>, the API key, and no in-chat connection prompts",
    sessionBody.user_id === `luno:${USER_A}` && sessionCall.key === COMPOSIO_KEY && sessionBody.manage_connections?.enable === false);
  const connect = await call("/connections/gmail/connect", { method: "POST", token: tokenA });
  const linkBody = JSON.parse(composioCalls.find((entry) => entry.path.endsWith("/link"))?.body ?? "{}");
  check("connect returns the Connect Link", connect.json?.redirect_url === "https://connect.composio.dev/link/ln_fixture");
  check("callback comes back to the Worker's callback page", linkBody.toolkit === "gmail" && linkBody.callback_url?.includes("/connections/callback?app=gmail"));
  check("unknown apps are refused", (await call("/connections/slack/connect", { method: "POST", token: tokenA })).status === 404);
  const disconnect = await call("/connections/gmail", { method: "DELETE", token: tokenA });
  check("disconnect deletes this user's Gmail account", disconnect.json?.disconnected === true && deletedAccounts.join() === "ca_gmail_1");
  const callback = await call("/connections/callback?app=gmail&status=success");
  check("callback page is public and hands back to luno://", callback.status === 200 && callback.text.includes("luno://connections/callback") && callback.text.includes("Gmail is connected"));

  // MCP relay
  const mcp = await call("/mcp", { method: "POST", token: tokenA, headers: { accept: "application/json, text/event-stream", "mcp-session-id": "mcp-session-1" },
    body: { jsonrpc: "2.0", id: 7, method: "tools/list" } });
  const relayed = composioCalls.filter((entry) => entry.path.startsWith("/mcp/")).at(-1);
  check("MCP relay adds the API key and forwards the session header", relayed?.key === COMPOSIO_KEY && relayed?.session === "mcp-session-1");
  check("MCP event stream comes back intact", mcp.headers.get("content-type")?.startsWith("text/event-stream") && mcp.headers.get("mcp-session-id") === "mcp-session-1"
    && mcp.text.includes('"id":7') && mcp.text.includes("GMAIL_FETCH_EMAILS"));
  check("the app never sees the Composio key", !JSON.stringify([connections.json, connect.json, mcp.text]).includes(COMPOSIO_KEY));
} catch (error) {
  failed += 1;
  console.log(`FAIL  ${error.message}`);
} finally {
  wrangler.kill("SIGINT");
  fakeSupabase.close();
  fakeComposio.close();
}
console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
