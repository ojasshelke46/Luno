// Background agent tabs. Each Luno task gets its own tab in a tab group
// coloured like its helper, and acts only through the Chrome DevTools
// Protocol (chrome.debugger): real mouse and key events dispatched into that
// tab, text inserted without the clipboard, screenshots of the tab, and focus
// emulation so a background tab behaves as if focused. The user's own tab is
// read-only unless the task was started "on this page". Tabs and windows are
// never activated unless the user asks (agent.activate, from Luno's preview).
import { lunoPage } from "./page-actions.js";

const GROUP_COLORS = { operator: "red", browser: "purple", research: "green", writer: "pink", coder: "cyan", workflow: "orange" };
const attached = new Set();
const owners = new Map();      // tabId → taskId (one task per tab)
const quiet = new Map();       // tabId → media allowed? Agent tabs start muted with autoplay blocked.
// Every tab Luno opened (not the user's), kept in session storage so a
// service worker that slept still knows which tabs are Luno's to close.
const lunoTabs = new Map();    // tabId → { taskId, purpose, openedAt }
const sessionStore = globalThis.chrome?.storage?.session;
const restoredTabs = sessionStore ? sessionStore.get("lunoTabs").then((saved) => {
  for (const [id, info] of Object.entries(saved?.lunoTabs ?? {})) lunoTabs.set(Number(id), info);
}).catch(() => {}) : Promise.resolve();
function saveLunoTabs() {
  if (sessionStore) sessionStore.set({ lunoTabs: Object.fromEntries(lunoTabs) }).catch(() => {});
}
let workspaceWindowId = null;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const failure = (code, message) => Object.assign(new Error(message), { code });
// Chrome keeps extensions off its own pages and the Web Store; its errors say so in its own words.
const OFF_LIMITS = /cannot be scripted|extensions gallery|cannot access (a |contents of )?(chrome|edge|about|devtools|chrome-extension)|cannot attach to this target|chrome:\/\/|chromewebstore|webstore/i;
const OFF_LIMITS_MESSAGE = "Chrome doesn't let extensions work on this page (Chrome's own pages and the Chrome Web Store are off limits). Open another page, or do this step yourself.";
function friendly(error) {
  return OFF_LIMITS.test(String(error?.message ?? error)) ? failure("unsupported_page", OFF_LIMITS_MESSAGE) : error;
}
/** Navigates through DevTools; Chrome answers "Not allowed" for the Web Store and its own pages. */
async function navigateTab(tabId, href) {
  try {
    await cdp(tabId, "Page.navigate", { url: href });
  } catch (error) {
    throw /not allowed/i.test(String(error?.message ?? error)) ? failure("unsupported_page", OFF_LIMITS_MESSAGE) : friendly(error);
  }
}

async function cdp(tabId, method, params = {}) {
  return chrome.debugger.sendCommand({ tabId }, method, params);
}

const lastUsed = new Map();    // tabId → when a command last used its debugger session
// Debugger sessions on tabs no task has touched for 90 s are detached; the next command re-attaches.
const IDLE_DETACH_MS = 90000;
setInterval(() => {
  const now = Date.now();
  for (const tabId of [...attached]) {
    if (now - (lastUsed.get(tabId) ?? 0) < IDLE_DETACH_MS) continue;
    chrome.debugger.detach({ tabId }).catch(() => {});
    attached.delete(tabId);
  }
}, 30000);
async function attach(tabId) {
  lastUsed.set(tabId, Date.now());
  if (attached.has(tabId)) return;
  try {
    await chrome.debugger.attach({ tabId }, "1.3");
  } catch (error) {
    if (String(error.message).includes("Already attached")) { /* ours or DevTools': carry on */ }
    else if (OFF_LIMITS.test(String(error.message))) throw friendly(error);
    else throw failure("debugger", error.message);
  }
  attached.add(tabId);
  await cdp(tabId, "Page.enable").catch(() => {});
  if (quiet.has(tabId)) {
    await cdp(tabId, "Page.addScriptToEvaluateOnNewDocument", { source: QUIET_MEDIA_SOURCE }).catch(() => {});
    if (quiet.get(tabId)) await cdp(tabId, "Runtime.evaluate", { expression: "window.__lunoMedia && (window.__lunoMedia.allowed = true)" }).catch(() => {});
  }
  // Background tabs act as if focused (focus events, :focus, caret) and stay awake.
  await cdp(tabId, "Emulation.setFocusEmulationEnabled", { enabled: true }).catch(() => {});
  await cdp(tabId, "Page.setWebLifecycleState", { state: "active" }).catch(() => {});
}

