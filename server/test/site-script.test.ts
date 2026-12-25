// Runs the app's website script against simulated pages and frames.
import { describe, expect, it, vi } from "vitest";
import source from "../../app/lib/players/site_script.dart?raw";

type Bag = Record<string, any>;
const script = /_script = r'''\n([\s\S]*?)\n''';/.exec(source)![1]!;

function video(duration: number, width = 800, extra: Bag = {}): Bag {
  const v: Bag = {
    duration, currentTime: 10, paused: true, ended: false, seeking: false, readyState: 4, loop: false,
    currentSrc: `film-${duration}`, volume: 1, muted: false,
    getBoundingClientRect: () => ({ width, height: width / 2 }),
    querySelector: () => null,
    play: vi.fn(() => ((v.paused = false), Promise.resolve())),
    pause: () => (v.paused = true),
    ...extra,
  };
  return v;
}

/** A page, or a frame inside [parent]. Messages between them arrive at once. */
function open(videos: Bag[], { watch = true, expected = 0, parent = null as Bag | null } = {}) {
  const sent: Bag[] = [];
  let poll = () => {};
  const listeners: ((e: Bag) => void)[] = [];
  const window: Bag = {
    flutter_inappwebview: { callHandler: (_: string, m: Bag) => sent.push(m) },
    addEventListener: (_: string, f: (e: Bag) => void) => listeners.push(f),
  };
  window.top = parent?.window ?? window;
  window.parent = window.top;
  // Real windows know who is speaking; here the only two are the page and a frame.
  window.postMessage = (data: Bag) => listeners.forEach((f) => f({ data, source: data.partyDo ? window.top : frame }));
  let frame: Bag | null = null;
  if (parent) parent.adopt(window);
  const document = { querySelectorAll: (s: string) => (s === "video" ? videos : []), querySelector: () => null, title: "The film" };
  new Function("window", "location", "document", "navigator", "setInterval", `(${script.trim()})(${watch}, ${expected});`)(
    window, { href: "https://films.test/watch?v=1" }, document, {}, (f: () => void) => (poll = f),
  );
  return { window, sent, poll: () => poll(), adopt: (w: Bag) => (frame = w) };
}

describe("website script", () => {
  it("finds and controls the main video, not decoration or small clips", () => {
    const film = video(3000);
    const page = open([video(20, 1600, { loop: true, muted: true }), video(300, 120), film]);
    page.poll();
    expect(page.sent.at(-1)).toMatchObject({ event: "position", position: 10, duration: 3000, playing: false, name: "The film" });
    page.window.party.play();
    page.window.party.seek(600);
    page.window.party.volume(0.4);
    expect(film).toMatchObject({ paused: false, currentTime: 600, volume: 0.4 });
    page.window.party.pause();
    expect(film.paused).toBe(true);
  });

  it("reaches a player inside another site's frame", () => {
    const film = video(3000);
    const page = open([]);
    const frame = open([film], { parent: page });
    frame.poll();
    page.poll();
    expect(page.sent.at(-1)).toMatchObject({ event: "position", duration: 3000 });
    expect(frame.sent).toEqual([]);
    page.window.party.play();
    page.window.party.seek(90);
    expect(film).toMatchObject({ paused: false, currentTime: 90 });
  });

  it("only looks while someone is still choosing", () => {
    const film = video(3000);
    const idle = video(NaN);
    const page = open([film, idle], { watch: false });
    page.poll();
    expect(page.sent.at(-1)).toMatchObject({ event: "position" });
    expect(idle.play).not.toHaveBeenCalled();
    expect(film.play).not.toHaveBeenCalled();
  });

  it("starts a video that loads only when played", () => {
    const film = video(NaN);
    const page = open([film]);
    page.poll();
    expect(page.sent.at(-1)).toMatchObject({ event: "none", waiting: true });
    expect(film.play).toHaveBeenCalledOnce();
    film.duration = 3000;
    page.poll();
    expect(page.sent.at(-1)).toMatchObject({ event: "position", duration: 3000 });
  });

  it("lets an advert finish before the film", () => {
    const player = video(30);
    const page = open([player], { expected: 3000 });
    page.poll();
    expect(page.sent.at(-1)).toMatchObject({ event: "intro" });
    page.window.party.pause();
    page.window.party.seek(600);
    expect(player).toMatchObject({ paused: false, currentTime: 10 });
    player.duration = 3000;
    page.poll();
    expect(page.sent.at(-1)).toMatchObject({ event: "position" });
  });

  it("says when a video is live, and reports the end once", () => {
    const live = open([video(Infinity)]);
    live.poll();
    expect(live.sent.at(-1)).toMatchObject({ event: "none", live: true });

    const film = video(3000, 800, { ended: true });
    const page = open([film]);
    page.poll();
    page.poll();
    expect(page.sent.filter((m) => m.event === "ended")).toHaveLength(1);
  });
});
