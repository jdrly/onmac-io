# Artwork in this repository that is not under its licence

The code here is under its open source licences (ezQuake under GPL-2.0 and `applauncher` under LGPL-2.1). The files below are under neither. Quake's wordmark and trademark are the property of id Software LLC (Bethesda Softworks publishes the game), and the artwork files are here only because the launcher window shows the game it starts. Nothing in this repository grants any right to them. Quake is a trademark of id Software LLC.

## Launcher artwork (bundled in `QuakeNative.app`)

| File | What it is | Origin & SHA-256 |
|---|---|---|
| `app/Resources/Art/q1-background.jpg` | Full-bleed Quake launcher painting (`01-ranger-at-gloom-keep.jpg`). | `docs/designs/quake-1-art-studies/01-ranger-at-gloom-keep.jpg`, SHA-256 `2a46b4f1ecf591c97200e069b617304459126e04b5f3a88ed04c2346c1bb674e` |
| `app/Resources/Art/q1-logo.png` | Transparent Quake wordmark (Steam's library logo for Quake, app 2310). | `games/quake/docs/design-assets/q1-steam-logo.png` (from Steam app 2310 library logo), SHA-256 `50383c8d897649b3f88650d3865db008f4dd430c8e88780e90468daf21dc657f` |

[`app/build.zsh`](app/build.zsh) copies only `q1-background.jpg` and `q1-logo.png` into `app/.build/Resources/Art/`, and [`scripts/q1-metal.zsh`](scripts/q1-metal.zsh) stages only that pair into `QuakeNative.app/Contents/Resources/Art/`.

## Retained reference Steam assets (not bundled by the launcher)

| File | What it is | Origin & SHA-256 |
|---|---|---|
| `docs/design-assets/q1-steam-library-hero.jpg` | Steam's library hero picture for Quake (app 2310), kept in the repository for reference. | Steam app 2310 library hero, SHA-256 `6bd23cdc88a57d27e38cc54b3f779558d693567412860eef245b34974616a481` |
| `docs/design-assets/q1-steam-logo.png` | Steam's library logo for Quake (app 2310), source copy for `app/Resources/Art/q1-logo.png`. | Steam app 2310 library logo, SHA-256 `50383c8d897649b3f88650d3865db008f4dd430c8e88780e90468daf21dc657f` |

The app's icon is in [`release/AppIcon.icon`](release/AppIcon.icon). It holds no bitmap of id's, and is not under this repository's licence either.

Quake Native is unofficial. It is not made, endorsed, or supported by id Software or Bethesda.