chrome.debugger?.onDetach?.addListener((source) => { attached.delete(source?.tabId); });
chrome.tabs?.onRemoved?.addListener((tabId) => {
  attached.delete(tabId); owners.delete(tabId); quiet.delete(tabId); lastUsed.delete(tabId);
  if (lunoTabs.delete(tabId)) saveLunoTabs();
});
// Runs in every document of an agent tab before the page's own scripts: media
// stays paused unless Luno allowed it (the user asked to play something).
const QUIET_MEDIA_SOURCE = `(() => {
  if (window.__lunoMedia) return;
  const state = { allowed: false };
  Object.defineProperty(window, "__lunoMedia", { value: state, configurable: false });
  const play = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function (...args) {
    if (state.allowed) return play.apply(this, args);
    try { this.pause(); } catch {}
    return Promise.reject(new DOMException("Luno keeps its tabs quiet", "NotAllowedError"));
  };
  document.addEventListener("play", (event) => {
    if (!state.allowed && event.target instanceof HTMLMediaElement) event.target.pause();
  }, true);
})();`;
function pauseAllMedia() {
  let paused = 0;
  for (const element of document.querySelectorAll("video, audio")) { if (!element.paused) { element.pause(); paused += 1; } }
  return paused;
}

function claim(tabId, taskId) {
  const owner = owners.get(tabId);
  if (owner && owner !== taskId) throw failure("tab_busy", "Another Luno task is working in that tab.");
  owners.set(tabId, taskId);
}

async function ownedTab(tabId, taskId) {
  if (!Number.isInteger(tabId)) throw failure("no_tab", "This task has no tab yet: open a page first.");
  if (owners.get(tabId) !== taskId) throw failure("not_owner", "That tab belongs to the user or another task.");
  return chrome.tabs.get(tabId);
}

function loaded(tabId, timeoutMs = 20000) {
  return new Promise((resolve) => {
    const timer = setTimeout(done, timeoutMs);
    function done() { clearTimeout(timer); chrome.tabs.onUpdated.removeListener(listener); resolve(); }
    function listener(id, info) { if (id === tabId && info.status === "complete") done(); }
    chrome.tabs.onUpdated.addListener(listener);
    chrome.tabs.get(tabId).then((tab) => { if (tab.status === "complete") done(); }).catch(done);
  });
}

async function inPage(tabId, func, args = []) {
  const [result] = await chrome.scripting.executeScript({ target: { tabId }, func, args }).catch((error) => { throw friendly(error); });
  return result?.result;
}

/** The ghost cursor inside the page: an arrow in the task's colour with its label. */
function ghostInPage(command, x, y, color, label) {
  const id = "luno-ghost";
  let ghost = document.getElementById(id);
  if (command === "remove") { ghost?.remove(); return true; }
  if (!ghost) {
    ghost = document.createElement("div");
    ghost.id = id;
    ghost.setAttribute("aria-hidden", "true");
    ghost.style.cssText = "position:fixed;left:0;top:0;z-index:2147483647;pointer-events:none;transition:transform 280ms cubic-bezier(0.23,1,0.32,1);will-change:transform";
    ghost.innerHTML = `<svg width="26" height="30" viewBox="0 0 26 30" style="display:block;filter:drop-shadow(2px 2px 0 #121212)"><path d="M2 2 L2 24 L8 18 L12 28 L16 26 L12 17 L21 17 Z" fill="${color}" stroke="#121212" stroke-width="2" stroke-linejoin="round"/></svg><span style="position:absolute;left:24px;top:22px;white-space:nowrap;font:600 12px -apple-system,sans-serif;background:${color};color:#121212;border:2px solid #121212;border-radius:8px;padding:2px 7px">${label.replace(/[<>&]/g, "")}</span>`;
    document.documentElement.appendChild(ghost);
  }
  ghost.style.transform = `translate(${x - 2}px, ${y - 2}px)`;
  if (command === "click") {
    const ripple = document.createElement("div");
    ripple.style.cssText = `position:fixed;left:${x - 18}px;top:${y - 18}px;width:36px;height:36px;border-radius:50%;border:3px solid ${color};z-index:2147483646;pointer-events:none;transition:transform 420ms cubic-bezier(0.23,1,0.32,1),opacity 420ms ease-out`;
    document.documentElement.appendChild(ripple);
    requestAnimationFrame(() => { ripple.style.transform = "scale(1.8)"; ripple.style.opacity = "0"; });
    setTimeout(() => ripple.remove(), 500);
  }
  return true;
}

/** Interactive elements (from page-actions' refs) with their boxes, in CSS pixels of the viewport. */
function rectsInPage(refs) {
  // Self-contained (Chrome serializes this function): the ref anywhere in the page, its open
  // shadow roots or same-site iframes, and the offset of the frames it's in.
  const locate = (wanted) => {
    const search = (root, depth) => {
      const hit = root.querySelector(`[data-luno-ref="${wanted}"]`);
      if (hit) return hit;
      if (depth > 6) return null;
      for (const element of root.querySelectorAll("*")) {
        let inner = element.shadowRoot;
        if (!inner && (element.tagName === "IFRAME" || element.tagName === "FRAME")) { try { inner = element.contentDocument; } catch { inner = null; } }
        const found = inner ? search(inner, depth + 1) : null;
        if (found) return found;
      }
      return null;
    };
    const element = search(document, 0);
    if (!element) return null;
    let dx = 0, dy = 0;
    for (let frame = element.ownerDocument.defaultView?.frameElement; frame; frame = frame.ownerDocument.defaultView?.frameElement) {
      const box = frame.getBoundingClientRect();
      dx += box.left + frame.clientLeft; dy += box.top + frame.clientTop;
    }
    return { element, dx, dy };
  };
  const boxes = {};
  for (const ref of refs) {
    const found = locate(ref);
    if (!found) continue;
    const { element, dx, dy } = found;
    const rect = element.getBoundingClientRect();
    const active = element.ownerDocument.activeElement;
    boxes[ref] = [rect.left + dx, rect.top + dy, rect.width, rect.height, active === element || element.contains(active)];
  }
  return { boxes, viewport: [window.innerWidth, window.innerHeight, window.devicePixelRatio || 1] };
}

