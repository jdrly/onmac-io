# Artwork in Quake Native (`games/quake`)

The code in this repository is under its open source licenses, while the game artwork below is kept separately for the launcher window and app icon.

| File | What it is | Origin & SHA-256 |
|---|---|---|
| `app/Resources/Art/q1-background.jpg` | Full-bleed Quake launcher painting (`01-ranger-at-gloom-keep.jpg`). | Approved launcher handoff (`assets/q1/q1-background.jpg`), SHA-256 `2a46b4f1ecf591c97200e069b617304459126e04b5f3a88ed04c2346c1bb674e` |
| `app/Resources/Art/q1-logo.png` | Transparent Quake wordmark (`q1-steam-logo.png`). | Approved launcher handoff (`assets/q1/q1-logo.png`), SHA-256 `50383c8d897649b3f88650d3865db008f4dd430c8e88780e90468daf21dc657f` |

[`app/build.zsh`](app/build.zsh) copies only `q1-background.jpg` and `q1-logo.png` into `app/.build/Resources/Art/`, and [`scripts/q1-metal.zsh`](scripts/q1-metal.zsh) stages only that pair into `QuakeNative.app/Contents/Resources/Art/`.

The app icon lives in [`release/AppIcon.icon`](release/AppIcon.icon).

Quake Native is unofficial. It is not made, endorsed, or supported by id Software or Bethesda. Quake is a trademark of id Software LLC.
