// Live synthesis probe for a signed-in development session. Measures network
// frames after flush. The app's LatencyLog measures actual answer playback.
// LUNO_WORKER_URL and LUNO_ACCESS_TOKEN are read only from the environment.
// node test/sarvam-tts-probe.mjs [bulbul:v2|bulbul:v3] [speaker] [language] [text]
import WebSocket from "ws";

const [model = "bulbul:v2", speaker = model === "bulbul:v2" ? "anushka" : "shubh",
  language = "en-IN", text = "Hello from Luno."] = process.argv.slice(2);
if (!process.env.LUNO_WORKER_URL || !process.env.LUNO_ACCESS_TOKEN) {
  console.error("Set LUNO_WORKER_URL and LUNO_ACCESS_TOKEN for a signed-in Worker session.");
  process.exit(2);
}
const url = new URL("/tts", process.env.LUNO_WORKER_URL);
if (url.protocol !== "https:" && !(url.protocol === "http:" && ["localhost", "127.0.0.1"].includes(url.hostname))) {
  throw new Error("Use an HTTPS Worker or a loopback development server.");
}
url.protocol = url.protocol === "https:" ? "wss:" : "ws:";
url.searchParams.set("model", model);
url.searchParams.set("send_completion_event", "true");
const socket = new WebSocket(url, { headers: { Authorization: `Bearer ${process.env.LUNO_ACCESS_TOKEN}` } });
let firstAudioMs;
let flushedAt;
let success = false;
const timeout = setTimeout(() => socket.terminate(), 15000);
socket.on("open", () => {
  socket.send(JSON.stringify({ type: "config", data: {
    language_code: language, speaker, output_audio_codec: "linear16", speech_sample_rate: 24000,
    min_buffer_size: 30, enable_preprocessing: true,
  } }));
  socket.send(JSON.stringify({ type: "text", data: { text } }));
  flushedAt = performance.now();
  socket.send(JSON.stringify({ type: "flush" }));
});
socket.on("message", (raw) => {
  const { type, data } = JSON.parse(raw.toString());
  if (type === "audio" && data.audio) firstAudioMs ??= Math.round(performance.now() - flushedAt);
  if (type === "error") {
    console.error(`Sarvam rejected synthesis (code ${data.code}).`);
    socket.close();
  } else if (type === "event" && data.event_type === "final") {
    success = firstAudioMs !== undefined;
    console.log(JSON.stringify({ model, speaker, language, flush_to_first_audio_frame_ms: firstAudioMs }));
    socket.close();
  }
});
socket.on("error", (error) => console.error(error.message));
socket.on("close", () => {
  clearTimeout(timeout);
  if (!success) process.exitCode = 1;
});
