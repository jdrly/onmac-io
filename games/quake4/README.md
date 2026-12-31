# Quake 4 Native for macOS

Native Apple Silicon macOS port of [Quake 4](https://store.steampowered.com/app/2210/) combining pinned [openQ4](https://github.com/themuffinator/openQ4) (`a7de5978`), the direct Metal 3 renderer [`q4mtl`](q4mtl/README.md), and a unified SwiftUI launcher (Apple Silicon only).

![Quake 4](docs/design-assets/q4-steam-library-hero.jpg)

## Requirements

- Apple Silicon Mac (`arm64`) only; runs natively without OpenGL, `glmt`, Vulkan, MoltenVK, ANGLE, Wine, or Rosetta.
- `macOS 15.0` (Sequoia) or later.
- Your own retail copy of Quake 4 (`q4base/pak001.pk4` through `pak022.pk4` and a base language archive such as `zpak_english.pk4`) from Steam, GOG, or an existing install.
- Zero copyrighted game assets are bundled in this repository or the packaged app.

## Install & Setup

- Download signed `Quake-4-Native-1.0.0.dmg` from [quake4.onmac.io](https://quake4.onmac.io) or [GitHub Releases](https://github.com/jdrly/onmac-io/releases) (tag `quake4-v1.0.0`), drag **Quake 4 Native** to `/Applications`, and open it.
- Import your retail `q4base` files in the first-run SwiftUI launcher without Wine:
  - **macOS Steam:** detects a macOS Steam Library copy or guides you through `download_depot 2210 2211` and `download_depot 2210 2213` in the Steam console, watching until `pak001.pk4` through `pak022.pk4` and the language archive complete and cloning them into the app store.
  - **Existing install or folder:** detects existing CrossOver or Wine bottles read-only, or accepts any Quake 4 folder, `q4base` folder, or `pak001.pk4` (also importing optional sibling `q4mp/` and `q4max/` `.pk4` files if present).
- **Starter Config & Config Import:** open **Settings > Config** to open the config folder, apply **Starter Config** (competitive defaults with a dated backup of existing configs while preserving binds, sensitivity, name, clan, and passwords), or import a Quake 4 or Q4Max `.cfg` file or folder (translating legacy Q4Max cvars and stripping incompatible renderer or Windows cvars).
- **Maps:** open **Settings > Game** to download the optional **Competitive 1v1 Map Pack** (Aerowalk, Galang, L4DM4, Monsoon, Phrantic, Placebo Effect, and Torment; 22 MB from community servers, each file checked against a pinned SHA-256) or import your own `.pk4` map file or folder. Maps go to `home/q4base/`, separate from your retail files. The same commands are `zsh scripts/q4-metal.zsh install-map-pack` and `zsh scripts/q4-metal.zsh import-maps <file.pk4|folder>`.
- **Launch options & diagnostics:** choose a frame cap (`240` FPS default, `125`, `Uncapped`, or `Config`), toggle the Metal **Performance HUD** or **Skip launcher on startup** (hold Option while launching to reopen it), and use **Collect Logs** to save a local redacted diagnostic ZIP to your Desktop.
- **Updates:** EdDSA-signed in-app updates via [Sparkle](https://sparkle-project.org/) (`https://quake4.onmac.io/appcast.xml`, checked daily in the background and installed on user confirmation).
- Game data, configs, and backups live under `~/Library/Application Support/Quakes on Mac/games/quake4/`; Metal pipeline caches live under `~/Library/Caches/cz.jandrly.quake4native/`; logs go to `~/Library/Logs/Quakes on Mac/`.

## Features

- **Pinned upstream engine:** [`themuffinator/openQ4`](https://github.com/themuffinator/openQ4) pinned at `a7de5978` (`a7de5978281600b10821c805e38d9af1ff769cb9`) with 52 patches under `patches/openq4/`, dynamically linked Metal-only [SDL3](https://github.com/libsdl-org/SDL) `3.4.18`, and [OpenAL Soft](https://openal-soft.org/) `1.25.2`.
- **Direct Metal 3 renderer ([`q4mtl`](q4mtl/README.md)):** native `renderer-mtl_arm64.dylib` with all 56 MSL 3.1 shader functions precompiled into `q4mtl.metallib` (zero runtime shader compilation), `MTLBinaryArchive` disk caching, in-place Apple Silicon tile gamma, 2x/4x MSAA, and an async hardware blit presenter.
- **MetalFX & Retina display polish:** native Retina fullscreen, dynamic resolution scaling with Apple MetalFX spatial upscaling (`r_rendererDynamicResolution 1`), and frame-pacing hysteresis.
- **Multiplayer & Q4Max compatibility:** native `openQ4` (`2.42`/`2.43`) and retail `1.4.2` (`2.85`, `q4mp`) plus Q4Max `0.82` `Duel240` (`250 Hz` / `4 ms` tick) wire support, HTTP/HTTPS `.pk4` auto-downloads, `.ndmo85` demo playback, HUD layout editor, and competitive duel bots.
- **Game Mode & SwiftUI launcher:** compiled C `applauncher` (`Contents/MacOS/launch`) enables macOS Game Mode automatically; unified SwiftUI launcher (`app/`) provides guided Steam and folder import, Starter Config, config import, redacted log collection, and Sparkle `2.10.0` updates.

## Build & Test

Install Xcode with the Metal toolchain (macOS), Git, Python 3, Meson, Ninja, CMake, `pkg-config`, and `zsh`. Run all commands from `games/quake4/`.

Fetch, build, audit, and bundle an ad hoc signed standalone app on Apple Silicon macOS (stages `work/q4m/dist/Quake 4 Native.app` with no Sparkle feed):

```zsh
zsh scripts/q4-metal.zsh fetch
zsh scripts/q4-metal.zsh deps
zsh scripts/q4-metal.zsh build
zsh scripts/q4-metal.zsh audit
Q4M_BUNDLE=app zsh scripts/q4-metal.zsh bundle
```

Build and test the SwiftUI launcher on macOS:

```zsh
zsh app/build.zsh
zsh app/test-updates.zsh
zsh app/test-handover.zsh
```

Run offline patch, shader, config, protocol unit, and bundle sandbox suites (Linux and macOS; `check-q4m-patches.zsh` requires `scripts/q4-metal.zsh fetch` first):

```zsh
zsh scripts/check-q4m-patches.zsh
zsh scripts/check-q4m-shaders.zsh
zsh scripts/test-q4-config.zsh
zsh scripts/q4-proto-harness.zsh test
zsh scripts/test-q4-native-bundle.zsh
```

Run headless Linux null-backend checks (install the dev packages listed in `.github/workflows/q4-metal.yml`):

```zsh
zsh scripts/q4-metal.zsh fetch
zsh scripts/q4-metal.zsh gen-gltypes --check
zsh scripts/q4-metal.zsh deps
zsh scripts/q4-metal.zsh build
zsh scripts/q4-metal.zsh audit
zsh scripts/q4-metal.zsh fixture
zsh scripts/q4-metal.zsh smoke
zsh scripts/q4-proto-harness.zsh client-e2e
```

Run the full bare-metal Apple Silicon Metal 3 verification gate (fails closed outside bare-metal Metal 3 hardware or while a game, launcher, or capture is active):

```zsh
zsh scripts/q4-metal.zsh verify-mac
```

Architecture notes, benchmarks, MetalFX details, and protocol `2.85` / Q4Max wire docs live in [`docs/q4-metal.md`](docs/q4-metal.md), [`docs/q4-proto285.md`](docs/q4-proto285.md), and [`docs/q4max-wire-spec.md`](docs/q4max-wire-spec.md).

## Layout

```text
games/quake4/
  app/       Unified SwiftUI launcher (FirstStart), build, update, and handover tests
  docs/      Architecture notes (q4-metal.md, q4-proto285.md, q4max-wire-spec.md) and design assets
  patches/   52 numbered patches on pinned openQ4 a7de5978 (patches/openq4/*.patch)
  q4mtl/     Direct Metal 3 renderer, 11 MSL 3.1 shaders, null backend, compat types, offline tools
  release/   Release README, 1.0.0 release notes, Liquid Glass AppIcon.icon, LICENSE, ART.md
  scripts/   Fetch/build/bundle/audit/test driver (q4-metal.zsh), config, proto harness, release hooks
  tools/     4K benchmark runner and protocol 2.85 / Q4Max test harness and proxy
```

## License & Credits

- Port code in `games/quake4/` (`q4mtl/`, patches, scripts, launcher integration): GNU GPL v3 or later ([`LICENSE`](LICENSE)), matching upstream `openQ4` (GPLv3 with DOOM 3 Additional Terms; game module under the Quake 4 SDK EULA).
- Shared bundle launcher (`../shared/applauncher/`): GNU LGPL v2.1 or later ([`../shared/applauncher/LICENSE`](../shared/applauncher/LICENSE)).
- Shared SwiftUI launcher kit (`../shared/kit/`): MIT License ([`../shared/kit/LICENSE`](../shared/kit/LICENSE)); Barlow Condensed font: SIL OFL 1.1.
- Artwork and icons are excluded from open-source code licenses: see [`ART.md`](ART.md) and [`../../LICENSING.md`](../../LICENSING.md). Bundled third-party notices and corresponding source ship in `Contents/Resources/Licenses/` and `Contents/Resources/source/`.
- Upstream & bundled credits: [openQ4](https://github.com/themuffinator/openQ4) (`a7de5978`), [SDL3](https://github.com/libsdl-org/SDL) `3.4.18` (`zlib`), [OpenAL Soft](https://openal-soft.org/) `1.25.2` (`LGPL-2.0-or-later`), [Sparkle](https://sparkle-project.org/) `2.10.0` (`MIT`), RmlUi, JsonCpp, libtess2, zlib-ng, and stb_vorbis.
- Unofficial fan project, not affiliated with or endorsed by id Software LLC, ZeniMax Media Inc., or Bethesda Softworks LLC. Quake 4 is a trademark of id Software LLC, Steam of Valve Corporation, and Mac/macOS/Metal of Apple Inc.
