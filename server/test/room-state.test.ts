import { beforeEach, describe, expect, it } from "vitest";
import type { ItemInput } from "../src/protocol";
import * as r from "../src/room-state";

const video: ItemInput = { provider: "youtube", ref: "M7lc1UVf-VE", title: "Video", durationMs: 600_000 };
const T = 1_000_000;
let s: r.RoomState;

/** A room with host "ann" and "bob", playing item "v1" from zero at T. */
beforeEach(() => {
  s = r.createState("room", "Movie night", "ann", T);
  r.memberArrived(s, "bob", ["ann", "bob"], T);
  r.updateSettings(s, "ann", { control: "everyone" }, T);
  r.load(s, "ann", video, "v1", ["ann", "bob"], T - 1000);
  r.reportStatus(s, "ann", "v1", "ready", T - 600);
  r.reportStatus(s, "bob", "v1", "ready", T - r.START_LEAD_MS);
});

describe("loading", () => {
  it("starts only when everyone is ready", () => {
    r.load(s, "ann", video, "v2", ["ann", "bob"], T);
    expect(s.timeline).toMatchObject({ state: "waiting", positionMs: 0, waitingFor: ["ann", "bob"] });
    r.reportStatus(s, "ann", "v2", "ready", T + 500);
    expect(s.timeline.state).toBe("waiting");
    r.reportStatus(s, "bob", "v2", "ready", T + 900);
    expect(s.timeline).toMatchObject({ state: "playing", atServerMs: T + 900 + r.START_LEAD_MS, waitingFor: [] });
  });

  it("does not let one broken player hold up the room", () => {
    r.load(s, "ann", video, "v2", ["ann", "bob"], T);
    r.reportStatus(s, "ann", "v2", "ready", T);
    r.reportStatus(s, "bob", "v2", "failed", T);
    expect(s.timeline.state).toBe("playing");
  });

  it("gives up waiting at the deadline", () => {
    r.load(s, "ann", video, "v2", ["ann", "bob"], T);
    expect(r.nextDeadline(s)).toBe(T + r.LOAD_WAIT_MS);
    expect(r.tick(s, ["ann", "bob"], T + r.LOAD_WAIT_MS - 1).timeline).toBe(false);
    expect(r.tick(s, ["ann", "bob"], T + r.LOAD_WAIT_MS).timeline).toBe(true);
    expect(s.timeline.state).toBe("playing");
  });

  it("ignores readiness for a video the room has left", () => {
    r.load(s, "ann", video, "v2", ["ann"], T);
    expect(r.reportStatus(s, "ann", "v1", "ready", T)).toBe(false);
    expect(s.timeline.state).toBe("waiting");
  });
});

describe("playback", () => {
  it("computes the live position, including speed", () => {
    expect(r.positionAt(s, T + 5000)).toBe(5000);
    r.setRate(s, "ann", "v1", 2, T + 5000);
    expect(r.positionAt(s, T + 6000)).toBe(7000);
  });

  it("never runs past the end or before the scheduled start", () => {
    expect(r.positionAt(s, T - 200)).toBe(0);
    expect(r.positionAt(s, T + 9_999_999)).toBe(600_000);
  });

  it("pauses where the person saw it, unless that is implausible", () => {
    r.pause(s, "bob", "v1", T + 5000, 4800);
    expect(s.timeline).toMatchObject({ state: "paused", positionMs: 4800, by: "bob" });
    r.play(s, "bob", "v1", T + 6000);
    r.pause(s, "bob", "v1", T + 7300, 400_000);
    expect(s.timeline.positionMs).toBe(5800);
  });

  it("orders simultaneous seeks so everyone ends in one place", () => {
    r.seek(s, "ann", "v1", 100_000, T + 10);
    r.seek(s, "bob", "v1", 200_000, T + 10);
    expect(s.timeline.positionMs).toBe(200_000);
    expect(s.timeline.state).toBe("playing");
  });

  it("follows a lone viewer's player but nobody's in company", () => {
    r.play(s, "ann", "v1", T);
    expect(r.anchor(s, "ann", "v1", 5000, ["ann"], T + 100)).toBe(false);
    expect(r.anchor(s, "ann", "v1", 5000, ["ann", "bob"], T + 9000)).toBe(false);
    expect(r.anchor(s, "ann", "v1", 5000, ["ann"], T + 9000)).toBe(true);
    expect(r.positionAt(s, T + 10_000)).toBe(6000);
  });

  it("lets whoever skipped report where they landed, once and nearby", () => {
    r.play(s, "ann", "v1", T);
    r.seek(s, "ann", "v1", 60_000, T + 5000);
    const at = T + 8000;
    const there = r.positionAt(s, at);
    expect(r.anchor(s, "bob", "v1", there - 2000, ["ann", "bob"], at)).toBe(false);
    expect(r.anchor(s, "ann", "v1", there - 9000, ["ann", "bob"], at)).toBe(false);
    expect(r.anchor(s, "ann", "v1", there - 2000, ["ann", "bob"], at)).toBe(true);
    expect(r.positionAt(s, at)).toBe(there - 2000);
    expect(r.anchor(s, "ann", "v1", there - 4000, ["ann", "bob"], at + 1000)).toBe(false);
  });

  it("clamps seeks to the video and restarts from the end", () => {
    r.seek(s, "ann", "v1", 9_000_000, T);
    expect(s.timeline.positionMs).toBe(600_000);
    r.pause(s, "ann", "v1", T + 1000);
    r.play(s, "ann", "v1", T + 2000);
    expect(s.timeline.positionMs).toBe(0);
  });

  it("rejects commands meant for an earlier video", () => {
    r.load(s, "ann", video, "v2", ["ann"], T);
    expect(r.seek(s, "bob", "v1", 5000, T)).toEqual({ ok: false, code: "stale_item" });
  });

  it("enforces host-only control", () => {
    r.updateSettings(s, "ann", { control: "host" }, T);
    expect(r.pause(s, "bob", "v1", T)).toEqual({ ok: false, code: "not_allowed" });
    expect(r.pause(s, "ann", "v1", T).ok).toBe(true);
    expect(r.updateSettings(s, "bob", { control: "everyone" }, T).ok).toBe(false);
  });

  it("runs a retried command only once", () => {
    expect(r.claimCommand(s, "ann", "c1")).toBe(true);
    expect(r.claimCommand(s, "ann", "c1")).toBe(false);
    expect(r.claimCommand(s, "bob", "c1")).toBe(true);
  });
});

