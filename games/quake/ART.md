# Quake Native Artwork

The code in this repository is licensed under its open-source licenses: `games/quake/` under [GPL-2.0-or-later](LICENSE), `../shared/applauncher/` under [LGPL-2.1-or-later](../shared/applauncher/LICENSE), and `../shared/kit/` under [MIT](../shared/kit/LICENSE). Those licenses do not apply to the artwork or trademarks listed below. Quake is a trademark of id Software LLC; Bethesda Softworks LLC publishes the game. Nothing in this repository claims ownership of or grants any right to third-party marks or artwork.

## Launcher artwork (bundled in `Quake Native.app`)

[`app/build.zsh`](app/build.zsh) copies only `q1-background.jpg` and `q1-logo.png` into `app/.build/Resources/Art/`, and [`scripts/q1-metal.zsh`](scripts/q1-metal.zsh) stages only that pair into `Contents/Resources/Art/` (for both release `Quake Native.app` and development `QuakeNative.app` bundles).

| File | What it is | Origin & SHA-256 |
|---|---|---|
| `app/Resources/Art/q1-background.jpg` | Full-bleed Quake launcher painting (`01-ranger-at-gloom-keep.jpg`). | `docs/designs/quake-1-art-studies/01-ranger-at-gloom-keep.jpg`, SHA-256 `2a46b4f1ecf591c97200e069b617304459126e04b5f3a88ed04c2346c1bb674e` |
| `app/Resources/Art/q1-logo.png` | Transparent Quake wordmark (Steam's library logo for Quake, app 2310). | `games/quake/docs/design-assets/q1-steam-logo.png` (from Steam app 2310 library logo), SHA-256 `50383c8d897649b3f88650d3865db008f4dd430c8e88780e90468daf21dc657f` |

## Retained reference Steam assets (not bundled by the launcher)

| File | What it is | Origin & SHA-256 |
|---|---|---|
| `docs/design-assets/q1-steam-library-hero.jpg` | Steam's library hero picture for Quake (app 2310), used in `README.md` and kept for reference. | Steam app 2310 library hero, SHA-256 `6bd23cdc88a57d27e38cc54b3f779558d693567412860eef245b34974616a481` |
| `docs/design-assets/q1-steam-logo.png` | Steam's library logo for Quake (app 2310), source copy for `app/Resources/Art/q1-logo.png`. | Steam app 2310 library logo, SHA-256 `50383c8d897649b3f88650d3865db008f4dd430c8e88780e90468daf21dc657f` |

## App icon and bundled font

- The Liquid Glass app icon in [`release/AppIcon.icon`](release/AppIcon.icon) combines two redrawn vector layers ([`crescent.svg`](release/AppIcon.icon/Assets/crescent.svg) and [`nail.svg`](release/AppIcon.icon/Assets/nail.svg), defined in [`icon.json`](release/AppIcon.icon/icon.json)). It contains no bitmap from the game and is excluded from the open-source code licenses.
- The launcher UI font Barlow Condensed Bold is licensed under the SIL Open Font License 1.1 ([`../shared/kit/Resources/Fonts/BarlowCondensed-OFL.txt`](../shared/kit/Resources/Fonts/BarlowCondensed-OFL.txt)), staged into `Contents/Resources/Licenses/BarlowCondensed-OFL.txt`.

This repository and its packaged app contain no retail game data. Quake Native is an unofficial fan project and is not made, endorsed, or supported by id Software LLC, ZeniMax Media Inc., or Bethesda Softworks LLC. See [`../../LICENSING.md`](../../LICENSING.md) for full monorepo licensing details.
