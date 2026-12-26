import { SELF, env, evictDurableObject, runDurableObjectAlarm } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import type { ServerMessage } from "../src/protocol";

const BASE = "https://party.test";
const video = { provider: "youtube", ref: "M7lc1UVf-VE", title: "Video", durationMs: 600_000 };
let address = 0;

type Of<T extends ServerMessage["t"]> = Extract<ServerMessage, { t: T }>;

class Client {
  private seen: ServerMessage[] = [];
  private wake: () => void = () => {};
  closed: number | null = null;
  private next = 0;

  constructor(
    readonly ws: WebSocket,
    readonly userId: string,
  ) {
    ws.addEventListener("message", (e) => {
      this.seen.push(JSON.parse(e.data as string));
      this.wake();
    });
    ws.addEventListener("close", (e) => {
      this.closed = e.code;
      this.wake();
    });
    ws.accept();
  }

  /** Consumes messages until one matches. */
  async until<T extends ServerMessage["t"]>(t: T, match: (m: Of<T>) => boolean = () => true): Promise<Of<T>> {
    const deadline = Date.now() + 3000;
    for (;;) {
      while (this.seen.length) {
        const message = this.seen.shift()!;
        if (message.t === t && match(message as Of<T>)) return message as Of<T>;
      }
      if (Date.now() > deadline) throw new Error(`timed out waiting for ${t}`);
      await new Promise<void>((resolve) => {
        this.wake = resolve;
        setTimeout(resolve, 100);
      });
    }
  }

  /** Everything received up to and including the first message of a type. */
  async allUntil(t: ServerMessage["t"]): Promise<ServerMessage[]> {
    const deadline = Date.now() + 3000;
    while (!this.seen.some((m) => m.t === t)) {
      if (Date.now() > deadline) throw new Error(`timed out waiting for ${t}`);
      await new Promise((r) => setTimeout(r, 20));
    }
    return this.seen.splice(0, this.seen.findIndex((m) => m.t === t) + 1);
  }

  send(message: Record<string, unknown>): string {
    const id = `c${this.next++}`;
    this.ws.send(JSON.stringify({ id, ...message }));
    return id;
  }

  async closes(): Promise<number> {
    const deadline = Date.now() + 3000;
    while (this.closed === null && Date.now() < deadline) await new Promise((r) => setTimeout(r, 20));
    return this.closed!;
  }
}

async function call(path: string, token?: string, method = "GET", data?: unknown): Promise<Response> {
  return SELF.fetch(BASE + path, {
    method,
    headers: {
      "cf-connecting-ip": `10.0.0.${address++}`,
      ...(token ? { authorization: `Bearer ${token}` } : {}),
    },
    ...(data ? { body: JSON.stringify(data) } : {}),
  });
}

async function person(name: string) {
  const response = await call("/v1/session", undefined, "POST", { name, acceptedTerms: true, oldEnough: true });
  expect(response.status).toBe(201);
  const { user, token } = (await response.json()) as { user: { id: string }; token: string };
  return { id: user.id, token };
}

interface Entry {
  room: { id: string; name: string };
  ticket: string;
  inviteUrl: string;
  code: string;
}

async function connect(entry: Entry, userId: string): Promise<Client> {
  const response = await SELF.fetch(`${BASE}/v1/rooms/${entry.room.id}/socket?ticket=${entry.ticket}`, {
    headers: { upgrade: "websocket" },
  });
  expect(response.status).toBe(101);
  return new Client(response.webSocket!, userId);
}

async function party(guests = 1) {
  const host = await person("Ann");
  const entry = (await (await call("/v1/rooms", host.token, "POST", { name: "Movie night" })).json()) as Entry;
  const ann = await connect(entry, host.id);
  await ann.until("welcome");
  const others = [];
  for (let i = 0; i < guests; i++) {
    const guest = await person(`Guest ${i}`);
    const response = await call("/v1/join", guest.token, "POST", { invite: entry.inviteUrl.split("/j/")[1] });
    expect(response.status).toBe(200);
    const client = await connect((await response.json()) as Entry, guest.id);
    const welcome = await client.until("welcome");
    others.push({ ...guest, client, welcome });
  }
  return { host, entry, ann, others };
}