describe("stalls", () => {
  it("holds the room for a stalled member and resumes where it stopped", () => {
    r.reportStatus(s, "bob", "v1", "stalled", T + 5000);
    expect(s.timeline).toMatchObject({ state: "waiting", positionMs: 5000, waitingFor: ["bob"], cause: "stall" });
    r.reportStatus(s, "bob", "v1", "ready", T + 9000);
    expect(s.timeline).toMatchObject({ state: "playing", positionMs: 5000 });
  });

  it("waits for everyone who stalls, not just the first", () => {
    r.reportStatus(s, "bob", "v1", "stalled", T + 5000);
    r.reportStatus(s, "ann", "v1", "stalled", T + 5500);
    r.reportStatus(s, "bob", "v1", "ready", T + 6000);
    expect(s.timeline).toMatchObject({ state: "waiting", waitingFor: ["ann"] });
  });

  it("carries on when the room prefers not to wait", () => {
    r.updateSettings(s, "ann", { waitForAll: false }, T);
    expect(r.reportStatus(s, "bob", "v1", "stalled", T + 5000)).toBe(false);
    expect(s.timeline.state).toBe("playing");
  });

  it("does not resume a video someone paused meanwhile", () => {
    r.reportStatus(s, "bob", "v1", "stalled", T + 5000);
    r.pause(s, "ann", "v1", T + 5500);
    r.reportStatus(s, "bob", "v1", "ready", T + 6000);
    expect(s.timeline.state).toBe("paused");
    expect(r.nextDeadline(s)).toBeNull();
  });

  it("stops waiting for someone who left", () => {
    r.reportStatus(s, "bob", "v1", "stalled", T + 5000);
    expect(r.memberGone(s, "bob", ["ann"], false, T + 6000).timelineChanged).toBe(true);
    expect(s.timeline.state).toBe("playing");
  });
});

describe("queue", () => {
  it("advances once when several players report the end", () => {
    r.queueAdd(s, "bob", video, "v2");
    r.queueAdd(s, "bob", video, "v3");
    const end = T + 600_000;
    expect(r.ended(s, "ann", "v1", ["ann", "bob"], end).ok).toBe(true);
    expect(r.ended(s, "bob", "v1", ["ann", "bob"], end)).toEqual({ ok: false, code: "stale_item" });
    expect(s.current?.id).toBe("v2");
    expect(s.queue.map((i) => i.id)).toEqual(["v3"]);
  });

  it("refuses an implausible end", () => {
    expect(r.ended(s, "bob", "v1", ["ann", "bob"], T + 60_000).ok).toBe(false);
  });

  it("starts a finished film from the beginning, even if it was called over early", () => {
    const at = T + 598_000;
    expect(r.ended(s, "ann", "v1", ["ann"], at).ok).toBe(true);
    expect(s.timeline).toMatchObject({ state: "paused", cause: "ended" });
    r.play(s, "ann", "v1", at + 1000);
    expect(s.timeline).toMatchObject({ state: "playing", positionMs: 0 });
  });

  it("reorders, and lets people remove their own additions", () => {
    for (const id of ["a", "b", "c"]) r.queueAdd(s, id === "b" ? "bob" : "ann", video, id);
    r.queueMove(s, "ann", "c", 0);
    expect(s.queue.map((i) => i.id)).toEqual(["c", "a", "b"]);
    r.updateSettings(s, "ann", { control: "host" }, T);
    expect(r.queueRemove(s, "bob", "a").ok).toBe(false);
    expect(r.queueRemove(s, "bob", "b").ok).toBe(true);
  });
});

