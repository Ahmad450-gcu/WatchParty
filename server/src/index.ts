import { z } from "zod";
import { MAX_MEDIA_BYTES, MEDIA_LIMITS, sniff } from "./media";
import type { Env } from "./env";
import { callToken } from "./livekit";
import { alertIfSevere, isOperator, operatorApi } from "./operator";
import { invitePage, missingInvitePage, youtubePlayerPage } from "./pages";
import { MAX_PICTURE_BYTES, forgetPictures, isJpeg, savePicture, servePicture } from "./pictures";
import type { Credential } from "./room";
import { normalizeCode, randomId, signSession, signTicket, verifySession, verifyTicket } from "./tokens";

export { Room } from "./room";

class HttpError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
  ) {
    super(code);
  }
}

interface User {
  id: string;
  name: string;
  picture: string | null;
}

const displayName = z
  .string()
  .transform((s) => s.replace(/[\p{C}\u202A-\u202E\u2066-\u2069]/gu, "").trim())
  .pipe(z.string().min(1).max(32));

const newSession = z.object({ name: displayName, acceptedTerms: z.literal(true), oldEnough: z.literal(true) });
const profile = z.object({ name: displayName });
const newRoom = z.object({ name: z.string().trim().min(1).max(60) });
const joinRequest = z.union([
  z.object({ invite: z.string().max(100) }),
  z.object({ code: z.string().max(20) }),
  z.object({ roomId: z.string().max(64) }),
]);
const report = z.object({
  roomId: z.string().max(64),
  userId: z.string().max(64),
  messageId: z.string().max(64).optional(),
  category: z.enum(["harassment", "hate", "sexual", "child_safety", "violence", "spam", "other"]),
  detail: z.string().trim().max(1000).default(""),
});

async function body<T>(request: Request, schema: z.ZodType<T>): Promise<T> {
  const text = await request.text();
  if (text.length > 16_384) throw new HttpError(413, "too_large");
  let json: unknown;
  try {
    json = JSON.parse(text);
  } catch {
    throw new HttpError(400, "invalid");
  }
  const parsed = schema.safeParse(json);
  if (!parsed.success) throw new HttpError(400, "invalid");
  return parsed.data;
}

async function requireUser(request: Request, env: Env): Promise<User> {
  const token = request.headers.get("authorization")?.replace(/^Bearer /, "");
  const id = token ? await verifySession(token, env.TOKEN_SECRET) : null;
  const row = id
    ? await env.DB.prepare("SELECT id, name, picture, suspended FROM users WHERE id = ?")
        .bind(id)
        .first<User & { suspended: number }>()
    : null;
  if (!row) throw new HttpError(401, "signed_out");
  if (row.suspended) throw new HttpError(403, "suspended");
  return { id: row.id, name: row.name, picture: row.picture };
}

async function limit(limiter: RateLimit, key: string): Promise<void> {
  if (!(await limiter.limit({ key })).success) throw new HttpError(429, "rate_limited");
}

const address = (request: Request) => request.headers.get("cf-connecting-ip") ?? "local";
const room = (env: Env, id: string) => env.ROOM.get(env.ROOM.idFromName(id));

function parseInvite(value: string): { roomId: string; secret: string } | null {
  const match = /^([\w-]{22})\.([\w-]{22})$/.exec(value);
  return match ? { roomId: match[1]!, secret: match[2]! } : null;
}

async function flags(env: Env): Promise<Record<string, boolean>> {
  const { results } = await env.DB.prepare("SELECT key, enabled FROM flags").all<{ key: string; enabled: number }>();
  return Object.fromEntries(results.map((r) => [r.key, r.enabled === 1]));
}