describe("identity", () => {
  it("requires accepting the rules", async () => {
    const response = await call("/v1/session", undefined, "POST", { name: "Ann", acceptedTerms: false, oldEnough: true });
    expect(response.status).toBe(400);
  });

  it("tells apps which version is newest and where to get it", async () => {
    const config = (await (await call("/v1/config")).json()) as Record<string, unknown>;
    expect(config).toMatchObject({ version: "9.9.9", download: "https://party.test/get" });
    expect(config.flags).toBeTypeOf("object");
  });

  it("refuses missing and forged sessions", async () => {
    expect((await call("/v1/me")).status).toBe(401);
    expect((await call("/v1/me", "eyJhbGciOiJub25lIn0.eyJzdWIiOiJ4In0.")).status).toBe(401);
  });

  it("strips characters that could disguise a name", async () => {
    const response = await call("/v1/session", undefined, "POST", { name: "A\u202Enn", acceptedTerms: true, oldEnough: true });
    expect(await response.json()).toMatchObject({ user: { name: "Ann" } });
  });

  it("deletes an account and its messages", async () => {
    const { others, ann, entry } = await party();
    const bob = others[0]!;
    bob.client.send({ t: "chat.send", text: "hello" });
    await ann.until("chat");
    expect((await call("/v1/me", bob.token, "DELETE")).status).toBe(204);
    expect((await call("/v1/me", bob.token)).status).toBe(401);
    const again = await person("Cat");
    const joined = await call("/v1/join", again.token, "POST", { code: entry.code });
    const cat = await connect((await joined.json()) as Entry, again.id);
    expect((await cat.until("welcome")).chat).toEqual([]);
  });
});

describe("the list of rooms", () => {
  it("shows everyone in a room what it last played", async () => {
    const { host, ann, others } = await party();
    ann.send({ t: "load", item: { provider: "direct", ref: "https://example.com/film.mp4", title: "Holiday film" } });
    await others[0]!.client.until("timeline");
    for (const token of [host.token, others[0]!.token]) {
      await expect
        .poll(async () => ((await (await call("/v1/rooms", token)).json()) as { rooms: { lastTitle: string }[] }).rooms[0]?.lastTitle)
        .toBe("Holiday film");
    }
  });
});

describe("joining", () => {
  it("accepts a code typed carelessly and rejects a wrong one", async () => {
    const { entry } = await party(0);
    const bob = await person("Bob");
    const typed = ` ${entry.code.slice(0, 4).toLowerCase()}-${entry.code.slice(4)} `;
    expect((await call("/v1/join", bob.token, "POST", { code: typed })).status).toBe(200);
    expect((await call("/v1/join", bob.token, "POST", { code: "ZZZZZZZZ" })).status).toBe(404);
  });

  it("does not reveal a room to someone with only its id", async () => {
    const { entry } = await party(0);
    const bob = await person("Bob");
    expect((await call("/v1/join", bob.token, "POST", { roomId: entry.room.id })).status).toBe(404);
    expect((await call(`/v1/rooms/${entry.room.id}/call`, bob.token, "POST")).status).toBe(503);
  });

  it("stops at eight people", async () => {
    const { entry } = await party(7);
    const ninth = await person("Ninth");
    const response = await call("/v1/join", ninth.token, "POST", { code: entry.code });
    expect(await response.json()).toEqual({ error: "full" });
  });

  it("refuses a ticket for another room", async () => {
    const [a, b] = [await party(0), await party(0)];
    const response = await SELF.fetch(`${BASE}/v1/rooms/${a.entry.room.id}/socket?ticket=${b.entry.ticket}`, {
      headers: { upgrade: "websocket" },
    });
    expect(response.status).toBe(401);
  });

  it("escapes the room name on the invite page", async () => {
    const host = await person("Ann");
    const created = await call("/v1/rooms", host.token, "POST", { name: "<script>alert(1)</script>" });
    const { inviteUrl } = (await created.json()) as Entry;
    const html = await (await call(new URL(inviteUrl).pathname)).text();
    expect(html).not.toContain("<script>");
    expect((await call("/j/nope")).status).toBe(404);
    expect((await call("/.well-known/assetlinks.json")).status).toBe(404);
  });
});