describe("host", () => {
  it("survives a brief disconnection", () => {
    r.memberGone(s, "ann", ["bob"], false, T);
    r.memberArrived(s, "ann", ["bob", "ann"], T);
    expect(r.tick(s, ["bob", "ann"], T + r.HOST_GRACE_MS).host).toBe(false);
    expect(s.hostId).toBe("ann");
  });

  it("passes on after the grace period, or at once when they leave", () => {
    r.memberGone(s, "ann", ["bob"], false, T);
    expect(r.tick(s, ["bob"], T + r.HOST_GRACE_MS).host).toBe(true);
    expect(s.hostId).toBe("bob");
    r.memberArrived(s, "cat", ["bob", "cat"], T);
    r.memberGone(s, "bob", ["cat"], true, T);
    expect(s.hostId).toBe("cat");
  });

  it("pauses when the last person goes", () => {
    r.memberGone(s, "ann", [], false, T + 5000);
    expect(s.timeline).toMatchObject({ state: "paused", positionMs: 5000 });
  });
});

describe("crowns", () => {
  const denied = { ok: false, code: "not_allowed" };
  beforeEach(() => {
    r.updateSettings(s, "ann", { control: "host" }, T);
    r.memberArrived(s, "cat", ["ann", "bob", "cat"], T);
  });

  it("starts a room with only its creator in control", () => {
    const fresh = r.createState("room", "Movie night", "ann", T);
    r.memberArrived(fresh, "bob", ["ann", "bob"], T);
    expect(r.canControl(fresh, "ann")).toBe(true);
    expect(r.canControl(fresh, "bob")).toBe(false);
  });

  it("lets several people control the film, until it is taken back", () => {
    expect(r.seek(s, "bob", "v1", 5000, T)).toEqual(denied);
    expect(r.setCrown(s, "ann", "bob", true).ok).toBe(true);
    expect(r.setCrown(s, "ann", "cat", true).ok).toBe(true);
    expect(r.seek(s, "bob", "v1", 5000, T).ok).toBe(true);
    expect(r.pause(s, "cat", "v1", T).ok).toBe(true);
    r.setCrown(s, "ann", "bob", false);
    expect(r.play(s, "bob", "v1", T)).toEqual(denied);
    expect(r.play(s, "cat", "v1", T).ok).toBe(true);
  });

  it("can only be handed out by the host", () => {
    r.setCrown(s, "ann", "bob", true);
    expect(r.setCrown(s, "bob", "cat", true)).toEqual(denied);
    expect(r.setCrown(s, "bob", "bob", false)).toEqual(denied);
    expect(r.setCrown(s, "ann", "stranger", true)).toEqual({ ok: false, code: "not_found" });
  });

  it("goes when someone is removed", () => {
    r.setCrown(s, "ann", "bob", true);
    r.removeMember(s, "ann", "bob");
    expect(s.crowned).toEqual([]);
  });

  it("decides who stands in, and the creator takes over again on return", () => {
    r.setCrown(s, "ann", "cat", true);
    r.memberGone(s, "ann", ["bob", "cat"], true, T);
    expect(s.hostId).toBe("cat");
    expect(r.removeMember(s, "cat", "ann")).toEqual(denied);
    r.memberArrived(s, "ann", ["bob", "cat", "ann"], T);
    expect(s.hostId).toBe("ann");
    expect(r.canControl(s, "cat")).toBe(true);
  });

  it("never leaves a room where nobody can press play", () => {
    r.memberGone(s, "bob", ["ann"], true, T);
    r.memberGone(s, "ann", [], true, T);
    r.memberArrived(s, "bob", ["bob"], T);
    expect(r.canControl(s, "bob")).toBe(false);
    r.tick(s, ["bob"], T + r.HOST_GRACE_MS);
    expect(r.canControl(s, "bob")).toBe(true);
  });

  it("hands the room over for good when the creator chooses to", () => {
    r.transferHost(s, "ann", "bob", ["ann", "bob"]);
    r.memberArrived(s, "ann", ["ann", "bob"], T);
    expect(s.hostId).toBe("bob");
    expect(r.canControl(s, "ann")).toBe(true);
  });

  it("applies to rooms saved before crowns existed", () => {
    const { crowned: _, ownerId: __, ...old } = r.createState("room", "Old", "ann", T);
    old.settings.control = "everyone";
    const state = old as r.RoomState;
    r.upgrade(state);
    expect([r.canControl(state, "ann"), r.canControl(state, "bob")]).toEqual([true, false]);
  });
});
