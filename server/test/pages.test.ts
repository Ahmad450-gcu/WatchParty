import { expect, it, vi } from "vitest";
import { invitePage, youtubePlayerPage } from "../src/pages";

const room = { name: "Film night", members: 2, code: "ABCDEFGH" };

it("offers the app on the invite page once there is a download address", async () => {
  const html = await invitePage("token", room, "https://example.com/get?a=1&b=2").text();
  expect(html).toContain('<a href="https://example.com/get?a=1&#38;b=2">Get the app</a>');
});

it("leaves the download out when there is none", async () => {
  expect(await invitePage("token", room).text()).not.toContain("Get the app");
});

/** Runs the YouTube page against a pretend player that is over straight away. */
async function finishedFilm(start: number, duration = 464) {
  const script = /<script>\n([\s\S]*?)<\/script>/.exec(await youtubePlayerPage().text())![1]!;
  const sent: Record<string, any>[] = [];
  let poll = () => {};
  let events: Record<string, (e: { data: number }) => void> = {};
  const player = {
    at: 0, state: -1,
    getCurrentTime: () => player.at, getPlayerState: () => player.state, getDuration: () => duration,
    mute: vi.fn(), unMute: vi.fn(), setVolume: vi.fn(), setPlaybackRate: vi.fn(),
    playVideo: vi.fn(), pauseVideo: vi.fn(), seekTo: vi.fn(),
    loadVideoById: ({ startSeconds }: { startSeconds: number }) => ((player.at = startSeconds), (player.state = 0)),
  };
  const window: Record<string, any> = {
    flutter_inappwebview: { callHandler: (_: string, m: Record<string, any>) => sent.push(m) },
  };
  const YT = { Player: function (_: string, o: { events: typeof events }) { events = o.events; return player; } };
  const document = { createElement: () => ({}), head: { appendChild: () => {} } };
  new Function("window", "document", "location", "YT", "setInterval", script)(
    window, document, { origin: "https://party.test" }, YT, (f: () => void) => ((poll = f), 1),
  );
  window.onYouTubeIframeAPIReady();
  events.onReady!({ data: 0 });
  window.party.load("film", start);
  poll();
  return { party: window.party, player, last: () => sent.at(-1)! };
}

it("can play a YouTube film again after opening it at its end", async () => {
  const film = await finishedFilm(463.8);
  expect(film.last()).toMatchObject({ event: "position", loaded: true, state: 0 });
  film.party.seek(0);
  film.party.play();
  expect(film.player.seekTo).toHaveBeenCalledWith(0, true);
  expect(film.player.playVideo).toHaveBeenCalled();
});

it("does not take the last film's end for the next one being ready", async () => {
  expect((await finishedFilm(0)).last().loaded).toBe(false);
  expect((await finishedFilm(100)).last().loaded).toBe(false);
});
