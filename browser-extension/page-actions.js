// Runs inside a web page through chrome.scripting.executeScript, so it must be
// one self-contained function: Chrome serializes only its source. Luno also
// injects this same file into WebKit for tests.
//
// lunoPage(action, args) → plain JSON result, or { error: { code, message } }.
//   read     { maxChars }           → { url, title, text, truncated, elements: [{ ref, role, label, ... }] }
//   describe { ref }                → { ref, role, label, url, submit?: { search, button } }
//   click    { ref }                → { clicked: label }
//   type     { ref, text, clear, submit } → { typed: label }
//   fill     { fields: [{ ref, value }] } → { filled: [labels] }
//   scroll   { direction: "down" | "up" | "top" | "bottom" } → { scrollY }
//
// Passwords are always left to the user: typing into a password, one-time
// code or card security field returns error "password_field", and page text
// never includes what such a field contains.

export function lunoPage(action, args) {
  args = args || {};
  const INTERACTIVE = [
    "a[href]", "button", "input:not([type=hidden])", "select", "textarea", "summary",
    "[role=button]", "[role=link]", "[role=checkbox]", "[role=radio]", "[role=tab]", "[role=menuitem]",
    "[role=option]", "[role=switch]", "[role=textbox]", "[role=searchbox]", "[role=combobox]", "[contenteditable=''], [contenteditable=true]",
    // Chat lists and grids (WhatsApp Web, Gmail): rows people click.
    "[role=listitem][tabindex]", "[role=row][tabindex]", "[role=gridcell][tabindex]", "[tabindex='0'][aria-label]",
  ].join(",");
  const SECRET_HINT = /pass(word|code|phrase)?|pwd|passwd|\bpin\b|otp|one.?time|verification.?code|cvv|cvc|csc|security.?code/i;

  const clean = (value, limit = 120) => (value || "").replace(/\s+/g, " ").trim().slice(0, limit);

  function isSecret(element) {
    if (!(element instanceof HTMLInputElement)) return false;
    const type = (element.type || "text").toLowerCase();
    if (type === "password") return true;
    if (/password|one-time-code|cc-csc/i.test(element.autocomplete || "")) return true;
    if (!["text", "tel", "number", "search", ""].includes(type)) return false;
    const hints = [element.name, element.id, element.placeholder, element.getAttribute("aria-label"), labelFor(element)].join(" ");
    return SECRET_HINT.test(hints);
  }

  function labelFor(element) {
    const labelled = element.getAttribute("aria-labelledby");
    if (labelled) {
      const text = labelled.split(/\s+/).map((id) => document.getElementById(id)?.innerText || "").join(" ");
      if (clean(text)) return clean(text);
    }
    if (element.getAttribute("aria-label")) return clean(element.getAttribute("aria-label"));
    if (element.labels && element.labels.length) return clean(Array.from(element.labels).map((label) => label.innerText).join(" "));
    if (element.placeholder) return clean(element.placeholder);
    if (element.title) return clean(element.title);
    const own = clean(element.innerText || element.value || element.alt || "");
    if (own) return own;
    const image = element.querySelector && element.querySelector("img[alt]");
    if (image) return clean(image.alt);
    return clean(element.name || element.id || "");
  }

  function roleOf(element) {
    const explicit = element.getAttribute("role");
    if (explicit) return explicit;
    const tag = element.tagName.toLowerCase();
    if (tag === "a") return "link";
    if (tag === "input") return { checkbox: "checkbox", radio: "radio", submit: "button", button: "button", reset: "button" }[element.type] || "textbox";
    if (tag === "textarea") return "textbox";
    if (tag === "select") return "combobox";
    if (element.isContentEditable) return "textbox";
    return tag === "summary" ? "button" : tag;
  }

  function visible(element) {
    const rect = element.getBoundingClientRect();
    if (rect.width === 0 && rect.height === 0) return false;
    const style = getComputedStyle(element);
    return style.visibility !== "hidden" && style.display !== "none" && !element.closest("[aria-hidden=true]");
  }

  function find(ref) {
    return typeof ref === "string" && /^e\d+$/.test(ref) ? document.querySelector(`[data-luno-ref="${ref}"]`) : null;
  }

  function missing(ref) {
    return { error: { code: "not_found", message: `No element ${ref} on this page. Read the page again to get current refs.` } };
  }

  function secretRefusal(element) {
    return { error: { code: "password_field", message: `"${labelFor(element) || "This field"}" is a password or security code field. Luno never types those: ask the user to type it.` } };
  }

  function describe(element) {
    const item = { ref: element.dataset.lunoRef, role: roleOf(element), label: labelFor(element) };
    if (element instanceof HTMLInputElement || element instanceof HTMLTextAreaElement || element instanceof HTMLSelectElement) {
      if (element.type && !["text", "textarea", "select-one"].includes(element.type)) item.type = element.type;
      if (isSecret(element)) item.secret = true;
      else if (element.type === "checkbox" || element.type === "radio") item.checked = element.checked;
      else if (element.value) item.value = clean(element.value, 200);
      if (element.required) item.required = true;
      if (element.disabled) item.disabled = true;
      if (element instanceof HTMLSelectElement) item.options = Array.from(element.options).slice(0, 30).map((option) => clean(option.text, 60));
    }
    if (element.isContentEditable) {
      const typed = clean(element.innerText, 400);
      if (typed) item.value = typed;
    }
    if (element instanceof HTMLAnchorElement && element.href) item.href = element.href.slice(0, 300);
    return item;
  }

  /** Sets a value the way typing would, so frameworks (React, Vue) see it. */
  function setValue(element, text, clear) {
    element.focus();
    if (element.isContentEditable) {
      if (clear) element.textContent = "";
      document.execCommand("insertText", false, text);
      return;
    }
    if (element instanceof HTMLSelectElement) {
      const option = Array.from(element.options).find((candidate) => clean(candidate.text).toLowerCase() === clean(text).toLowerCase() || candidate.value === text);
      if (option) element.value = option.value;
    } else {
      const prototype = element instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      const setter = Object.getOwnPropertyDescriptor(prototype, "value").set;
      setter.call(element, (clear === false ? element.value : "") + text);
    }
    element.dispatchEvent(new Event("input", { bubbles: true }));
    element.dispatchEvent(new Event("change", { bubbles: true }));
  }

  if (action === "read") {
    let counter = Number(document.documentElement.dataset.lunoRefCounter || 0);
    const elements = [];
    for (const element of document.querySelectorAll(INTERACTIVE)) {
      if (!visible(element)) continue;
      if (!element.dataset.lunoRef) element.dataset.lunoRef = `e${++counter}`;
      elements.push(describe(element));
      if (elements.length >= 400) break;
    }
    document.documentElement.dataset.lunoRefCounter = String(counter);
    const maxChars = Math.min(Math.max(Number(args.maxChars) || 20000, 1000), 60000);
    // innerText never contains what's typed into inputs, so passwords can't leak through it.
    const text = (document.body ? document.body.innerText : "").replace(/[ \t]+\n/g, "\n").replace(/\n{3,}/g, "\n\n").trim();
    return { url: location.href, title: document.title, text: text.slice(0, maxChars), truncated: text.length > maxChars, elements };
  }

  if (action === "scroll") {
    const amount = window.innerHeight * 0.8;
    if (args.direction === "top") window.scrollTo(0, 0);
    else if (args.direction === "bottom") window.scrollTo(0, document.body.scrollHeight);
    else window.scrollBy(0, args.direction === "up" ? -amount : amount);
    return { scrollY: Math.round(window.scrollY) };
  }

  if (action === "fill") {
    const fields = Array.isArray(args.fields) ? args.fields : [];
    // Check every field before changing any, so a refusal leaves the form untouched.
    for (const field of fields) {
      const element = find(field.ref);
      if (!element) return missing(field.ref);
      if (isSecret(element)) return secretRefusal(element);
    }
    const filled = [];
    for (const field of fields) {
      const element = find(field.ref);
      if (element instanceof HTMLInputElement && (element.type === "checkbox" || element.type === "radio")) {
        const wanted = field.value === true || /^(true|yes|on|checked)$/i.test(String(field.value));
        if (element.checked !== wanted) element.click();
      } else {
        setValue(element, String(field.value ?? ""), true);
      }
      filled.push(labelFor(element));
    }
    return { filled };
  }

  const element = find(args.ref);
  if (!element) return missing(args.ref);

  if (action === "describe") {
    const item = { ...describe(element), url: location.href };
    // For typing with submit: Luno lets search boxes submit freely and asks
    // the user before any other form is sent.
    if (item.role === "textbox" || item.role === "combobox") {
      const form = element.form || element.closest("form");
      const search = element.type === "search" || element.getAttribute("role") === "searchbox"
        || /^(q|query|search|search_query|s|k|keywords?)$/i.test(element.name || "")
        || !!element.closest("[role=search]")
        || (!!form && /search/i.test(form.getAttribute("action") || ""));
      const button = form ? form.querySelector("button[type=submit], button:not([type]), input[type=submit]") : null;
      item.submit = { search, button: button ? labelFor(button) : "" };
    }
    return item;
  }

  if (action === "click") {
    element.scrollIntoView({ block: "center", inline: "center" });
    const label = labelFor(element);
    element.click();
    return { clicked: label };
  }

  if (action === "type") {
    if (isSecret(element)) return secretRefusal(element);
    setValue(element, String(args.text ?? ""), args.clear !== false);
    if (args.submit) {
      element.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", code: "Enter", keyCode: 13, bubbles: true }));
      if (element.form) element.form.requestSubmit ? element.form.requestSubmit() : element.form.submit();
    }
    return { typed: labelFor(element) };
  }

  return { error: { code: "unknown_action", message: `Unknown page action ${action}` } };
}
