/**
 * POST /usage — records usage events in Supabase's usage_events table.
 *
 * The insert is made with the signed-in user's own access token, so row
 * level security enforces that a user can only write rows for themselves.
 * The Worker never needs Supabase's service-role key.
 *
 * Body: { events: [{ kind, route?, provider?, model?, input_tokens?,
 *         output_tokens?, audio_ms?, latency_ms?, metadata? }] }
 */

import type { AuthenticatedUser, Env } from "./env";
import { HttpError, jsonResponse, readJsonBody, requireSecret } from "./http";

const MAXIMUM_EVENTS_PER_REQUEST = 50;
const ALLOWED_EVENT_KINDS = new Set(["stt", "tts", "brain", "turn", "ping"]);

interface IncomingUsageEvent {
  kind?: string;
  route?: string;
  provider?: string;
  model?: string;
  input_tokens?: number;
  output_tokens?: number;
  audio_ms?: number;
  latency_ms?: number;
  metadata?: Record<string, unknown>;
}

function nonNegativeIntegerOrNull(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) && value >= 0 ? Math.floor(value) : null;
}

function shortTextOrNull(value: unknown): string | null {
  return typeof value === "string" && value.length > 0 ? value.slice(0, 120) : null;
}

export async function handleUsage(request: Request, env: Env, user: AuthenticatedUser): Promise<Response> {
  const supabaseUrl = requireSecret(env.SUPABASE_URL, "SUPABASE_URL").replace(/\/+$/, "");
  const publishableKey = requireSecret(env.SUPABASE_PUBLISHABLE_KEY, "SUPABASE_PUBLISHABLE_KEY");
  const body = await readJsonBody<{ events?: IncomingUsageEvent[] }>(request);

  if (!Array.isArray(body.events) || body.events.length === 0) {
    throw new HttpError(400, "invalid_request", "events must be a non-empty array.");
  }
  if (body.events.length > MAXIMUM_EVENTS_PER_REQUEST) {
    throw new HttpError(413, "too_many_events", `Send at most ${MAXIMUM_EVENTS_PER_REQUEST} events per request.`);
  }

  const rows = body.events.map((event) => {
    if (!event.kind || !ALLOWED_EVENT_KINDS.has(event.kind)) {
      throw new HttpError(400, "invalid_event_kind", `kind must be one of: ${[...ALLOWED_EVENT_KINDS].join(", ")}.`);
    }
    return {
      // user_id is set explicitly and also checked by RLS against auth.uid().
      user_id: user.userId,
      kind: event.kind,
      route: shortTextOrNull(event.route),
      provider: shortTextOrNull(event.provider),
      model: shortTextOrNull(event.model),
      input_tokens: nonNegativeIntegerOrNull(event.input_tokens),
      output_tokens: nonNegativeIntegerOrNull(event.output_tokens),
      audio_ms: nonNegativeIntegerOrNull(event.audio_ms),
      latency_ms: nonNegativeIntegerOrNull(event.latency_ms),
      metadata: event.metadata && typeof event.metadata === "object" ? event.metadata : {},
    };
  });

  const insertResponse = await fetch(`${supabaseUrl}/rest/v1/usage_events`, {
    method: "POST",
    headers: {
      apikey: publishableKey,
      authorization: `Bearer ${user.accessToken}`,
      "content-type": "application/json",
      prefer: "return=minimal",
    },
    body: JSON.stringify(rows),
  });

  if (!insertResponse.ok) {
    const detail = await insertResponse.text().catch(() => "");
    throw new HttpError(502, "usage_insert_failed", `Supabase rejected the usage insert (HTTP ${insertResponse.status}). ${detail.slice(0, 300)}`);
  }
  return jsonResponse({ ok: true, inserted: rows.length }, 201);
}