function revealInPage(ref, focus) {
  // Self-contained (Chrome serializes this function): the ref anywhere in the page, its open
  // shadow roots or same-site iframes, and the offset of the frames it's in.
  const locate = (wanted) => {
    const search = (root, depth) => {
      const hit = root.querySelector(`[data-luno-ref="${wanted}"]`);
      if (hit) return hit;
      if (depth > 6) return null;
      for (const element of root.querySelectorAll("*")) {
        let inner = element.shadowRoot;
        if (!inner && (element.tagName === "IFRAME" || element.tagName === "FRAME")) { try { inner = element.contentDocument; } catch { inner = null; } }
        const found = inner ? search(inner, depth + 1) : null;
        if (found) return found;
      }
      return null;
    };
    const element = search(document, 0);
    if (!element) return null;
    let dx = 0, dy = 0;
    for (let frame = element.ownerDocument.defaultView?.frameElement; frame; frame = frame.ownerDocument.defaultView?.frameElement) {
      const box = frame.getBoundingClientRect();
      dx += box.left + frame.clientLeft; dy += box.top + frame.clientTop;
    }
    return { element, dx, dy };
  };
  const before = locate(ref);
  if (!before) return null;
  before.element.scrollIntoView({ block: "center", inline: "center", behavior: "instant" });
  // An iframe scrolls inside itself: bring the frame into view too.
  const frame = before.element.ownerDocument.defaultView?.frameElement;
  if (frame) frame.scrollIntoView({ block: "center", inline: "center", behavior: "instant" });
  if (focus) before.element.focus();
  const { element, dx, dy } = locate(ref);
  const rect = element.getBoundingClientRect();
  return [rect.left + dx + rect.width / 2, rect.top + dy + rect.height / 2];
}

function selectAllInPage(ref) {
  // Self-contained (Chrome serializes this function): the ref anywhere in the page, its open
  // shadow roots or same-site iframes, and the offset of the frames it's in.
  const locate = (wanted) => {
    const search = (root, depth) => {
      const hit = root.querySelector(`[data-luno-ref="${wanted}"]`);
      if (hit) return hit;
      if (depth > 6) return null;
      for (const element of root.querySelectorAll("*")) {
        let inner = element.shadowRoot;
        if (!inner && (element.tagName === "IFRAME" || element.tagName === "FRAME")) { try { inner = element.contentDocument; } catch { inner = null; } }
        const found = inner ? search(inner, depth + 1) : null;
        if (found) return found;
      }
      return null;
    };
    const element = search(document, 0);
    if (!element) return null;
    let dx = 0, dy = 0;
    for (let frame = element.ownerDocument.defaultView?.frameElement; frame; frame = frame.ownerDocument.defaultView?.frameElement) {
      const box = frame.getBoundingClientRect();
      dx += box.left + frame.clientLeft; dy += box.top + frame.clientTop;
    }
    return { element, dx, dy };
  };
  const element = ref ? locate(ref)?.element : document.activeElement;
  if (!element) return false;
  element.focus();
  if (element.select) { element.select(); return true; }
  if (element.isContentEditable) {
    const range = element.ownerDocument.createRange();
    range.selectNodeContents(element);
    const selection = (element.ownerDocument.defaultView || window).getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    return true;
  }
  return false;
}

