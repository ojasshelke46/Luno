/**
 * Luno Worker
 *
 * Luno's only backend entry point. Every provider key (Sarvam, AWS Bedrock,
 * Gemini, Supabase service role) lives here as a Cloudflare secret. The app
 * never ships a key.
 *
 * Routes (all stubs for now, they answer 501 until built):
 *   GET  /health          → liveness check, also used to keep the connection warm
 *   POST /stt/session     → short-lived Sarvam realtime STT session (saaras:v3-realtime, codemix)
 *   GET  /tts/stream      → WebSocket relay to Sarvam Bulbul TTS
 *   POST /brain/bedrock   → Claude on AWS Bedrock (backup brain), streamed
 *   POST /brain/gemini    → Gemini free tier (last-resort brain), streamed
 *
 * TODO before any public build: authenticate every route except /health
 * (Supabase JWT), and rate-limit per user, so the URL alone can't spend our keys.
 */

export interface Env {
  // Secrets are added with `npx wrangler secret put <NAME>` once accounts exist.
}

const plannedRoutes: Record<string, string> = {
  "POST /stt/session": "Sarvam realtime speech-to-text session",
  "GET /tts/stream": "Sarvam Bulbul text-to-speech relay",
  "POST /brain/bedrock": "Claude on AWS Bedrock",
  "POST /brain/gemini": "Gemini free tier",
};

export default {
  async fetch(request: Request, _env: Env): Promise<Response> {
    const url = new URL(request.url);
    const routeKey = `${request.method} ${url.pathname}`;

    if (routeKey === "GET /health") {
      return jsonResponse({ ok: true, service: "luno-worker" }, 200);
    }

    const plannedRouteDescription = plannedRoutes[routeKey];
    if (plannedRouteDescription) {
      return jsonResponse({ error: `${plannedRouteDescription} is not built yet.` }, 501);
    }

    return jsonResponse({ error: "Not found" }, 404);
  },
};

function jsonResponse(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}
