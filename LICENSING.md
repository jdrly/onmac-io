# Licensing

This monorepo combines open-source native macOS game ports, a shared SwiftUI launcher kit, shared website code, and proprietary brand, artwork, and media assets. Different directories use different licenses as detailed below.

## Component Licenses

| Path | Scope | License | Notice File |
|---|---|---|---|
| `games/quake/` | Quake Metal renderer (`q1mtl/`), ezQuake patches, scripts, launcher integration | GPL-2.0-or-later | [`games/quake/LICENSE`](games/quake/LICENSE) |
| `games/quake2/` | Quake II Metal renderer (`q2mtl/`), Q2PRO patches, scripts, launcher integration | GPL-2.0-or-later | [`games/quake2/LICENSE`](games/quake2/LICENSE) |
| `games/quake3/` | Quake III Arena Metal renderer (`q3mtl/`), Quake3e patches, scripts, launcher integration | GPL-2.0-or-later | [`games/quake3/LICENSE`](games/quake3/LICENSE) |
| `games/quake-live/` | Quake Live Metal renderer (`renderermtl/`), ioquakezero patches, scripts, launcher integration | GPL-2.0-or-later | [`games/quake-live/LICENSE`](games/quake-live/LICENSE) |
| `games/shared/scripts/` | Shared game build, bundle check, Sparkle, and release scripts | GPL-2.0-or-later | [`games/shared/LICENSE`](games/shared/LICENSE) |
| `games/shared/applauncher/` | Standalone C app launcher (`applauncher.c`), handover header, flip-trace reader | LGPL-2.1-or-later | [`games/shared/applauncher/LICENSE`](games/shared/applauncher/LICENSE) |
| `games/shared/kit/` | Shared SwiftUI launcher kit source code and build/render tooling (excludes bundled font) | MIT | [`games/shared/kit/LICENSE`](games/shared/kit/LICENSE) |
| `sites/*/src/` | Website source code, Astro/React components, styles, and build config | MIT | [`sites/LICENSE`](sites/LICENSE) |
| `packages/shared/` | Shared `@onmac/shared` package source code (excludes non-code assets and bundled font) | MIT | [`packages/shared/LICENSE`](packages/shared/LICENSE) |
| `scripts/` | Root repository helper scripts (such as `scripts/cloudflare-check.sh`) | MIT | [`sites/LICENSE`](sites/LICENSE) |
| Brand, artwork, media, social | `o.` mark, `onmac.io` brand, `sites/*/public/art/`, `sites/*/public/og.png`, `sites/*/public/favicon*`, `sites/*/public/icon-*`, `sites/*/public/apple-touch-icon.png`, `packages/shared/src/assets/charcoal.webp`, `games/*/app/Resources/Art/`, `games/*/release/AppIcon.icon`, `games/*/release/images/`, `games/*/docs/design-assets/`, `media/`, `social/` | All Rights Reserved (and/or third-party marks) | See below and each game's `ART.md` |

The MIT license on `games/shared/kit/` is GPL-2.0-compatible when compiled into GPL-2.0 Quake app launchers, while allowing the kit to be reused across future non-GPL macOS ports.

## Third-Party Bundled Libraries and Fonts

Packaged macOS apps and web packages bundle or statically link the following third-party components under their own licenses. Each built `.app` bundle stages full license texts for its bundled components under `Contents/Resources/Licenses/` (also viewable in the launcher's Legal info drawer).

| Component | Used In | License |
|---|---|---|
| `ezQuake` | Quake (`games/quake/`) | GPL-2.0-or-later |
| `Q2PRO` | Quake II (`games/quake2/`) | GPL-2.0-or-later |
| `Quake3e` | Quake III Arena (`games/quake3/`) | GPL-2.0-or-later |
| `ioquakezero` | Quake Live (`games/quake-live/`) | GPL-2.0-or-later |
| `SDL2` | Quake, Quake II | zlib License |
| `SDL3` | Quake III Arena, Quake Live | zlib License |
| `Sparkle` | Native macOS app auto-updater | MIT License |
| `Barlow Condensed` | `games/shared/kit/Resources/Fonts/`, `packages/shared/src/assets/` | SIL OFL 1.1 (`BarlowCondensed-OFL.txt`) |
| `OpenAL Soft` | Quake II (`games/quake2/`) | LGPL-2.0-or-later |
| `libpng` | Quake II (and Quake ezQuake static deps) | libpng License |
| `zlib-ng` | Quake II | zlib License |
| `Noto Sans Mono`, `Chakra Petch`, `Russo One`, `Rajdhani` | Quake II HUD themes (`games/quake2/assets/q2-hud/fonts/`) | SIL OFL 1.1 |
| `NVIDIA FXAA 3.11` | Quake (`games/quake/q1mtl/shaders/fxaa.metal`) | 3-clause BSD License |

Additional build-time dependencies fetched by upstream engine builds (such as vcpkg ports for ezQuake) have their copyright notices collected automatically into each app's `Contents/Resources/Licenses/` directory.

## Brand, Artwork, Media, and Social Assets (All Rights Reserved)

Copyright (c) 2026 Jan Drlý. All Rights Reserved.

The MIT, GPL-2.0, and LGPL-2.1 code licenses in this repository do **not** apply to:

- The `onmac.io` brand name, the `o.` mark, and site visual identity.
- Website artwork, OG cards, favicons, and icons (`sites/*/public/art/`, `sites/*/public/og.png`, `sites/*/public/favicon*`, `sites/*/public/icon-*`, `sites/*/public/apple-touch-icon.png`) and non-code visual assets in `packages/shared/src/assets/` (such as `charcoal.webp`).
- Video production scripts, shotlists, captures, and rendered media in `media/`.
- Launch posts, release copy, and social media drafts in `social/`.
- Game launcher artwork, app icons, screenshots, and reference Steam assets in `games/*/`.

You may not copy, modify, redistribute, or reuse these brand, artwork, media, or social assets without prior written permission.

Quake game and character artwork, logos, screenshots, and icons remain unofficial fan art or third-party material outside all code licenses in this repository. Provenance and SHA-256 digests for per-game assets are documented in:

- [`games/quake/ART.md`](games/quake/ART.md)
- [`games/quake2/ART.md`](games/quake2/ART.md)
- [`games/quake3/ART.md`](games/quake3/ART.md)
- [`games/quake-live/ART.md`](games/quake-live/ART.md)

## Trademark Disclaimer

The native macOS ports and websites in this repository are unofficial fan projects. They are not created, endorsed, sponsored, or supported by id Software LLC, ZeniMax Media Inc., or Bethesda Softworks LLC.

- Quake, Quake II, Quake III Arena, Quake III: Team Arena, Quake 4, and Quake Live are trademarks or registered trademarks of id Software LLC and ZeniMax Media Inc.
- Steam is a trademark of Valve Corporation.
- Mac, macOS, Apple Silicon, and Metal are trademarks of Apple Inc.

This repository and its packaged apps contain no retail game data. Players must provide their own legal copy of each game.