/** Where the page (or the scrollable box under a point) is scrolled to. */
function scrollPositionAt(x, y) {
  let element = document.elementFromPoint(x, y);
  while (element && element !== document.body && element !== document.documentElement) {
    const style = getComputedStyle(element);
    if (/(auto|scroll)/.test(style.overflowY + style.overflowX) && (element.scrollHeight > element.clientHeight || element.scrollWidth > element.clientWidth)) {
      return [element.scrollLeft, element.scrollTop];
    }
    element = element.parentElement;
  }
  return [window.scrollX, window.scrollY];
}
function scrollElementAt(x, y, dx, dy) {
  let element = document.elementFromPoint(x, y);
  while (element && element !== document.body && element !== document.documentElement) {
    const style = getComputedStyle(element);
    if (/(auto|scroll)/.test(style.overflowY + style.overflowX) && (element.scrollHeight > element.clientHeight || element.scrollWidth > element.clientWidth)) {
      element.scrollBy({ left: dx, top: dy, behavior: "instant" });
      return true;
    }
    element = element.parentElement;
  }
  window.scrollBy({ left: dx, top: dy, behavior: "instant" });
  return true;
}
const KEYS = {
  enter: { key: "Enter", code: "Enter", keyCode: 13, text: "\r" }, return: { key: "Enter", code: "Enter", keyCode: 13, text: "\r" },
  tab: { key: "Tab", code: "Tab", keyCode: 9 }, escape: { key: "Escape", code: "Escape", keyCode: 27 }, esc: { key: "Escape", code: "Escape", keyCode: 27 },
  backspace: { key: "Backspace", code: "Backspace", keyCode: 8 }, delete: { key: "Delete", code: "Delete", keyCode: 46 },
  up: { key: "ArrowUp", code: "ArrowUp", keyCode: 38 }, down: { key: "ArrowDown", code: "ArrowDown", keyCode: 40 },
  left: { key: "ArrowLeft", code: "ArrowLeft", keyCode: 37 }, right: { key: "ArrowRight", code: "ArrowRight", keyCode: 39 },
  space: { key: " ", code: "Space", keyCode: 32, text: " " }, pagedown: { key: "PageDown", code: "PageDown", keyCode: 34 }, pageup: { key: "PageUp", code: "PageUp", keyCode: 33 },
};

async function pressKey(tabId, combo) {
  const parts = String(combo).toLowerCase().split("+").map((part) => part.trim());
  const name = parts.pop();
  const modifiers = (parts.includes("alt") || parts.includes("option") ? 1 : 0) | (parts.includes("ctrl") || parts.includes("control") ? 2 : 0)
    | (parts.includes("cmd") || parts.includes("command") || parts.includes("meta") ? 4 : 0) | (parts.includes("shift") ? 8 : 0);
  const known = KEYS[name] ?? (name.length === 1 ? { key: name, code: `Key${name.toUpperCase()}`, keyCode: name.toUpperCase().charCodeAt(0), text: modifiers ? undefined : name } : null);
  if (!known) throw failure("unknown_key", `Unknown key ${combo}`);
  const base = { key: known.key, code: known.code, windowsVirtualKeyCode: known.keyCode, nativeVirtualKeyCode: known.keyCode, modifiers };
  await cdp(tabId, "Input.dispatchKeyEvent", { type: known.text && !modifiers ? "keyDown" : "rawKeyDown", ...base, ...(known.text && !modifiers ? { text: known.text, unmodifiedText: known.text } : {}) });
  await cdp(tabId, "Input.dispatchKeyEvent", { type: "keyUp", ...base });
}

async function moveGhost(tabId, command, x, y, style) {
  await inPage(tabId, ghostInPage, [command, x, y, style?.color ?? "#9B5CF6", style?.label ?? "Luno"]).catch(() => {});
}


/**
 * Prompt 12J: what a page says about itself, structured data first. Self-contained (Chrome serializes it):
 * schema.org JSON-LD, meta tags, microdata prices, the main heading, the visible text, and links with the
 * card around each (a results page's price and stock live in the card, not the link).
 */
function extractInPage(maxChars) {
  const jsonld = [];
  for (const script of document.querySelectorAll('script[type="application/ld+json"]')) {
    try { jsonld.push(JSON.parse(script.textContent)); } catch { /* a broken block is skipped */ }
  }
  const meta = {};
  for (const tag of document.querySelectorAll("meta[property], meta[name], meta[itemprop]")) {
    const key = tag.getAttribute("property") || tag.getAttribute("name") || tag.getAttribute("itemprop");
    const value = tag.getAttribute("content");
    if (key && value && key.length < 60) meta[key.toLowerCase()] = value.slice(0, 300);
  }
  const priceTag = document.querySelector('[itemprop="price"]');
  if (priceTag && !meta.price) meta.price = (priceTag.getAttribute("content") || priceTag.textContent || "").trim().slice(0, 40);
  const currencyTag = document.querySelector('[itemprop="priceCurrency"]');
  if (currencyTag && !meta.pricecurrency) meta.pricecurrency = (currencyTag.getAttribute("content") || currencyTag.textContent || "").trim().slice(0, 8);
  const heading = (document.querySelector("h1")?.innerText || "").trim().slice(0, 200);
  const cardOf = (anchor) => {
    let node = anchor;
    for (let depth = 0; depth < 6 && node?.parentElement; depth += 1) {
      node = node.parentElement;
      const text = (node.innerText || "").trim();
      if (text.length > 600) break;
      if (/(₹|rs\.?\s?\d|\$\s?\d|€|£|inr\s?\d)/i.test(text)) return text.slice(0, 500);
    }
    return "";
  };
  const links = [];
  for (const anchor of document.querySelectorAll("a[href]")) {
    if (links.length >= 400) break;
    const href = anchor.href;
    if (!/^https?:/.test(href)) continue;
    const text = (anchor.innerText || anchor.getAttribute("aria-label") || anchor.title || "").trim().replace(/\s+/g, " ").slice(0, 200);
    if (!text) continue;
    links.push({ href, text, context: cardOf(anchor) });
  }
  const text = (document.body?.innerText || "").slice(0, maxChars);
  return { url: location.href, title: document.title, heading, jsonld, meta, links, text, readyState: document.readyState };
}