describe("watching", () => {
  it("keeps everyone on one timeline", async () => {
    const { ann, others } = await party(3);
    ann.send({ t: "load", item: video });
    const everyone = [ann, ...others.map((o) => o.client)];
    let itemId = "";
    for (const c of everyone) {
      const { current } = await c.until("timeline", (m) => m.timeline.state === "waiting");
      itemId = current!.id;
      c.send({ t: "status", itemId: current!.id, state: "ready" });
    }
    const started = await Promise.all(everyone.map((c) => c.until("timeline", (m) => m.timeline.state === "playing")));
    expect(new Set(started.map((m) => JSON.stringify(m.timeline))).size).toBe(1);

    ann.send({ t: "crown", userId: others[1]!.id, on: true });
    ann.send({ t: "seek", itemId, positionMs: 100_000 });
    await others[1]!.client.until("members", (m) => m.crowned.includes(others[1]!.id));
    others[1]!.client.send({ t: "seek", itemId, positionMs: 200_000 });
    const final = await Promise.all(
      everyone.map(async (c) => {
        const first = await c.until("timeline", (m) => m.timeline.cause === "seek");
        const second = await c.until("timeline", (m) => m.timeline.cause === "seek");
        expect(second.timeline.revision).toBeGreaterThan(first.timeline.revision);
        return second.timeline.positionMs;
      }),
    );
    expect(new Set(final).size).toBe(1);
  });

  it("brings a late arrival to the live position", async () => {
    const { ann, entry } = await party(0);
    ann.send({ t: "load", item: video });
    const { current } = await ann.until("timeline", (m) => m.timeline.state === "waiting");
    ann.send({ t: "status", itemId: current!.id, state: "ready" });
    await ann.until("timeline", (m) => m.timeline.state === "playing");
    ann.send({ t: "seek", itemId: current!.id, positionMs: 300_000 });
    await ann.until("timeline", (m) => m.timeline.cause === "seek");
    const bob = await person("Bob");
    const joined = await call("/v1/join", bob.token, "POST", { code: entry.code });
    const client = await connect((await joined.json()) as Entry, bob.id);
    const welcome = await client.until("welcome");
    expect(welcome.timeline).toMatchObject({ state: "playing", positionMs: 300_000 });
    expect(welcome.current?.id).toBe(current!.id);
  });

  it("takes a page from any public website, but never a private address", async () => {
    const { ann } = await party(0);
    const page = (ref: string) => ({ t: "load", item: { provider: "web", ref, title: "A talk" } });
    ann.send(page("https://talks.example.org/watch?v=1"));
    expect((await ann.until("timeline", (m) => !!m.current)).current).toMatchObject({ provider: "web" });
    for (const ref of [
      "http://talks.example.org/1",
      "https://192.168.1.1/admin",
      "https://localhost/x",
      "https://router.local/x",
      "https://example.org:8443/x",
      "https://me:pw@example.org/x",
    ]) {
      ann.send(page(ref));
      expect((await ann.until("reject")).code).toBe("invalid");
    }
  });

  it("rejects links that are unsafe or belong to another service", async () => {
    const { ann } = await party(0);
    for (const item of [
      { provider: "direct", ref: "http://example.com/a.mp4", title: "x" },
      { provider: "direct", ref: "javascript:alert(1)", title: "x" },
      { provider: "streaming", service: "netflix", ref: "https://netflix.com.evil.test/watch/1", title: "x" },
      { provider: "streaming", service: "netflix", ref: "https://netflix.com@evil.test/watch/1", title: "x" },
    ]) {
      const id = ann.send({ t: "load", item });
      expect(await ann.until("reject", (m) => m.id === id)).toMatchObject({ code: "invalid" });
    }
    ann.send({ t: "load", item: { provider: "streaming", service: "netflix", ref: "https://www.netflix.com/watch/1", title: "x" } });
    expect((await ann.until("timeline")).current).toMatchObject({ service: "netflix" });
  });

  it("survives being evicted from memory", async () => {
    const { ann, others, entry } = await party();
    ann.send({ t: "load", item: video });
    const { current } = await ann.until("timeline");
    await evictDurableObject(env.ROOM.get(env.ROOM.idFromName(entry.room.id)));
    ann.send({ t: "pause", itemId: current!.id });
    expect((await others[0]!.client.until("timeline", (m) => m.timeline.cause === "pause")).timeline.state).toBe("paused");
  });

  it("moves on when a member never becomes ready", async () => {
    const { ann, entry } = await party();
    ann.send({ t: "load", item: video });
    await ann.until("timeline", (m) => m.timeline.state === "waiting");
    expect(await runDurableObjectAlarm(env.ROOM.get(env.ROOM.idFromName(entry.room.id)))).toBe(true);
  });
});

