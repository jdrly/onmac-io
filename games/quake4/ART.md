# Artwork in this repository that is not under its licence

The engine and renderer code here are under GPLv3 with DOOM 3 Additional Terms, the game module is under the Quake 4 SDK EULA, `../shared/applauncher/` is under LGPL 2.1 or later, and `../shared/kit/` is under MIT. The files below are under none of those licences. They are Quake 4 artwork, the property of id Software LLC (Bethesda Softworks publishes the game), and are included only for the launcher and reference. Nothing here grants any right to them. Quake 4 is a trademark of id Software LLC.

## Launcher artwork

| File | Dimensions | Origin & SHA-256 |
|---|---|---|
| `docs/design-assets/q4-background.jpg` | 1478x672 JPEG | Full-bleed Kane painting from `docs/designs/quake-4-art-studies/01-kane-strogg-medical-facilities.jpg`, SHA-256 `a058ee8760dab982bec2ba47d2f685d2dba2b261003065c51290c39d3bcc3e2b` |
| `docs/design-assets/q4-logo.png` | 1206x444 PNG | Transparent wordmark from `docs/designs/preview/public/art/q4-title.png`, SHA-256 `85847af6335da783a298741bfaa6c68baf50d115c6bc3d8d8105cc5436dcd01e` |

Only this pair ships in `Quake 4 Native.app/Contents/Resources/Art/`.

## Steam reference artwork

| File | What it is | Where it came from |
|---|---|---|
| `docs/design-assets/q4-steam-library-hero.jpg` | Steam library hero artwork for Quake 4 (app 2210), 1920 by 620. | Steam Store assets for app 2210, unchanged |
| `docs/design-assets/q4-steam-logo.png` | Steam library wordmark for Quake 4, 1280 by 720. | Steam Store assets for app 2210, unchanged |
| `docs/design-assets/q4-steam-library-capsule.jpg` | Steam library capsule artwork for Quake 4 (app 2210). | Steam Store assets for app 2210, unchanged |

The app icon is in [`release/AppIcon.icon`](release/AppIcon.icon). It contains no bitmap from id Software. Its crescent and blade are vector shapes inspired by Quake 4's mark and are not under the code licence.

Retail Quake 4 game data is never bundled. You bring your own retail `q4base` files from Steam, GOG, or a retail install.

Quake 4 Native is unofficial. It is not made, endorsed, or supported by id Software or Bethesda.
