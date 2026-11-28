/**
 * POST /bedrock/chat — Claude on Amazon Bedrock (Luno's backup brain),
 * streamed to the app as Server-Sent Events.
 *
 * Uses the Anthropic TypeScript SDK pointed at Bedrock's Messages endpoint
 * (bedrock-mantle) with a Bedrock API key as the bearer token, which works in
 * the Workers runtime without AWS request signing. Each SSE event is one raw
 * Messages API stream event: `event: <type>` / `data: <json>`.
 *
 * Refusals: if the model's safety classifier declines, the SDK's refusal
 * fallback middleware re-runs the request on BEDROCK_FALLBACK_MODEL and
 * splices its events onto the same stream. The app sees a `fallback` content
 * block at the switch point.
 *
 * Body: { system?, messages, max_tokens?, effort? }. The model is fixed by
 * the Worker (BEDROCK_MODEL), never chosen by the app.
 */

import Anthropic, { BetaFallbackState, betaRefusalFallbackMiddleware } from "@anthropic-ai/sdk";
import type { AuthenticatedUser, Env } from "./env";
import { HttpError, RequestTimer, readJsonBody, requireSecret } from "./http";

const DEFAULT_MAX_TOKENS = 1024;
const MAXIMUM_MAX_TOKENS = 8192;
const ALLOWED_EFFORT_LEVELS = new Set(["low", "medium", "high"]);

interface BedrockChatRequestBody {
  system?: string;
  messages?: Anthropic.Beta.BetaMessageParam[];
  max_tokens?: number;
  effort?: "low" | "medium" | "high";
}

// One client per isolate and key, so the HTTPS connection to Bedrock stays warm.
let cachedClient: { cacheKey: string; client: Anthropic } | null = null;

function bedrockClient(env: Env): Anthropic {
  const bedrockApiKey = requireSecret(env.BEDROCK_API_KEY, "BEDROCK_API_KEY");
  const cacheKey = `${env.BEDROCK_REGION}|${env.BEDROCK_FALLBACK_MODEL}|${bedrockApiKey}`;
  if (cachedClient?.cacheKey !== cacheKey) {
    cachedClient = {
      cacheKey,
      client: new Anthropic({
        baseURL: `https://bedrock-mantle.${env.BEDROCK_REGION}.api.aws/anthropic`,
        apiKey: bedrockApiKey,
        middleware: [betaRefusalFallbackMiddleware([{ model: env.BEDROCK_FALLBACK_MODEL }])],
      }),
    };
  }
  return cachedClient.client;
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

  const client = bedrockClient(env);
  const { readable, writable } = new TransformStream<Uint8Array, Uint8Array>();
  const writer = writable.getWriter();

  // Stream in the background; the Response below starts flowing immediately.
  const pump = async () => {
    let firstEventSeen = false;
    try {
      const stream = client.beta.messages.stream(
        {
          model: env.BEDROCK_MODEL,
          max_tokens: maxTokens,
          ...(body.system ? { system: body.system } : {}),
          messages: body.messages!,
          output_config: { effort },
          metadata: { user_id: user.userId },
        },
        // The Worker is stateless, so each request gets its own fallback state.
        { fallbackState: new BetaFallbackState() },
      );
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