describe("chat", () => {
  it("delivers, reacts and deletes", async () => {
    const { ann, others } = await party();
    const bob = others[0]!.client;
    bob.send({ t: "chat.send", text: "  what a scene  " });
    const { message } = await ann.until("chat");
    expect(message).toMatchObject({ text: "what a scene", name: "Guest 0" });
    ann.send({ t: "chat.react", messageId: message.id, emoji: "😂" });
    expect((await bob.until("chat.reactions")).reactions).toEqual({ "😂": [ann.userId] });
    ann.send({ t: "chat.react", messageId: message.id, emoji: "😂" });
    expect((await bob.until("chat.reactions")).reactions).toEqual({});
    ann.send({ t: "chat.delete", messageId: message.id });
    await bob.until("chat.deleted");
  });

  it("shares pictures only with people in the room, and deletes them with the message", async () => {
    const { ann, others, entry, host } = await party();
    const guest = others[0]!;
    const path = `/v1/rooms/${entry.room.id}/media`;
    const send = (token: string, bytes: Uint8Array) =>
      SELF.fetch(BASE + path, { method: "POST", headers: { authorization: `Bearer ${token}` }, body: bytes });
    const gif = new Uint8Array(4_000_000).fill(7);
    gif.set(new TextEncoder().encode("GIF89a"));

    expect((await send(host.token, new TextEncoder().encode("<script>alert(1)</script>".repeat(4)))).status).toBe(400);
    const stranger = await person("Eve");
    expect((await send(stranger.token, gif)).status).toBe(403);

    const saved = (await (await send(host.token, gif)).json()) as { id: string; kind: string };
    expect(saved.kind).toBe("gif");
    // Nobody can pass off another person's upload as their own.
    guest.client.send({ t: "chat.send", text: "", media: { id: saved.id } });
    expect((await guest.client.until("reject")).code).toBe("invalid");
    ann.send({ t: "chat.send", text: "", media: { id: saved.id, width: 320, height: 200 } });
    const { message } = await guest.client.until("chat");
    expect(message.media).toEqual({ id: saved.id, kind: "gif", width: 320, height: 200 });

    const file = await call(`${path}/${saved.id}`, guest.token);
    expect(file.headers.get("content-type")).toBe("image/gif");
    const received = new Uint8Array(await file.arrayBuffer());
    expect(received.length).toBe(gif.length);
    expect(received.every((b, i) => b === gif[i])).toBe(true);
    expect((await call(`${path}/${saved.id}`, stranger.token)).status).toBe(404);
    expect((await call(`${path}/${saved.id}`)).status).toBe(401);

    ann.send({ t: "chat.delete", messageId: message.id });
    await guest.client.until("chat.deleted");
    expect((await call(`${path}/${saved.id}`, guest.token)).status).toBe(404);
  });

  it("refuses an empty message", async () => {
    const { ann } = await party(0);
    ann.send({ t: "chat.send", text: "   " });
    expect((await ann.until("reject")).code).toBe("invalid");
  });

  it("stops floods", async () => {
    const { ann } = await party(0);
    for (let i = 0; i < 8; i++) ann.send({ t: "chat.send", text: `spam ${i}` });
    // Sent together, they still arrive in the order they were written.
    for (let i = 0; i < 4; i++) expect((await ann.until("chat")).message.text).toBe(`spam ${i}`);
    expect(await ann.until("reject")).toMatchObject({ code: "rate_limited" });
  });
});