/** Prompt 12J: the box a chat or editor page types into, best guess first. Self-contained. */
function focusComposerInPage() {
  const visible = (element) => {
    const box = element.getBoundingClientRect();
    const style = getComputedStyle(element);
    return box.width > 40 && box.height > 14 && style.visibility !== "hidden" && style.display !== "none";
  };
  const editable = [...document.querySelectorAll('textarea, [contenteditable="true"], [contenteditable=""], [role="textbox"], input[type="text"], input:not([type])')]
    .filter((element) => visible(element) && !element.disabled && !element.readOnly && element.type !== "password");
  if (!editable.length) return null;
  const active = document.activeElement;
  // The focused box if it's one of them, else the largest one in the lower half (chat composers sit at the bottom), else the largest.
  let best = editable.find((element) => element === active || element.contains(active));
  if (!best) {
    const score = (element) => {
      const box = element.getBoundingClientRect();
      return box.width * Math.min(box.height, 300) * (box.top > window.innerHeight / 3 ? 2 : 1) * (element.tagName === "INPUT" ? 0.5 : 1);
    };
    best = editable.sort((first, second) => score(second) - score(first))[0];
  }
  best.scrollIntoView({ block: "center", behavior: "instant" });
  best.focus();
  // Caret at the end, so text is added, not put over what's there.
  if (best.isContentEditable) {
    const range = document.createRange();
    range.selectNodeContents(best);
    range.collapse(false);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  } else if (typeof best.value === "string") {
    best.selectionStart = best.selectionEnd = best.value.length;
  }
  const box = best.getBoundingClientRect();
  return { tag: best.tagName.toLowerCase(), before: (best.value ?? best.innerText ?? "").length, x: box.left + box.width / 2, y: box.top + box.height / 2 };
}

function composerTextInPage() {
  const active = document.activeElement;
  if (!active) return "";
  return String(active.value ?? active.innerText ?? "");
}

