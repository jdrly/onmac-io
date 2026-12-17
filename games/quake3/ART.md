# Artwork in this repository that is not under its licence

The code in `games/quake3/` is under the GPL ([`LICENSE`](LICENSE)), `applauncher` in `../shared/applauncher/` is under the LGPL ([`games/shared/applauncher/LICENSE`](https://github.com/jdrly/onmac-io/blob/main/games/shared/applauncher/LICENSE)), and the shared SwiftUI launcher kit in `../shared/kit/` is under the MIT License ([`games/shared/kit/LICENSE`](https://github.com/jdrly/onmac-io/blob/main/games/shared/kit/LICENSE)). The artwork described below is under none of these code licences. Quake III Arena and Quake III: Team Arena are trademarks of id Software LLC (Bethesda Softworks publishes the games). Nothing in this repository grants any right to id Software's trademarks or artwork.

## Launcher artwork (bundled in `Quake III Native.app`)

| File | Dimensions | Origin & SHA-256 |
|---|---|---|
| `app/Resources/Art/q3-background.jpg` | 1478x672 JPEG | Full-bleed Quake III Arena launcher painting (`01-sarge-temple-of-retribution.jpg`, origin `docs/designs/quake-iii-art-studies/01-sarge-temple-of-retribution.jpg`), SHA-256 `9ceef5314b618dfe49215799e1e1861c9d7224b74ca4065601e0fd8f84d357e0` |
| `app/Resources/Art/q3-logo.png` | 1108x462 PNG | Transparent Quake III Arena title wordmark (`q3-title.png`, origin `docs/designs/preview/public/art/q3-title.png`), SHA-256 `ebd3b83923a05d23729aa441121f76d9f7c9ba99bfa10085b55fd629624854bc` |

[`app/build.zsh`](app/build.zsh) copies only `q3-background.jpg` and `q3-logo.png` into `app/.build/Resources/Art/`, and [`scripts/q3-native.zsh`](scripts/q3-native.zsh) stages only that pair into `Contents/Resources/Art/`. Both files show Quake III Arena artwork and marks of id Software LLC and Bethesda Softworks and are not under this repository's code licence.

## App icon

The app's icon is in [`release/AppIcon.icon`](release/AppIcon.icon). It holds no bitmap of id Software's. Its three vector layers (`Assets/medallion.svg`, `Assets/crescent.svg`, and `Assets/spikes.svg`, composed by [`icon.json`](release/AppIcon.icon/icon.json)) are original SVG shapes drawn after Quake III Arena's crescent-and-three-spikes emblem. Because that emblem is id Software's mark, the icon is not under this repository's code licence either.

## Retained reference Steam assets (not bundled by the launcher)

Two official Steam library assets for Quake III Arena (Steam app 2200), fetched from Steam's CDN on 2026-12-11, are kept in the repository for reference and are not bundled by the launcher:

| File | Dimensions | Source | SHA-256 |
|---|---|---|---|
| `docs/design-assets/q3-steam-library-hero.jpg` | 1920x620 JPEG | `https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/2200/library_hero.jpg` | `5adf605cab4d4957b5f2cc4bb585c3b06e7f379538367aa9d07a0c9c31b323c6` |
| `docs/design-assets/q3-steam-logo.png` | 1280x720 PNG | `https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/2200/logo_2x.png` | `c6d0ac3e3ca3526da0ae8066a8689ea0d7894b3c292d45a305f0680b3081ce7e` |

Both files are official artwork of id Software LLC and Bethesda Softworks and are not under this repository's code licence.

## Screenshots

Both screenshots come from Quake III Native 1.0.0 on Apple silicon. They show id Software's artwork and are outside the code licence.

| File | Dimensions | Capture | SHA-256 |
|---|---|---|---|
| `release/images/quake3.jpg` | 2560x1440 JPEG | Combat on `q3dm17`, downscaled from 3840x2160 with 4x MSAA | `42b0ec360985fa14d9775cb0c0380a424fa40edcf332e94246a4be0e51f1d37f` |
| `release/images/window.png` | 1520x1652 PNG | Retina FirstStart launcher window capture | `17efed0d6c3cf7827b79542d241f863996fb443b5e6d5369141590266bb22d2d` |

The game's data is not in this repository and not in the app. You bring your own copy of Quake III Arena (and optional Quake III: Team Arena) from Steam or an existing install.

Quake III Native is unofficial. It is not made, endorsed, or supported by id Software or Bethesda.