describe("host powers", () => {
  it("removes someone for good, even with the link", async () => {
    const { ann, others, entry } = await party();
    const bob = others[0]!;
    ann.send({ t: "member.remove", userId: bob.id });
    await bob.client.until("removed");
    expect(await bob.client.closes()).toBe(4003);
    const back = await call("/v1/join", bob.token, "POST", { code: entry.code });
    expect(await back.json()).toEqual({ error: "removed" });
  });

  it("locks out strangers but not returning members", async () => {
    const { ann, others, entry } = await party();
    ann.send({ t: "settings", locked: true });
    await ann.until("settings");
    const cat = await person("Cat");
    expect(await (await call("/v1/join", cat.token, "POST", { code: entry.code })).json()).toEqual({ error: "locked" });
    expect((await call("/v1/join", others[0]!.token, "POST", { roomId: entry.room.id })).status).toBe(200);
  });

  it("invalidates old invitations", async () => {
    const { ann, entry } = await party(0);
    ann.send({ t: "invite.rotate" });
    const { invite } = await ann.until("invite");
    const cat = await person("Cat");
    expect((await call("/v1/join", cat.token, "POST", { code: entry.code })).status).toBe(404);
    expect((await call("/v1/join", cat.token, "POST", { invite: entry.inviteUrl.split("/j/")[1] })).status).toBe(404);
    expect((await call("/v1/join", cat.token, "POST", { code: invite.code })).status).toBe(200);
  });

  it("gives a guest the controls with a crown, and takes them back", async () => {
    const { ann, others } = await party();
    const bob = others[0]!;
    expect(bob.welcome).toMatchObject({ hostId: ann.userId, crowned: [], settings: { control: "host" } });
    const item = { provider: "youtube", ref: "M7lc1UVf-VE", title: "Video" };
    let id = bob.client.send({ t: "load", item });
    expect(await bob.client.until("reject", (m) => m.id === id)).toMatchObject({ code: "not_allowed" });
    ann.send({ t: "crown", userId: bob.id, on: true });
    await bob.client.until("members", (m) => m.crowned.includes(bob.id));
    id = bob.client.send({ t: "load", item });
    await bob.client.until("ack", (m) => m.id === id);
    ann.send({ t: "crown", userId: bob.id, on: false });
    await bob.client.until("members", (m) => m.crowned.length === 0);
    id = bob.client.send({ t: "load", item });
    expect(await bob.client.until("reject", (m) => m.id === id)).toMatchObject({ code: "not_allowed" });
  });

  it("belongs only to the host", async () => {
    const { ann, others } = await party();
    const bob = others[0]!.client;
    for (const message of [
      { t: "settings", locked: true },
      { t: "member.remove", userId: ann.userId },
      { t: "invite.rotate" },
      { t: "host.transfer", userId: others[0]!.id },
      { t: "crown", userId: others[0]!.id, on: true },
    ]) {
      const id = bob.send(message);
      expect(await bob.until("reject", (m) => m.id === id)).toMatchObject({ code: "not_allowed" });
    }
  });

  it("passes to someone else when the host leaves", async () => {
    const { ann, others } = await party();
    ann.send({ t: "leave" });
    const update = await others[0]!.client.until("members", (m) => m.members.length === 1);
    expect(update.hostId).toBe(others[0]!.id);
  });
});