export const agentCommands = {
  /** Opens the task's tab in the background, in its own coloured group (or claims the user's tab "on this page"). */
  async "agent.open"({ taskId, url, kind = "browser", title = "Luno", onThisPage = false, workspaceWindow = false, allowMedia = false, navigate = false }) {
    let tab;
    let parsed = null;
    if (url) {
      try { parsed = new URL(url); } catch { throw failure("invalid_url", "Not a valid URL"); }
      if (!["http:", "https:"].includes(parsed.protocol)) throw failure("invalid_url", "Only http and https pages can be opened.");
    }
    if (onThisPage) {
      [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
      if (!tab) throw failure("no_tab", "No open tab");
      claim(tab.id, taskId);
      await attach(tab.id);
      // The user said to work in their tab (a session rule): searches go there too.
      if (navigate && parsed) {
        await navigateTab(tab.id, parsed.href);
        await sleep(300);
      }
    } else {
      if (!parsed) throw failure("invalid_url", "Not a valid URL");
      let windowId;
      if (workspaceWindow) {
        const existing = workspaceWindowId !== null ? await chrome.windows.get(workspaceWindowId).catch(() => null) : null;
        if (!existing) workspaceWindowId = (await chrome.windows.create({ focused: false, state: "normal", url: "about:blank" })).id;
        windowId = workspaceWindowId;
      } else {
        const current = await chrome.windows.getLastFocused({ windowTypes: ["normal"] }).catch(() => null);
        windowId = current?.id;
      }
      // Blank first: muted, autoplay blocked before the page's first script, then the page.
      tab = await chrome.tabs.create({ url: "about:blank", active: false, ...(windowId ? { windowId } : {}) });
      claim(tab.id, taskId);
      await restoredTabs;
      lunoTabs.set(tab.id, { taskId, purpose: String(title), openedAt: Date.now() });
      saveLunoTabs();
      quiet.set(tab.id, Boolean(allowMedia));
      if (!allowMedia) await chrome.tabs.update(tab.id, { muted: true }).catch(() => {});
      if (chrome.tabGroups) {
        const groupId = await chrome.tabs.group({ tabIds: [tab.id], createProperties: { windowId: tab.windowId } });
        await chrome.tabGroups.update(groupId, { color: GROUP_COLORS[kind] ?? "grey", title: String(title).slice(0, 28), collapsed: false });
      }
      await attach(tab.id);
      await navigateTab(tab.id, parsed.href);
      await sleep(300);
    }
    await loaded(tab.id);
    const current = await chrome.tabs.get(tab.id);
    return { tabId: current.id, url: current.url, title: current.title, active: current.active, muted: Boolean(current.mutedInfo?.muted) };
  },

  /** The tabs Luno opened that are still open, with what they show and whether they're playing. */
  async "agent.listTabs"() {
    await restoredTabs;
    const tabs = [];
    for (const [tabId, info] of lunoTabs) {
      const tab = await chrome.tabs.get(tabId).catch(() => null);
      if (!tab) { lunoTabs.delete(tabId); continue; }
      tabs.push({ tabId, title: tab.title ?? "", url: tab.url ?? "", audible: Boolean(tab.audible), muted: Boolean(tab.mutedInfo?.muted),
                  active: Boolean(tab.active), taskId: info.taskId, purpose: info.purpose, openedAt: info.openedAt });
    }
    saveLunoTabs();
    return { tabs };
  },

  /** Closes Luno's own tabs in the background: debugger detached first, never activated. Other tabs are refused. */
  async "agent.closeTabs"({ tabIds = [] }) {
    await restoredTabs;
    const closed = [], refused = [];
    for (const tabId of tabIds) {
      if (!lunoTabs.has(tabId)) { refused.push(tabId); continue; }
      if (attached.has(tabId)) await chrome.debugger.detach({ tabId }).catch(() => {});
      attached.delete(tabId); owners.delete(tabId); quiet.delete(tabId);
      // Already gone counts as closed.
      await chrome.tabs.remove(tabId).catch(() => {});
      lunoTabs.delete(tabId);
      closed.push(tabId);
    }
    saveLunoTabs();
    return { closed, refused };
  },

  /** Lets an agent tab play (the user asked to play something), or quiets it again. */
  async "agent.allowMedia"({ taskId, tabId, allow = true }) {
    await ownedTab(tabId, taskId);
    quiet.set(tabId, Boolean(allow));
    await chrome.tabs.update(tabId, { muted: !allow }).catch(() => {});
    await attach(tabId);
    await cdp(tabId, "Runtime.evaluate", { expression: `window.__lunoMedia && (window.__lunoMedia.allowed = ${allow ? "true" : "false"})` }).catch(() => {});
    if (!allow) await inPage(tabId, pauseAllMedia).catch(() => 0);
    return { tabId, allowed: Boolean(allow) };
  },

  /** The user's active tab, read only: text, title, URL and what's visible. Nothing is claimed or attached. */
  async "tabs.readActive"({ maxChars = 15000, screenshot = true }) {
    const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
    if (!tab) throw failure("no_tab", "There's no open tab in Chrome.");
    if (!/^https?:/.test(tab.url ?? "") && !/^file:/.test(tab.url ?? "")) {
      throw failure("unsupported_page", "Chrome doesn't let extensions read this page (Chrome's own pages and the Web Store are off limits).");
    }
    const [injection] = await chrome.scripting.executeScript({ target: { tabId: tab.id }, func: lunoPage, args: ["read", { maxChars }] });
    const page = injection?.result ?? {};
    if (page.error) throw failure(page.error.code, page.error.message);
    let image = null;
    if (screenshot) {
      image = await chrome.tabs.captureVisibleTab(tab.windowId, { format: "jpeg", quality: 60 })
        .then((dataURL) => dataURL.replace(/^data:image\/jpeg;base64,/, "")).catch(() => null);
    }
    return { tabId: tab.id, windowId: tab.windowId, url: tab.url, title: tab.title, text: page.text ?? "", screenshot: image,
             audible: Boolean(tab.audible) };
  },

  async "agent.navigate"({ taskId, tabId, url }) {
    await ownedTab(tabId, taskId);
    let parsed;
    try { parsed = new URL(url); } catch { throw failure("invalid_url", "Not a valid URL"); }
    if (!["http:", "https:"].includes(parsed.protocol)) throw failure("invalid_url", "Only http and https pages can be opened.");
    await attach(tabId);
    await navigateTab(tabId, parsed.href);
    await sleep(300);
    await loaded(tabId);
    const tab = await chrome.tabs.get(tabId);
    return { tabId, url: tab.url, title: tab.title };
  },

  /** The page as Luno's planner sees it: text, interactive elements with boxes, and optionally a screenshot. */
  async "agent.snapshot"({ taskId, tabId, screenshot = false, maxChars = 12000 }) {
    const tab = await ownedTab(tabId, taskId);
    await attach(tabId);
    const [injection] = await chrome.scripting.executeScript({ target: { tabId }, func: lunoPage, args: ["read", { maxChars }] })
      .catch((error) => { throw friendly(error); });
    const page = injection?.result ?? {};
    if (page.error) throw failure(page.error.code, page.error.message);
    // Another site's iframe can't be read from the page itself: each frame reads its own text.
    const frames = await chrome.scripting.executeScript({ target: { tabId, allFrames: true }, func: () => (document.body ? document.body.innerText : "").slice(0, 4000) })
      .catch(() => []);
    for (const frame of frames) {
      const frameText = String(frame?.result ?? "").trim();
      if (frame?.frameId !== 0 && frameText && !String(page.text ?? "").includes(frameText)) page.text = `${page.text ?? ""}\n${frameText}`;
    }
    const layout = await inPage(tabId, rectsInPage, [(page.elements ?? []).map((element) => element.ref)]);
    const elements = (page.elements ?? []).map((element) => {
      const box = layout?.boxes?.[element.ref];
      return box ? { ...element, rect: box.slice(0, 4), focused: box[4] } : element;
    });
    let image = null;
    if (screenshot) {
      // A hidden tab may not paint: never wait long for a picture.
      image = await Promise.race([
        cdp(tabId, "Page.captureScreenshot", { format: "jpeg", quality: 70 }).then((shot) => shot.data).catch(() => null),
        sleep(2500).then(() => null),
      ]);
    }
    return { tabId, url: page.url ?? tab.url, title: page.title ?? tab.title, text: page.text ?? "", elements,
             viewport: layout?.viewport ?? [1280, 800, 1], screenshot: image, active: tab.active };
  },

  /** A real click (mouse events from the DevTools protocol) at an element or a viewport point. */
  async "agent.click"({ taskId, tabId, ref, x, y, clickCount = 1, button = "left", style }) {
    await ownedTab(tabId, taskId);
    await attach(tabId);
    if (ref) {
      const point = await inPage(tabId, revealInPage, [ref, false]);
      if (!point) throw failure("not_found", `No element ${ref} on this page. Read the page again.`);
      [x, y] = point;
    }
    if (!Number.isFinite(x) || !Number.isFinite(y)) throw failure("no_target", "Give an element ref or a point.");
    await moveGhost(tabId, "move", x, y, style);
    await sleep(280);
    await cdp(tabId, "Input.dispatchMouseEvent", { type: "mouseMoved", x, y });
    await cdp(tabId, "Input.dispatchMouseEvent", { type: "mousePressed", x, y, button, clickCount });
    await cdp(tabId, "Input.dispatchMouseEvent", { type: "mouseReleased", x, y, button, clickCount });
    await moveGhost(tabId, "click", x, y, style);
    await sleep(250);
    await loaded(tabId, 8000);
    const tab = await chrome.tabs.get(tabId);
    return { tabId, x, y, url: tab.url, title: tab.title };
  },

  /** Types like a keyboard would, without the clipboard: focus, optionally select all, insert text. */
  async "agent.type"({ taskId, tabId, ref, text = "", clear = false, style }) {
    await ownedTab(tabId, taskId);
    await attach(tabId);
    if (ref) {
      const point = await inPage(tabId, revealInPage, [ref, true]);
      if (!point) throw failure("not_found", `No element ${ref} on this page. Read the page again.`);
      await moveGhost(tabId, "move", point[0], point[1], style);
      const secret = await chrome.scripting.executeScript({ target: { tabId }, func: lunoPage, args: ["describe", { ref }] });
      if (secret?.[0]?.result?.secret) throw failure("password_field", "That's a password or security code field. Luno never types those: ask the user.");
    }
    if (clear) await inPage(tabId, selectAllInPage, [ref ?? null]);
    if (text) await cdp(tabId, "Input.insertText", { text });
    return { tabId, typed: text.length };
  },

  async "agent.key"({ taskId, tabId, key }) {
    await ownedTab(tabId, taskId);
    await attach(tabId);
    if (String(key).toLowerCase() === "cmd+a" || String(key).toLowerCase() === "ctrl+a") {
      await inPage(tabId, selectAllInPage, [null]);
      return { tabId, pressed: key };
    }
    await pressKey(tabId, key);
    await sleep(150);
    return { tabId, pressed: key };
  },

  /** Scrolls and checks it worked: a wheel event at the point, else the scrollable element there scrolled directly (or the other way round). */
  async "agent.scroll"({ taskId, tabId, dx = 0, dy = 0, x, y, ref }) {
    await ownedTab(tabId, taskId);
    await attach(tabId);
    if (ref) {
      const point = await inPage(tabId, revealInPage, [ref, false]);
      if (!point) throw failure("not_found", `No element ${ref} on this page.`);
      return { tabId, revealed: ref, method: "scrollIntoView" };
    }
    const viewport = (await inPage(tabId, rectsInPage, [[]]))?.viewport ?? [1280, 800];
    const at = { x: x ?? viewport[0] / 2, y: y ?? viewport[1] / 2 };
    const before = await inPage(tabId, scrollPositionAt, [at.x, at.y]);
    await cdp(tabId, "Input.dispatchMouseEvent", { type: "mouseWheel", x: at.x, y: at.y, deltaX: dx, deltaY: dy });
    await sleep(250);
    let after = await inPage(tabId, scrollPositionAt, [at.x, at.y]);
    let method = "wheel";
    if (JSON.stringify(after) === JSON.stringify(before)) {
      // Background tabs and some pages ignore synthetic wheels: scroll the element under the point.
      await inPage(tabId, scrollElementAt, [at.x, at.y, dx, dy]);
      await sleep(150);
      after = await inPage(tabId, scrollPositionAt, [at.x, at.y]);
      method = "element";
    }
    const moved = JSON.stringify(after) !== JSON.stringify(before);
    if (!moved) throw failure("not_scrolled", "The page didn't scroll there (it may be at the end already).");
    return { tabId, scrolled: dy, method, before, after };
  },


  /** Prompt 12J: structured data, text and result cards of a task's tab (no screenshot, no refs). */
  async "agent.extract"({ taskId, tabId, maxChars = 20000, ghost = null }) {
    const tab = await ownedTab(tabId, taskId);
    await attach(tabId);
    await loaded(tabId, 10000);
    const page = await inPage(tabId, extractInPage, [maxChars]);
    if (!page) throw failure("unreadable", "The page couldn't be read.");
    if (ghost) {
      const point = await inPage(tabId, () => {
        const target = document.querySelector('[itemprop="price"], h1') || document.body;
        const box = target.getBoundingClientRect();
        return [Math.max(20, box.left + 20), Math.max(20, box.top + 12)];
      }).catch(() => null);
      if (point) await moveGhost(tabId, "move", point[0], point[1], ghost);
    }
    return { tabId, ...page, url: page.url ?? tab.url, title: page.title ?? tab.title };
  },

  /** Prompt 12J: back one page in the task's own tab. */
  async "agent.back"({ taskId, tabId }) {
    await ownedTab(tabId, taskId);
    await attach(tabId);
    const history = await cdp(tabId, "Page.getNavigationHistory");
    if (!history || history.currentIndex <= 0) throw failure("no_history", "There's no page to go back to.");
    await cdp(tabId, "Page.navigateToHistoryEntry", { entryId: history.entries[history.currentIndex - 1].id });
    await sleep(300);
    await loaded(tabId, 10000);
    const current = await chrome.tabs.get(tabId);
    return { tabId, url: current.url, title: current.title };
  },

  /**
   * Prompt 12J phase 3: puts text into the main box of one of the user's tabs ("paste it in the chat").
   * Inserting is reversible and the user asked for it; nothing is ever submitted (no Enter, no click).
   * The tab comes forward so the user sees it; the debugger detaches right after.
   */
  async "tabs.insertText"({ tabId, text = "" }) {
    if (!Number.isInteger(tabId)) throw failure("no_tab", "Which tab?");
    if (!text) throw failure("no_text", "Nothing to insert.");
    const tab = await chrome.tabs.get(tabId);
    if (!/^https?:/.test(tab.url ?? "")) throw failure("unsupported_page", OFF_LIMITS_MESSAGE);
    await chrome.tabs.update(tabId, { active: true });
    await chrome.windows.update(tab.windowId, { focused: true }).catch(() => {});
    const wasAttached = attached.has(tabId);
    await attach(tabId);
    try {
      const composer = await inPage(tabId, focusComposerInPage);
      if (!composer) throw failure("no_input", "That page has no text box to put it in.");
      await cdp(tabId, "Input.insertText", { text });
      await sleep(150);
      const after = await inPage(tabId, composerTextInPage);
      const inserted = String(after ?? "").includes(text.slice(0, Math.min(40, text.length)).trim());
      return { tabId, inserted, field: composer.tag, url: tab.url, title: tab.title };
    } finally {
      if (!wasAttached && !owners.has(tabId)) {
        await chrome.debugger.detach({ tabId }).catch(() => {});
        attached.delete(tabId);
      }
    }
  },

  /** A small picture of the tab for Luno's preview: no page read, no text recognition. */
  async "agent.thumbnail"({ taskId, tabId, scale = 0.4 }) {
    await ownedTab(tabId, taskId);
    await attach(tabId);
    const viewport = (await inPage(tabId, rectsInPage, [[]]).catch(() => null))?.viewport ?? [1280, 800];
    const shot = await Promise.race([
      cdp(tabId, "Page.captureScreenshot", { format: "jpeg", quality: 50, optimizeForSpeed: true,
                                             clip: { x: 0, y: 0, width: viewport[0], height: viewport[1], scale } }).catch(() => null),
      sleep(1500).then(() => null),
    ]);
    return { tabId, image: shot?.data ?? null };
  },

  /** Ends the task's hold on the tab: the ghost goes, the debugger detaches; the tab stays for the user. */
  async "agent.release"({ taskId, tabId, close = false }) {
    if (!Number.isInteger(tabId) || owners.get(tabId) !== taskId) return { tabId, released: false };
    await inPage(tabId, ghostInPage, ["remove", 0, 0, "", ""]).catch(() => {});
    if (attached.has(tabId)) await chrome.debugger.detach({ tabId }).catch(() => {});
    attached.delete(tabId);
    owners.delete(tabId);
    if (close) await chrome.tabs.remove(tabId).catch(() => {});
    return { tabId, released: true };
  },

  /** Brings the task's tab forward: only when the user clicks Luno's preview. */
  async "agent.activate"({ tabId }) {
    const tab = await chrome.tabs.update(tabId, { active: true });
    await chrome.windows.update(tab.windowId, { focused: true });
    return { tabId };
  },
};
