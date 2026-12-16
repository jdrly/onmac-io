# Design assets

The artwork `docs/quake-on-mac.pen` uses or was drawn from. The pen file's image fills point at
`design-assets/` relatively, so the folder stays beside the file.

All of it is official artwork of id Software and Bethesda, used on Jan's decision of 2026-11-24.
It is not under this repository's licence. Nothing here has been published.

| File | What it is | Where it came from | sha256 | Used for |
|---|---|---|---|---|
| `q1-steam-library-capsule.jpg` | Steam's library capsule for Quake, 600x900 | `https://shared.steamstatic.com/store_item_assets/steam/apps/2310/library_600x900_2x.jpg`, fetched 2026-11-24 | `a979ab3cc766` | The Quake icon's emblem was redrawn from it. Not a fill yet. |
| `q2-steam-library-capsule.jpg` | Steam's library capsule for Quake II, 600x900 | the same path under `apps/2320`, fetched 2026-11-24 | `e583e95b7c2e` | The Quake II icon's emblem was redrawn from it. Not a fill yet. |
| `q4-steam-library-capsule.jpg` | Steam's library capsule for Quake 4, 600x900 | the same path under `apps/2210`, fetched 2026-11-24 | `4eeef39744fa` | The Quake 4 icon's emblem was redrawn from it. Not a fill yet. |
| `q1-steam-library-hero.jpg` | Steam's library hero for Quake, 1920x620 | `https://shared.steamstatic.com/store_item_assets/steam/apps/2310/library_hero.jpg`, fetched 2026-11-24 | `6bd23cdc88a5` | The header of Quake's first-start window (cropped by the fill). |
| `q1-steam-logo.png` | Steam's library logo for Quake, 1280x720, the wordmark at its top | the same path, `logo_2x.png`, fetched 2026-11-24 | `50383c8d8976` | The wordmark in that header (cropped by the fill). |
| `q2-steam-library-hero.jpg` | Steam's library hero for Quake II, 1920x620 | the same path under `apps/2320`, `library_hero.jpg`, fetched 2026-11-24 | `fcd199ad3926` | The header of Quake II's first-start window (cropped by the fill). |
| `q2-steam-logo.png` | Steam's library logo for Quake II, 1280x720, the wordmark in its middle band | the same path, `logo_2x.png`, fetched 2026-11-24 | `22d3c5fb79d0` | The wordmark in that header (cropped by the fill). |
| `q3-steam-library-hero.jpg` | Steam's library hero for Quake III Arena, 1920x620 | `https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/2200/library_hero.jpg`, fetched 2026-12-11 | `5adf605cab4d` | The header of the Quake III Arena Native launcher (cropped by the fill). |
| `q3-steam-logo.png` | Steam's library logo for Quake III Arena, 1280x720, the emblem and wordmark in its middle band | `https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/2200/logo_2x.png`, fetched 2026-12-11 | `c6d0ac3e3ca3` | The wordmark in the Quake III Arena Native launcher's header (cropped by the fill). |
| `q4-steam-library-hero.jpg` | Steam's library hero for Quake 4, 1920x620 | `https://shared.steamstatic.com/store_item_assets/steam/apps/2210/library_hero.jpg`, fetched 2026-11-24 | `e4a4c53358c7` | The header of the Quake 4 launcher (cropped by the fill). |
| `q4-steam-logo.png` | Steam's library logo for Quake 4, 1280x720, the wordmark in its middle band | the same path, `logo_2x.png`, fetched 2026-11-24 | `7b5e328682f3` | The wordmark in the Quake 4 launcher's header (cropped by the fill). |
| `ql-steam-game-icon.png` | Quake Live's icon, 256 px | The 256 px, 32-bit image inside the `.ico` Steam keeps for the installed game (`steam/games/631fee79….ico` in the scripts' bottle on Jan's Mac, sha256 `08a13f7d9832`), decoded to PNG | `d96ac41698ed` | The Quake Live icon was redrawn from it. Not a fill. |
| `ql-steam-library-hero.jpg` | Steam's library hero for Quake Live, 1920x620 | `https://shared.steamstatic.com/store_item_assets/steam/apps/282440/library_hero.jpg`, fetched 2026-11-24 | `cd1d5f413136` | The header of the Quake Live launcher (cropped by the fill). |
| `ql-steam-logo.png` | Steam's library logo for Quake Live, 640x161 | the same path, `logo.png`, fetched 2026-11-24 | `0ef2865a19d0` | The wordmark in the Quake Live launcher's header. |

The pack's window (Quakes on Mac) uses the four library heroes again, cropped to the emblem in
each game's box and faded behind the selected game's settings, and the four wordmarks.

The three capsules and the two Quake Live files from Steam's CDN are the same files Steam keeps
in `appcache/librarycache/<app>/` of the installed client (compared by size on Jan's Mac for
2320, 2210 and 282440).

## How the emblems were redrawn

The icons hold no bitmap. Each emblem is vector geometry fitted to the source and checked by
laying it over the source at half opacity:

- **Quake:** the crescent is a disc of radius 1 minus a disc of radius 0.891 whose centre sits
  0.12 higher; the nail is a polygon measured from the capsule.
- **Quake II:** the same construction (inner radius 0.910, 0.1235 higher) with the numeral II.
- **Quake 4:** outer radius 0.985 centred 0.035 higher, inner 0.876 centred 0.154 higher, two
  raised plates a side, and the blade.
- **Quake Live:** a ring between radius 1 and a circle of radius 0.8965 centred 0.079 higher,
  open 22.75 degrees either side of the top; the orb is 1.27 and the rim 1.35 of that radius.
- **Quakes on Mac:** no official mark exists. It is Quake's crescent cut into four parts of
  equal area in the four games' colours, with Quake's nail.
