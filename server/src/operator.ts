import { z } from "zod";
import { normalizeTerm } from "./chat-filter";
import type { Env } from "./env";
import { forgetPictures } from "./pictures";
import { safeEqual } from "./tokens";

const SEVERE = ["child_safety", "violence"];
const reason = z.object({ note: z.string().trim().min(1).max(500) });
const suspension = reason.extend({ suspended: z.boolean() });
const flag = reason.extend({ enabled: z.boolean() });
const FLAGS = ["rooms", "calls", "streaming", "websites"];

/** True only when an operator key is configured and matches. */
export function isOperator(request: Request, env: Env): boolean {
  const given = request.headers.get("authorization")?.replace(/^Bearer /, "") ?? "";
  return (env.OPERATOR_KEY?.length ?? 0) >= 32 && safeEqual(given, env.OPERATOR_KEY!);
}

/** Tells the operators about a report that cannot wait. Contains no message text. */
export async function alertIfSevere(env: Env, id: string, category: string): Promise<void> {
  if (!SEVERE.includes(category)) return;
  console.error("severe_report", id, category);
  if (!env.ALERT_WEBHOOK) return;
  try {
    await fetch(env.ALERT_WEBHOOK, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ text: `Severe report ${id} (${category}) needs review.` }),
      signal: AbortSignal.timeout(5000),
    });
  } catch {
    console.error("alert_failed", id);
  }
}

export async function operatorApi(request: Request, env: Env, path: string): Promise<Response | null> {
  const done = () => new Response(null, { status: 204 });
  const read = async <T>(schema: z.ZodType<T>): Promise<T> => schema.parse(await request.json());
  const log = (action: string, target: string, note: string) =>
    env.DB.prepare("INSERT INTO operator_log (at, action, target, note) VALUES (?, ?, ?, ?)").bind(
      Date.now(),
      action,
      target,
      note,
    );
  const room = (id: string) => env.ROOM.get(env.ROOM.idFromName(id));
  const [area, id, verb] = path.split("/").slice(3) as [string, string?, string?];

  if (request.method === "GET" && area === "reports" && !id) {
    const { results } = await env.DB.prepare(
      `SELECT * FROM reports WHERE status = 'open'
       ORDER BY category IN (${SEVERE.map(() => "?").join(", ")}) DESC, created_at LIMIT 100`,
    )
      .bind(...SEVERE)
      .all();
    return Response.json({ reports: results });
  }
  if (request.method === "GET" && area === "log" && !id) {
    const { results } = await env.DB.prepare("SELECT * FROM operator_log ORDER BY id DESC LIMIT 200").all();
    return Response.json({ log: results });
  }
  if (!id || request.method !== "POST") return null;

  if (area === "reports" && verb === "resolve") {
    const { note } = await read(reason);
    await env.DB.batch([
      env.DB.prepare("UPDATE reports SET status = 'resolved' WHERE id = ?").bind(id),
      // Pictures kept only as evidence are no longer needed.
      env.DB.prepare(
        `DELETE FROM pictures WHERE id = (SELECT picture FROM reports WHERE id = ?)
         AND id NOT IN (SELECT picture FROM users WHERE picture IS NOT NULL)
         AND id NOT IN (SELECT picture FROM reports WHERE picture IS NOT NULL AND status = 'open')`,
      ).bind(id),
      log("report.resolve", id, note),
    ]);
    return done();
  }
  if (area === "users" && verb === "suspend") {
    const { suspended, note } = await read(suspension);
    await env.DB.batch([
      env.DB.prepare("UPDATE users SET suspended = ? WHERE id = ?").bind(suspended ? 1 : 0, id),
      log(suspended ? "user.suspend" : "user.restore", id, note),
    ]);
    if (suspended) {
      const { results } = await env.DB.prepare("SELECT room_id FROM memberships WHERE user_id = ?")
        .bind(id)
        .all<{ room_id: string }>();
      await Promise.all(results.map((r) => room(r.room_id).eject(id)));
    }
    return done();
  }
  if (area === "users" && verb === "remove-picture") {
    const { note } = await read(reason);
    await env.DB.batch([
      env.DB.prepare("UPDATE users SET picture = NULL WHERE id = ?").bind(id),
      ...forgetPictures(env, id),
      log("user.remove-picture", id, note),
    ]);
    return done();
  }
  if (area === "rooms" && verb === "close") {
    const { note } = await read(reason);
    await log("room.close", id, note).run();
    await room(id).close();
    return done();
  }
  if (area === "flags" && FLAGS.includes(id)) {
    const { enabled, note } = await read(flag);
    await env.DB.batch([
      env.DB.prepare(
        "INSERT INTO flags (key, enabled) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET enabled = excluded.enabled",
      ).bind(id, enabled ? 1 : 0),
      log(enabled ? "flag.on" : "flag.off", id, note),
    ]);
    return done();
  }
  if (area === "terms") {
    const { enabled, note } = await read(flag);
    const term = normalizeTerm(decodeURIComponent(id));
    await env.DB.batch([
      env.DB.prepare(
        enabled ? "INSERT OR IGNORE INTO blocked_terms (term) VALUES (?)" : "DELETE FROM blocked_terms WHERE term = ?",
      ).bind(term),
      log(enabled ? "term.block" : "term.allow", term, note),
    ]);
    return done();
  }
  return null;
}
