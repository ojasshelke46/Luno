// Live probe of Sarvam realtime STT using the exact protocol the app uses
// (manual endpointing, 16 kHz PCM16 in 40 ms chunks, speech_end + flush on
// "key up"). Talks to Sarvam directly, so it checks the key, realtime
// access, finalization behaviour and Sarvam's own release-to-final latency
// without the app or the Worker in the way.
//
//   SARVAM_API_KEY=… node test/sarvam-live-probe.mjs <audio.pcm> [model] [mode]
//
// <audio.pcm> is raw 16 kHz mono little-endian 16-bit PCM. The key is read
// from the environment only and never printed or written.

import { readFileSync } from "node:fs";
import WebSocket from "ws";

const [audioPath, model = "saaras:v3-realtime", mode = "codemix"] = process.argv.slice(2);
const apiKey = process.env.SARVAM_API_KEY;
if (!audioPath || !apiKey) {
  console.error("usage: SARVAM_API_KEY=… node test/sarvam-live-probe.mjs <audio.pcm> [model] [mode]");
  process.exit(2);
}

const pcmAudio = readFileSync(audioPath);
const CHUNK_BYTES = 1280; // 40 ms at 16 kHz PCM16, same as the app
const url = new URL("wss://api.sarvam.ai/speech-to-text-realtime/ws");
for (const [name, value] of Object.entries({
  language_code: "auto", model, mode, endpointing: "manual", encoding: "linear16", sample_rate: "16000", stream_type: process.env.STREAM_TYPE ?? "balanced",
})) url.searchParams.set(name, value);

const startedAt = performance.now();
const since = (instant) => Math.round(performance.now() - instant);
let keyUpAt = null;
let firstPartialAt = null;
let finalText = null;
let finalLatency = null;

const socket = new WebSocket(url, { headers: { "API-Subscription-Key": apiKey } });
const events = [];

socket.on("unexpected-response", (_request, response) => {
  let body = "";
  response.on("data", (chunk) => (body += chunk));
  response.on("end", () => {
    console.log(JSON.stringify({ model, mode, handshake_status: response.statusCode, body: body.slice(0, 300) }));
    process.exit(1);
  });
});

socket.on("open", () => events.push(`open +${since(startedAt)}ms`));

socket.on("message", async (raw) => {
  const message = JSON.parse(raw.toString());
  const when = keyUpAt ? `key-up+${since(keyUpAt)}ms` : `+${since(startedAt)}ms`;
  events.push(`${message.event} ${when}${message.text ? ` "${message.text}"` : ""}${message.language ? ` [${message.language}]` : ""}${message.code ? ` code=${message.code} ${message.message ?? ""}` : ""}`);

  if (message.event === "session.begin") {
    const pressedAt = performance.now();
    socket.send(JSON.stringify({ event: "speech_start" }));
    for (let offset = 0; offset < pcmAudio.length; offset += CHUNK_BYTES) {
      socket.send(JSON.stringify({ event: "audio_input", audio: pcmAudio.subarray(offset, offset + CHUNK_BYTES).toString("base64") }));
      await new Promise((resolve) => setTimeout(resolve, 40)); // real-time pace
    }
    // Half a second of trailing silence, as a person releasing the key would have.
    const silence = Buffer.alloc(CHUNK_BYTES);
    for (let index = 0; index < 5; index += 1) {
      socket.send(JSON.stringify({ event: "audio_input", audio: silence.toString("base64") }));
      await new Promise((resolve) => setTimeout(resolve, 40));
    }
    keyUpAt = performance.now();
    socket.send(JSON.stringify({ event: "speech_end" }));
    socket.send(JSON.stringify({ event: "flush" }));
    events.push(`(key up after ${since(pressedAt)}ms of audio)`);
    setTimeout(finish, 4000);
  }
  if (message.event === "transcript.partial" && firstPartialAt === null) firstPartialAt = since(startedAt);
  if (message.event === "transcript.final" && keyUpAt && finalText === null) {
    finalText = message.text;
    finalLatency = since(keyUpAt);
    setTimeout(finish, 300);
  }
  if (message.event === "error" && message.is_fatal) setTimeout(finish, 100);
});

socket.on("close", (code, reason) => events.push(`close ${code} ${reason}`));
socket.on("error", (error) => events.push(`socket error: ${error.message}`));

let finished = false;
function finish() {
  if (finished) return;
  finished = true;
  try { socket.send(JSON.stringify({ event: "end" })); } catch {}
  socket.close();
  console.log(JSON.stringify({ model, mode, final: finalText, key_up_to_final_ms: finalLatency, events }, null, 1));
  setTimeout(() => process.exit(0), 200);
}
setTimeout(finish, 20_000);
