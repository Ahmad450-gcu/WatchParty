/**
 * The rules of a room, free of network and storage so every race can be tested.
 * Time is always passed in. Methods mutate the state and return what happened.
 */
import {
  MAX_QUEUE,
  type Item,
  type ItemInput,
  type RejectCode,
  type Settings,
  type Timeline,
} from "./protocol";

/** Play starts slightly in the future so everyone starts together. */
export const START_LEAD_MS = 300;
export const LOAD_WAIT_MS = 15_000;
export const STALL_WAIT_MS = 30_000;
export const HOST_GRACE_MS = 60_000;

export interface RoomState {
  id: string;
  name: string;
  hostId: string;
  /** Whose room it is. They become host again whenever they return. */
  ownerId: string;
  /** People besides the host who may control the film. */
  crowned: string[];
  settings: Settings;
  timeline: Timeline;
  current: Item | null;
  queue: Item[];
  removed: string[];
  /** Everyone who has been let in, so they can return to a locked room. */
  known: string[];
  waitDeadline: number | null;
  hostDeadline: number | null;
  recentCommands: string[];
}

export type Result = { ok: true } | { ok: false; code: RejectCode };
const OK: Result = { ok: true };
const no = (code: RejectCode): Result => ({ ok: false, code });

export function createState(id: string, name: string, hostId: string, now: number): RoomState {
  return {
    id,
    name,
    hostId,
    ownerId: hostId,
    crowned: [],
    settings: { control: "host", waitForAll: true, locked: false },
    timeline: {
      revision: 0,
      state: "idle",
      positionMs: 0,
      rate: 1,
      atServerMs: now,
      waitingFor: [],
      by: null,
      cause: "none",
    },
    current: null,
    queue: [],
    removed: [],
    known: [hostId],
    waitDeadline: null,
    hostDeadline: null,
    recentCommands: [],
  };
}

/** Rooms saved before crowns existed get the rules new rooms start with. */
export function upgrade(state: RoomState): void {
  if (state.crowned) return;
  state.crowned = [];
  state.ownerId = state.hostId;
  state.settings.control = "host";
}

export function positionAt(state: RoomState, now: number): number {
  const { timeline, current } = state;
  if (timeline.state !== "playing") return timeline.positionMs;
  const position = timeline.positionMs + Math.max(0, now - timeline.atServerMs) * timeline.rate;
  return current?.durationMs ? Math.min(position, current.durationMs) : position;
}

export function canControl(state: RoomState, userId: string): boolean {
  return state.settings.control === "everyone" || state.hostId === userId || state.crowned.includes(userId);
}

/** Returns true the first time a command id is seen, so retries are harmless. */
export function claimCommand(state: RoomState, userId: string, commandId: string): boolean {
  const key = `${userId}:${commandId}`;
  if (state.recentCommands.includes(key)) return false;
  state.recentCommands.push(key);
  if (state.recentCommands.length > 200) state.recentCommands.splice(0, 100);
  return true;
}

function change(state: RoomState, next: Partial<Timeline> & Pick<Timeline, "cause" | "by">, now: number): void {
  const leavingWait = next.state !== undefined && next.state !== "waiting";
  state.timeline = {
    ...state.timeline,
    atServerMs: now,
    ...next,
    ...(leavingWait ? { waitingFor: [] } : {}),
    revision: state.timeline.revision + 1,
  };
  if (leavingWait) state.waitDeadline = null;
}

function guard(state: RoomState, userId: string, itemId: string): Result {
  if (!canControl(state, userId)) return no("not_allowed");
  if (!state.current) return no("nothing_playing");
  // Commands name the video they were meant for. One aimed at a video the room
  // has already left must not affect the next one.
  if (state.current.id !== itemId) return no("stale_item");
  return OK;
}

