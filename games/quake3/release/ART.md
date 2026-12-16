# Artwork in this repository that is not under its licence

The code here is under the GPL ([`LICENSE`](LICENSE)), and the launcher and flip-trace helper in
`glmt/` are under the LGPL ([`glmt/LICENSE`](glmt/LICENSE)). The artwork described below is under
neither. Quake III Arena and Quake III: Team Arena are trademarks of id Software LLC (Bethesda
Softworks publishes the games). Nothing in this repository grants any right to id Software's
trademarks or artwork.

## App icon

The app's icon is in [`release/quake3-native/AppIcon.icon`](release/quake3-native/AppIcon.icon).
It holds no bitmap of id Software's. Its three vector layers
(`Assets/medallion.svg`, `Assets/crescent.svg`, and `Assets/spikes.svg`, composed by
[`icon.json`](release/quake3-native/AppIcon.icon/icon.json)) are original SVG shapes drawn after
Quake III Arena's crescent-and-three-spikes emblem. Because that emblem is id Software's mark, the
icon is not under this repository's code licence either.

## First-start window header

The setup window header uses two official Steam library assets for Quake III Arena (Steam app
2200), fetched from Steam's CDN on 2026-12-11 and staged into `Contents/Resources/Art/` by
[`app/games/q3native/build.zsh`](app/games/q3native/build.zsh):

| File | Dimensions | Source | sha256 |
|---|---|---|---|
| `docs/design-assets/q3-steam-library-hero.jpg` | 1920x620 JPEG | `https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/2200/library_hero.jpg` | `5adf605cab4d4957b5f2cc4bb585c3b06e7f379538367aa9d07a0c9c31b323c6` |
| `docs/design-assets/q3-steam-logo.png` | 1280x720 PNG | `https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/2200/logo_2x.png` | `c6d0ac3e3ca3526da0ae8066a8689ea0d7894b3c292d45a305f0680b3081ce7e` |

Both files are official artwork of id Software LLC and Bethesda Softworks and are not under this
repository's code licence.

## Screenshots

Both screenshots come from Quake III Arena Native 1.0.0 on Apple silicon. They show id Software's
artwork and are outside the code licence.

| File | Dimensions | Capture | SHA-256 |
|---|---|---|---|
| `release/quake3-native/images/quake3.jpg` | 2560x1440 JPEG | Combat on `q3dm17`, downscaled from 3840x2160 with 4x MSAA | `42b0ec360985fa14d9775cb0c0380a424fa40edcf332e94246a4be0e51f1d37f` |
| `release/quake3-native/images/window.png` | 1520x1652 PNG | The 760 pt wide Retina FirstStart window with Steam app 2200 artwork and the mod installer | `17efed0d6c3cf7827b79542d241f863996fb443b5e6d5369141590266bb22d2d` |

The game's data is not in this repository and not in the app. You bring your own copy of Quake III
Arena (and optional Quake III: Team Arena) from Steam or an existing install.

Quake III Arena Native is unofficial. It is not made, endorsed, or supported by id Software or
Bethesda.
