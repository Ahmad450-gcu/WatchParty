import { mask, tidy } from "./chat-filter";
import { DurableObject } from "cloudflare:workers";
import type { Env } from "./env";
import { removeFromCall } from "./livekit";
import * as media from "./media";
import {
  CHAT_HISTORY,
  MAX_MEMBERS,
  clientMessage,
  type ChatMedia,
  type ChatMessage,
  type ClientMessage,
  type Invite,
  type Member,
  type ServerMessage,
} from "./protocol";
import * as rules from "./room-state";
import { randomCode, randomId, safeEqual } from "./tokens";

const RETENTION_MS = 30 * 86_400_000;
const REPLACED = 4001;
const REMOVED = 4003;
const CLOSED = 4004;

export type Credential = { secret: string } | { code: string } | { member: true };
export type JoinResult =
  | { ok: true; name: string; hostName: string | null; members: number }
  | { ok: false; code: "not_found" | "removed" | "locked" | "full" };

interface Attachment extends Member {
  leaving?: boolean;
}

interface Stored {
  state: rules.RoomState;
  invite: Invite;
  lastActivity: number;
}

interface Bucket {
  tokens: number;
  chat: number;
  at: number;
}

export class Room extends DurableObject<Env> {
  private stored: Stored | null = null;
  /** Held in memory only: losing it on hibernation is harmless. */
  private buckets = new WeakMap<WebSocket, Bucket>();

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.storage.sql.exec(`
      CREATE TABLE IF NOT EXISTS room (id INTEGER PRIMARY KEY CHECK (id = 1), json TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS chat (
        seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT UNIQUE NOT NULL, user_id TEXT NOT NULL,
        name TEXT NOT NULL, text TEXT NOT NULL, reply_to TEXT, at INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS reactions (
        message_id TEXT NOT NULL, user_id TEXT NOT NULL, emoji TEXT NOT NULL,
        PRIMARY KEY (message_id, user_id, emoji));
    `);
    media.createMediaTables(ctx.storage.sql);
    // Rooms made before pictures and voice messages lack the column for them.
    const columns = ctx.storage.sql.exec<{ name: string }>("SELECT name FROM pragma_table_info('chat')").toArray();
    if (!columns.some((c) => c.name === "media")) ctx.storage.sql.exec("ALTER TABLE chat ADD COLUMN media TEXT");
    const row = ctx.storage.sql.exec<{ json: string }>("SELECT json FROM room").toArray()[0];
    if (row) {
      this.stored = JSON.parse(row.json) as Stored;
      rules.upgrade(this.stored.state);
    }
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }

  // ---- Called by the API ----

  async create(roomId: string, name: string, hostId: string): Promise<Invite> {
    if (this.stored) throw new Error("room already exists");
    const now = Date.now();
    this.stored = {
      state: rules.createState(roomId, name, hostId, now),
      invite: { secret: randomId(), code: await this.reserveCode(roomId) },
      lastActivity: now,
    };
    await this.save();
    return this.stored.invite;
  }

  async join(userId: string, credential: Credential): Promise<JoinResult> {
    if (!this.stored) return { ok: false, code: "not_found" };
    const { state, invite } = this.stored;
    if (state.removed.includes(userId)) return { ok: false, code: "removed" };
    const known = state.known.includes(userId);
    const valid =
      known ||
      ("secret" in credential && safeEqual(credential.secret, invite.secret)) ||
      ("code" in credential && safeEqual(credential.code, invite.code));
    if (!valid) return { ok: false, code: "not_found" };
    if (state.settings.locked && !known) return { ok: false, code: "locked" };
    const members = this.members();
    if (members.length >= MAX_MEMBERS && !members.some((m) => m.userId === userId)) {
      return { ok: false, code: "full" };
    }
    return {
      ok: true,
      name: state.name,
      hostName: members.find((m) => m.userId === state.hostId)?.name ?? null,
      members: members.length,
    };
  }

  /** What an invite link may reveal to someone who has not joined. */
  async preview(credential: { secret: string }): Promise<{ name: string; members: number; code: string } | null> {
    if (!this.stored || !safeEqual(credential.secret, this.stored.invite.secret)) return null;
    return { name: this.stored.state.name, members: this.members().length, code: this.stored.invite.code };
  }

  async isPresent(userId: string): Promise<boolean> {
    return this.members().some((m) => m.userId === userId);
  }

  /** Copies the reported message so that deleting it does not destroy the evidence. */
  async evidence(userId: string, messageId: string | null): Promise<{ allowed: boolean; text: string | null }> {
    if (!this.stored?.state.known.includes(userId)) return { allowed: false, text: null };
    const row = messageId
      ? this.ctx.storage.sql
          .exec<{ text: string; media: string | null }>("SELECT text, media FROM chat WHERE id = ?", messageId)
          .toArray()[0]
      : undefined;
    if (!row) return { allowed: true, text: null };
    const attached = row.media ? (JSON.parse(row.media) as ChatMedia) : null;
    return { allowed: true, text: attached ? `[${attached.kind} ${attached.id}] ${row.text}`.trim() : row.text };
  }

  /** Keeps a file for a message that is about to be sent. Null when it cannot be used. */
  async addMedia(userId: string, bytes: Uint8Array): Promise<{ id: string; kind: media.MediaKind } | null> {
    if (!this.stored || !this.members().some((m) => m.userId === userId)) return null;
    const id = randomId();
    const kind = this.ctx.storage.transactionSync(() => media.storeMedia(this.ctx.storage.sql, id, userId, bytes));
    return kind && { id, kind };
  }

  /** Only for people who have been let into this room. */
  async getMedia(userId: string, id: string): Promise<{ type: string; bytes: Uint8Array } | null> {
    if (!this.stored?.state.known.includes(userId) || this.stored.state.removed.includes(userId)) return null;
    return media.readMedia(this.ctx.storage.sql, id);
  }

  /** Removes a suspended person at once, keeping their messages as evidence. */
  async eject(userId: string): Promise<void> {
    if (!this.stored) return;
    this.disconnect(userId, REMOVED, { t: "removed" });
    await removeFromCall(this.env, this.stored.state.id, userId);
  }

  private terms: { words: Promise<Set<string>>; until: number } | null = null;

  /** Messages that arrive together share one lookup, so they stay in order. */
  private blockedTerms(): Promise<Set<string>> {
    if (!this.terms || this.terms.until < Date.now()) {
      this.terms = { words: this.lookUpTerms(this.terms?.words), until: Date.now() + 5 * 60_000 };
    }
    return this.terms.words;
  }

  private async lookUpTerms(known?: Promise<Set<string>>): Promise<Set<string>> {
    try {
      const { results } = await this.env.DB.prepare("SELECT term FROM blocked_terms").all<{ term: string }>();
      return new Set(results.map((r) => r.term));
    } catch {
      // Chat keeps working with the last known list.
      console.error("blocked_terms_unavailable");
      return (await known) ?? new Set();
    }
  }

  async eraseUser(userId: string): Promise<void> {
    if (!this.stored) return;
    this.ctx.storage.sql.exec(
      "DELETE FROM reactions WHERE user_id = ? OR message_id IN (SELECT id FROM chat WHERE user_id = ?)",
      userId,
      userId,
    );
    this.ctx.storage.sql.exec("DELETE FROM chat WHERE user_id = ?", userId);
    media.deleteMediaOf(this.ctx.storage.sql, userId);
    this.disconnect(userId, REMOVED, { t: "removed" });
    this.stored.state.known = this.stored.state.known.filter((u) => u !== userId);
    await this.save();
  }

  async close(): Promise<void> {
    for (const ws of this.ctx.getWebSockets()) {
      this.send(ws, { t: "closed" });
      ws.close(CLOSED, "room closed");
    }
    await this.destroy();
  }

  // ---- Connections ----

  override async fetch(request: Request): Promise<Response> {
    const userId = request.headers.get("x-user-id");
    const name = request.headers.get("x-user-name");
    const picture = request.headers.get("x-user-picture");
    if (!userId || !name || request.headers.get("upgrade") !== "websocket") {
      return new Response("expected websocket", { status: 426 });
    }
    // Checked again here because the ticket may have been issued before a removal.
    const allowed = await this.join(userId, { member: true });
    if (!allowed.ok || !this.stored) return new Response("not allowed", { status: 403 });

    const { 0: client, 1: server } = new WebSocketPair();
    const now = Date.now();
    const previous = this.sockets().filter((ws) => this.info(ws).userId === userId);
    const attachment: Attachment = {
      userId,
      name: decodeURIComponent(name),
      joinedAt: previous[0] ? this.info(previous[0]).joinedAt : now,
      playback: "loading",
      ...(picture ? { picture } : {}),
    };
    this.ctx.acceptWebSocket(server, [userId]);
    server.serializeAttachment(attachment);
    for (const ws of previous) ws.close(REPLACED, "connected elsewhere");

    rules.memberArrived(this.stored.state, userId, this.present(), now);
    this.stored.lastActivity = now;
    await this.save();
    this.send(server, this.welcome(userId));
    this.broadcastMembers();
    return new Response(null, { status: 101, webSocket: client });
  }

  /** Lets a person in once the API has verified their invitation. */
  async admit(userId: string): Promise<void> {
    if (!this.stored) return;
    rules.admit(this.stored.state, userId);
    await this.save();
  }

  override async webSocketMessage(ws: WebSocket, raw: string | ArrayBuffer): Promise<void> {
    if (!this.stored) return;
    if (typeof raw !== "string" || raw.length > 8192) {
      ws.close(1009, "message too large");
      return;
    }
    let json: unknown;
    try {
      json = JSON.parse(raw);
    } catch {
      ws.close(1003, "invalid message");
      return;
    }
    const parsed = clientMessage.safeParse(json);
    const commandId = (json as { id?: unknown } | null)?.id;
    if (!parsed.success) {
      if (typeof commandId === "string") this.send(ws, { t: "reject", id: commandId, code: "invalid" });
      return;
    }
    const message = parsed.data;
    if (!this.allowRate(ws, message.t === "chat.send")) {
      if ("id" in message) this.send(ws, { t: "reject", id: message.id, code: "rate_limited" });
      return;
    }
    await this.handle(ws, message);
  }

  override async webSocketClose(ws: WebSocket): Promise<void> {
    await this.gone(ws);
  }

  override async webSocketError(ws: WebSocket): Promise<void> {
    await this.gone(ws);
  }

  override async alarm(): Promise<void> {
    if (!this.stored) return;
    const now = Date.now();
    const present = this.present();
    if (present.length === 0 && now >= this.stored.lastActivity + RETENTION_MS) {
      await this.destroy();
      return;
    }
    const changed = rules.tick(this.stored.state, present, now);
    await this.save();
    if (changed.timeline) this.broadcastTimeline();
    if (changed.host) this.broadcastMembers();
  }

  // ---- Commands ----

  private async handle(ws: WebSocket, message: ClientMessage): Promise<void> {
    const stored = this.stored!;
    const { state } = stored;
    const me = this.info(ws);
    const now = Date.now();

    if (message.t === "clock") {
      this.send(ws, { t: "clock", c: message.c, s: now });
      return;
    }
    if (message.t === "leave") {
      ws.serializeAttachment({ ...me, leaving: true } satisfies Attachment);
      ws.close(1000, "left");
      return;
    }
    if (message.t === "typing") {
      this.broadcast({ t: "typing", userId: me.userId }, ws);
      return;
    }
    if (message.t === "cheer") {
      this.broadcast({ t: "cheer", userId: me.userId, emoji: message.emoji });
      return;
    }
    if (message.t === "anchor") {
      if (rules.anchor(state, me.userId, message.itemId, message.positionMs, this.present(), now)) {
        await this.save();
        this.broadcastTimeline();
      }
      return;
    }
    if (message.t === "status") {
      if (state.current?.id !== message.itemId) return;
      const { reason: _, ...rest } = me;
      const next: Attachment = { ...rest, playback: message.state };
      if (message.state === "failed" && message.reason) next.reason = message.reason;
      ws.serializeAttachment(next);
      const changed = rules.reportStatus(state, me.userId, message.itemId, message.state, now, message.durationMs);
      if (changed) {
        await this.save();
        this.broadcastTimeline(true);
      }
      if (me.playback !== next.playback || me.reason !== next.reason) this.broadcastMembers();
      return;
    }

    if (!rules.claimCommand(state, me.userId, message.id)) {
      this.send(ws, { t: "ack", id: message.id });
      return;
    }

    const present = this.present();
    let result: rules.Result = { ok: true };
    let after: () => void = () => {};

    switch (message.t) {
      case "play":
        result = rules.play(state, me.userId, message.itemId, now);
        after = () => this.broadcastTimeline();
        break;
      case "pause":
        result = rules.pause(state, me.userId, message.itemId, now, message.positionMs);
        after = () => this.broadcastTimeline();
        break;
      case "seek":
        result = rules.seek(state, me.userId, message.itemId, message.positionMs, now);
        after = () => this.broadcastTimeline();
        break;
      case "rate":
        result = rules.setRate(state, me.userId, message.itemId, message.rate, now);
        after = () => this.broadcastTimeline();
        break;
      case "load":
        result = rules.load(state, me.userId, message.item, randomId(), present, now);
        after = () => this.itemChanged();
        break;
      case "skip":
        result = rules.skip(state, me.userId, message.itemId, present, now);
        after = () => this.itemChanged();
        break;
      case "ended": {
        const before = state.current?.id;
        result = rules.ended(state, me.userId, message.itemId, present, now);
        after = () => (state.current?.id === before ? this.broadcastTimeline() : this.itemChanged());
        break;
      }
      case "queue.add":
        result = rules.queueAdd(state, me.userId, message.item, randomId());
        after = () => this.broadcast({ t: "queue", queue: state.queue });
        break;
      case "queue.remove":
        result = rules.queueRemove(state, me.userId, message.itemId);
        after = () => this.broadcast({ t: "queue", queue: state.queue });
        break;
      case "queue.move":
        result = rules.queueMove(state, me.userId, message.itemId, message.toIndex);
        after = () => this.broadcast({ t: "queue", queue: state.queue });
        break;
      case "settings": {
        const { control, waitForAll, locked } = message;
        const revision = state.timeline.revision;
        const next: Partial<typeof state.settings> = {};
        if (control !== undefined) next.control = control;
        if (waitForAll !== undefined) next.waitForAll = waitForAll;
        if (locked !== undefined) next.locked = locked;
        result = rules.updateSettings(state, me.userId, next, now);
        after = () => {
          this.broadcast({ t: "settings", settings: state.settings });
          if (state.timeline.revision !== revision) this.broadcastTimeline();
        };
        break;
      }
      case "member.remove":
        result = rules.removeMember(state, me.userId, message.userId);
        if (result.ok) {
          this.disconnect(message.userId, REMOVED, { t: "removed" });
          this.ctx.waitUntil(removeFromCall(this.env, state.id, message.userId));
        }
        break;
      case "host.transfer":
        result = rules.transferHost(state, me.userId, message.userId, present);
        after = () => this.broadcastMembers();
        break;
      case "crown":
        result = rules.setCrown(state, me.userId, message.userId, message.on);
        after = () => this.broadcastMembers();
        break;
      case "invite.rotate":
        if (state.hostId !== me.userId) {
          result = { ok: false, code: "not_allowed" };
          break;
        }
        await this.env.DB.prepare("DELETE FROM room_codes WHERE code = ?").bind(stored.invite.code).run();
        stored.invite = { secret: randomId(), code: await this.reserveCode(state.id) };
        after = () => this.broadcast({ t: "invite", invite: stored.invite });
        break;
      case "chat.send": {
        const text = mask(tidy(message.text), await this.blockedTerms());
        const kind = message.media ? media.mediaKind(this.ctx.storage.sql, message.media.id, me.userId) : null;
        if (message.media ? !kind : !text) {
          result = { ok: false, code: "invalid" };
          break;
        }
        const chat: ChatMessage = {
          id: randomId(),
          userId: me.userId,
          name: me.name,
          text,
          at: now,
          reactions: {},
          ...(message.replyTo ? { replyTo: message.replyTo } : {}),
          ...(message.media && kind ? { media: { ...message.media, kind } } : {}),
        };
        this.ctx.storage.sql.exec(
          "INSERT INTO chat (id, user_id, name, text, reply_to, at, media) VALUES (?, ?, ?, ?, ?, ?, ?)",
          chat.id,
          chat.userId,
          chat.name,
          chat.text,
          chat.replyTo ?? null,
          chat.at,
          chat.media ? JSON.stringify(chat.media) : null,
        );
        after = () => this.broadcast({ t: "chat", message: chat });
        break;
      }
      case "chat.delete": {
        const row = this.ctx.storage.sql
          .exec<{ user_id: string; media: string | null }>("SELECT user_id, media FROM chat WHERE id = ?", message.messageId)
          .toArray()[0];
        if (!row) result = { ok: false, code: "not_found" };
        else if (row.user_id !== me.userId && state.hostId !== me.userId) result = { ok: false, code: "not_allowed" };
        else {
          this.ctx.storage.sql.exec("DELETE FROM chat WHERE id = ?", message.messageId);
          if (row.media) media.deleteMedia(this.ctx.storage.sql, (JSON.parse(row.media) as ChatMedia).id);
          this.ctx.storage.sql.exec("DELETE FROM reactions WHERE message_id = ?", message.messageId);
          after = () => this.broadcast({ t: "chat.deleted", messageId: message.messageId });
        }
        break;
      }
      case "chat.react":
        result = this.react(me.userId, message.messageId, message.emoji);
        after = () =>
          this.broadcast({
            t: "chat.reactions",
            messageId: message.messageId,
            reactions: this.reactions([message.messageId]).get(message.messageId) ?? {},
          });
        break;
    }

    if (!result.ok) {
      this.send(ws, { t: "reject", id: message.id, code: result.code });
      return;
    }
    stored.lastActivity = now;
    await this.save();
    this.send(ws, { t: "ack", id: message.id });
    after();
  }

  private react(userId: string, messageId: string, emoji: string): rules.Result {
    const sql = this.ctx.storage.sql;
    if (sql.exec("SELECT 1 FROM chat WHERE id = ?", messageId).toArray().length === 0) {
      return { ok: false, code: "not_found" };
    }
    const removed = sql.exec(
      "DELETE FROM reactions WHERE message_id = ? AND user_id = ? AND emoji = ?",
      messageId,
      userId,
      emoji,
    ).rowsWritten;
    if (!removed) sql.exec("INSERT INTO reactions VALUES (?, ?, ?)", messageId, userId, emoji);
    return { ok: true };
  }

  // ---- Helpers ----

  private async gone(ws: WebSocket): Promise<void> {
    if (!this.stored) return;
    const me = this.info(ws);
    const others = this.sockets().filter((s) => s !== ws);
    if (others.some((s) => this.info(s).userId === me.userId)) return;
    const present = this.present(ws);
    const now = Date.now();
    const { timelineChanged } = rules.memberGone(this.stored.state, me.userId, present, me.leaving === true, now);
    this.stored.lastActivity = now;
    await this.save();
    this.broadcastMembers(ws);
    if (timelineChanged) this.broadcastTimeline();
  }

  private disconnect(userId: string, code: number, message: ServerMessage): void {
    for (const ws of this.ctx.getWebSockets(userId)) {
      this.send(ws, message);
      ws.close(code, message.t);
    }
  }

  private sockets(): WebSocket[] {
    return this.ctx.getWebSockets().filter((ws) => ws.readyState === WebSocket.OPEN);
  }

  private info(ws: WebSocket): Attachment {
    return ws.deserializeAttachment() as Attachment;
  }

  private members(except?: WebSocket): Member[] {
    const byUser = new Map<string, Member>();
    for (const ws of this.sockets()) {
      if (ws === except) continue;
      const { leaving: _, ...member } = this.info(ws);
      byUser.set(member.userId, member);
    }
    return [...byUser.values()].sort((a, b) => a.joinedAt - b.joinedAt);
  }

  private present(except?: WebSocket): string[] {
    return this.members(except).map((m) => m.userId);
  }

  private send(ws: WebSocket, message: ServerMessage): void {
    try {
      ws.send(JSON.stringify(message));
    } catch {
      // The connection is closing; webSocketClose will clean up.
    }
  }

  private broadcast(message: ServerMessage, except?: WebSocket): void {
    for (const ws of this.sockets()) if (ws !== except) this.send(ws, message);
  }

  private broadcastMembers(except?: WebSocket): void {
    const { hostId, crowned } = this.stored!.state;
    this.broadcast({ t: "members", members: this.members(except), hostId, crowned });
  }

  private broadcastTimeline(withItem = false): void {
    const { timeline, current } = this.stored!.state;
    this.broadcast(withItem ? { t: "timeline", timeline, current } : { t: "timeline", timeline });
  }

  private itemChanged(): void {
    for (const ws of this.sockets()) {
      const { reason: _, ...rest } = this.info(ws);
      ws.serializeAttachment({ ...rest, playback: "loading" } satisfies Attachment);
    }
    this.broadcastTimeline(true);
    this.broadcast({ t: "queue", queue: this.stored!.state.queue });
    this.broadcastMembers();
    const { id, current } = this.stored!.state;
    if (current) {
      this.ctx.waitUntil(
        this.env.DB.prepare("UPDATE memberships SET last_title = ?, last_thumbnail = ? WHERE room_id = ?")
          .bind(current.title, current.thumbnail ?? null, id)
          .run()
          // Only helps people recognise a room later, so playback never waits for it.
          .catch(() => undefined),
      );
    }
  }

  private welcome(userId: string): ServerMessage {
    const { state, invite } = this.stored!;
    const rows = this.ctx.storage.sql
      .exec<{
        id: string;
        user_id: string;
        name: string;
        text: string;
        reply_to: string | null;
        at: number;
        media: string | null;
      }>(
        "SELECT id, user_id, name, text, reply_to, at, media FROM chat ORDER BY seq DESC LIMIT ?",
        CHAT_HISTORY,
      )
      .toArray()
      .reverse();
    const reactions = this.reactions(rows.map((r) => r.id));
    return {
      t: "welcome",
      you: userId,
      room: { id: state.id, name: state.name },
      hostId: state.hostId,
      crowned: state.crowned,
      settings: state.settings,
      current: state.current,
      timeline: state.timeline,
      queue: state.queue,
      members: this.members(),
      chat: rows.map((r) => ({
        id: r.id,
        userId: r.user_id,
        name: r.name,
        text: r.text,
        at: r.at,
        reactions: reactions.get(r.id) ?? {},
        ...(r.reply_to ? { replyTo: r.reply_to } : {}),
        ...(r.media ? { media: JSON.parse(r.media) as ChatMedia } : {}),
      })),
      invite,
      s: Date.now(),
    };
  }

  private reactions(messageIds: string[]): Map<string, Record<string, string[]>> {
    const result = new Map<string, Record<string, string[]>>();
    if (messageIds.length === 0) return result;
    const rows = this.ctx.storage.sql.exec<{ message_id: string; user_id: string; emoji: string }>(
      `SELECT * FROM reactions WHERE message_id IN (${messageIds.map(() => "?").join(",")})`,
      ...messageIds,
    );
    for (const row of rows) {
      const entry = result.get(row.message_id) ?? {};
      (entry[row.emoji] ??= []).push(row.user_id);
      result.set(row.message_id, entry);
    }
    return result;
  }

  private allowRate(ws: WebSocket, isChat: boolean): boolean {
    const now = Date.now();
    const bucket = this.buckets.get(ws) ?? { tokens: 30, chat: 5, at: now };
    const elapsed = (now - bucket.at) / 1000;
    bucket.tokens = Math.min(30, bucket.tokens + elapsed * 8);
    bucket.chat = Math.min(5, bucket.chat + elapsed);
    bucket.at = now;
    this.buckets.set(ws, bucket);
    if (bucket.tokens < 1 || (isChat && bucket.chat < 1)) return false;
    bucket.tokens -= 1;
    if (isChat) bucket.chat -= 1;
    return true;
  }

  private async reserveCode(roomId: string): Promise<string> {
    for (let attempt = 0; attempt < 5; attempt++) {
      const code = randomCode();
      const { meta } = await this.env.DB.prepare("INSERT OR IGNORE INTO room_codes (code, room_id) VALUES (?, ?)")
        .bind(code, roomId)
        .run();
      if (meta.changes === 1) return code;
    }
    throw new Error("could not reserve a room code");
  }

  private async save(): Promise<void> {
    const stored = this.stored!;
    this.ctx.storage.sql.exec("INSERT OR REPLACE INTO room (id, json) VALUES (1, ?)", JSON.stringify(stored));
    const deadline = rules.nextDeadline(stored.state) ?? stored.lastActivity + RETENTION_MS;
    await this.ctx.storage.setAlarm(deadline);
  }

  private async destroy(): Promise<void> {
    if (!this.stored) return;
    const { id } = this.stored.state;
    this.stored = null;
    await this.env.DB.batch([
      this.env.DB.prepare("DELETE FROM room_codes WHERE room_id = ?").bind(id),
      this.env.DB.prepare("DELETE FROM memberships WHERE room_id = ?").bind(id),
    ]);
    await this.ctx.storage.deleteAlarm();
    this.ctx.storage.sql.exec("DELETE FROM room; DELETE FROM chat; DELETE FROM reactions; DELETE FROM media; DELETE FROM media_parts;");
  }
}