describe("connections", () => {
  it("replaces an old connection without announcing a departure", async () => {
    const { ann, others, entry } = await party();
    const bob = others[0]!;
    await ann.until("members", (m) => m.members.length === 2);
    const again = await call("/v1/join", bob.token, "POST", { roomId: entry.room.id });
    const second = await connect((await again.json()) as Entry, bob.id);
    await second.until("welcome");
    expect(await bob.client.closes()).toBe(4001);
    ann.send({ t: "chat.send", text: "still here?" });
    await second.until("chat");
    const announced = (await ann.allUntil("chat")).filter((m) => m.t === "members");
    expect(announced.length).toBeGreaterThan(0);
    for (const m of announced) expect(m.members).toHaveLength(2);
  });
});

describe("safety", () => {
  it("keeps the reported message as evidence", async () => {
    const { host, ann, others, entry } = await party();
    others[0]!.client.send({ t: "chat.send", text: "something awful" });
    const { message } = await ann.until("chat");
    const response = await call("/v1/reports", host.token, "POST", {
      roomId: entry.room.id, userId: others[0]!.id, messageId: message.id, category: "harassment",
    });
    expect(response.status).toBe(201);
    expect(await env.DB.prepare("SELECT message_text FROM reports WHERE room_id = ?").bind(entry.room.id).first()).toEqual({
      message_text: "something awful",
    });
  });

  it("refuses reports from outside the room", async () => {
    const { entry, host } = await party(0);
    const cat = await person("Cat");
    const response = await call("/v1/reports", cat.token, "POST", { roomId: entry.room.id, userId: host.id, category: "spam" });
    expect(response.status).toBe(403);
  });

  it("remembers blocks", async () => {
    const [ann, bob] = [await person("Ann"), await person("Bob")];
    await call(`/v1/blocks/${bob.id}`, ann.token, "PUT");
    expect(await (await call("/v1/blocks", ann.token)).json()).toEqual({ blocked: [bob.id] });
    await call(`/v1/blocks/${bob.id}`, ann.token, "DELETE");
    expect(await (await call("/v1/blocks", ann.token)).json()).toEqual({ blocked: [] });
  });
});

describe("operators", () => {
  const KEY = "test-only-operator-key-test-only-key";

  it("are invisible without the key", async () => {
    const { token } = await person("Ann");
    for (const key of [undefined, token, KEY + "x"]) {
      expect((await call("/v1/operator/reports", key)).status).toBe(404);
    }
  });

  it("see severe reports first and can resolve them", async () => {
    const { host, others, entry } = await party();
    for (const category of ["spam", "child_safety"]) {
      await call("/v1/reports", host.token, "POST", { roomId: entry.room.id, userId: others[0]!.id, category });
    }
    const list = async () =>
      ((await (await call("/v1/operator/reports", KEY)).json()) as { reports: { id: string; category: string }[] }).reports;
    const first = (await list())[0]!;
    expect(first.category).toBe("child_safety");
    expect((await call(`/v1/operator/reports/${first.id}/resolve`, KEY, "POST", { note: "checked" })).status).toBe(204);
    expect((await list()).some((r) => r.id === first.id)).toBe(false);
  });

  it("suspend someone at once, everywhere, and log it", async () => {
    const { others } = await party();
    const bob = others[0]!;
    const act = (suspended: boolean) =>
      call(`/v1/operator/users/${bob.id}/suspend`, KEY, "POST", { suspended, note: "abuse" });
    expect((await act(true)).status).toBe(204);
    expect(await bob.client.closes()).toBe(4003);
    expect((await call("/v1/me", bob.token)).status).toBe(403);
    expect((await act(false)).status).toBe(204);
    expect((await call("/v1/me", bob.token)).status).toBe(200);
    const { log } = (await (await call("/v1/operator/log", KEY)).json()) as { log: { action: string; target: string }[] };
    expect(log.slice(0, 2)).toMatchObject([
      { action: "user.restore", target: bob.id },
      { action: "user.suspend", target: bob.id },
    ]);
  });

  it("close a room for everyone", async () => {
    const { ann, others, entry } = await party();
    expect((await call(`/v1/operator/rooms/${entry.room.id}/close`, KEY, "POST", { note: "abuse" })).status).toBe(204);
    expect(await ann.closes()).toBe(4004);
    expect(await others[0]!.client.closes()).toBe(4004);
  });

  it("switch features off remotely and need a reason", async () => {
    const flag = (body: object) => call("/v1/operator/flags/rooms", KEY, "POST", body);
    expect((await flag({ enabled: false })).status).toBe(400);
    expect((await flag({ enabled: false, note: "incident" })).status).toBe(204);
    const { token } = await person("Ann");
    expect((await call("/v1/rooms", token, "POST", { name: "Room" })).status).toBe(503);
    await flag({ enabled: true, note: "over" });
    expect((await call("/v1/rooms", token, "POST", { name: "Room" })).status).toBe(201);
  });

  it("block words in chat, even disguised", async () => {
    await call("/v1/operator/terms/badword", KEY, "POST", { enabled: true, note: "slur" });
    const { ann, others } = await party();
    ann.send({ t: "chat.send", text: "you Bädw0rd, badwords" });
    expect((await others[0]!.client.until("chat")).message.text).toBe("you *******, badwords");
  });
});

