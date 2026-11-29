/**
 * WebSocket relays to Sarvam: the app opens a WebSocket to the Worker with
 * its Supabase token, the Worker opens one to Sarvam with the Sarvam key, and
 * frames are passed through untouched in both directions.
 *
 *   WS /stt → wss://api.sarvam.ai/speech-to-text-realtime/ws
 *   WS /tts → wss://api.sarvam.ai/text-to-speech/ws
 *
 * Only allow-listed query parameters are forwarded, so a client can tune the
 * session (language, mode, VAD) but can't point the relay anywhere else.
 */

import type { Env } from "./env";
import { HttpError, RequestTimer, requireSecret } from "./http";

interface RelayTarget {
  upstreamUrl: string;
  allowedQueryParameters: ReadonlySet<string>;
  allowedModels: ReadonlySet<string>;
  defaultModel: string;
  requiredDefaults: Record<string, string>;
}

export function speechToTextTarget(env: Env): RelayTarget {
  return {
    // Workers open outbound WebSockets with fetch(), which takes https://.
    upstreamUrl: env.SARVAM_STT_UPSTREAM_URL ?? "https://api.sarvam.ai/speech-to-text-realtime/ws",
    allowedQueryParameters: new Set([
      "language_code",
      "model",
      "mode",
      "stream_type",
      "endpointing",
      "encoding",
      "sample_rate",
      "return_timestamps",
      "prompt",
      "keyterms",
      "threshold",
      "prefix_padding_ms",
      "silence_duration_ms",
      "min_speech_duration_ms",
    ]),
    allowedModels: new Set(["saaras:v3-realtime", "saaras:v4"]),
    defaultModel: env.SARVAM_STT_DEFAULT_MODEL,
    // Sarvam requires language_code; "auto" detects it.
    requiredDefaults: { language_code: "auto" },
  };
}

export function textToSpeechTarget(env: Env): RelayTarget {
  return {
    upstreamUrl: env.SARVAM_TTS_UPSTREAM_URL ?? "https://api.sarvam.ai/text-to-speech/ws",
    allowedQueryParameters: new Set(["model", "send_completion_event"]),
    allowedModels: new Set(["bulbul:v2", "bulbul:v3", "bulbul:v4-flash"]),
    defaultModel: env.SARVAM_TTS_DEFAULT_MODEL,
    requiredDefaults: {},
  };
}

function buildUpstreamUrl(target: RelayTarget, clientUrl: URL): string {
  const upstreamUrl = new URL(target.upstreamUrl);
  for (const [name, value] of clientUrl.searchParams) {
    if (target.allowedQueryParameters.has(name)) {
      upstreamUrl.searchParams.set(name, value);
    }
  }
  for (const [name, value] of Object.entries(target.requiredDefaults)) {
    if (!upstreamUrl.searchParams.has(name)) upstreamUrl.searchParams.set(name, value);
  }

  const requestedModel = upstreamUrl.searchParams.get("model") ?? target.defaultModel;
  if (!target.allowedModels.has(requestedModel)) {
    throw new HttpError(400, "unsupported_model", `Model "${requestedModel}" is not allowed on this route.`);
  }
  upstreamUrl.searchParams.set("model", requestedModel);
  return upstreamUrl.toString();
}

/**
 * Close codes 1005, 1006 and 1015 are reserved: they describe a close but may
 * not be sent in one. Anything outside the sendable ranges becomes 1011.
 */
function sendableCloseCode(code: number): number {
  if (code === 1000 || (code >= 1001 && code <= 1003) || (code >= 1007 && code <= 1014) || (code >= 3000 && code <= 4999)) {
    return code;
  }
  return code === 1005 ? 1000 : 1011;
}

function closeQuietly(socket: WebSocket, code: number, reason: string): void {
  try {
    socket.close(sendableCloseCode(code), reason.slice(0, 120));
  } catch {
    // Already closed.
  }
}

export async function relayWebSocket(request: Request, env: Env, target: RelayTarget, routeName: string): Promise<Response> {
  if (request.headers.get("upgrade")?.toLowerCase() !== "websocket") {
    throw new HttpError(426, "upgrade_required", "This route only accepts WebSocket connections.");
  }
  const sarvamApiKey = requireSecret(env.SARVAM_API_KEY, "SARVAM_API_KEY");
  const timer = new RequestTimer(routeName);
  const upstreamUrl = buildUpstreamUrl(target, new URL(request.url));

  const upstreamResponse = await fetch(upstreamUrl, {
    headers: { Upgrade: "websocket", "API-Subscription-Key": sarvamApiKey },
  });
  timer.mark("upstream_connected");

  const upstreamSocket = upstreamResponse.webSocket;
  if (!upstreamSocket) {
    const upstreamBody = await upstreamResponse.text().catch(() => "");
    timer.log({ upstream_status: upstreamResponse.status });
    throw new HttpError(502, "upstream_rejected", `Sarvam refused the connection (HTTP ${upstreamResponse.status}). ${upstreamBody.slice(0, 200)}`);
  }
  upstreamSocket.accept();

  const socketPair = new WebSocketPair();
  const appSocket = socketPair[0];
  const workerSideSocket = socketPair[1];
  workerSideSocket.accept();

  let framesFromApp = 0;
  let framesFromSarvam = 0;

  workerSideSocket.addEventListener("message", (event) => {
    framesFromApp += 1;
    try {
      upstreamSocket.send(event.data);
    } catch {
      closeQuietly(workerSideSocket, 1011, "upstream send failed");
    }
  });
  upstreamSocket.addEventListener("message", (event) => {
    if (framesFromSarvam === 0) timer.mark("first_upstream_frame");
    framesFromSarvam += 1;
    try {
      workerSideSocket.send(event.data);
    } catch {
      closeQuietly(upstreamSocket, 1011, "client send failed");
    }
  });

  workerSideSocket.addEventListener("close", (event) => {
    closeQuietly(upstreamSocket, event.code, event.reason);
    timer.mark("closed_by_app");
    timer.log({ frames_from_app: framesFromApp, frames_from_sarvam: framesFromSarvam });
  });
  upstreamSocket.addEventListener("close", (event) => {
    closeQuietly(workerSideSocket, event.code, event.reason);
    timer.mark("closed_by_sarvam");
    timer.log({ frames_from_app: framesFromApp, frames_from_sarvam: framesFromSarvam, close_code: event.code });
  });
  workerSideSocket.addEventListener("error", () => closeQuietly(upstreamSocket, 1011, "app socket error"));
  upstreamSocket.addEventListener("error", () => closeQuietly(workerSideSocket, 1011, "sarvam socket error"));

  return new Response(null, { status: 101, webSocket: appSocket });
}
