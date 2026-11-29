/**
 * App connections through Composio (REST v3.1). COMPOSIO_API_KEY never leaves
 * the Worker: the app sees connection status and Connect Links, and agents
 * reach their tools through this Worker's /mcp relay with the user's own
 * Supabase token.
 *
 *   GET    /connections                 → status of each supported app
 *   POST   /connections/:app/connect    → { redirect_url } (Composio Connect Link)
 *   DELETE /connections/:app            → disconnects (deletes the connected account)
 *   GET    /connections/callback        → page Composio returns to; hands back to luno://
 *   ALL    /mcp                         → streamable-HTTP MCP relay to the user's session
 *
 * Composio user ids are "luno:<supabase user id>", derived from the verified
 * token only: never from anything the client sends.
 */

import type { AuthenticatedUser, Env } from "./env";
import { HttpError, jsonResponse, requireSecret } from "./http";

/** The apps Luno offers, by Composio toolkit slug. */
export const SUPPORTED_APPS: Record<string, string> = {
  gmail: "Gmail",
  googlecalendar: "Google Calendar",
  notion: "Notion",
  github: "GitHub",
  linear: "Linear",
};

interface ComposioSession {
  sessionId: string;
  mcpUrl: string;
  expiresAt: number;
}

/** Sessions are reused within an isolate for a few minutes. */
const sessionCache = new Map<string, ComposioSession>();
const SESSION_REUSE_MS = 10 * 60 * 1000;

function baseUrl(env: Env): string {
  return (env.COMPOSIO_BASE_URL || "https://backend.composio.dev/api/v3.1").replace(/\/+$/, "");
}

export function composioUserId(user: AuthenticatedUser): string {
  return `luno:${user.userId}`;
}

async function composio(env: Env, path: string, init: RequestInit = {}): Promise<Response> {
  const apiKey = requireSecret(env.COMPOSIO_API_KEY, "COMPOSIO_API_KEY");
  const headers = new Headers(init.headers);
  headers.set("x-api-key", apiKey);
  if (init.body) headers.set("content-type", "application/json");
  return fetch(`${baseUrl(env)}${path}`, { ...init, headers });
}

async function composioJson<T>(env: Env, path: string, init: RequestInit = {}): Promise<T> {
  const response = await composio(env, path, init);
  if (!response.ok) {
    const detail = await response.text().catch(() => "");
    throw new HttpError(502, "composio_error", `Composio answered HTTP ${response.status}. ${detail.slice(0, 200)}`);
  }
  return (await response.json()) as T;
}

/** One tool-router session per user, scoped to Luno's apps, connections managed by Luno's UI. */
export async function sessionFor(env: Env, user: AuthenticatedUser): Promise<ComposioSession> {
  const key = composioUserId(user);
  const cached = sessionCache.get(key);
  if (cached && cached.expiresAt > Date.now()) return cached;
  const created = await composioJson<{ session_id?: string; mcp?: { url?: string } }>(env, "/tool_router/session", {
    method: "POST",
    body: JSON.stringify({
      user_id: key,
      toolkits: { enable: Object.keys(SUPPORTED_APPS) },
      // Luno's Settings page connects apps; agents don't send Connect Links.
      manage_connections: { enable: false },
    }),
  });
  if (!created.session_id || !created.mcp?.url) {
    throw new HttpError(502, "composio_error", "Composio returned no session or MCP URL.");
  }
  const session = { sessionId: created.session_id, mcpUrl: created.mcp.url, expiresAt: Date.now() + SESSION_REUSE_MS };
  sessionCache.set(key, session);
  return session;
}

interface ToolkitItem {
  slug?: string;
  name?: string;
  connected_account?: { id?: string; status?: string } | null;
}

async function toolkitStatus(env: Env, user: AuthenticatedUser): Promise<ToolkitItem[]> {
  const session = await sessionFor(env, user);
  const slugs = Object.keys(SUPPORTED_APPS).join(",");
  const listing = await composioJson<{ items?: ToolkitItem[] }>(
    env, `/tool_router/session/${encodeURIComponent(session.sessionId)}/toolkits?toolkits=${slugs}`);
  return listing.items ?? [];
}

