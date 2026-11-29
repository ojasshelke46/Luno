/**
 * POST /gemini/chat — Gemini (Luno's last-resort brain), streamed as SSE.
 *
 * Forwards to Gemini's streamGenerateContent with alt=sse and passes Google's
 * SSE stream through unchanged: each `data:` line is a GenerateContentResponse
 * chunk. The model is fixed by the Worker (GEMINI_MODEL).
 *
 * Body: { contents, systemInstruction?, generationConfig? } in Gemini's
 * own request format.
 */

import type { AuthenticatedUser, Env } from "./env";
import { HttpError, RequestTimer, readJsonBody, requireSecret } from "./http";

interface GeminiChatRequestBody {
  contents?: unknown[];
  systemInstruction?: unknown;
  generationConfig?: Record<string, unknown>;
}

export async function handleGeminiChat(request: Request, env: Env, _user: AuthenticatedUser): Promise<Response> {
  const geminiApiKey = requireSecret(env.GEMINI_API_KEY, "GEMINI_API_KEY");
  const timer = new RequestTimer("gemini_chat");
  const body = await readJsonBody<GeminiChatRequestBody>(request);

  if (!Array.isArray(body.contents) || body.contents.length === 0) {
    throw new HttpError(400, "invalid_request", "contents must be a non-empty array.");
  }

  const upstreamUrl = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(env.GEMINI_MODEL)}:streamGenerateContent?alt=sse`;
  const upstreamResponse = await fetch(upstreamUrl, {
    method: "POST",
    signal: request.signal,
    headers: { "content-type": "application/json", "x-goog-api-key": geminiApiKey },
    body: JSON.stringify({
      contents: body.contents,
      ...(body.systemInstruction ? { systemInstruction: body.systemInstruction } : {}),
      ...(body.generationConfig ? { generationConfig: body.generationConfig } : {}),
    }),
  });
  timer.mark("upstream_headers");

  if (!upstreamResponse.ok || !upstreamResponse.body) {
    const upstreamText = await upstreamResponse.text().catch(() => "");
    timer.log({ upstream_status: upstreamResponse.status });
    throw new HttpError(502, "upstream_error", `Gemini returned HTTP ${upstreamResponse.status}. ${upstreamText.slice(0, 300)}`);
  }

  timer.log({ model: env.GEMINI_MODEL });
  return new Response(upstreamResponse.body, {
    headers: { "content-type": "text/event-stream", "cache-control": "no-cache" },
  });
}
