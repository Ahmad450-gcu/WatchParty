/** Pictures, GIFs and voice messages sent in chat. They live inside the room and go when it goes. */
export type MediaKind = "image" | "gif" | "voice";

const MB = 1_000_000;
export const MEDIA_LIMITS: Record<MediaKind, number> = { image: 3 * MB, gif: 8 * MB, voice: 3 * MB };
export const MAX_MEDIA_BYTES = Math.max(...Object.values(MEDIA_LIMITS));
/** Past this, a room forgets its oldest pictures and voice messages first. */
export const MAX_ROOM_MEDIA_BYTES = 100 * MB;
/** A stored row may not be larger than 2 MB, so files are kept in parts. */
const PART_BYTES = 1.5 * MB;

/** Says what a file is from its first bytes, never from what the sender claims. */
export function sniff(bytes: Uint8Array): { kind: MediaKind; type: string } | null {
  const starts = (at: number, text: string) => [...text].every((c, i) => bytes[at + i] === c.charCodeAt(0));
  if (bytes.length < 32) return null;
  if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return { kind: "image", type: "image/jpeg" };
  if (bytes[0] === 0x89 && starts(1, "PNG\r\n")) return { kind: "image", type: "image/png" };
  if (starts(0, "GIF87a") || starts(0, "GIF89a")) return { kind: "gif", type: "image/gif" };
  if (starts(4, "ftyp")) return { kind: "voice", type: "audio/mp4" };
  return null;
}

export function createMediaTables(sql: SqlStorage): void {
  sql.exec(`
    CREATE TABLE IF NOT EXISTS media (
      seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT UNIQUE NOT NULL, user_id TEXT NOT NULL,
      kind TEXT NOT NULL, type TEXT NOT NULL, size INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS media_parts (
      media_id TEXT NOT NULL, part INTEGER NOT NULL, bytes BLOB NOT NULL, PRIMARY KEY (media_id, part));
  `);
}

export function storeMedia(sql: SqlStorage, id: string, userId: string, bytes: Uint8Array, limit = MAX_ROOM_MEDIA_BYTES): MediaKind | null {
  const found = sniff(bytes);
  if (!found || bytes.length > MEDIA_LIMITS[found.kind]) return null;
  sql.exec(
    "INSERT INTO media (id, user_id, kind, type, size) VALUES (?, ?, ?, ?, ?)",
    id,
    userId,
    found.kind,
    found.type,
    bytes.length,
  );
  for (let part = 0; part * PART_BYTES < bytes.length; part++) {
    const piece = bytes.slice(part * PART_BYTES, (part + 1) * PART_BYTES);
    sql.exec("INSERT INTO media_parts (media_id, part, bytes) VALUES (?, ?, ?)", id, part, piece.buffer);
  }
  let total = sql.exec<{ total: number }>("SELECT SUM(size) AS total FROM media").one().total;
  for (const row of sql.exec<{ id: string; size: number }>("SELECT id, size FROM media ORDER BY seq").toArray()) {
    if (total <= limit || row.id === id) break;
    deleteMedia(sql, row.id);
    total -= row.size;
  }
  return found.kind;
}

export function readMedia(sql: SqlStorage, id: string): { type: string; bytes: Uint8Array } | null {
  const row = sql.exec<{ type: string; size: number }>("SELECT type, size FROM media WHERE id = ?", id).toArray()[0];
  if (!row) return null;
  const bytes = new Uint8Array(row.size);
  let at = 0;
  for (const part of sql.exec<{ bytes: ArrayBuffer }>("SELECT bytes FROM media_parts WHERE media_id = ? ORDER BY part", id)) {
    bytes.set(new Uint8Array(part.bytes), at);
    at += part.bytes.byteLength;
  }
  return { type: row.type, bytes };
}

export function mediaKind(sql: SqlStorage, id: string, userId: string): MediaKind | null {
  const row = sql.exec<{ kind: MediaKind }>("SELECT kind FROM media WHERE id = ? AND user_id = ?", id, userId).toArray()[0];
  return row?.kind ?? null;
}

export function deleteMedia(sql: SqlStorage, id: string): void {
  sql.exec("DELETE FROM media_parts WHERE media_id = ?", id);
  sql.exec("DELETE FROM media WHERE id = ?", id);
}

export function deleteMediaOf(sql: SqlStorage, userId: string): void {
  sql.exec("DELETE FROM media_parts WHERE media_id IN (SELECT id FROM media WHERE user_id = ?)", userId);
  sql.exec("DELETE FROM media WHERE user_id = ?", userId);
}
