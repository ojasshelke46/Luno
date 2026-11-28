/**
 * Sign-in routes. These are the only routes besides /health that don't need
 * a JWT, because they are how the app gets one.
 *
 * They exist so the app never holds the Supabase URL or key: the Worker adds
 * the publishable key here and forwards to Supabase Auth.
 *
 *   GET  /auth/authorize?provider=google&code_challenge=…  → 302 to Supabase
 *   POST /auth/token    { auth_code, code_verifier }        → session (PKCE)
 *   POST /auth/refresh  { refresh_token }                   → session
 *   POST /auth/logout   (Bearer token)                      → 204
 */

import type { Env } from "./env";
import { HttpError, jsonResponse, readJsonBody, requireSecret } from "./http";

/** The only place Supabase may send the user back to after Google sign-in. */
const APP_CALLBACK_URL = "luno://auth/callback";
const SUPPORTED_PROVIDERS = new Set(["google"]);

function supabaseAuthBase(env: Env): { authUrl: string; publishableKey: string } {
  const supabaseUrl = requireSecret(env.SUPABASE_URL, "SUPABASE_URL").replace(/\/+$/, "");
  const publishableKey = requireSecret(env.SUPABASE_PUBLISHABLE_KEY, "SUPABASE_PUBLISHABLE_KEY");
  return { authUrl: `${supabaseUrl}/auth/v1`, publishableKey };
}

export function handleAuthorize(request: Request, env: Env): Response {
  const { authUrl } = supabaseAuthBase(env);
  const requestUrl = new URL(request.url);
  const provider = requestUrl.searchParams.get("provider") ?? "google";
  const codeChallenge = requestUrl.searchParams.get("code_challenge");

  if (!SUPPORTED_PROVIDERS.has(provider)) {
    throw new HttpError(400, "unsupported_provider", `Sign-in provider "${provider}" is not enabled.`);
  }
  // PKCE challenges are 43-128 base64url characters.
  if (!codeChallenge || !/^[A-Za-z0-9_-]{43,128}$/.test(codeChallenge)) {
    throw new HttpError(400, "invalid_code_challenge", "A base64url S256 code_challenge is required.");
  }

  const supabaseAuthorizeUrl = new URL(`${authUrl}/authorize`);
  supabaseAuthorizeUrl.searchParams.set("provider", provider);
  supabaseAuthorizeUrl.searchParams.set("redirect_to", APP_CALLBACK_URL);
  supabaseAuthorizeUrl.searchParams.set("code_challenge", codeChallenge);
  supabaseAuthorizeUrl.searchParams.set("code_challenge_method", "s256");
  return Response.redirect(supabaseAuthorizeUrl.toString(), 302);
}

async function forwardToSupabaseAuth(
  env: Env,
  path: string,
  body: unknown,
  accessToken?: string,
): Promise<Response> {
  const { authUrl, publishableKey } = supabaseAuthBase(env);
  const headers: Record<string, string> = {
    apikey: publishableKey,
    "content-type": "application/json",
  };
  if (accessToken) headers.authorization = `Bearer ${accessToken}`;

  const upstream = await fetch(`${authUrl}${path}`, {
    method: "POST",
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
  });

  // Pass Supabase's status and JSON through unchanged so the app sees real
  // errors (e.g. an expired refresh token) instead of a generic failure.
  return new Response(upstream.body, {
    status: upstream.status,
    headers: { "content-type": upstream.headers.get("content-type") ?? "application/json" },
  });
}

export async function handleTokenExchange(request: Request, env: Env): Promise<Response> {
  const body = await readJsonBody<{ auth_code?: string; code_verifier?: string }>(request);
  if (!body.auth_code || !body.code_verifier) {
    throw new HttpError(400, "invalid_request", "auth_code and code_verifier are required.");
  }
  return forwardToSupabaseAuth(env, "/token?grant_type=pkce", {
    auth_code: body.auth_code,
    code_verifier: body.code_verifier,
  });
}

export async function handleRefresh(request: Request, env: Env): Promise<Response> {
  const body = await readJsonBody<{ refresh_token?: string }>(request);
  if (!body.refresh_token) {
    throw new HttpError(400, "invalid_request", "refresh_token is required.");
  }
  return forwardToSupabaseAuth(env, "/token?grant_type=refresh_token", {
    refresh_token: body.refresh_token,
  });
}

export async function handleLogout(request: Request, env: Env): Promise<Response> {
  const authorizationHeader = request.headers.get("authorization") ?? "";
  const accessToken = authorizationHeader.replace(/^Bearer\s+/i, "").trim();
  if (!accessToken) {
    return jsonResponse({ ok: true }, 200);
  }
  return forwardToSupabaseAuth(env, "/logout?scope=local", undefined, accessToken);
}
