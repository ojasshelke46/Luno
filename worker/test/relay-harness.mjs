// Local authenticated Worker and fake Supabase JWKS shared by the voice harnesses.
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { SignJWT, exportJWK, generateKeyPair } from "jose";

export const TEST_SARVAM_KEY = "local-test-sarvam-key"; // check-secrets: allow

export async function runRelayHarness({ port, harnessPath, mockSarvamUrl, upstreamVariable }) {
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

  const wrangler = spawn(
    process.execPath,
    [
      "node_modules/wrangler/bin/wrangler.js", "dev", "--port", String(port), "--ip", "127.0.0.1",
      "--var", `SUPABASE_URL:${fakeSupabaseUrl}`,
      "--var", "SUPABASE_PUBLISHABLE_KEY:local-test-publishable-key",
      "--var", `SARVAM_API_KEY:${TEST_SARVAM_KEY}`,
      "--var", `${upstreamVariable}:${mockSarvamUrl}`,
    ],
    { env: { ...process.env, WRANGLER_SEND_METRICS: "false" }, stdio: ["ignore", "pipe", "pipe"] },
  );
  let wranglerOutput = "";
  wrangler.stdout.on("data", (chunk) => (wranglerOutput += chunk));
  wrangler.stderr.on("data", (chunk) => (wranglerOutput += chunk));

  try {
    let workerReady = false;
    for (let attempt = 0; attempt < 120 && !workerReady; attempt += 1) {
      try { workerReady = (await fetch(`http://127.0.0.1:${port}/health`)).ok; } catch {}
      if (!workerReady) await new Promise((resolve) => setTimeout(resolve, 500));
    }
    if (!workerReady) throw new Error(`wrangler dev did not start:\n${wranglerOutput}`);

    // --- Run the Swift harness ---
    return await new Promise((resolve, reject) => {
      const harness = spawn(harnessPath, [], {
        env: { ...process.env, LUNO_E2E_BASE_URL: `http://127.0.0.1:${port}`, LUNO_E2E_ACCESS_TOKEN: accessToken },
      });
      let output = "";
      harness.stdout.on("data", (chunk) => (output += chunk));
      harness.stderr.on("data", (chunk) => (output += chunk));
      harness.on("close", (code) => {
        clearTimeout(timeout);
        if (code === 0) resolve(output);
        else reject(new Error(`harness exited ${code}:\n${output}`));
      });
      harness.on("error", reject);
      const timeout = setTimeout(() => { harness.kill(); reject(new Error(`harness timed out:\n${output}`)); }, 30_000);
    });
  } finally {
    wrangler.kill("SIGINT");
    fakeSupabase.close();
  }
}