async function api(request: Request, env: Env, path: string): Promise<Response> {
  const route = `${request.method} ${path}`;

  if (route === "GET /v1/config") {
    const app = { version: env.APP_VERSION, download: env.DOWNLOAD_URL };
    return Response.json({ flags: await flags(env), ...app }, { headers: { "cache-control": "public, max-age=60" } });
  }

  if (route === "POST /v1/session") {
    await limit(env.LIMIT_WRITE, `session:${address(request)}`);
    const { name } = await body(request, newSession);
    const id = randomId();
    const now = Date.now();
    await env.DB.prepare("INSERT INTO users (id, name, created_at, terms_at) VALUES (?, ?, ?, ?)")
      .bind(id, name, now, now)
      .run();
    return Response.json({ user: { id, name }, token: await signSession(id, env.TOKEN_SECRET) }, { status: 201 });
  }

  if (path.startsWith("/v1/operator/")) {
    await limit(env.LIMIT_JOIN, `operator:${address(request)}`);
    // Looks like any unknown address to everyone else.
    const response = isOperator(request, env) ? await operatorApi(request, env, path) : null;
    if (!response) throw new HttpError(404, "not_found");
    return response;
  }

  // Ids cannot be guessed, and pictures load without a session like any image.
  const picture = /^\/v1\/pictures\/([\w-]{22})$/.exec(path);
  if (picture && request.method === "GET") {
    const response = await servePicture(env, picture[1]!);
    if (!response) throw new HttpError(404, "not_found");
    return response;
  }

  const user = await requireUser(request, env);

  if (route === "PUT /v1/me/picture") {
    await limit(env.LIMIT_WRITE, `picture:${user.id}`);
    if (Number(request.headers.get("content-length") ?? 0) > MAX_PICTURE_BYTES) throw new HttpError(413, "too_large");
    const bytes = new Uint8Array(await request.arrayBuffer());
    if (bytes.length > MAX_PICTURE_BYTES) throw new HttpError(413, "too_large");
    if (!isJpeg(bytes)) throw new HttpError(400, "invalid");
    return Response.json({ picture: await savePicture(env, user.id, bytes) });
  }
  if (route === "DELETE /v1/me/picture") {
    await env.DB.batch([
      env.DB.prepare("UPDATE users SET picture = NULL WHERE id = ?").bind(user.id),
      ...forgetPictures(env, user.id),
    ]);
    return new Response(null, { status: 204 });
  }

  if (route === "GET /v1/me") return Response.json({ user });

  if (route === "PATCH /v1/me") {
    const { name } = await body(request, profile);
    await env.DB.prepare("UPDATE users SET name = ? WHERE id = ?").bind(name, user.id).run();
    return Response.json({ user: { id: user.id, name } });
  }

  if (route === "DELETE /v1/me") {
    const { results } = await env.DB.prepare("SELECT room_id FROM memberships WHERE user_id = ?")
      .bind(user.id)
      .all<{ room_id: string }>();
    await Promise.all(results.map((r) => room(env, r.room_id).eraseUser(user.id)));
    await env.DB.batch([
      env.DB.prepare("DELETE FROM memberships WHERE user_id = ?").bind(user.id),
      env.DB.prepare("DELETE FROM blocks WHERE user_id = ?1 OR blocked_id = ?1").bind(user.id),
      env.DB.prepare("DELETE FROM users WHERE id = ?").bind(user.id),
      ...forgetPictures(env, user.id),
    ]);
    return new Response(null, { status: 204 });
  }

  if (route === "GET /v1/rooms") {
    const { results } = await env.DB.prepare(
      "SELECT room_id AS id, room_name AS name, last_seen AS lastSeen, last_title AS lastTitle, last_thumbnail AS lastThumbnail FROM memberships WHERE user_id = ? ORDER BY last_seen DESC LIMIT 20",
    )
      .bind(user.id)
      .all();
    return Response.json({ rooms: results });
  }

  if (route === "POST /v1/rooms") {
    await limit(env.LIMIT_WRITE, `room:${user.id}`);
    if ((await flags(env)).rooms === false) throw new HttpError(503, "disabled");
    const { name } = await body(request, newRoom);
    const id = randomId();
    const invite = await room(env, id).create(id, name, user.id);
    return enter(env, user, id, name, invite, 201);
  }

  if (route === "POST /v1/join") {
    // Limited by person and by address, so codes cannot be guessed at scale.
    await limit(env.LIMIT_JOIN, `join:${user.id}`);
    await limit(env.LIMIT_JOIN, `join:${address(request)}`);
    const input = await body(request, joinRequest);
    let roomId: string | undefined;
    let credential: Credential;
    if ("invite" in input) {
      const parsed = parseInvite(input.invite);
      if (!parsed) throw new HttpError(404, "not_found");
      roomId = parsed.roomId;
      credential = { secret: parsed.secret };
    } else if ("code" in input) {
      const code = normalizeCode(input.code);
      const row = await env.DB.prepare("SELECT room_id FROM room_codes WHERE code = ?")
        .bind(code)
        .first<{ room_id: string }>();
      roomId = row?.room_id;
      credential = { code };
    } else {
      roomId = input.roomId;
      credential = { member: true };
    }
    if (!roomId) throw new HttpError(404, "not_found");
    const target = room(env, roomId);
    const joined = await target.join(user.id, credential);
    if (!joined.ok) throw new HttpError(joined.code === "not_found" ? 404 : 403, joined.code);
    await target.admit(user.id);
    return enter(env, user, roomId, joined.name);
  }

  const call = /^\/v1\/rooms\/([\w-]{22})\/call$/.exec(path);
  if (call && request.method === "POST") {
    if (!env.LIVEKIT_URL || (await flags(env)).calls === false) throw new HttpError(503, "disabled");
    if (!(await room(env, call[1]!).isPresent(user.id))) throw new HttpError(403, "not_allowed");
    return Response.json({ url: env.LIVEKIT_URL, token: await callToken(env, call[1]!, user) });
  }

  const upload = /^\/v1\/rooms\/([\w-]{22})\/media$/.exec(path);
  if (upload && request.method === "POST") {
    await limit(env.LIMIT_WRITE, `media:${user.id}`);
    if ((await flags(env)).chatMedia === false) throw new HttpError(503, "disabled");
    if (Number(request.headers.get("content-length") ?? 0) > MAX_MEDIA_BYTES) throw new HttpError(413, "too_large");
    const bytes = new Uint8Array(await request.arrayBuffer());
    const found = sniff(bytes);
    if (!found) throw new HttpError(400, "invalid");
    if (bytes.length > MEDIA_LIMITS[found.kind]) throw new HttpError(413, "too_large");
    const saved = await room(env, upload[1]!).addMedia(user.id, bytes);
    if (!saved) throw new HttpError(403, "not_allowed");
    return Response.json(saved, { status: 201 });
  }
  const attached = /^\/v1\/rooms\/([\w-]{22})\/media\/([\w-]{22})$/.exec(path);
  if (attached && request.method === "GET") {
    const file = await room(env, attached[1]!).getMedia(user.id, attached[2]!);
    if (!file) throw new HttpError(404, "not_found");
    return new Response(file.bytes, {
      headers: {
        "content-type": file.type,
        "cache-control": "private, max-age=604800, immutable",
        "x-content-type-options": "nosniff",
        "content-security-policy": "default-src 'none'",
      },
    });
  }

  if (route === "POST /v1/reports") {
    await limit(env.LIMIT_WRITE, `report:${user.id}`);
    const input = await body(request, report);
    const evidence = await room(env, input.roomId).evidence(user.id, input.messageId ?? null);
    if (!evidence.allowed) throw new HttpError(403, "not_allowed");
    const reportId = randomId();
    await env.DB.prepare(
      "INSERT INTO reports (id, reporter_id, room_id, target_id, message_text, category, detail, created_at, picture) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, (SELECT picture FROM users WHERE id = ?4))",
    )
      .bind(reportId, user.id, input.roomId, input.userId, evidence.text, input.category, input.detail, Date.now())
      .run();
    await alertIfSevere(env, reportId, input.category);
    return new Response(null, { status: 201 });
  }

  if (route === "GET /v1/blocks") {
    const { results } = await env.DB.prepare("SELECT blocked_id AS id FROM blocks WHERE user_id = ?")
      .bind(user.id)
      .all<{ id: string }>();
    return Response.json({ blocked: results.map((r) => r.id) });
  }

  const block = /^\/v1\/blocks\/([\w-]{22})$/.exec(path);
  if (block && request.method === "PUT") {
    if (block[1] === user.id) throw new HttpError(400, "invalid");
    await env.DB.prepare("INSERT OR IGNORE INTO blocks (user_id, blocked_id, created_at) VALUES (?, ?, ?)")
      .bind(user.id, block[1]!, Date.now())
      .run();
    return new Response(null, { status: 204 });
  }
  if (block && request.method === "DELETE") {
    await env.DB.prepare("DELETE FROM blocks WHERE user_id = ? AND blocked_id = ?").bind(user.id, block[1]!).run();
    return new Response(null, { status: 204 });
  }

  throw new HttpError(404, "not_found");
}

