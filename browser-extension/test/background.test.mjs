// Runs the extension's service worker under Node with a fake `chrome` API:
// checks the hello, command dispatch, URL policy, page-action errors
// (password fields) and unknown commands. Run: node browser-extension/test/background.test.mjs
let posted = [];
let onMessage;
const tabs = [{ id: 7, windowId: 1, url: "https://example.com/", title: "Example", active: true, status: "complete" }];
const pageResults = { read: { url: "https://example.com/", title: "Example", text: "Hello", truncated: false, elements: [{ ref: "e1", role: "textbox", label: "Password", secret: true }] },
                      type: { error: { code: "password_field", message: "\"Password\" is a password or security code field." } } };
globalThis.chrome = {
  runtime: {
    getManifest: () => ({ version: "1.0.0" }),
    connectNative: (host) => {
      if (host !== "in.luno.browser") throw new Error("wrong host");
      return { postMessage: (message) => posted.push(message), onMessage: { addListener: (listener) => (onMessage = listener) }, onDisconnect: { addListener() {} } };
    },
    onStartup: { addListener() {} }, onInstalled: { addListener() {} }, lastError: undefined,
  },
  alarms: { create() {}, onAlarm: { addListener() {} } },
  tabs: {
    query: async () => tabs,
    get: async (id) => tabs.find((tab) => tab.id === id),
    create: async ({ url }) => { const tab = { id: 8, windowId: 1, url, title: "New", active: true, status: "complete" }; tabs.push(tab); return tab; },
    onUpdated: { addListener() {}, removeListener() {} },
    captureVisibleTab: async () => "data:image/jpeg;base64,SEVMTE8=",
  },
  windows: { update: async () => ({}) },
  scripting: { executeScript: async ({ args: [action] }) => [{ result: pageResults[action] ?? { ok: true } }] },
};
Object.defineProperty(globalThis, "navigator", { value: { userAgent: "FakeChrome/158" }, configurable: true });
await import("../background.js");

let failures = 0;
const check = (name, condition) => { console.log(`${condition ? "PASS" : "FAIL"}  ${name}`); if (!condition) failures += 1; };
const run = async (id, command, params) => {
  onMessage({ type: "command", id, command, params });
  for (let attempt = 0; attempt < 50; attempt += 1) {
    const reply = posted.find((message) => message.id === id);
    if (reply) return reply;
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
  return null;
};

check("says hello to Luno on connect", posted[0]?.type === "hello" && posted[0].version === "1.0.0" && posted[0].browser === "FakeChrome/158");
const list = await run(1, "tabs.list", {});
check("tabs.list returns tab ids and urls", list.ok && list.result.tabs[0].tabId === 7 && list.result.tabs[0].url === "https://example.com/");
const opened = await run(2, "tabs.open", { url: "https://news.example/" });
check("tabs.open opens http(s) and reports the tab", opened.ok && opened.result.tabId === 8 && opened.result.url === "https://news.example/");
const refused = await run(3, "tabs.open", { url: "file:///etc/passwd" });
check("tabs.open refuses non-web URLs", !refused.ok && refused.error.code === "invalid_url");
const read = await run(4, "page.read", { tabId: 7 });
check("page.read runs the page action and keeps secrets marked", read.ok && read.result.tabId === 7 && read.result.elements[0].secret === true);
const password = await run(5, "page.type", { tabId: 7, ref: "e1", text: "hunter2" });
check("typing into a password field comes back as password_field", !password.ok && password.error.code === "password_field");
const unknown = await run(6, "shell.exec", {});
check("unknown commands are refused", !unknown.ok && unknown.error.code === "unknown_command");
const pong = await run(7, "ping", {});
check("ping answers with the extension's version", pong.ok && pong.result.pong === true && pong.result.version === "1.0.0");
const active = await run(8, "tabs.readActive", {});
check("tabs.readActive reads the user's tab with a picture, claiming nothing", active.ok && active.result.tabId === 7 && active.result.text === "Hello"
  && active.result.screenshot === "SEVMTE8=" && active.result.url === "https://example.com/");
tabs.splice(0, tabs.length, { id: 9, windowId: 1, url: "chrome://settings/", title: "Settings", active: true, status: "complete" });
const settings = await run(9, "tabs.readActive", {});
check("Chrome's own pages get a plain refusal", !settings.ok && settings.error.code === "unsupported_page" && settings.error.message.includes("Chrome doesn't let extensions"));
process.exit(failures ? 1 : 0);
