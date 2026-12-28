# Quake Native for macOS

Native Apple Silicon macOS port of Quake and QuakeWorld with a native SwiftUI launcher. QuakeWorld runs on pinned ezQuake 3.6.9 with the direct Metal 3 renderer `q1mtl`, single player on pinned Ironwail 0.8.2 with `iwmtl`.

![Quake](docs/design-assets/q1-steam-library-hero.jpg)

## Requirements

- Apple Silicon Mac (`arm64`) only (no Intel, no Rosetta).
- `macOS 15.0` (Sequoia) or later.
- Retail Quake game data (`id1/pak0.pak` and `id1/pak1.pak`) from a legal copy, or free Episode One shareware via nQuake.
- Zero copyrighted game assets are bundled in this repository or packaged app.

## Install & Setup

- Download signed `Quake-Native-1.1.0.dmg` from [GitHub Releases](https://github.com/jdrly/onmac-io/releases) (tag `quake1-v1.1.0`), drag **Quake Native** to `/Applications`, and open it. An update from 1.0.0 keeps your QuakeWorld files, configs and settings. To go back, replace the app with the one from `quake1-v1.0.0`.
- Choose **Single Player** or **QuakeWorld** in the launcher. The choice is saved, also for **Skip launcher on startup**.
- **Single Player** plays Quake and its five expansions, classic or rerelease, and your mods in Ironwail. It imports your files from Steam or a folder and leaves the originals in place. **Settings > Game** adds more campaigns and unpacked mod folders.
- **QuakeWorld** plays online and against bots in ezQuake. Choose its game data source:
  - **Steam**: detects existing Steam installations or opens the Steam console to run `download_depot 2310 2311`, watching for and verifying `pak0.pak` and `pak1.pak` automatically.
  - **Folder**: imports `pak1.pak` from an existing Quake installation (including GOG or CD copies), `id1` directory, or `pak1.pak` file without modifying originals.
  - **nQuake Shareware (Free)**: downloads Episode One and online QuakeWorld files.
- **Pro Defaults & Config**: fresh installs load `qw/quakemetal-pro.cfg` (smackdown ruleset, independent physics, FOV 110, bright-green enemy skin, raw mouse input, hardware compute lighting `r_dynamic 2`). Re-applying **Pro Defaults** backs up `qw/autoexec.cfg` while preserving personal binds and sensitivity; **Settings > Config** imports existing configs or opens `ezquake/configs`.
- **Launch options & diagnostics**: pick a QuakeWorld frame cap (`154`, `231`, `308` FPS default, or `Uncapped`), toggle **Performance HUD** or **Skip launcher on startup** (hold Option on launch to reopen), and use **Collect Logs** to export a local redacted ZIP archive.
- **Updates**: signed in-app updates via Sparkle (`https://quake1.onmac.io/appcast.xml`, checked daily and installed on user confirmation).
- Game data and preferences live in `~/Library/Application Support/Quakes on Mac/games/quake-metal/`; logs live in `~/Library/Logs/Quakes on Mac/`.

## Features

- Pinned upstream [Ironwail](https://github.com/andrei-drexler/ironwail) `0.8.2` for single player on its own Metal 3 renderer ([`iwmtl`](iwmtl/README.md)), with Ogg Vorbis, MP3, FLAC, Opus, WAV and tracker music and add-on downloads in the Mods menu.
- Pinned upstream [ezQuake](https://github.com/QW-Group/ezquake-source) `3.6.9` built natively for Apple Silicon `arm64`.
- Direct Metal 3 renderer ([`q1mtl`](q1mtl/README.md)) with precompiled `-std=metal3.1` shaders (`q1mtl.metallib`), GPU compute dynamic lighting (`r_dynamic 2`), and zero OpenGL, `glmt`, Vulkan, MoltenVK, Wine, FEX, or Rosetta.
- Native Retina resolution and native refresh rate fullscreen targeting Direct scanout with QuakeWorld 77 Hz-aligned frame caps (`154` / `231` / `308` FPS / `Uncapped`).
- macOS Game Mode support via `applauncher` (`LSSupportsGameMode`).
- Unified native SwiftUI launcher (`app/`) with guided Steam depot, folder, and nQuake setup, Pro Defaults, config import, and redacted log collection.
- Online QuakeWorld server browser (`sb_sourcesupdate`) and local KTX bot matches (`botmatch`, `addbot`, `removebot`, `botskill`).
- EdDSA-signed Sparkle auto-updates with embedded release notes.

## Build & Test

Run all commands from `games/quake/`. Common tools: `zsh`, Git, CMake, Ninja, `pkg-config`, Python 3, `rsync`, and `curl`.

Fetch, build, and stage an ad hoc signed standalone app on Apple Silicon macOS (requires Xcode with the Metal toolchain; stages `work/q1-metal/dist/Quake Native.app` with no Sparkle feed):

```zsh
zsh scripts/q1-metal.zsh fetch
zsh scripts/q1-metal.zsh build
Q1M_BUNDLE=app zsh scripts/q1-metal.zsh install
```

Build and test the SwiftUI launcher on macOS:

```zsh
Q1N_SWIFT6=1 zsh app/build.zsh
zsh app/test-handover.zsh
```

Run offline source, shader, bundle, A/B, verify-scope, and CI-scope suites (Linux and macOS):

```zsh
zsh scripts/test-q1-metal-source.zsh
zsh scripts/test-q1-metal-shaders.zsh
zsh scripts/test-q1-metal-bundle.zsh
zsh scripts/test-q1-metal-ab.zsh
zsh scripts/test-q1-metal-verify.zsh
zsh scripts/test-q1-ci.zsh
```

Build and run headless engine and renderer checks (Linux `mtl_null` or macOS Metal; on Linux, install the dev libraries listed in `.github/workflows/q1-metal.yml`):

```zsh
zsh scripts/q1-metal.zsh fetch
zsh scripts/q1-metal.zsh build
zsh scripts/q1-metal.zsh shot
Q1M_SYNTHETIC=1 zsh scripts/q1-metal.zsh shot q1mtl
Q1M_SYNTHETIC=1 zsh scripts/q1-metal.zsh feature-check
zsh scripts/q1-metal.zsh timedemo
zsh scripts/q1-metal.zsh restart-test
zsh scripts/iw-metal.zsh build
zsh scripts/iw-metal.zsh verify
```

Architecture notes, `scripts/q1-metal.zsh verify` scopes, and signed release packaging (`scripts/release/quake-native.zsh`) are documented in [`docs/q1-metal.md`](docs/q1-metal.md).

## Layout

```text
games/quake/
  app/        Native SwiftUI launcher (FirstStart), art, build and handover tests
  docs/       Architecture notes (q1-metal.md) and reference Steam assets
  iwmtl/      Ironwail 0.8.2 (single player) with its native Metal 3 renderer
  patches/    ezQuake 3.6.9 (ezquake/, ezquake-metal/) and Ironwail 0.8.2 (ironwail/) patches
  q1mtl/      Native Metal 3 renderer, MSL shaders, and shader/fixture tools
  release/    Liquid Glass AppIcon.icon and release notes
  scripts/    Fetch, build, bundle, test, A/B benchmark, and release zsh scripts
  tools/      Single player data importer (q1-sp) and its tests
```

## License & Credits

- Port code in `games/quake/` (`q1mtl/`, `iwmtl/`, `tools/`, patches, scripts, launcher integration): `GPL-2.0-or-later` ([`LICENSE`](LICENSE)).
- Shared app launcher (`../shared/applauncher/`): `LGPL-2.1-or-later` ([`../shared/applauncher/LICENSE`](../shared/applauncher/LICENSE)).
- Shared SwiftUI launcher kit (`../shared/kit/`): `MIT` ([`../shared/kit/LICENSE`](../shared/kit/LICENSE)); Barlow Condensed font: `SIL OFL 1.1`.
- Artwork, app icons, and reference Steam assets are excluded from code licenses: see [`ART.md`](ART.md).
- Upstream and bundled credits: [ezQuake](https://github.com/QW-Group/ezquake-source) 3.6.9 (`GPL-2.0-or-later`), [Ironwail](https://github.com/andrei-drexler/ironwail) 0.8.2 (`GPL-2.0-or-later`), [SDL2](https://github.com/libsdl-org/SDL) 2.32.10 (`zlib`), [Sparkle](https://github.com/sparkle-project/Sparkle) (`MIT`), NVIDIA FXAA 3.11 (`BSD-3-Clause`, in `q1mtl/shaders/fxaa.metal`), and static vcpkg dependencies staged under `Contents/Resources/Licenses/`.
- Unofficial fan project, not affiliated with or endorsed by id Software LLC, ZeniMax Media Inc., or Bethesda Softworks LLC. See [`../../LICENSING.md`](../../LICENSING.md) for full licensing and trademark notices.