export function play(state: RoomState, userId: string, itemId: string, now: number): Result {
  const allowed = guard(state, userId, itemId);
  if (!allowed.ok || state.timeline.state === "playing") return allowed;
  // Players may call a film over a little before its last moment.
  const atEnd =
    state.timeline.cause === "ended" ||
    (state.current?.durationMs && state.timeline.positionMs >= state.current.durationMs - 500);
  change(
    state,
    {
      state: "playing",
      positionMs: atEnd ? 0 : state.timeline.positionMs,
      atServerMs: now + START_LEAD_MS,
      by: userId,
      cause: "play",
    },
    now,
  );
  return OK;
}

export function pause(
  state: RoomState,
  userId: string,
  itemId: string,
  now: number,
  seenPositionMs?: number,
): Result {
  const allowed = guard(state, userId, itemId);
  if (!allowed.ok || state.timeline.state === "paused") return allowed;
  const actual = positionAt(state, now);
  // Stop on the frame the person saw, unless their position is implausible.
  const positionMs =
    seenPositionMs !== undefined && Math.abs(seenPositionMs - actual) < 2000 ? seenPositionMs : actual;
  change(state, { state: "paused", positionMs, by: userId, cause: "pause" }, now);
  return OK;
}

export function seek(state: RoomState, userId: string, itemId: string, positionMs: number, now: number): Result {
  const allowed = guard(state, userId, itemId);
  if (!allowed.ok) return allowed;
  const target = state.current?.durationMs ? Math.min(positionMs, state.current.durationMs) : positionMs;
  const playing = state.timeline.state === "playing";
  change(
    state,
    { positionMs: target, atServerMs: playing ? now + START_LEAD_MS : now, by: userId, cause: "seek" },
    now,
  );
  return OK;
}

/**
 * Continues from where a lone viewer's player really is, so that a slow start
 * never costs them part of the film. With company, players follow the room,
 * except that whoever just skipped may report the nearby frame it landed on.
 */
export function anchor(state: RoomState, userId: string, itemId: string, positionMs: number, present: string[], now: number): boolean {
  if (state.current?.id !== itemId || state.timeline.state !== "playing") return false;
  if (!canControl(state, userId)) return false;
  const { cause, by, atServerMs } = state.timeline;
  const landed = cause === "seek" && by === userId && now < atServerMs + 10_000 && Math.abs(positionMs - positionAt(state, now)) < 3000;
  if (!landed && present.some((u) => u !== userId)) return false;
  // A change that has yet to begin must not be overwritten by an older report.
  if (now < state.timeline.atServerMs + 500) return false;
  change(state, { positionMs, by: state.timeline.by, cause: "sync" }, now);
  return true;
}

export function setRate(state: RoomState, userId: string, itemId: string, rate: number, now: number): Result {
  const allowed = guard(state, userId, itemId);
  if (!allowed.ok) return allowed;
  change(state, { positionMs: positionAt(state, now), rate, by: userId, cause: "rate" }, now);
  return OK;
}

function start(state: RoomState, item: Item | null, by: string | null, present: string[], now: number): void {
  state.current = item;
  if (!item) {
    change(state, { state: "idle", positionMs: 0, rate: 1, by, cause: "ended" }, now);
    return;
  }
  // Give everyone a chance to load before the first frame.
  change(
    state,
    { state: "waiting", positionMs: 0, rate: 1, waitingFor: [...new Set(present)], by, cause: "load" },
    now,
  );
  state.waitDeadline = now + LOAD_WAIT_MS;
}

export function load(
  state: RoomState,
  userId: string,
  input: ItemInput,
  itemId: string,
  present: string[],
  now: number,
): Result {
  if (!canControl(state, userId)) return no("not_allowed");
  start(state, { ...input, id: itemId, addedBy: userId }, userId, present, now);
  return OK;
}

export function skip(state: RoomState, userId: string, itemId: string, present: string[], now: number): Result {
  const allowed = guard(state, userId, itemId);
  if (!allowed.ok) return allowed;
  start(state, state.queue.shift() ?? null, userId, present, now);
  return OK;
}

