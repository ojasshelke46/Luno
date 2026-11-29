/**
 * Routines: scheduled agent jobs, stored in Supabase's `routines` table and
 * run on the Mac by Luno's scheduler. Every query uses the signed-in user's
 * own token, so row level security limits each user to their own routines.
 *
 *   GET    /routines        → { routines: [...] }
 *   POST   /routines        → creates one; body { title, instructions, schedule_cron, timezone?, enabled? }
 *   PATCH  /routines/:id    → updates any of those fields, or last_run_at / next_run_at
 *   DELETE /routines/:id
 */

import type { AuthenticatedUser, Env } from "./env";
import { HttpError, jsonResponse, readJsonBody, requireSecret } from "./http";

const COLUMNS = "id,title,instructions,schedule_cron,timezone,enabled,last_run_at,next_run_at,created_at,updated_at";
const EDITABLE = ["title", "instructions", "schedule_cron", "timezone", "enabled", "last_run_at", "next_run_at"] as const;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/** Five cron fields of digits, *, commas, ranges and steps. */
const CRON = /^\s*([\d*,/-]+\s+){4}[\d*,/-]+\s*$/;

function supabase(env: Env, user: AuthenticatedUser, path: string, init: RequestInit = {}): Promise<Response> {
  const url = requireSecret(env.SUPABASE_URL, "SUPABASE_URL").replace(/\/+$/, "");
  const headers = new Headers(init.headers);
  headers.set("apikey", requireSecret(env.SUPABASE_PUBLISHABLE_KEY, "SUPABASE_PUBLISHABLE_KEY"));
  headers.set("authorization", `Bearer ${user.accessToken}`);
  if (init.body) headers.set("content-type", "application/json");
  return fetch(`${url}/rest/v1/${path}`, { ...init, headers });
}

async function rows(response: Response, action: string): Promise<unknown[]> {
  if (!response.ok) {
    const detail = await response.text().catch(() => "");
    throw new HttpError(response.status === 400 ? 400 : 502, "routines_failed", `Supabase couldn't ${action} (HTTP ${response.status}). ${detail.slice(0, 200)}`);
  }
  return (await response.json()) as unknown[];
}

/** Only known columns, with values checked before Supabase sees them. */
function cleanFields(body: Record<string, unknown>, creating: boolean): Record<string, unknown> {
  const fields: Record<string, unknown> = {};
  for (const key of EDITABLE) {
    if (body[key] !== undefined) fields[key] = body[key];
  }
  if (creating && (typeof fields.title !== "string" || typeof fields.schedule_cron !== "string")) {
    throw new HttpError(400, "invalid_request", "title and schedule_cron are required.");
  }
  if (fields.schedule_cron !== undefined && (typeof fields.schedule_cron !== "string" || !CRON.test(fields.schedule_cron))) {
    throw new HttpError(400, "invalid_schedule", "schedule_cron must have five cron fields, like \"0 9 * * *\".");
  }
  if (fields.enabled !== undefined && typeof fields.enabled !== "boolean") {
    throw new HttpError(400, "invalid_request", "enabled must be true or false.");
  }
  return fields;
}

export async function handleRoutines(request: Request, env: Env, user: AuthenticatedUser, id: string | null): Promise<Response> {
  if (id !== null && !UUID.test(id)) throw new HttpError(404, "not_found", "No such routine.");
  if (id === null && request.method === "GET") {
    const list = await rows(await supabase(env, user, `routines?select=${COLUMNS}&order=created_at.asc`), "list routines");
    return jsonResponse({ routines: list });
  }
  if (id === null && request.method === "POST") {
    const fields = cleanFields(await readJsonBody<Record<string, unknown>>(request), true);
    const created = await rows(await supabase(env, user, `routines?select=${COLUMNS}`, {
      method: "POST",
      headers: { prefer: "return=representation" },
      body: JSON.stringify({ ...fields, user_id: user.userId }),
    }), "create the routine");
    return jsonResponse({ routine: created[0] ?? null }, 201);
  }
  if (id !== null && request.method === "PATCH") {
    const fields = cleanFields(await readJsonBody<Record<string, unknown>>(request), false);
    const updated = await rows(await supabase(env, user, `routines?id=eq.${id}&select=${COLUMNS}`, {
      method: "PATCH",
      headers: { prefer: "return=representation" },
      body: JSON.stringify(fields),
    }), "update the routine");
    if (updated.length === 0) throw new HttpError(404, "not_found", "No such routine.");
    return jsonResponse({ routine: updated[0] });
  }
  if (id !== null && request.method === "DELETE") {
    const deleted = await rows(await supabase(env, user, `routines?id=eq.${id}&select=id`, {
      method: "DELETE",
      headers: { prefer: "return=representation" },
    }), "delete the routine");
    if (deleted.length === 0) throw new HttpError(404, "not_found", "No such routine.");
    return jsonResponse({ deleted: id });
  }
  throw new HttpError(405, "method_not_allowed", "Use GET or POST on /routines, PATCH or DELETE on /routines/:id.");
}
