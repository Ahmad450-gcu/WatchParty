# Architecture

Version 0.1, 2026-12-25. What has been proven so far, and what has not, is stated where it matters.

## 1. Overview

```mermaid
flowchart LR
  subgraph Device
    UI[Flutter app]
    SE[Sync engine]
    P[Providers]
    UI --> SE --> P
  end
  UI -- HTTPS --> API[Cloudflare Worker API]
  SE -- WebSocket --> R[Room object, one per room]
  API --> R
  API --> DB[(D1: accounts, reports)]
  UI -- voice, video --> LK[LiveKit]
  API -- short-lived tokens --> UI
  P --> YT[YouTube, Netflix, direct links, local files]
```

Our servers carry timing, chat and membership only. Video goes straight from its source to each viewer, which keeps costs low and means we never handle the content.

## 2. Technology choices

| Part | Choice | Why | Alternative rejected |
|---|---|---|---|
| App | Flutter | One codebase for Windows, Android and later iPhone. Already installed here | Electron plus React Native: two apps to maintain |
| Rooms | Cloudflare Durable Objects (TypeScript) | One single-threaded object per room gives natural command ordering; available on the free plan | Node server: free hosts commonly sleep, and scaling needs extra parts |
| Accounts and data | Cloudflare D1 (SQLite) | Same platform as the rooms, runs fully on a developer PC, never pauses | Supabase: a second service to run, and free projects pause after a week |
| Voice and video | LiveKit | Supports Windows, Android and iOS from Flutter; open source, so we can self-host later | Direct peer-to-peer: poor scaling at 8 people |
| Files and links | media_kit | Handles both platforms with precise control | Separate native player per platform |
| Web content | flutter_inappwebview | Covers Windows, Android and iOS | webview_windows: Windows only |
| Window control | window_manager, kept at 0.5 | 0.6 and later compile a very large extra library on every build | |

Two dependencies need watching. The latest stable `flutter_inappwebview` (6.1.5) and `webview_windows` are both about two years old. The provider interface below lets us replace either without touching the rest of the app.

## 3. Repository layout

```text
app/                     Flutter app
  lib/sync/              clock, timeline and drift rules, no interface code
  lib/room/              server connection, room state, links
  lib/players/           one player per kind of source
  lib/call/              voice and camera
  lib/ui/                screens and theme
  test/                  fast tests
  test_live/             several real clients against a local server
  integration_test/      the real app, driven end to end
server/                  Cloudflare Worker, room object, tests
  src/room-state.ts      the rules of a room, no network code
docs/
```

`lib/sync` has no interface code, so its rules can be tested exhaustively with simulated time.

## 4. Provider interface

Every source implements the same contract:

- `load`, `play`, `pause`, `seek`, `setRate`, `position`
- An event stream: ready, playing, paused, stalled, ended, failed with a reason
- Declared capabilities: precise rate control, volume control, background play, allowed overlays

The interface layout reads the capabilities. For example, YouTube declares that overlays and background play are not allowed, so the app cannot break those rules by accident.

**YouTube.** The official IFrame player runs on a page served by our own server, which gives it the real web address YouTube requires. Before reporting that it is ready, it silently starts, waits for the picture to move, then rewinds. This fills the buffer and lets an opening advert finish while the room is still waiting. An advert has no event we can rely on, so a player that claims to be active while its position stands still counts as stalled. *Proven on Windows.*

**Streaming services.** Each service's own website runs in a separate browser profile where the person signs in. A small script reads the position and presses play, pause and seek. It does not touch sign-in forms, copy protection or adverts. 

- **One set of controls.** While a title plays, the page gets no clicks or keys, so the service's own controls stay hidden and only the room's are used. "Subtitles and audio" opens the service's controls until the person presses Done. They also open when the page needs someone, for example to sign in or to answer "Are you still watching?".
- **Next episode.** When a service moves on by itself, each page is stopped and the host's app loads the new episode (or the next queued item) for the whole room.

**Any other website.** The room shares only the address of a public https page. Each device opens that page itself, after its owner agrees to the site once. A script in every frame (`site_script.dart`) reports the largest playable video to the top page, which picks one, makes it fill the window and takes play, pause and seek. Short adverts play by themselves first. Live videos cannot be kept in step, and a site whose player hides its video cannot be used; the app says so in both cases. Checked on six real sites in `websites_test.dart`.

- **Windows.** The browser plugin normally copies the page to the screen by capture, and Windows shows copy-protected video as black in any capture. The copy also loses many frames, a quarter of a 60 fps YouTube video on our test laptop. Every web player, YouTube included, therefore uses a real child window (`NativeSurface`, in our copy of the plugin under `app/third_party`). It covers whatever Flutter draws in the same place, so it hides while a dialog or menu is open. Netflix signs in, opens a locked profile and shows its picture this way, confirmed with a real account.
- **Smoothness.** Each redraw of the Flutter window costs the film a frame, so nothing in the room may redraw continuously while a film plays. The position shown changes once a second.
- **Android.** Streaming services run in Firefox's engine (`GeckoSite.kt`), because their sites refuse Android's own web view. Netflix does not allow its titles in any browser on a phone, so the app says at once that Netflix needs a Windows computer. The other services open, but no title has been played on them with an account yet.

## 5. Synchronisation

### Timeline

The room stores:

```text
{ revision, itemId, state: playing|paused|waiting, positionMs, rate, atServerMs }
```

While playing, the correct position is `positionMs + (serverNow - atServerMs) * rate`. Nothing needs to be broadcast while a video simply plays.

### Clock

Each client estimates its offset from server time with several request/response samples, keeping the one with the shortest round trip. It repeats this on joining, on reconnecting and every 5 minutes.

