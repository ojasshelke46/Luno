// Luno's Chrome extension service worker. It connects to the Luno app
// through the native messaging host "in.luno.browser" (the Luno binary in
// host mode) and runs the commands Luno's agents send. See
// docs/browser-protocol.md for the message format.
import { lunoPage } from "./page-actions.js";
import { agentCommands } from "./agent-engine.js";

const HOST = "in.luno.browser";
const VERSION = chrome.runtime.getManifest().version;
let port = null;
let reconnectAttempts = 0;
let reconnectTimer = null;
let heartbeatTimer = null;
// Backoff after the native port drops (Luno quit, crashed or restarted). The
// 30 s alarm below is the backstop when this service worker was asleep.
const RECONNECT_DELAYS_MS = [500, 1000, 2000, 4000, 8000, 15000];

function connect() {
  if (port) return;
  clearTimeout(reconnectTimer);
  reconnectTimer = null;
  try {
    port = chrome.runtime.connectNative(HOST);
  } catch (error) {
    port = null;
    scheduleReconnect();
    return;
  }
  port.onMessage.addListener((message) => {
    reconnectAttempts = 0;
    handle(message);
  });
  port.onDisconnect.addListener(() => {
    port = null;
    void chrome.runtime.lastError;
    clearInterval(heartbeatTimer);
    heartbeatTimer = null;
    scheduleReconnect();
  });
  port.postMessage({ type: "hello", version: VERSION, browser: navigator.userAgent });
  // A message every 20 s keeps this service worker awake while Luno is
  // connected and finds a dead port before a command does.
  clearInterval(heartbeatTimer);
  heartbeatTimer = setInterval(() => {
    try { port?.postMessage({ type: "heartbeat", version: VERSION }); } catch { port = null; scheduleReconnect(); }
  }, 20000);
}

function scheduleReconnect() {
  if (reconnectTimer || port) return;
  const delay = RECONNECT_DELAYS_MS[Math.min(reconnectAttempts, RECONNECT_DELAYS_MS.length - 1)];
  reconnectAttempts += 1;
  reconnectTimer = setTimeout(() => { reconnectTimer = null; connect(); }, delay);
}

function reply(id, result) {
  port?.postMessage({ type: "response", id, ok: true, result });
}

function fail(id, code, message) {
  port?.postMessage({ type: "response", id, ok: false, error: { code, message } });
}

async function targetTab(tabId) {
  if (Number.isInteger(tabId)) return chrome.tabs.get(tabId);
  const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
  if (!tab) throw Object.assign(new Error("No open tab"), { code: "no_tab" });
  return tab;
}

function waitForLoad(tabId, timeoutMs = 20000) {
  return new Promise((resolve) => {
    const timer = setTimeout(done, timeoutMs);
    function done() {
      clearTimeout(timer);
      chrome.tabs.onUpdated.removeListener(listener);
      resolve();
    }
    function listener(updatedId, change) {
      if (updatedId === tabId && change.status === "complete") done();
    }
    chrome.tabs.onUpdated.addListener(listener);
    chrome.tabs.get(tabId).then((tab) => { if (tab.status === "complete") done(); }).catch(done);
  });
}

function summarize(tab) {
  return { tabId: tab.id, windowId: tab.windowId, url: tab.url ?? "", title: tab.title ?? "", active: tab.active, audible: Boolean(tab.audible) };
}

async function runInPage(tab, action, args) {
  if (!/^https?:/.test(tab.url ?? "")) {
    throw Object.assign(new Error("Luno only works on web pages (http or https)."), { code: "unsupported_page" });
  }
  const [injection] = await chrome.scripting.executeScript({ target: { tabId: tab.id }, func: lunoPage, args: [action, args] });
  const result = injection?.result;
  if (result?.error) throw Object.assign(new Error(result.error.message), { code: result.error.code });
  return result;
}

