import { z } from "zod";
import type { MediaKind } from "./media";

export const MAX_MEMBERS = 8;
export const MAX_QUEUE = 100;
export const MAX_CHAT_LENGTH = 1000;
export const CHAT_HISTORY = 100;
export const CHEERS = ["😂", "❤️", "😮", "😢", "👏", "🔥"] as const;

/** Streaming services played on their own site, each member signed in to their own account. */
export const STREAMING_HOSTS = {
  netflix: ["netflix.com"],
  prime: ["primevideo.com", "amazon.com"],
  disney: ["disneyplus.com"],
  max: ["max.com", "hbomax.com"],
  hulu: ["hulu.com"],
  crunchyroll: ["crunchyroll.com"],
} as const;

export function hostMatches(url: string, hosts: readonly string[]): boolean {
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    return false;
  }
  return (
    parsed.protocol === "https:" &&
    parsed.username === "" &&
    parsed.password === "" &&
    hosts.some((h) => parsed.hostname === h || parsed.hostname.endsWith(`.${h}`))
  );
}

const httpsUrl = z
  .string()
  .max(2048)
  .refine((value) => {
    try {
      const url = new URL(value);
      return url.protocol === "https:" && url.username === "" && url.password === "";
    } catch {
      return false;
    }
  }, "must be an https link");

/** A page on an ordinary public website, never an address inside someone's own network. */
const publicPage = httpsUrl.refine((value) => {
  const { hostname, port } = new URL(value);
  return (
    port === "" &&
    /\.[a-z][a-z0-9-]*$/i.test(hostname) &&
    !/\.(local|localhost|internal|lan|home|arpa|test|invalid)$/i.test(hostname)
  );
}, "must be a public website");

const itemBase = {
  title: z.string().trim().min(1).max(200),
  thumbnail: httpsUrl.optional(),
  durationMs: z.number().int().positive().max(86_400_000).optional(),
};

export const itemInput = z.discriminatedUnion("provider", [
  z.object({ provider: z.literal("youtube"), ref: z.string().regex(/^[\w-]{11}$/), ...itemBase }),
  z.object({ provider: z.literal("direct"), ref: httpsUrl, ...itemBase }),
  z.object({ provider: z.literal("web"), ref: publicPage, ...itemBase }),
  z.object({
    provider: z.literal("file"),
    /** Fingerprint of the file. The file itself never leaves a member's device. */
    ref: z.string().regex(/^[a-f0-9]{64}$/),
    sizeBytes: z.number().int().positive(),
    ...itemBase,
  }),
  z
    .object({
      provider: z.literal("streaming"),
      service: z.enum(["netflix", "prime", "disney", "max", "hulu", "crunchyroll"]),
      ref: httpsUrl,
      ...itemBase,
    })
    .refine((item) => hostMatches(item.ref, STREAMING_HOSTS[item.service]), "link is not from that service"),
]);

export type ItemInput = z.infer<typeof itemInput>;
export type Item = ItemInput & { id: string; addedBy: string };

const id = z.string().min(1).max(64);
const positionMs = z.number().finite().min(0).max(86_400_000);

/** Something uploaded to the room beforehand. What kind it is comes from the upload. */
const chatMedia = z.object({
  id,
  width: z.number().int().min(1).max(10_000).optional(),
  height: z.number().int().min(1).max(10_000).optional(),
  durationMs: z.number().int().min(1).max(600_000).optional(),
  /** Loudness over time, from 0 to 9, to draw a voice message. */
  levels: z.array(z.number().int().min(0).max(9)).max(48).optional(),
});

