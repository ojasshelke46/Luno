/**
 * POST /bedrock/chat — Claude on Amazon Bedrock (Luno's backup brain),
 * streamed to the app as Server-Sent Events.
 *
 * Uses the Anthropic TypeScript SDK pointed at Bedrock's Messages endpoint
 * (Runtime for voice, Mantle for the existing default) with a Bedrock API key, which works in
 * the Workers runtime without AWS request signing. Each SSE event is one raw
 * Messages API stream event: `event: <type>` / `data: <json>`.
 *
 * Refusals: if the model's safety classifier declines, the SDK's refusal
 * fallback middleware re-runs the request on BEDROCK_FALLBACK_MODEL and
 * splices its events onto the same stream. The app sees a `fallback` content
 * block at the switch point.
 *
 * Body: { system?, messages, max_tokens?, effort? }. The model is fixed by
 * the Worker (BEDROCK_VOICE_MODEL or BEDROCK_MODEL).
 */

import Anthropic, { BetaFallbackState, betaRefusalFallbackMiddleware } from "@anthropic-ai/sdk";
import type { AuthenticatedUser, Env } from "./env";
import { HttpError, RequestTimer, readJsonBody, requireSecret } from "./http";

const DEFAULT_MAX_TOKENS = 1024;
const MAXIMUM_MAX_TOKENS = 8192;
const ALLOWED_EFFORT_LEVELS = new Set(["low", "medium", "high"]);

interface BedrockChatRequestBody {
  lane?: "voice";
  system?: string;
  messages?: Anthropic.Beta.BetaMessageParam[];
  max_tokens?: number;
  effort?: "low" | "medium" | "high";
}

// Keep one connection pool per endpoint. The Mumbai Runtime endpoint can
// serve Haiku through its India inference profile using the same Bedrock key.
const clients = new Map<string, { cacheKey: string; client: Anthropic }>();

function bedrockClient(env: Env, voice: boolean): Anthropic {
  const apiKey = requireSecret(env.BEDROCK_API_KEY, "BEDROCK_API_KEY");
  const endpoint = voice ? "runtime" : "mantle";
  const cacheKey = `${env.BEDROCK_REGION}|${env.BEDROCK_FALLBACK_MODEL}|${apiKey}`;
  const existing = clients.get(endpoint);
  if (existing?.cacheKey === cacheKey) return existing.client;
  const client = new Anthropic({
    apiKey,
    ...(voice ? { maxRetries: 0 } : {}),
    baseURL: voice
      ? `https://bedrock-runtime.${env.BEDROCK_REGION}.amazonaws.com/anthropic`
      : `https://bedrock-mantle.${env.BEDROCK_REGION}.api.aws/anthropic`,
    ...(voice ? {} : { middleware: [betaRefusalFallbackMiddleware([{ model: env.BEDROCK_FALLBACK_MODEL }])] }),
  });
  clients.set(endpoint, { cacheKey, client });
  return client;
}

function serverSentEvent(eventName: string, data: unknown): Uint8Array {
  return new TextEncoder().encode(`event: ${eventName}\ndata: ${JSON.stringify(data)}\n\n`);
}

export async function handleBedrockChat(request: Request, env: Env, user: AuthenticatedUser): Promise<Response> {
  const timer = new RequestTimer("bedrock_chat");
  const body = await readJsonBody<BedrockChatRequestBody>(request);

  if (!Array.isArray(body.messages) || body.messages.length === 0) {
    throw new HttpError(400, "invalid_request", "messages must be a non-empty array.");
  }
  const maxTokens = Math.min(Math.max(1, Math.floor(body.max_tokens ?? DEFAULT_MAX_TOKENS)), MAXIMUM_MAX_TOKENS);
  // Voice replies should start fast, so the default effort is low.
  const effort = body.effort && ALLOWED_EFFORT_LEVELS.has(body.effort) ? body.effort : "low";

  const voice = body.lane === "voice";
  const client = bedrockClient(env, voice);
  const { readable, writable } = new TransformStream<Uint8Array, Uint8Array>();
  const writer = writable.getWriter();

  // Stream in the background; the Response below starts flowing immediately.
  const pump = async () => {
    let firstEventSeen = false;
    try {
      const params = {
        model: voice ? env.BEDROCK_VOICE_MODEL : env.BEDROCK_MODEL,
        max_tokens: maxTokens,
        ...(body.system ? { system: body.system } : {}),
        messages: body.messages!,
        metadata: { user_id: user.userId },
      };
      // Haiku 4.5 serves the fast lane with extended thinking disabled.
      const stream = voice
        ? client.messages.stream({ ...params, messages: body.messages as Anthropic.MessageParam[], thinking: { type: "disabled" } }, { signal: request.signal })
        : client.beta.messages.stream({ ...params, output_config: { effort } }, { fallbackState: new BetaFallbackState(), signal: request.signal });
      for await (const event of stream) {
        if (!firstEventSeen) {
          firstEventSeen = true;
          timer.mark("first_event");
        }
        await writer.write(serverSentEvent(event.type, event));
      }
      const finalMessage = await stream.finalMessage();
      timer.mark("complete");
      timer.log({
        served_by: finalMessage.model,
        stop_reason: finalMessage.stop_reason,
        input_tokens: finalMessage.usage.input_tokens,
        output_tokens: finalMessage.usage.output_tokens,
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      timer.log({ error: message });
      await writer.write(serverSentEvent("error", { type: "error", error: { message } })).catch(() => {});
    } finally {
      await writer.close().catch(() => {});
    }
  };
  pump();

  return new Response(readable, {
    headers: { "content-type": "text/event-stream", "cache-control": "no-cache" },
  });
}
