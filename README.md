<img src="docs/logo.png" width="112" alt="WatchParty logo">

# WatchParty

Watch together with friends through a private link: synced video, chat, voice and camera. Windows and Android first, iPhone next.

![A room watching a video together](docs/screenshots/5-watching.png)

## Download

Get the newest version from [Releases](https://github.com/Ahmad450-gcu/WatchParty/releases/latest).

| Your device | File | If a warning appears |
|---|---|---|
| Windows 10 or 11 | `WatchParty-…-windows-setup.exe` | Click **More info**, then **Run anyway** |
| Android 8 or newer | `WatchParty-…-android.apk` | Allow installing from your browser or file app |
| Older Android phones | `WatchParty-…-android-older-phones.apk` | Use this if the first file says it can't be installed |

The warnings appear because the app is not from a store and has no paid certificate. Only install files from the page above.

## What it does

- YouTube, videos from other websites, direct links and your own files, kept in step
- Chat with photos, GIFs, voice messages and reactions
- Voice and camera calls while you watch
- One playback speed for everyone, and subtitles and quality where the site offers them
- Private rooms: only people with the link or code can join, and the host chooses who controls playback
- Netflix on Windows, where each person signs in to their own account. Netflix does not allow it on phones

| Document | Read it for |
|---|---|
| [Architecture](docs/03-ARCHITECTURE.md) | How it is built and why |
| [Design](docs/06-DESIGN.md) | Colours, type and interface rules |
| [Operations](docs/05-OPERATIONS.md) | Reports, suspensions and switching features off |

## Run it on Windows

You need Flutter with the Visual Studio C++ tools, Node.js, and `nuget.exe` on your PATH.

`server/.dev.vars` holds the local secrets and is never committed. It needs `TOKEN_SECRET`, `LIVEKIT_URL`, `LIVEKIT_KEY` and `LIVEKIT_SECRET`.

1. In `server`, run `npm install`, then `npm run types`, then `npx wrangler d1 migrations apply watchparty --local`, then `npm run dev`.
2. For voice and camera, start a [LiveKit server](https://github.com/livekit/livekit) with the same key and secret.
3. In `app`, run `flutter run -d windows`.

For an Android phone on the same USB cable, run `adb reverse tcp:8787 tcp:8787` and `adb reverse tcp:7880 tcp:7880` first, then `flutter run`.

To use another server, add `--dart-define=SERVER_URL=https://...`.

## Tests

| Where | Command | Covers |
|---|---|---|
| `server` | `npm test` and `npm run typecheck` | Room rules, access, the API |
| `app` | `flutter test test` | Sync rules, links, screens |
| `app` | `flutter test test_live` | Several clients against the local server |
| `app` | `flutter test integration_test/app_test.dart -d windows` | The real app: YouTube, chat, joining voice |
| `app` | `flutter test integration_test/file_sync_test.dart -d windows` | Two real media players on one file |

The last three need the local servers running.
