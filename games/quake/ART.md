# Artwork in this repository that is not under its licence

The code here is under the GPL ([`LICENSE`](LICENSE)), and glmt under the LGPL
([`glmt/LICENSE`](glmt/LICENSE)). The files below are under neither. They are Quake Live's own
artwork, the property of id Software LLC (Bethesda Softworks publishes the game), and are here
only because the app's window shows the game it starts. Nothing in this repository grants any
right to them. Quake Live is a trademark of id Software LLC.

| File | What it is | Where it came from |
|---|---|---|
| `docs/design-assets/ql-steam-library-hero.jpg` | Steam's library picture for Quake Live (app 282440), 1920 by 620. The first-start window's header shows a crop of it. | `https://shared.steamstatic.com/store_item_assets/steam/apps/282440/library_hero.jpg`, fetched 2026-11-24, unchanged |
| `docs/design-assets/ql-steam-logo.png` | Steam's library logo for Quake Live, 640 by 161. The wordmark in the first-start window's header. | `https://shared.steamstatic.com/store_item_assets/steam/apps/282440/logo.png`, fetched 2026-11-24, unchanged |

[`app/games/firststart/build.zsh`](app/games/firststart/build.zsh) copies the two beside the
first-start window's program, and [`scripts/ql-native.zsh`](scripts/ql-native.zsh) stages them
into Quake Live Native. [`app/build.zsh`](app/build.zsh) also copies them for the older launcher.

The app's icon is in [`release/quakelive-native/AppIcon.icon`](release/quakelive-native/AppIcon.icon).
It holds no bitmap of id's. Its crescent and spike are vector shapes redrawn after Quake Live's
emblem, which is id Software's mark all the same, and the icon is not under this repository's
licence either.

Quake Live Native is unofficial. It is not made, endorsed, or supported by id Software or
Bethesda.
