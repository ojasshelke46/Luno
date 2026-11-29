// "Every morning at 9 summarise my unread Gmail", end to end on this Mac:
// fake Supabase (JWKS + routines table) and fake Composio (session, Gmail
// connected, an MCP Gmail tool with three unread emails), the real Worker
// under wrangler dev, then the Swift RoutineHarness (real CompanionManager,
// RoutineStore, RoutineScheduler, AgentCenter, scripted Codex agent).
// Run through scripts/test-routines.sh.
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { SignJWT, exportJWK, generateKeyPair } from "jose";

const [harnessPath, mockCodexPath] = process.argv.slice(2);
const PORT = 8798;
const COMPOSIO_KEY = "local-test-composio-key"; // check-secrets: allow
const USER = "11111111-2222-3333-4444-555555555555";
const { publicKey, privateKey } = await generateKeyPair("ES256");
const jwk = { ...(await exportJWK(publicKey)), kid: "routine-key", alg: "ES256", use: "sig" };
const body = (request) => new Promise((resolve) => { let text = ""; request.on("data", (chunk) => (text += chunk)); request.on("end", () => resolve(text)); });

const routines = [];
const routineCalls = [];
const supabase = createServer(async (request, response) => {
  const url = new URL(request.url, "http://x");
  if (url.pathname === "/auth/v1/.well-known/jwks.json") { response.writeHead(200); return response.end(JSON.stringify({ keys: [jwk] })); }
  const text = await body(request);
  routineCalls.push({ method: request.method, body: text });
  const id = url.searchParams.get("id")?.slice(3);
  const rows = routines.filter((row) => !id || row.id === id);
  response.writeHead(request.method === "POST" ? 201 : 200, { "content-type": "application/json" });
  if (request.method === "POST") {
    const row = { id: crypto.randomUUID(), last_run_at: null, next_run_at: null, created_at: new Date().toISOString(), ...JSON.parse(text) };
    routines.push(row);
    return response.end(JSON.stringify([row]));
  }
  if (request.method === "PATCH") rows.forEach((row) => Object.assign(row, JSON.parse(text)));
  response.end(JSON.stringify(rows));
});

const mcpCalls = [];
const composio = createServer(async (request, response) => {
  const url = new URL(request.url, "http://x");
  const text = await body(request);
  if (request.headers["x-api-key"] !== COMPOSIO_KEY) { response.writeHead(401); return response.end("{}"); }
  const json = (value) => { response.writeHead(200, { "content-type": "application/json" }); response.end(JSON.stringify(value)); };
  if (url.pathname === "/tool_router/session") return json({ session_id: "trs_e2e", mcp: { url: `http://127.0.0.1:${composio.address().port}/mcp/trs_e2e` } });
  if (url.pathname.endsWith("/toolkits")) return json({ items: [{ slug: "gmail", name: "Gmail", connected_account: { id: "ca_gmail", status: "ACTIVE" } }] });
  if (url.pathname === "/mcp/trs_e2e") {
    const call = JSON.parse(text);
    mcpCalls.push(call);
    const emails = [{ from: "Acme Billing", subject: "Invoice #4821 is due Friday" }, { from: "Priya (team)", subject: "Standup moved to 10:30" },
                    { from: "GitHub", subject: "Your PR was approved" }];
    response.writeHead(200, { "content-type": "text/event-stream" });
    return response.end(`event: message\ndata: ${JSON.stringify({ jsonrpc: "2.0", id: call.id, result: { content: [{ type: "text", text: JSON.stringify({ emails }) }] } })}\n\n`);
  }
  json({});
});
await new Promise((resolve) => supabase.listen(0, "127.0.0.1", resolve));
await new Promise((resolve) => composio.listen(0, "127.0.0.1", resolve));
const supabaseUrl = `http://127.0.0.1:${supabase.address().port}`;
const token = await new SignJWT({ role: "authenticated", email: "e2e@example.com" }).setProtectedHeader({ alg: "ES256", kid: "routine-key" })
  .setSubject(USER).setIssuer(`${supabaseUrl}/auth/v1`).setAudience("authenticated").setIssuedAt().setExpirationTime("1h").sign(privateKey);

const wrangler = spawn(process.execPath, ["node_modules/wrangler/bin/wrangler.js", "dev", "--port", String(PORT), "--ip", "127.0.0.1",
  "--var", `SUPABASE_URL:${supabaseUrl}`, "--var", "SUPABASE_PUBLISHABLE_KEY:local-test-publishable-key",
  "--var", `COMPOSIO_API_KEY:${COMPOSIO_KEY}`, "--var", `COMPOSIO_BASE_URL:http://127.0.0.1:${composio.address().port}`],
  { env: { ...process.env, WRANGLER_SEND_METRICS: "false" }, stdio: ["ignore", "pipe", "pipe"] });
let wranglerLog = "";
wrangler.stdout.on("data", (chunk) => (wranglerLog += chunk));
wrangler.stderr.on("data", (chunk) => (wranglerLog += chunk));

let code = 1;
try {
  let ready = false;
  for (let attempt = 0; attempt < 120 && !ready; attempt += 1) {
    try { ready = (await fetch(`http://127.0.0.1:${PORT}/health`)).ok; } catch {}
    if (!ready) await new Promise((resolve) => setTimeout(resolve, 500));
  }
  if (!ready) throw new Error(`wrangler dev did not start:\n${wranglerLog}`);
  code = await new Promise((resolve) => {
    const harness = spawn(harnessPath, [], { stdio: ["ignore", "inherit", "inherit"], env: { ...process.env,
      LUNO_E2E_BASE_URL: `http://127.0.0.1:${PORT}`, LUNO_E2E_ACCESS_TOKEN: token, LUNO_CODEX_EXECUTABLE: mockCodexPath } });
    harness.on("close", resolve);
  });
  const stored = routines[0];
  const ok = (name, condition) => { console.log(`${condition ? "PASS" : "FAIL"}  ${name}`); if (!condition) code = 1; };
  ok("Supabase holds the routine (0 9 * * *, summarise my unread Gmail)", stored?.schedule_cron === "0 9 * * *" && /unread gmail/i.test(stored?.instructions ?? ""));
  ok("the run's time was saved back to Supabase", Boolean(stored?.last_run_at) && routineCalls.some((call) => call.method === "PATCH"));
  ok("the agent's Gmail call went through the Worker's MCP relay to Composio with the key", mcpCalls.length === 1 && mcpCalls[0].params?.name === "GMAIL_FETCH_EMAILS");
} catch (error) {
  console.log(`FAIL  ${error.message}`);
  code = 1;
} finally {
  wrangler.kill("SIGINT");
  supabase.close();
  composio.close();
}
process.exit(code);
