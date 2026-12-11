// Exercises the same authenticated relay and client as the app, with deterministic audio.
import assert from "node:assert/strict";
import { WebSocketServer } from "ws";
import { runRelayHarness, TEST_SARVAM_KEY } from "./relay-harness.mjs";

const received = [];
let stalled = false;
const connections = [];
const server = new WebSocketServer({ port: 0, host: "127.0.0.1" });
server.on("connection", (socket, request) => {
  assert.equal(request.headers["api-subscription-key"], TEST_SARVAM_KEY);
  const params = new URL(request.url, "http://localhost").searchParams;
  assert.equal(params.get("send_completion_event"), "true");
  const model = params.get("model");
  connections.push(model);
  let config;
  let text;
  let previous = Promise.resolve();
  socket.on("message", (message) => {
    const frame = JSON.parse(message.toString());
    if (frame.type === "config") config = frame.data;
    if (frame.type === "text") {
      assert.equal(config.output_audio_codec, "linear16");
      assert.equal(config.speech_sample_rate, 24000);
      assert.equal(config.speaker, model === "bulbul:v2" ? "anushka" : "priya");
      assert.equal(config.language_code, "hi-IN");
      text = frame.data.text;
      received.push(text);
    }
    if (frame.type !== "flush") return;
    assert.ok(text);
    const sentence = text;
    text = undefined;
    previous = previous.then(async () => {
      await new Promise((resolve) => setTimeout(resolve, 65));
      if (socket.readyState !== socket.OPEN) return;
      if (model === "bulbul:v2") {
        socket.send(JSON.stringify({ type: "error", data: { code: 400, message: "Model is no longer supported" } }));
        return;
      }
      if (sentence === "Stall once." && !stalled) {
        // Say nothing, keep the socket open: the client must give up on it and resend on a new one.
        stalled = true;
        return;
      }
      if (sentence === "Missing audio.") {
        socket.send(JSON.stringify({ type: "event", data: { event_type: "final" } }));
        return;
      }
      // A quiet sine tone renders through the Mac's real output device.
      const pcm = Buffer.alloc(24000 * 2 / 4);
      for (let sample = 0; sample < pcm.length / 2; sample++) {
        pcm.writeInt16LE(Math.round(90 * Math.sin(2 * Math.PI * sample * 320 / 24000)), sample * 2);
      }
      socket.send(JSON.stringify({ type: "audio", data: { audio: pcm.toString("base64") } }));
      // Keep this utterance in flight until the simulated barge-in closes it.
      if (sentence !== "Interrupt me.") socket.send(JSON.stringify({ type: "event", data: { event_type: "final" } }));
    });
  });
});
await new Promise((resolve) => server.on("listening", resolve));
try {
  const report = await runRelayHarness({
    harnessPath: process.argv[2], port: 8799, upstreamVariable: "SARVAM_TTS_UPSTREAM_URL",
    mockSarvamUrl: `http://127.0.0.1:${server.address().port}/text-to-speech/ws`,
  });
  console.log(report.trim());
  assert.equal(received.filter((text) => text === "Interrupt me.").length, 1);
  assert.equal(received.filter((text) => text.startsWith("i heard you")).length, 1);
  assert.equal(received.filter((text) => text.includes("[POINT")).length, 0);
  assert.deepEqual(connections.slice(0, 3), ["bulbul:v3", "bulbul:v3", "bulbul:v2"]);
  // The rejected v2 reply was asked of Sarvam three times in all (two retries), never another voice.
  assert.ok(received.filter((text) => text === "नमस्ते।").length <= 3);
  assert.equal(received.filter((text) => text === "Stall once.").length, 2);
  console.log("PASS  Worker auth, warm socket reuse, cache hit, model, voice, language and frame order");
} finally {
  for (const client of server.clients) client.terminate();
  server.close();
}