describe("profile pictures", () => {
  const jpeg = (size = 500) => new Uint8Array(size).fill(7).map((b, i) => [0xff, 0xd8, 0xff][i] ?? b);
  const put = (token: string, data: Uint8Array) =>
    SELF.fetch(`${BASE}/v1/me/picture`, { method: "PUT", headers: { authorization: `Bearer ${token}` }, body: data });
  const get = (id: string) => call(`/v1/pictures/${id}`);

  it("are shown to the room, replaced and removed", async () => {
    const { others, entry } = await party(1);
    const bob = others[0]!;
    const first = ((await (await put(bob.token, jpeg())).json()) as { picture: string }).picture;
    const shown = await get(first);
    expect(shown.headers.get("content-type")).toBe("image/jpeg");
    expect(new Uint8Array(await shown.arrayBuffer())).toEqual(jpeg());

    const again = await call("/v1/join", bob.token, "POST", { roomId: entry.room.id });
    const client = await connect((await again.json()) as Entry, bob.id);
    const { members } = await client.until("welcome");
    expect(members.find((m) => m.userId === bob.id)?.picture).toBe(first);

    const second = ((await (await put(bob.token, jpeg(600))).json()) as { picture: string }).picture;
    expect((await get(first)).status).toBe(404);
    expect((await call("/v1/me/picture", bob.token, "DELETE")).status).toBe(204);
    expect((await get(second)).status).toBe(404);
  });

  it("must be small and really pictures", async () => {
    const { token } = await person("Ann");
    expect((await put(token, jpeg(90_000))).status).toBe(413);
    expect((await put(token, new TextEncoder().encode("<script>".repeat(50)))).status).toBe(400);
  });

  it("stay as evidence while a report is open", async () => {
    const { ann, others, entry } = await party(1);
    const bob = others[0]!;
    const { picture } = (await (await put(bob.token, jpeg())).json()) as { picture: string };
    const owner = await person("Reporter");
    const joined = await call("/v1/join", owner.token, "POST", { code: entry.code });
    expect(joined.status).toBe(200);
    const report = { roomId: entry.room.id, userId: bob.id, category: "sexual" };
    expect((await call("/v1/reports", owner.token, "POST", report)).status).toBe(201);
    await call("/v1/me/picture", bob.token, "DELETE");
    expect((await get(picture)).status).toBe(200);
    expect(ann.closed).toBeNull();
  });
});

it("passes on typing and reactions to the film without keeping them", async () => {
  const { ann, others } = await party(1);
  const bob = others[0]!;
  bob.client.send({ t: "typing" });
  expect((await ann.until("typing")).userId).toBe(bob.id);
  bob.client.send({ t: "cheer", emoji: "🔥" });
  expect(await ann.until("cheer")).toMatchObject({ userId: bob.id, emoji: "🔥" });
});