const commands = {
  // The app's real liveness check (2 s timeout on its side).
  async "ping"() {
    return { pong: true, version: VERSION };
  },
  // Luno rewrote the extension folder with a newer version: load it (Prompt 12K, self-update).
  async "extension.reload"() {
    setTimeout(() => chrome.runtime.reload(), 200);
    return { reloading: true, version: VERSION };
  },
  async "tabs.list"() {
    const tabs = await chrome.tabs.query({});
    return { tabs: tabs.map(summarize) };
  },
  async "tabs.open"({ url, active = true }) {
    let parsed;
    try { parsed = new URL(url); } catch { throw Object.assign(new Error("Not a valid URL"), { code: "invalid_url" }); }
    if (!["http:", "https:"].includes(parsed.protocol)) throw Object.assign(new Error("Only http and https pages can be opened."), { code: "invalid_url" });
    const tab = await chrome.tabs.create({ url: parsed.href, active });
    await waitForLoad(tab.id);
    return summarize(await chrome.tabs.get(tab.id));
  },
  async "tabs.activate"({ tabId }) {
    const tab = await chrome.tabs.update(tabId, { active: true });
    await chrome.windows.update(tab.windowId, { focused: true });
    return summarize(tab);
  },
  async "tabs.close"({ tabId }) {
    await chrome.tabs.remove(tabId);
    return { closed: tabId };
  },
  async "page.read"({ tabId, maxChars }) {
    const tab = await targetTab(tabId);
    return { tabId: tab.id, ...(await runInPage(tab, "read", { maxChars })) };
  },
  async "page.describe"({ tabId, ref }) {
    const tab = await targetTab(tabId);
    return { tabId: tab.id, ...(await runInPage(tab, "describe", { ref })) };
  },
  async "page.click"({ tabId, ref }) {
    const tab = await targetTab(tabId);
    const result = await runInPage(tab, "click", { ref });
    // A click may navigate; give the page a moment, then report where it is.
    await new Promise((resolve) => setTimeout(resolve, 600));
    await waitForLoad(tab.id, 10000);
    const after = await chrome.tabs.get(tab.id);
    return { tabId: tab.id, ...result, url: after.url, title: after.title };
  },
  async "page.type"({ tabId, ref, text, clear, submit }) {
    const tab = await targetTab(tabId);
    return { tabId: tab.id, ...(await runInPage(tab, "type", { ref, text, clear, submit })) };
  },
  async "page.fill"({ tabId, fields }) {
    const tab = await targetTab(tabId);
    return { tabId: tab.id, ...(await runInPage(tab, "fill", { fields })) };
  },
  async "page.scroll"({ tabId, direction }) {
    const tab = await targetTab(tabId);
    return { tabId: tab.id, ...(await runInPage(tab, "scroll", { direction })) };
  },
  // While the user holds the talk keys: pause audible tabs' media, then resume
  // exactly what was paused. Elements Luno paused are marked, so a video the
  // user had paused themselves stays paused.
  async "media.pause"() {
    const tabs = (await chrome.tabs.query({ audible: true })).filter((tab) => /^https?:/.test(tab.url ?? ""));
    const paused = [];
    for (const tab of tabs) {
      const [injection] = await chrome.scripting.executeScript({
        target: { tabId: tab.id, allFrames: true },
        func: () => {
          let count = 0;
          for (const element of document.querySelectorAll("video, audio")) {
            if (!element.paused) { element.dataset.lunoPaused = "1"; element.pause(); count += 1; }
          }
          return count;
        },
      }).catch(() => []);
      if ((injection?.result ?? 0) > 0) paused.push(tab.id);
    }
    return { pausedTabs: paused };
  },
  async "media.resume"({ tabIds = [] }) {
    for (const tabId of tabIds) {
      await chrome.scripting.executeScript({
        target: { tabId, allFrames: true },
        func: () => {
          for (const element of document.querySelectorAll("[data-luno-paused]")) { delete element.dataset.lunoPaused; element.play().catch(() => {}); }
        },
      }).catch(() => {});
    }
    return { resumedTabs: tabIds };
  },
};

async function handle(message) {
  if (message?.type !== "command" || typeof message.id !== "number") return;
  const command = commands[message.command] ?? agentCommands[message.command];
  if (!command) return fail(message.id, "unknown_command", `Unknown command ${message.command}`);
  try {
    reply(message.id, await command(message.params ?? {}));
  } catch (error) {
    fail(message.id, error.code ?? "command_failed", error.message ?? String(error));
  }
}

// Service workers sleep; an open native port keeps this one alive, and the
// alarm reconnects after Luno restarts.
chrome.alarms.create("luno-reconnect", { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(() => connect());
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
connect();
