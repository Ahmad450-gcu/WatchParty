# Design

A cinema, not a dashboard. The lobby is velvet, pictures and big words; when the film starts, the room goes dark around it.

## Where it lives

| File | Holds |
|---|---|
| `app/lib/ui/theme.dart` | Colours, type, shape, motion, and the styling of every standard control |
| `app/lib/ui/kit.dart` | Shared parts: window bar, tickets, posters, avatars, panels, menus, empty states |
| `app/lib/ui/picks.dart` | The free short films, and the picture card they and rooms share |
| `app/lib/ui/icons.dart` | The icon set (Phosphor). Nothing else may name an icon |
| `app/assets/art` | Film stills |
| `server/src/pages.ts` | The invitation page, in the same style |

## Rules

- **Pictures lead.** The opening, home and an empty room each start from a real film still, never an illustration of the interface.
- **Two places.** Velvet for the lobby (home, settings). A much darker burgundy for the room, so the film is the brightest thing.
- **Butter means press here**, how far along we are, or a ticket. One butter button per screen; where a ticket is showing, the main button is white. Green, orange and red are real states only.
- **The ticket** is for two moments: giving your name, and handing out the room code. Not a general card.
- **No blank thumbnails.** Without a picture, a poster is made from the title, in a colour that title always gets.
- **Two cuts of one typeface**, from Mona Sans: wide and heavy for headlines, film titles and posters; plain for everything else.
- **A crown** on someone's picture means they control the film. It is used for nothing else.
- **In full screen** the controls and the cursor leave after 5 seconds without movement while the film plays. Any movement, touch or key brings them back.
- **Motion** is 110 ms for a response and 220 ms for a change of place. It is off when the system asks for less motion.
- **Touch controls are at least 44 points.**

## Pictures and fonts

Stills are from Blender Foundation films under Creative Commons Attribution. The credit must stay on screen where a still is large, and in the licences screen. Mona Sans is under the SIL Open Font License; its name is reserved, so the changed files are called WatchParty Sans and WatchParty Display.

## What the player forces on the layout

- Streaming services on Windows play in a real child window above everything the app draws. Nothing may be placed over the film, and any dialog hides it. Room options therefore live in the side panel, and tips on the controls open over the seek bar.
- Nothing may cover YouTube's player either, under its terms.
- The side panel opens without animating, because the page inside the player would be resized on every frame.

## Checking a change

`GALLERY=<folder> flutter test tool/gallery_test.dart` draws every screen, including phone size, a small window and large text, and fails if anything overflows. Then look at the pictures, and at the real app.
