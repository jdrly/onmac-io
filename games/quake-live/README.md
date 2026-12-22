# Quake Live Native for macOS

Native Apple Silicon macOS port of [Quake Live](https://store.steampowered.com/app/282440/) pairing pinned [ioquakezero](https://github.com/foressssst/ioquakezero) (`f38a5be1`), the [renderermtl](renderermtl/README.md) Metal 3 renderer, and a unified SwiftUI launcher (Apple Silicon only).

![Quake Live running natively at 3840x2160 on Apple Silicon](release/images/quake-live.jpg)

> Unofficial fan project, not made, endorsed, or supported by id Software or Bethesda. Contains no retail game data.

## Requirements

- Apple Silicon Mac (`arm64` only).
- `macOS 15.0` Sequoia or later.
- Retail copy of [Quake Live](https://store.steampowered.com/app/282440/Quake_Live/) on Steam (`baseq3/pak00.pk3`, `baseq3/bin.pk3`, and `web.pak`); zero copyrighted game assets are bundled.
- Native macOS [Steam](https://store.steampowered.com/about/) for downloading the game depot and playing online (`sv_pure 1`, Workshop maps, and VAC).
- Third-party client note: `ioquakezero` is an unofficial open-source replacement client rather than the unmodified retail Windows executable, so online play on VAC-protected servers carries some anti-cheat risk.
- About 1.5 GB of free disk space for the app and imported game files.

## Install & Setup

- Download `Quake-Live-Native-1.0.1.dmg` from the [`quakelive-v1.0.1` release](https://github.com/jdrly/onmac-io/releases/tag/quakelive-v1.0.1) (signed with my Developer ID and notarized by Apple) and drag **Quake Live Native** into `/Applications`.
- Open the app to import your retail game files from the SwiftUI launcher without Wine:
  - **Download via Steam:** copies `download_depot 282440 282441`, opens `steam://open/console`, watches Steam's depot folder, validates `baseq3/pak00.pk3`, `baseq3/bin.pk3`, and `web.pak`, and clones them into the app store.
  - **Existing install:** detects local Wine or CrossOver Steam bottles read-only and copies the validated files without touching the original install.
  - **Folder or file:** accepts any Quake Live folder, `baseq3` folder, or `pak00.pk3` directly (`baseq3/bin.pk3` is required for `sv_pure 1` public servers).
- **Launcher settings:** pick an FPS cap (config, 125, or 250), toggle the Performance HUD, enable **Skip launcher on startup** (hold Option while opening to reopen it), import an existing config or apply **Starter Config** (both back up existing configs first), or turn on Debug logging and **Collect logs** for a redacted diagnostic archive.
- **Updates:** [Sparkle](https://sparkle-project.org) checks `https://quakelive.onmac.io/appcast.xml` at most once a day in the background and offers updates at next start, never during a match.
- **Data folders:** configs, demos, screenshots, and Workshop maps live in `~/Library/Application Support/Quakes on Mac/games/quakelive/home`; imported data in `.../data`; backups in `.../backups`; logs in `~/Library/Logs/Quakes on Mac`.

## Features

- **Direct Metal 3 renderer (`renderermtl`):** compiles upstream `code/renderervk/` frontend directly over Metal with 81 prebuilt MSL shader variants in `renderermtl.metallib` (zero runtime shader compilation and zero OpenGL, Vulkan, MoltenVK, Wine, or `glmt`).
- **Apple Silicon graphics:** native Retina fullscreen, 4x MSAA, in-place Apple Silicon tile gamma (`[[color(0)]]`), optional retail Quake Live bloom (`r_enableBloom 1`), and a hardware DMA blit presenter (`MTLBlitCommandEncoder`).
- **Game Mode & native Steam:** C `applauncher` (`Contents/MacOS/launch`) enables macOS Game Mode automatically; online auth, VAC, and Workshop downloads go straight through macOS Steam's arm64 `steamclient.dylib`.
- **Unified SwiftUI launcher:** Steam depot watcher, bottle/folder import, Starter Config, config import with backups, Performance HUD toggle, and redacted log collection.
- **Sparkle updates:** EdDSA-signed updates via `https://quakelive.onmac.io/appcast.xml`.
- **Pinned upstream engine:** `ioquakezero` commit `f38a5be1` (`f38a5be12db770c7eac12105a776bd6c37aa4b08`) with native arm64 Metal-only SDL3 and six patches under `patches/ioquakezero/` (no Quake Club launcher or `QZ_BUILD_KEY`).

## Build & Test

- macOS build prerequisites: Xcode with command line tools, CMake, Ninja, and ~4 GB of free disk space.
- Run commands from `games/quake-live/` (see [`docs/ql-native.md`](docs/ql-native.md) for runtime environment variables, benchmarks, and release steps):

```zsh
# Build arm64 QuakeLive.app, import Steam depot files, and launch (macOS)
zsh scripts/ql-native.zsh build
zsh scripts/ql-native.zsh use depot
zsh scripts/ql-native.zsh play

# Build and test the SwiftUI launcher (macOS)
zsh app/build.zsh
zsh app/test-handover.zsh

# Build a signed release app and DMG (macOS; requires Developer ID and notary profile)
../shared/scripts/release-native.zsh quakelive-native

# Run source, bundle, shim, shader, and offscreen verification (Linux or macOS; offscreen requires build)
zsh scripts/test-ql-native-source.zsh
zsh scripts/test-ql-native-bundle.zsh
zsh scripts/ql-native.zsh fetch
zsh scripts/check-mtl-shim.zsh
zsh scripts/check-mtl-shaders.zsh
zsh scripts/test-ql-native-offscreen.zsh
```

## Layout

```text
games/quake-live/
  renderermtl/   Direct Metal 3 backend, 81-variant MSL shaders, shaders.mk, mtlshadercheck
  patches/       Six patches on pinned ioquakezero (f38a5be1)
  app/           Quake Live SwiftUI launcher (FirstStart) and handover tests
  scripts/       Build, bundle, import, verification, and release config scripts
  release/       Release README, release notes, Liquid Glass AppIcon.icon, screenshots
  docs/          Architecture notes, benchmarks, and release checklist
```

## License & Credits

- Port code (`renderermtl/`, `patches/`, `app/`, `scripts/`): GNU GPL v2 or later ([`LICENSE`](LICENSE)).
- Bundle launcher (`../shared/applauncher/`): GNU LGPL v2.1 or later ([`games/shared/applauncher/LICENSE`](../shared/applauncher/LICENSE)).
- Shared SwiftUI launcher kit (`../shared/kit/`): MIT License ([`games/shared/kit/LICENSE`](../shared/kit/LICENSE)).
- Game artwork is excluded from code licenses; see [`ART.md`](ART.md) and [`../../LICENSING.md`](../../LICENSING.md). Bundled third-party notices ship inside `Contents/Resources/Licenses`.
- Credits: [ioquakezero](https://github.com/foressssst/ioquakezero), id Software's [Quake III Arena](https://github.com/id-Software/Quake-III-Arena) source, [SDL3](https://www.libsdl.org), and [Sparkle](https://sparkle-project.org).