export async function handleListConnections(_request: Request, env: Env, user: AuthenticatedUser): Promise<Response> {
  const items = await toolkitStatus(env, user);
  const apps = Object.entries(SUPPORTED_APPS).map(([slug, name]) => {
    const item = items.find((candidate) => candidate.slug?.toLowerCase() === slug);
    const status = item?.connected_account?.status ?? null;
    return { app: slug, name, connected: status === "ACTIVE", status };
  });
  return jsonResponse({ apps });
}

function requireSupportedApp(app: string): string {
  if (!SUPPORTED_APPS[app]) throw new HttpError(404, "unknown_app", `Luno doesn't connect ${app}.`);
  return app;
}

export async function handleConnect(request: Request, env: Env, user: AuthenticatedUser, app: string): Promise<Response> {
  requireSupportedApp(app);
  const session = await sessionFor(env, user);
  const callback = new URL("/connections/callback", request.url);
  callback.searchParams.set("app", app);
  const link = await composioJson<{ redirect_url?: string }>(env, `/tool_router/session/${encodeURIComponent(session.sessionId)}/link`, {
    method: "POST",
    body: JSON.stringify({ toolkit: app, callback_url: callback.toString() }),
  });
  if (!link.redirect_url?.startsWith("https://")) throw new HttpError(502, "composio_error", "Composio returned no Connect Link.");
  return jsonResponse({ app, redirect_url: link.redirect_url });
}

export async function handleDisconnect(_request: Request, env: Env, user: AuthenticatedUser, app: string): Promise<Response> {
  requireSupportedApp(app);
  // The account id comes from this user's own session listing, so a user can
  // only ever delete their own connection.
  const item = (await toolkitStatus(env, user)).find((candidate) => candidate.slug?.toLowerCase() === app);
  const accountId = item?.connected_account?.id;
  if (!accountId) return jsonResponse({ app, disconnected: false, reason: "not_connected" });
  const response = await composio(env, `/connected_accounts/${encodeURIComponent(accountId)}`, { method: "DELETE" });
  if (!response.ok && response.status !== 404) {
    throw new HttpError(502, "composio_error", `Composio couldn't disconnect ${app} (HTTP ${response.status}).`);
  }
  return jsonResponse({ app, disconnected: true });
}

/** Public: Composio sends the browser here after the user finishes connecting. */
export function handleConnectCallback(request: Request): Response {
  const url = new URL(request.url);
  const app = SUPPORTED_APPS[url.searchParams.get("app") ?? ""] ?? "the app";
  const ok = url.searchParams.get("status") !== "failed";
  const message = ok ? `${app} is connected to Luno.` : `Connecting ${app} didn't finish.`;
  const page = `<!doctype html><meta charset="utf-8"><title>Luno</title>
<style>body{font:17px -apple-system,sans-serif;display:grid;place-items:center;height:90vh;color:#222}</style>
<p>${message} You can close this tab and go back to Luno.</p>
<script>location.href = "luno://connections/callback";</script>`;
  return new Response(page, { headers: { "content-type": "text/html; charset=utf-8" } });
}

const FORWARDED_REQUEST_HEADERS = ["content-type", "accept", "mcp-session-id", "mcp-protocol-version", "last-event-id"];
const FORWARDED_RESPONSE_HEADERS = ["content-type", "mcp-session-id", "cache-control"];

/**
 * Relays MCP streamable HTTP (POST JSON-RPC, GET event stream, DELETE
 * session) to this user's Composio session, adding the API key. Responses,
 * including server-sent events, stream straight through.
 */
export async function handleMcp(request: Request, env: Env, user: AuthenticatedUser): Promise<Response> {
  if (!["GET", "POST", "DELETE"].includes(request.method)) throw new HttpError(405, "method_not_allowed", "MCP uses GET, POST or DELETE.");
  const session = await sessionFor(env, user);
  const headers = new Headers({ "x-api-key": requireSecret(env.COMPOSIO_API_KEY, "COMPOSIO_API_KEY") });
  for (const name of FORWARDED_REQUEST_HEADERS) {
    const value = request.headers.get(name);
    if (value) headers.set(name, value);
  }
  const upstream = await fetch(session.mcpUrl, {
    method: request.method,
    headers,
    body: request.method === "POST" ? request.body : undefined,
  });
  const responseHeaders = new Headers();
  for (const name of FORWARDED_RESPONSE_HEADERS) {
    const value = upstream.headers.get(name);
    if (value) responseHeaders.set(name, value);
  }
  return new Response(upstream.body, { status: upstream.status, headers: responseHeaders });
}
