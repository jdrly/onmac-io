# Artwork in this repository that is not under its licence

The code in `games/quake-live/` is under the GPL ([`LICENSE`](LICENSE)), `applauncher` in `../shared/applauncher/` is under the LGPL ([`games/shared/applauncher/LICENSE`](https://github.com/jdrly/onmac-io/blob/main/games/shared/applauncher/LICENSE)), and the shared SwiftUI launcher kit in `../shared/kit/` is under the MIT License ([`games/shared/kit/LICENSE`](https://github.com/jdrly/onmac-io/blob/main/games/shared/kit/LICENSE)). The files below are under none of these code licences. Quake Live's wordmark, emblem, and game imagery are the property of id Software LLC (Bethesda Softworks publishes the game), and the artwork files are here only because the launcher window and README show the game it starts. Nothing in this repository grants any right to them. Quake Live is a trademark of id Software LLC.

## Launcher artwork (bundled in `QuakeLive.app` / `Quake Live Native.app`)

| File | What it is | Origin & SHA-256 |
|---|---|---|
| `app/Resources/Art/ql-background.jpg` | Full-bleed Quake Live launcher painting (`01-crash-space-ctf.jpg`). | Launcher artwork asset `01-crash-space-ctf.jpg`, SHA-256 `334af0a0a3c80fe388cb5be414912fda8234aedd497e9da5b3fe423801bd7283` |
| `app/Resources/Art/ql-logo.png` | Transparent Quake Live wordmark (Steam's library logo for Quake Live, app 282440, 640 by 161). | `https://shared.steamstatic.com/store_item_assets/steam/apps/282440/logo.png` (via `docs/design-assets/ql-steam-logo.png`, fetched 2026-11-24), SHA-256 `0ef2865a19d0ff15b6858a8f35147338f7274a135ec11fcfc389df7e0c9e4f73` |

[`app/build.zsh`](app/build.zsh) copies only `ql-background.jpg` and `ql-logo.png` into `app/.build/Resources/Art/`, and [`scripts/ql-native.zsh`](scripts/ql-native.zsh) stages only that pair into `Contents/Resources/Art/`.

## Retained reference Steam assets (not bundled by the launcher)

| File | What it is | Origin & SHA-256 |
|---|---|---|
| `docs/design-assets/ql-steam-library-hero.jpg` | Steam's library hero picture for Quake Live (app 282440), 1920 by 620, kept in the repository for reference. | `https://shared.steamstatic.com/store_item_assets/steam/apps/282440/library_hero.jpg`, fetched 2026-11-24, unchanged, SHA-256 `cd1d5f413136d5bf07ebf34171d722c6e6ac35e2e644d683dc179b2a2efbbe1c` |
| `docs/design-assets/ql-steam-logo.png` | Steam's library logo for Quake Live (app 282440), 640 by 161, source copy for `app/Resources/Art/ql-logo.png`. | `https://shared.steamstatic.com/store_item_assets/steam/apps/282440/logo.png`, fetched 2026-11-24, unchanged, SHA-256 `0ef2865a19d0ff15b6858a8f35147338f7274a135ec11fcfc389df7e0c9e4f73` |

## Release screenshots and icon

- [`release/images/window.png`](release/images/window.png) shows the legacy first-start window screenshot with Quake Live Steam hero art and wordmark (to be refreshed for the unified launcher).
- [`release/images/quake-live.jpg`](release/images/quake-live.jpg) is a 3840x2160 screenshot of Quake Live running with default graphics settings, showing id Software's map, bots, weapons, and HUD.
- [`release/AppIcon.icon`](release/AppIcon.icon) holds no bitmap of id Software's; its medallion, crescent, and spike are original vector shapes redrawn after Quake Live's emblem, which is id Software's mark, and the icon is not under this repository's code licence either.

The game's data is not in this repository and not in the app. You bring your own copy of Quake Live from Steam.

Quake Live Native is unofficial. It is not made, endorsed, or supported by id Software or Bethesda.
