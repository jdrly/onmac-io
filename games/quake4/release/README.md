# Quake 4 Native for macOS

Play [Quake 4](https://store.steampowered.com/app/2210/) natively on Apple Silicon Macs running `macOS 15.0+` with pinned [openQ4](https://github.com/themuffinator/openQ4) (`846507f8`), the direct Metal 3 renderer [`q4mtl`](../q4mtl/README.md) with MetalFX upscaling, and a unified SwiftUI launcher. Zero OpenGL, `glmt`, Vulkan, MoltenVK, ANGLE, Wine, or Rosetta.

![Quake 4](../docs/design-assets/q4-steam-library-hero.jpg)

## Requirements

- Apple Silicon (`arm64`) Mac running `macOS 15.0` (Sequoia) or later.
- Your own retail copy of Quake 4 (`q4base/pak001.pk4` through `pak022.pk4` and a base language archive such as `zpak_english.pk4`) from Steam, GOG, or an existing install.
- Zero copyrighted game data is bundled.

## Install & Play

- Download `Quake-4-Native-1.0.0.dmg` from [quake4.onmac.io](https://quake4.onmac.io) or [GitHub Releases](https://github.com/jdrly/onmac-io/releases) (tag `quake4-v1.0.0`), drag **Quake 4 Native** to `/Applications`, and open it.
- Import your retail `q4base` files in the setup window without Wine:
  - **macOS Steam:** detects a macOS Steam Library copy or guides you through `download_depot 2210 2211` and `download_depot 2210 2213` in the Steam console, watching until `pak001.pk4` through `pak022.pk4` and the language archive complete.
  - **Existing install or folder:** detects CrossOver or Wine bottles read-only, or accepts any Quake 4 folder, `q4base` folder, or `pak001.pk4`.
- Click **Play**. The compiled C launcher (`Contents/MacOS/launch`) enables macOS Game Mode automatically and defaults to a `240` FPS cap (`Config`, `125`, `240`, or `Uncapped`). Hold **Option** while launching to reopen the setup window if **Skip launcher** is enabled.
- Open **Settings > Config** to apply **Starter Config** (creates a dated backup while preserving your binds, sensitivity, name, clan, and passwords) or import a Quake 4 or Q4Max `.cfg` file or folder.

## Data, Logs & Updates

- Game data, configs, and backups: `~/Library/Application Support/Quakes on Mac/games/quake4/`.
- Metal pipeline cache (`MTLBinaryArchive`): `~/Library/Caches/cz.jandrly.quake4native/`.
- Logs: `~/Library/Logs/Quakes on Mac/`. Use **Collect Logs** in the launcher to write a local redacted diagnostic ZIP to your Desktop.
- Signed builds check for updates daily via Sparkle (`https://quake4.onmac.io/appcast.xml`) and install only on user confirmation.

## License & Source

- Source code and issue tracker: [github.com/jdrly/onmac-io](https://github.com/jdrly/onmac-io).
- Code is licensed under GNU GPL v3 or later ([LICENSE](LICENSE)) with DOOM 3 Additional Terms (game module under the Quake 4 SDK EULA); shared launcher components use LGPL-2.1-or-later and MIT. Bundled third-party notices and corresponding source ship in `Contents/Resources/Licenses/` and `Contents/Resources/source/`.
- Artwork and icons are excluded from open-source code licenses: see [ART.md](ART.md).
- Unofficial fan project, not made, endorsed, or supported by id Software LLC or Bethesda Softworks LLC. Quake 4 is a trademark of id Software LLC, Steam of Valve Corporation, and Mac/macOS/Metal of Apple Inc.
