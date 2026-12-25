import type { Env } from "./env";
import { randomId } from "./tokens";

/** The app sends a 256-pixel square, which stays far below this. */
export const MAX_PICTURE_BYTES = 80_000;

export const isJpeg = (bytes: Uint8Array) =>
  bytes.length > 100 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;

/** Deletes a person's unused pictures, except any that an open report refers to. */
export const forgetPictures = (env: Env, userId: string): D1PreparedStatement[] => [
  env.DB.prepare(
    `DELETE FROM pictures WHERE user_id = ?1
     AND id NOT IN (SELECT picture FROM users WHERE id = ?1 AND picture IS NOT NULL)
     AND id NOT IN (SELECT picture FROM reports WHERE picture IS NOT NULL AND status = 'open')`,
  ).bind(userId),
];

export async function savePicture(env: Env, userId: string, bytes: Uint8Array): Promise<string> {
  // A new id every time, so a picture can be cached for good.
  const id = randomId();
  await env.DB.batch([
    env.DB.prepare("INSERT INTO pictures (id, user_id, bytes, created_at) VALUES (?, ?, ?, ?)").bind(
      id,
      userId,
      bytes,
      Date.now(),
    ),
    env.DB.prepare("UPDATE users SET picture = ? WHERE id = ?").bind(id, userId),
    ...forgetPictures(env, userId),
  ]);
  return id;
}

export async function servePicture(env: Env, id: string): Promise<Response | null> {
  const row = await env.DB.prepare("SELECT bytes FROM pictures WHERE id = ?").bind(id).first<{ bytes: number[] }>();
  if (!row) return null;
  return new Response(new Uint8Array(row.bytes), {
    headers: {
      "content-type": "image/jpeg",
      "cache-control": "public, max-age=604800, immutable",
      "x-content-type-options": "nosniff",
      "content-security-policy": "default-src 'none'",
    },
  });
}