/** Reported by players. Only the first report for a video has any effect. */
export function ended(state: RoomState, userId: string, itemId: string, present: string[], now: number): Result {
  if (!state.current || state.current.id !== itemId) return no("stale_item");
  const duration = state.current.durationMs;
  const plausible = duration ? positionAt(state, now) >= duration - 5000 : canControl(state, userId);
  if (!plausible) return no("not_allowed");
  const next = state.queue.shift();
  if (next) {
    start(state, next, null, present, now);
  } else {
    change(state, { state: "paused", positionMs: positionAt(state, now), by: null, cause: "ended" }, now);
  }
  return OK;
}

function resume(state: RoomState, now: number): void {
  change(state, { state: "playing", atServerMs: now + START_LEAD_MS, by: null, cause: "resume" }, now);
}

function stopWaitingFor(state: RoomState, userId: string, now: number): boolean {
  const { timeline } = state;
  if (timeline.state !== "waiting" || !timeline.waitingFor.includes(userId)) return false;
  const waitingFor = timeline.waitingFor.filter((u) => u !== userId);
  if (waitingFor.length === 0) resume(state, now);
  else state.timeline = { ...timeline, waitingFor, revision: timeline.revision + 1 };
  return true;
}

/** Returns true when the timeline changed. */
export function reportStatus(
  state: RoomState,
  userId: string,
  itemId: string,
  status: "ready" | "stalled" | "failed",
  now: number,
  durationMs?: number,
): boolean {
  if (!state.current || state.current.id !== itemId) return false;
  let learned = false;
  if (durationMs && durationMs > 0 && !state.current.durationMs) {
    state.current = { ...state.current, durationMs: Math.round(durationMs) };
    learned = true;
  }
  if (status !== "stalled") return stopWaitingFor(state, userId, now) || learned;
  if (!state.settings.waitForAll) return learned;
  const { timeline } = state;
  if (timeline.state === "playing") {
    change(
      state,
      { state: "waiting", positionMs: positionAt(state, now), waitingFor: [userId], by: userId, cause: "stall" },
      now,
    );
    state.waitDeadline = now + STALL_WAIT_MS;
    return true;
  }
  if (timeline.state === "waiting" && !timeline.waitingFor.includes(userId)) {
    state.timeline = {
      ...timeline,
      waitingFor: [...timeline.waitingFor, userId],
      revision: timeline.revision + 1,
    };
    return true;
  }
  return learned;
}

export function queueAdd(state: RoomState, userId: string, input: ItemInput, itemId: string): Result {
  if (!canControl(state, userId)) return no("not_allowed");
  if (state.queue.length >= MAX_QUEUE) return no("queue_full");
  state.queue.push({ ...input, id: itemId, addedBy: userId });
  return OK;
}

export function queueRemove(state: RoomState, userId: string, itemId: string): Result {
  const index = state.queue.findIndex((i) => i.id === itemId);
  if (index < 0) return no("not_found");
  // People may always take back what they added themselves.
  if (!canControl(state, userId) && state.queue[index]!.addedBy !== userId) return no("not_allowed");
  state.queue.splice(index, 1);
  return OK;
}

export function queueMove(state: RoomState, userId: string, itemId: string, toIndex: number): Result {
  if (!canControl(state, userId)) return no("not_allowed");
  const index = state.queue.findIndex((i) => i.id === itemId);
  if (index < 0) return no("not_found");
  const [item] = state.queue.splice(index, 1);
  state.queue.splice(Math.min(toIndex, state.queue.length), 0, item!);
  return OK;
}

export function updateSettings(state: RoomState, userId: string, next: Partial<Settings>, now: number): Result {
  if (state.hostId !== userId) return no("not_allowed");
  const defined = Object.fromEntries(Object.entries(next).filter(([, v]) => v !== undefined));
  state.settings = { ...state.settings, ...defined };
  if (!state.settings.waitForAll && state.timeline.state === "waiting" && state.timeline.cause === "stall") {
    resume(state, now);
  }
  return OK;
}