export const clientMessage = z.discriminatedUnion("t", [
  z.object({ t: z.literal("clock"), c: z.number() }),
  z.object({ t: z.literal("play"), id, itemId: id }),
  z.object({ t: z.literal("pause"), id, itemId: id, positionMs: positionMs.optional() }),
  z.object({ t: z.literal("seek"), id, itemId: id, positionMs }),
  z.object({ t: z.literal("rate"), id, itemId: id, rate: z.number().min(0.25).max(2) }),
  z.object({ t: z.literal("load"), id, item: itemInput }),
  z.object({ t: z.literal("skip"), id, itemId: id }),
  z.object({ t: z.literal("ended"), id, itemId: id }),
  z.object({
    t: z.literal("status"),
    itemId: id,
    state: z.enum(["ready", "stalled", "failed"]),
    reason: z.string().max(200).optional(),
    durationMs: positionMs.optional(),
  }),
  /** From someone watching alone whose player started late or loaded slowly. */
  z.object({ t: z.literal("anchor"), itemId: id, positionMs }),
  z.object({ t: z.literal("queue.add"), id, item: itemInput }),
  z.object({ t: z.literal("queue.remove"), id, itemId: id }),
  z.object({ t: z.literal("queue.move"), id, itemId: id, toIndex: z.number().int().min(0).max(MAX_QUEUE) }),
  z.object({
    t: z.literal("chat.send"),
    id,
    /** May be empty when something is attached. */
    text: z.string().trim().max(MAX_CHAT_LENGTH),
    replyTo: id.optional(),
    media: chatMedia.optional(),
  }),
  z.object({ t: z.literal("chat.delete"), id, messageId: id }),
  z.object({ t: z.literal("chat.react"), id, messageId: id, emoji: z.string().min(1).max(16) }),
  z.object({
    t: z.literal("settings"),
    id,
    control: z.enum(["everyone", "host"]).optional(),
    waitForAll: z.boolean().optional(),
    locked: z.boolean().optional(),
  }),
  z.object({ t: z.literal("member.remove"), id, userId: id }),
  z.object({ t: z.literal("host.transfer"), id, userId: id }),
  z.object({ t: z.literal("crown"), id, userId: id, on: z.boolean() }),
  z.object({ t: z.literal("invite.rotate"), id }),
  z.object({ t: z.literal("typing") }),
  /** A reaction to the film, shown for a moment and not kept. */
  z.object({ t: z.literal("cheer"), emoji: z.enum(CHEERS) }),
  z.object({ t: z.literal("leave") }),
]);

export type ClientMessage = z.infer<typeof clientMessage>;

export interface Timeline {
  revision: number;
  state: "idle" | "playing" | "paused" | "waiting";
  positionMs: number;
  rate: number;
  /** Server time at which positionMs is correct. May be slightly in the future. */
  atServerMs: number;
  waitingFor: string[];
  /** Who caused the latest change, so the app can say so. */
  by: string | null;
  cause: "play" | "pause" | "seek" | "rate" | "load" | "stall" | "sync" | "resume" | "empty" | "ended" | "none";
}

export interface Settings {
  /** "host" means the host and everyone they gave a crown. */
  control: "everyone" | "host";
  waitForAll: boolean;
  locked: boolean;
}

export interface Member {
  userId: string;
  name: string;
  /** Id of their profile picture. */
  picture?: string;
  joinedAt: number;
  playback: "ready" | "stalled" | "failed" | "loading";
  reason?: string;
}

export type ChatMedia = z.infer<typeof chatMedia> & { kind: MediaKind };

export interface ChatMessage {
  id: string;
  userId: string;
  name: string;
  text: string;
  replyTo?: string;
  media?: ChatMedia;
  at: number;
  reactions: Record<string, string[]>;
}

export type RejectCode =
  | "not_allowed"
  | "stale_item"
  | "queue_full"
  | "not_found"
  | "rate_limited"
  | "invalid"
  | "nothing_playing";

export interface Invite {
  secret: string;
  code: string;
}

export type ServerMessage =
  | { t: "clock"; c: number; s: number }
  | {
      t: "welcome";
      you: string;
      room: { id: string; name: string };
      hostId: string;
      crowned: string[];
      settings: Settings;
      current: Item | null;
      timeline: Timeline;
      queue: Item[];
      members: Member[];
      chat: ChatMessage[];
      invite: Invite;
      s: number;
    }
  | { t: "timeline"; timeline: Timeline; current?: Item | null }
  | { t: "members"; members: Member[]; hostId: string; crowned: string[] }
  | { t: "queue"; queue: Item[] }
  | { t: "settings"; settings: Settings }
  | { t: "invite"; invite: Invite }
  | { t: "chat"; message: ChatMessage }
  | { t: "chat.deleted"; messageId: string }
  | { t: "chat.reactions"; messageId: string; reactions: Record<string, string[]> }
  | { t: "typing"; userId: string }
  | { t: "cheer"; userId: string; emoji: string }
  | { t: "ack"; id: string }
  | { t: "reject"; id: string; code: RejectCode }
  | { t: "removed" }
  | { t: "closed" };
