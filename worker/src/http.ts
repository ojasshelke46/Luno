/** Small helpers shared by every route. */

export class HttpError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
  ) {
    super(message);
  }
}

export function jsonResponse(body: unknown, status = 200, extraHeaders: HeadersInit = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", ...extraHeaders },
  });
}

export function errorResponse(error: HttpError): Response {
  return jsonResponse({ error: { code: error.code, message: error.message } }, error.status);
}

/** Throws a 503 naming the missing secret, so setup gaps are obvious. */
export function requireSecret(value: string | undefined, secretName: string): string {
  if (!value) {
    throw new HttpError(503, "not_configured", `${secretName} is not set on the Worker yet.`);
  }
  return value;
}

export async function readJsonBody<T>(request: Request): Promise<T> {
  try {
    return (await request.json()) as T;
  } catch {
    throw new HttpError(400, "invalid_json", "Request body must be valid JSON.");
  }
}

/**
 * Per-request stage timing. Latency is Luno's most important number, so the
 * Worker logs how long auth, the upstream connection and the first byte took
 * for every request (visible with `wrangler tail` and in Workers Logs).
 */
export class RequestTimer {
  private readonly startedAt = Date.now();
  private readonly marks: Record<string, number> = {};

  constructor(private readonly route: string) {}

  mark(stage: string): void {
    this.marks[stage] = Date.now() - this.startedAt;
  }

  log(extra: Record<string, unknown> = {}): void {
    console.log(JSON.stringify({ kind: "timing", route: this.route, stages_ms: this.marks, ...extra }));
  }
}