export function removeMember(state: RoomState, userId: string, target: string): Result {
  if (state.hostId !== userId || target === userId || target === state.ownerId) return no("not_allowed");
  if (!state.known.includes(target)) return no("not_found");
  state.known = state.known.filter((u) => u !== target);
  state.crowned = state.crowned.filter((u) => u !== target);
  if (!state.removed.includes(target)) state.removed.push(target);
  return OK;
}

export function transferHost(state: RoomState, userId: string, target: string, present: string[]): Result {
  if (state.hostId !== userId) return no("not_allowed");
  if (!present.includes(target)) return no("not_found");
  // Someone only standing in for the owner cannot give the room away.
  if (state.ownerId === userId) state.ownerId = target;
  state.hostId = target;
  state.hostDeadline = null;
  // They were trusted with the film until now, and the new host can undo it.
  state.crowned = [...state.crowned.filter((u) => u !== target && u !== userId), userId];
  return OK;
}

/** Only the host hands out crowns, to as many people as they like. */
export function setCrown(state: RoomState, userId: string, target: string, on: boolean): Result {
  if (state.hostId !== userId || target === userId) return no("not_allowed");
  if (!state.known.includes(target)) return no("not_found");
  state.crowned = state.crowned.filter((u) => u !== target);
  if (on) state.crowned.push(target);
  return OK;
}

/** Lets someone in, before they have connected. */
export function admit(state: RoomState, userId: string): void {
  if (!state.known.includes(userId)) state.known.push(userId);
}

/** Someone connected. `present` includes them. */
export function memberArrived(state: RoomState, userId: string, present: string[], now: number): void {
  admit(state, userId);
  if (userId === state.ownerId) state.hostId = userId;
  if (userId === state.hostId) state.hostDeadline = null;
  // Nobody may be left in a room where no one can press play.
  else if (!present.includes(state.hostId)) state.hostDeadline ??= now + HOST_GRACE_MS;
}

/** Whoever already has a crown comes first, then whoever has been here longest. */
function heir(state: RoomState, present: string[]): string {
  return present.find((u) => state.crowned.includes(u)) ?? present[0]!;
}

/** Someone's last connection ended. `present` is ordered by arrival and excludes them. */
export function memberGone(
  state: RoomState,
  userId: string,
  present: string[],
  deliberate: boolean,
  now: number,
): { timelineChanged: boolean } {
  let timelineChanged = false;
  if (present.length === 0) {
    if (state.timeline.state === "playing" || state.timeline.state === "waiting") {
      change(state, { state: "paused", positionMs: positionAt(state, now), by: null, cause: "empty" }, now);
      timelineChanged = true;
    }
  } else {
    timelineChanged = stopWaitingFor(state, userId, now);
  }
  if (userId === state.hostId && present.length > 0) {
    if (deliberate) {
      state.hostId = heir(state, present);
      state.hostDeadline = null;
    } else {
      state.hostDeadline = now + HOST_GRACE_MS;
    }
  }
  return { timelineChanged };
}

/** Applies any deadline that has passed. */
export function tick(state: RoomState, present: string[], now: number): { timeline: boolean; host: boolean } {
  const result = { timeline: false, host: false };
  if (state.waitDeadline !== null && now >= state.waitDeadline) {
    state.waitDeadline = null;
    if (state.timeline.state === "waiting") {
      resume(state, now);
      result.timeline = true;
    }
  }
  if (state.hostDeadline !== null && now >= state.hostDeadline) {
    state.hostDeadline = null;
    if (!present.includes(state.hostId) && present.length > 0) {
      state.hostId = heir(state, present);
      result.host = true;
    }
  }
  return result;
}

export function nextDeadline(state: RoomState): number | null {
  const all = [state.waitDeadline, state.hostDeadline].filter((d): d is number => d !== null);
  return all.length ? Math.min(...all) : null;
}
