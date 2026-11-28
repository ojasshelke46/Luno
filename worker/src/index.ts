/**
 * Luno Worker — the only backend entry point. Every provider key lives here
 * as a Cloudflare secret; the app holds none.
 *
 * Public (no token):
 *   GET  /health
 *   GET  /auth/authorize   POST /auth/token   POST /auth/refresh   POST /auth/logout
 *
 * Signed-in only (Supabase JWT in `Authorization: Bearer …`):
 *   WS   /stt            → Sarvam realtime speech-to-text
 *   WS   /tts            → Sarvam Bulbul streaming text-to-speech
 *   POST /bedrock/chat   → Claude on Amazon Bedrock (SSE)
 *   POST /gemini/chat    → Gemini (SSE)
 *   POST /usage          → usage_events in Supabase
 *
 * Ping: any signed-in route answers a request carrying `X-Luno-Ping: 1`
 * right after verifying the token, without calling the provider. That lets
 * the app (and scripts/smoke-test-backend.sh) prove auth works on every
 * route and see which providers are configured, at no provider cost.
 *
 * Still to do before a public build: per-user rate limiting.
 */

import { authenticate } from "./auth";
import { handleBedrockChat } from "./bedrock";
import type { AuthenticatedUser, Env } from "./env";
import { handleGeminiChat } from "./gemini";
import { HttpError, RequestTimer, errorResponse, jsonResponse } from "./http";
import { relayWebSocket, speechToTextTarget, textToSpeechTarget } from "./sarvamRelay";
import { handleAuthorize, handleLogout, handleRefresh, handleTokenExchange } from "./supabaseAuthProxy";
import { handleUsage } from "./usage";

interface ProtectedRoute {
  method: "GET" | "POST";
  /** The secret this route can't work without; reported by pings. */
  providerSecret: keyof Env;
  handle: (request: Request, env: Env, user: AuthenticatedUser) => Promise<Response>;
}

const protectedRoutes: Record<string, ProtectedRoute> = {
  "/stt": {
    method: "GET",
    providerSecret: "SARVAM_API_KEY",
    handle: (request, env) => relayWebSocket(request, env, speechToTextTarget(env), "stt"),
  },
  "/tts": {
    method: "GET",
    providerSecret: "SARVAM_API_KEY",
    handle: (request, env) => relayWebSocket(request, env, textToSpeechTarget(env), "tts"),
  },
  "/bedrock/chat": { method: "POST", providerSecret: "BEDROCK_API_KEY", handle: handleBedrockChat },
  "/gemini/chat": { method: "POST", providerSecret: "GEMINI_API_KEY", handle: handleGeminiChat },
  "/usage": { method: "POST", providerSecret: "SUPABASE_PUBLISHABLE_KEY", handle: handleUsage },
};

async function route(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, "") || "/";

  if (path === "/health" && request.method === "GET") {
    return jsonResponse({ ok: true, service: "luno-worker" });
  }

  if (path === "/auth/authorize" && request.method === "GET") return handleAuthorize(request, env);
  if (path === "/auth/token" && request.method === "POST") return handleTokenExchange(request, env);
  if (path === "/auth/refresh" && request.method === "POST") return handleRefresh(request, env);
  if (path === "/auth/logout" && request.method === "POST") return handleLogout(request, env);

  const protectedRoute = protectedRoutes[path];
  if (!protectedRoute) {
    throw new HttpError(404, "not_found", "No such route.");
  }

  const isPing = request.headers.get("x-luno-ping") === "1";
  if (!isPing && request.method !== protectedRoute.method) {
    throw new HttpError(405, "method_not_allowed", `Use ${protectedRoute.method} for ${path}.`);
  }

  // Every protected route verifies the token before doing anything else.
  const timer = new RequestTimer(path);
  const user = await authenticate(request, env);
  timer.mark("authenticated");

  if (isPing) {
    timer.log({ ping: true });
    return jsonResponse({
      ok: true,
      route: path,
      user_id: user.userId,
      provider_configured: Boolean(env[protectedRoute.providerSecret]),
    });
  }

  return protectedRoute.handle(request, env, user);
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    try {
      return await route(request, env);
    } catch (error) {
      if (error instanceof HttpError) return errorResponse(error);
      console.error(JSON.stringify({ kind: "unhandled_error", message: String(error) }));
      return errorResponse(new HttpError(500, "internal_error", "Something went wrong in the Worker."));
    }
  },
} satisfies ExportedHandler<Env>;
