# Licensing

This monorepo combines open-source native macOS game ports, a shared SwiftUI launcher kit, shared website code, proprietary brand/media/social assets, and per-game third-party or unofficial fan artwork. Different directories use different licenses as detailed below.

## Component Licenses

| Path | Scope | License | Notice File |
|---|---|---|---|
| `games/quake/` | Quake Metal renderer (`q1mtl/`), ezQuake patches, scripts, launcher integration | GPL-2.0-or-later | [`games/quake/LICENSE`](games/quake/LICENSE) |
| `games/quake2/` | Quake II Metal renderer (`q2mtl/`), Q2PRO patches, scripts, launcher integration | GPL-2.0-or-later | [`games/quake2/LICENSE`](games/quake2/LICENSE) |
| `games/quake3/` | Quake III Arena Metal renderer (`q3mtl/`), Quake3e patches, scripts, launcher integration | GPL-2.0-or-later | [`games/quake3/LICENSE`](games/quake3/LICENSE) |
| `games/quake4/` | Quake 4 Metal 3 renderer (`q4mtl/`), openQ4 patches, `q4proto` tests, scripts, launcher integration | GPL-3.0-or-later | [`games/quake4/LICENSE`](games/quake4/LICENSE) |
| `games/quake-live/` | Quake Live Metal renderer (`renderermtl/`), ioquakezero patches, scripts, launcher integration | GPL-2.0-or-later | [`games/quake-live/LICENSE`](games/quake-live/LICENSE) |
| `games/shared/scripts/` | Shared game build, bundle check, Sparkle, and release scripts | GPL-2.0-or-later | [`games/shared/LICENSE`](games/shared/LICENSE) |
| `games/shared/applauncher/` | Standalone C app launcher (`applauncher.c`), handover header, flip-trace reader | LGPL-2.1-or-later | [`games/shared/applauncher/LICENSE`](games/shared/applauncher/LICENSE) |
| `games/shared/kit/` | Shared SwiftUI launcher kit source code and build/render tooling (excludes bundled font) | MIT | [`games/shared/kit/LICENSE`](games/shared/kit/LICENSE) |
| `sites/*/src/` | Website source code, Astro/React components, styles, and build config | MIT | [`sites/LICENSE`](sites/LICENSE) |
| `packages/shared/` | Shared `@onmac/shared` package source code (excludes non-code assets and bundled font) | MIT | [`packages/shared/LICENSE`](packages/shared/LICENSE) |
| Brand, site assets, media, social | `o.` mark, `onmac.io` brand, `sites/*/public/art/`, `sites/hub/src/assets/*.webp`, `sites/*/public/og.png`, `sites/*/public/favicon*`, `sites/*/public/icon-*`, `sites/*/public/apple-touch-icon.png`, `packages/shared/src/assets/charcoal.webp`, local-only `media/` and `social/` | All Rights Reserved (excluded from code licenses) | See below |
| Per-game artwork, icons, screenshots, Steam assets | `games/*/app/Resources/Art/`, `games/*/release/AppIcon.icon`, `games/*/release/images/`, `games/*/docs/design-assets/` | Not under repo code licenses (third-party / unofficial fan art) | Each game's `ART.md` |

The MIT license on `games/shared/kit/` is GPL-2.0-compatible when compiled into GPL-2.0 Quake app launchers, while allowing the kit to be reused across future non-GPL macOS ports.

## Third-Party Bundled Libraries and Fonts

