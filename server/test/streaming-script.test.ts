// Runs the app's streaming script against a simulated page.
import { describe, expect, it, vi } from "vitest";
import source from "../../app/lib/players/streaming_script.dart?raw";

type Bag = Record<string, any>;
const script = /_script = r'''\n([\s\S]*?)\n''';/.exec(source)![1]!;

function video(duration: number, width = 1000): Bag {
  const v: Bag = {
    duration, currentTime: 10, paused: true, ended: false, seeking: false, readyState: 4,
    currentSrc: "blob:film", volume: 1, muted: false,
    getBoundingClientRect: () => ({ width, height: 500 }),
    play: () => ((v.paused = false), Promise.resolve()),
    pause: () => (v.paused = true),
  };
  return v;
}

function open(service: string, hostname: string, pathname: string, videos: Bag[], extra: Bag = {}, at: Bag = { hostname, pathname }) {
  const sent: Bag[] = [];
  let poll = () => {};
  const window: Bag = { flutter_inappwebview: { callHandler: (_: string, m: Bag) => sent.push(m) }, ...extra };
  window.top = window;
  const run = new Function("window", "location", "document", "setInterval", `(${script.trim()})(${JSON.stringify(service)}, ["netflix.com", "disneyplus.com"], () => "The film");`);
  run(window, at, { querySelectorAll: () => videos, querySelector: (q: string) => (q === extra.shows ? {} : null), body: { innerText: extra.says } }, (f: () => void) => (poll = f));
  return { window, sent, poll: () => poll() };
}

describe("streaming script", () => {
  it("does nothing on other sites or inside frames", () => {
    expect(open("netflix", "netflix.com.evil.test", "/watch/1", [video(5000)]).window.party).toBeUndefined();
    expect(open("netflix", "notnetflix.com", "/watch/1", [video(5000)]).window.party).toBeUndefined();
  });

  it("reports and controls the film", () => {
    const film = video(5400);
    const page = open("disney", "www.disneyplus.com", "/play/x", [video(30, 2000), film]);
    page.poll();
    expect(page.sent.at(-1)).toMatchObject({ event: "position", position: 10, duration: 5400, playing: false, name: "The film" });
    page.window.party.play();
    page.window.party.seek(600);
    page.window.party.volume(0.4);
    expect(film).toMatchObject({ paused: false, currentTime: 600, volume: 0.4 });
    page.window.party.pause();
    expect(film.paused).toBe(true);
  });

  it("ignores previews that autoplay on menus", () => {
    const page = open("netflix", "www.netflix.com", "/browse", [video(5400)]);
    page.poll();
    expect(page.sent).toEqual([{ event: "browsing", onTitle: false, opening: false, refused: "" }]);
  });

  it("tells a title that is still loading from a page that needs someone", () => {
    const loading = open("netflix", "www.netflix.com", "/watch/2", [], { shows: ".watch-video" });
    loading.poll();
    expect(loading.sent).toEqual([{ event: "browsing", onTitle: true, opening: true, refused: "" }]);
    const profiles = open("netflix", "www.netflix.com", "/watch/2", []);
    profiles.poll();
    expect(profiles.sent).toEqual([{ event: "browsing", onTitle: true, opening: false, refused: "" }]);
  });

  it("passes on the code when Netflix refuses to play", () => {
    for (const [text, code] of [
      ["Your Netflix session has expired. Error Code F7111-1957-205064", "F7111-1957-205064"],
      ["Pardon the interruption\nError code: E100", "E100"],
    ]) {
      const page = open("netflix", "www.netflix.com", "/watch/2", [], { says: text });
      page.poll();
      expect(page.sent.at(-1)).toMatchObject({ refused: code });
    }
  });

  it("trusts Netflix's own length over the video's", () => {
    const videoPlayer = { getAllPlayerSessionIds: () => ["watch-2"], getVideoPlayerBySessionId: () => ({ getDuration: () => 2976974 }) };
    const page = open("netflix", "www.netflix.com", "/watch/2", [video(898)], {
      netflix: { appContext: { state: { playerApp: { getAPI: () => ({ videoPlayer }) } } } },
    });
    page.poll();
    expect(page.sent.at(-1)!.duration).toBeCloseTo(2976.974);
  });

  it("moves Netflix through its own player, never the video element", () => {
    const seek = vi.fn();
    const film = video(5400);
    const videoPlayer = {
      getAllPlayerSessionIds: () => ["motion-billboard-1", "watch-2"],
      getVideoPlayerBySessionId: (id: string) => (id === "watch-2" ? { seek } : null),
    };
    const page = open("netflix", "www.netflix.com", "/watch/2", [film], {
      netflix: { appContext: { state: { playerApp: { getAPI: () => ({ videoPlayer }) } } } },
    });
    page.window.party.seek(61.5);
    expect(seek).toHaveBeenCalledWith(61500);
    expect(film.currentTime).toBe(10);
  });

  it("stops at the next episode and tells the room once", () => {
    const film = video(3000);
    const at = { hostname: "www.netflix.com", pathname: "/watch/1", origin: "https://www.netflix.com" };
    const page = open("netflix", at.hostname, at.pathname, [film], {}, at);
    Object.assign(film, { currentTime: 2900, paused: false });
    page.poll();
    at.pathname = "/watch/2";
    film.currentTime = 1;
    page.poll();
    page.poll();
    expect(film.paused).toBe(true);
    expect(page.sent.filter((m) => m.event === "next")).toEqual([
      { event: "next", address: "https://www.netflix.com/watch/2" },
    ]);
    expect(page.sent.at(-1)!.event).toBe("next");
  });

  it("keeps a paused film paused when moving it makes the player start", () => {
    const film = video(3000);
    const page = open("disney", "www.disneyplus.com", "/play/x", [film]);
    page.window.party.seek(60);
    film.paused = false;
    page.poll();
    expect(film.paused).toBe(true);
    page.window.party.play();
    page.poll();
    expect(film.paused).toBe(false);
  });

  it("reports the end once", () => {
    const film = video(5400);
    const page = open("disney", "www.disneyplus.com", "/play/x", [film]);
    film.ended = true;
    page.poll();
    page.poll();
    expect(page.sent.filter((m) => m.event === "ended")).toHaveLength(1);
  });
});