async function enter(
  env: Env,
  user: User,
  roomId: string,
  name: string,
  invite?: { secret: string; code: string },
  status = 200,
): Promise<Response> {
  await env.DB.prepare(
    "INSERT INTO memberships (user_id, room_id, room_name, last_seen, last_title, last_thumbnail) SELECT ?1, ?2, ?3, ?4, (SELECT last_title FROM memberships WHERE room_id = ?2 LIMIT 1), (SELECT last_thumbnail FROM memberships WHERE room_id = ?2 LIMIT 1) WHERE true ON CONFLICT (user_id, room_id) DO UPDATE SET room_name = excluded.room_name, last_seen = excluded.last_seen",
  )
    .bind(user.id, roomId, name, Date.now())
    .run();
  return Response.json(
    {
      room: { id: roomId, name },
      ticket: await signTicket(user.id, user.name, roomId, env.TOKEN_SECRET),
      ...(invite ? { inviteUrl: `${env.PUBLIC_URL}/j/${roomId}.${invite.secret}`, code: invite.code } : {}),
    },
    { status },
  );
}

async function handle(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  const path = url.pathname;

  const socket = /^\/v1\/rooms\/([\w-]{22})\/socket$/.exec(path);
  if (socket) {
    const ticket = await verifyTicket(url.searchParams.get("ticket") ?? "", socket[1]!, env.TOKEN_SECRET);
    if (!ticket) throw new HttpError(401, "signed_out");
    const headers = new Headers(request.headers);
    headers.set("x-user-id", ticket.userId);
    headers.set("x-user-name", encodeURIComponent(ticket.name));
    const row = await env.DB.prepare("SELECT picture FROM users WHERE id = ?")
      .bind(ticket.userId)
      .first<{ picture: string | null }>();
    headers.delete("x-user-picture");
    if (row?.picture) headers.set("x-user-picture", row.picture);
    return room(env, socket[1]!).fetch(new Request(request, { headers }));
  }

  if (path.startsWith("/v1/")) return api(request, env, path);
  if (request.method !== "GET") throw new HttpError(405, "invalid");

  if (path.startsWith("/j/")) {
    await limit(env.LIMIT_JOIN, `page:${address(request)}`);
    const token = path.slice(3);
    const invite = parseInvite(token);
    const preview = invite ? await room(env, invite.roomId).preview({ secret: invite.secret }) : null;
    return preview ? invitePage(token, preview, env.DOWNLOAD_URL) : missingInvitePage();
  }
  if (path === "/player/youtube") return youtubePlayerPage();
  if (path === "/.well-known/assetlinks.json") {
    if (!env.ANDROID_CERT) throw new HttpError(404, "not_found");
    return Response.json([
      {
        relation: ["delegate_permission/common.handle_all_urls"],
        target: { namespace: "android_app", package_name: "com.watchpartyapp.watchparty", sha256_cert_fingerprints: [env.ANDROID_CERT] },
      },
    ]);
  }
  if (path === "/health") return new Response("ok");
  throw new HttpError(404, "not_found");
}

export default {
  async fetch(request, env): Promise<Response> {
    try {
      return await handle(request, env);
    } catch (error) {
      if (error instanceof z.ZodError || error instanceof SyntaxError) {
        return Response.json({ error: "invalid" }, { status: 400 });
      }
      if (error instanceof HttpError) return Response.json({ error: error.code }, { status: error.status });
      // The path is left out because it can contain an invitation.
      console.error("unhandled", error instanceof Error ? error.stack : "unknown");
      return Response.json({ error: "internal" }, { status: 500 });
    }
  },
} satisfies ExportedHandler<Env>;