Packaged macOS apps and web packages bundle or statically link the following third-party components under their own licenses. Each built `.app` bundle stages full license texts for its bundled components under `Contents/Resources/Licenses/` (also viewable in the launcher's Legal info drawer).

| Component | Used In | License |
|---|---|---|
| `ezQuake` | Quake (`games/quake/`) | GPL-2.0-or-later |
| `Q2PRO` | Quake II (`games/quake2/`) | GPL-2.0-or-later |
| `Quake3e` | Quake III Arena (`games/quake3/`) | GPL-2.0-or-later |
| `openQ4` | Quake 4 (`games/quake4/`) | GPL-3.0-or-later + DOOM 3 Additional Terms (`src/game/` under Quake 4 SDK EULA) |
| `ioquakezero` | Quake Live (`games/quake-live/`) | GPL-2.0-or-later |
| `SDL2` | Quake, Quake II | zlib License |
| `SDL3` | Quake III Arena, Quake 4, Quake Live | zlib License |
| `Sparkle` | Native macOS app auto-updater | MIT License |
| `Barlow Condensed` | `games/shared/kit/Resources/Fonts/`, `packages/shared/src/assets/` | SIL OFL 1.1 (`BarlowCondensed-OFL.txt`) |
| `Inter` | `sites/hub/public/fonts/` | SIL OFL 1.1 (`Inter-OFL.txt`) |
| `OpenAL Soft` | Quake II (`games/quake2/`), Quake 4 (`games/quake4/`) | LGPL-2.0-or-later |
| `libpng` | Quake II (and Quake ezQuake static deps) | libpng License |
| `zlib-ng` | Quake II | zlib License |
| `Noto Sans Mono`, `Chakra Petch`, `Russo One`, `Rajdhani` | Quake II HUD themes (`games/quake2/assets/q2-hud/fonts/`) | SIL OFL 1.1 |
| `NVIDIA FXAA 3.11` | Quake (`games/quake/q1mtl/shaders/fxaa.metal`) | 3-clause BSD License |

Additional build-time dependencies fetched by upstream engine builds (such as vcpkg ports for ezQuake) have their copyright notices collected automatically into each app's `Contents/Resources/Licenses/` directory.

## Brand, Artwork, Media, and Social Assets (All Rights Reserved)

Copyright (c) 2026 Jan Drlý. All Rights Reserved.

The MIT, GPL-2.0, and LGPL-2.1 code licenses in this repository do **not** apply to:

- The `onmac.io` brand name, the `o.` mark, and site visual identity.
- Website artwork, OG cards, favicons, and icons (`sites/*/public/art/`, `sites/hub/src/assets/*.webp`, `sites/*/public/og.png`, `sites/*/public/favicon*`, `sites/*/public/icon-*`, `sites/*/public/apple-touch-icon.png`) and non-code visual assets in `packages/shared/src/assets/` (such as `charcoal.webp`).
- Local-only (untracked) video production scripts, shotlists, captures, and rendered media in `media/`.
- Local-only (untracked) launch posts, release copy, and social media drafts in `social/`.

You may not copy, modify, redistribute, or reuse these `onmac.io` brand, media, or social assets without prior written permission. Where site artwork in `sites/*/public/art/` depicts Quake worlds or characters, it remains unofficial fan art outside the code licenses and grants no rights to any id Software or ZeniMax marks.

### Per-Game Artwork and Third-Party Assets

Game launcher artwork (`games/*/app/Resources/Art/`), app icons (`games/*/release/AppIcon.icon`), gameplay and launcher screenshots (`games/*/release/images/`), and retained reference Steam library assets (`games/*/docs/design-assets/`) are outside all open-source code licenses in this repository. Official Steam assets, wordmarks, emblems, and in-game screenshots belong to id Software LLC / ZeniMax Media Inc. / Bethesda Softworks LLC; nothing in this repository claims ownership of or grants any rights to third-party marks or artwork.

Provenance and SHA-256 digests for per-game assets are documented in each game's `ART.md`:

- [`games/quake/ART.md`](games/quake/ART.md)
- [`games/quake2/ART.md`](games/quake2/ART.md)
- [`games/quake3/ART.md`](games/quake3/ART.md)
- [`games/quake4/ART.md`](games/quake4/ART.md)
- [`games/quake-live/ART.md`](games/quake-live/ART.md)

## Trademark Disclaimer

The native macOS ports and websites in this repository are unofficial fan projects. They are not created, endorsed, sponsored, or supported by id Software LLC, ZeniMax Media Inc., or Bethesda Softworks LLC.

- Quake, Quake II, Quake III Arena, Quake III: Team Arena, Quake 4, and Quake Live are trademarks or registered trademarks of id Software LLC and ZeniMax Media Inc.
- Steam is a trademark of Valve Corporation.
- Mac, macOS, Apple Silicon, and Metal are trademarks of Apple Inc.

This repository and its packaged apps contain no retail game data. Players must provide their own legal copy of each game.