### Commands

1. A client sends `{ id, itemId, action }`.
2. The room checks permission and that the command is meant for the current video, applies it and increments the revision. Commands are not rejected merely for being based on an older revision: a pause pressed at the same moment as someone's stall must still work.
3. It broadcasts the new timeline. For play, the start is set about 300 ms ahead so that everyone starts together.
4. Repeated ids are ignored, so retries are safe.

### Drift correction

| Drift | Files and direct links | YouTube |
|---|---|---|
| Under 60 ms | Nothing | Nothing |
| 60 to 400 ms | Adjust speed by up to 5% | Nothing |
| 400 ms to 2 s | Adjust speed by up to 5% | Seek, at most once per 10 seconds |
| Over 2 s | Seek | Seek |

In the first six seconds after a start or seek, files may also jump over a gap of 150 ms or more, at most twice, because real players start up to half a second late.

After each seek the client measures how late it landed and compensates next time. One immediate second attempt is allowed after every change, because the first seek is what teaches it.

**Streaming services** pause to reload on every seek and only land on certain frames, about 2 seconds from the one asked for, so they follow different rules:

- **Presses act at once.** The presser's own player obeys before the room confirms, and returns to the room after 2 seconds without an answer.
- **The room moves to the landing.** Whoever skipped reports the frame their player reached (`anchor`), once and only within 3 seconds of the target. Friends land on the same frame, so nobody needs a second seek.
- **Gaps close by speed.** Up to 5%, or 10% above 600 ms. Only gaps over 3 seconds cause a seek.
- **Someone alone is never moved.** The room continues from wherever their player is, so slow loading does not skip part of the film.

Command ids start with a random value for each connection. The server ignores repeated ids, so ids that restarted at 1 made every button dead after the app was reopened.

### Stalls

A client reports only changes: stalled, recovered. In "wait for everyone" mode the room enters `waiting`, then resumes on recovery or after 30 seconds. In "keep going" mode only the stalled client catches up.

### Staying within the free tier

An active room object uses 0.125 GB, so 13,000 GB-s per day is about 29 room-hours. The design therefore uses WebSocket hibernation, no periodic heartbeats handled by our code, and alarms instead of timers. Idle objects that are eligible for hibernation are not billed for duration.

## 6. Data

| Store | Contents |
|---|---|
| D1 | `users`, `room_codes`, `memberships`, `blocks`, `reports`, `flags` |
| Room object | Members, timeline, queue, recent chat, removed members, invite token and code |
| Device | Session token in secure storage, settings, file matches |

Only the Worker can reach the database. Deleting an account removes the profile and asks each of the person's rooms to erase their messages. Each room deletes itself 30 days after its last use.

## 7. Security

- Invite tokens carry at least 128 bits of randomness and are kept inside the room object, because members need to see them to invite others. Attempts to join are rate limited by address and account. The host can replace the link and code at any time.
- Every WebSocket connection uses a short-lived ticket. Every command is authorised on the server.
- LiveKit tokens last minutes, cover one room, and are issued only to current members. Removing a member also ejects them from the call.
- All messages are validated against the shared schema, with size and rate limits.
- Direct links are opened by the client only, HTTPS only. Our server never fetches user-supplied links, which avoids attacks on internal systems. Members are told that a link's host can see their network address.
- Streaming services stay on their own domains. Other websites may move freely, but only in https pages the person agreed to open, with downloads and unasked windows blocked. In every case the bridge between page and app accepts a small fixed set of messages.
- Service keys live in the platform's secret storage, never in the repository.
- Calls and chat are encrypted in transit, not end to end. We will not claim otherwise.

## 8. Interface layout

**Windows:** video on the left, collapsible panel on the right with chat, people and queue. Camera tiles sit under the video.

**Android portrait:** video on top, camera strip, then chat. **Landscape:** full-screen video, with chat in a side panel that shrinks the video instead of covering it.

Direct links and local files may show floating reactions; YouTube never does.

## 9. Testing and delivery

| Level | Coverage |
|---|---|
| Unit | Sync engine with simulated clocks, delay and loss; protocol; permissions |
| Server | Room object in the local Cloudflare runtime, including races and reconnects |
| Integration | Several simulated clients in one room, measuring drift |
| App | Widget tests, plus end-to-end tests on Windows and an Android emulator |
| Manual | Real devices, real networks, headphones and speakers |

Every change runs formatting, analysis and tests before merging. There are three environments: local, staging and production. Remote configuration carries the off switches and the minimum supported app version.

## 10. Growth path

| Pressure | Response |
|---|---|
| Voice minutes | Paid LiveKit plan, or self-hosted LiveKit |
| Room hours | Cloudflare paid plan, no code change |
| Database backups | D1 point-in-time recovery, tested before launch |
| Larger rooms | Raise the member limit after load testing; show fewer cameras |

## 11. Measured so far

Four clients on one PC against a local server, including one whose connection was cut (2026-12-25):

| Measure | Result | Target |
|---|---|---|
| A pause reaches everyone | 44 ms | 400 ms |
| Back in sync after the network returns | 3.4 s | 5 s |
| Error while watching, median / 95th percentile | 19 ms / 242 ms | 500 ms |

These use simulated players. With real players on the same PC:

| Measure | Result | Target |
|---|---|---|
| Two copies of a file, worst error while playing | 98 ms | 250 ms |
| The same after a jump | 88 ms | 250 ms |
| YouTube, error five seconds in | 140 to 350 ms over eight runs | 500 ms |

None of this includes real internet delay. It shows that the logic works, not what users will see at home.
