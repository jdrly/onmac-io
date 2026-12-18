# Quake III Native for macOS

Quake III Arena (and optional Team Arena) running natively on Apple Silicon macOS using pinned [Quake3e](https://github.com/ec-/Quake3e), the direct Metal 3 renderer [**q3mtl**](q3mtl/README.md), statically linked Metal-only [SDL3](https://github.com/libsdl-org/SDL), and a unified SwiftUI launcher with zero OpenGL, Vulkan/MoltenVK, Wine, or Rosetta.

![Quake III Arena on q3dm17 at 3840x2160 with 4x MSAA on Apple Silicon](release/images/quake3.jpg)

## Requirements

- Apple Silicon Mac (`arm64`) running `macOS 15.0` (Sequoia) or later.
- A legal retail copy of [Quake III Arena](https://store.steampowered.com/app/2200/Quake_III_Arena/) (`baseq3/pak0.pk3` through `pak8.pk3`) from Steam or an existing install.
- Optional [Quake III: Team Arena](https://store.steampowered.com/app/2350/Quake_III_Team_Arena/) (`missionpack/pak0.pk3`, plus optional `pak1.pk3` through `pak3.pk3` from older CD/GOG installs).
- Optional native macOS [Steam](https://store.steampowered.com/about/) for direct depot downloads (not needed after import).
- About 1 GB of free disk space for the app and imported game data (about 3 GB when building from source).
- Unofficial fan project with zero copyrighted game assets bundled; bring your own retail game files.

## Install & Setup

- Download `Quake-III-Native-1.0.0.dmg` from the [quake3-v1.0.0 release](https://github.com/jdrly/onmac-io/releases/tag/quake3-v1.0.0) (signed with my Developer ID and notarized by Apple) and drag **Quake III Native** to `/Applications`.
- On first launch, use the SwiftUI launcher to import retail game files:
  - **Download via macOS Steam:** copies `download_depot 2200 2201` (and optional `download_depot 2350 2351` for Team Arena), opens the Steam console, validates each `.pk3` ZIP header and EOCD record, and APFS-clones clean retail paks into `~/Library/Application Support/Quakes on Mac/games/quake3/data`.
  - **Import from Steam or folder:** reads an existing `Quake 3 Arena` Steam install or any Quake III Arena folder, `baseq3` folder, or `pak0.pk3` without modifying the source.
- **Configs & Starter Config:** old configs are never copied silently. Open Settings to **Import config** (`q3config.cfg` and `autoexec.cfg`, stripping stale OpenGL cvars and never copying `q3key`), apply **Starter Config** (crisp competitive defaults while keeping your binds, sensitivity, and player model), or **Sync to Mods** (copies binds and core settings from `baseq3` while preserving mod HUDs).
- **Mods & launch options:** install `CPMA 1.53` (with a compact 4K starter SuperHUD), `CPMA Mappack`, `OSP 1.03a`, or `DeFRaG 1.91.27` in one click, or drop custom mods into `~/Library/Application Support/Quake3` (also holds configs, demos, and screenshots). Configure FPS cap (`125 (classic)` or `Uncapped`), Performance HUD (`Shift+F9` / `Shift+F10`), Skip launcher on startup (hold Option while launching to reopen it), Debug logging, or **Collect logs** for a redacted diagnostic archive.
- **Sparkle updates:** checks `https://quake3.onmac.io/appcast.xml` at most once a day in the background and prompts only in the launcher, never during a match.

## Features

- **Pinned engine & static SDL3:** [`ec-/Quake3e`](https://github.com/ec-/Quake3e) at `93a40f91bac25ad3076515148d5b4161863fb068` compiled as a single static `arm64` binary with statically linked Metal-only [SDL3](https://github.com/libsdl-org/SDL) (`fa2c02bb6e21974a89ea9824bc53c9932abe5f9c`) and Apple system `libcurl` for HTTP `.pk3` auto-downloads on `sv_pure 1` Protocol 68 and 71 servers.
- **Direct Metal 3 renderer (`q3mtl`):** compiles Quake3e's `renderervk` frontend over a direct Objective-C Metal 3 backend with all 75 MSL shader variants precompiled into `q3mtl.metallib` (zero runtime shader compiles), 4x MSAA, memoryless depth/stencil, single-pass in-tile gamma and overbright, classic bloom (`r_bloom 1`), and an async hardware DMA-blit presenter (`Q3M_PRESENT=async`).
- **Retina & macOS display polish:** native Retina drawable scaling, Hor+ widescreen FOV (`r_fovAspectAdjust 1`), 4K Player Model preview framing fix, persistent Fullscreen Space restoration across `vid_restart`, gameplay key-repeat suppression with Metal HUD passthrough, and `NSActivityLatencyCritical` frame pacing.
- **Hardened Runtime arm64 QVM JIT:** native QVM JIT using `MAP_JIT`, per-thread W^X write-protect toggling, and `sys_icache_invalidate`; only `Contents/MacOS/quake3e.aarch64` carries `com.apple.security.cs.allow-jit` (`launch` and `FirstStart` have zero entitlements).
- **Game Mode via `applauncher`:** `Contents/MacOS/launch` (`../shared/applauncher/applauncher.c`) enables macOS Game Mode automatically and hands over in place from the unified SwiftUI launcher.
- **Unified SwiftUI launcher & Sparkle updates:** shared launcher shell (`../shared/kit/`) with Steam depot watching, Team Arena and mod management, Starter Config, redacted log collection, and background Sparkle updates.

## Build & Test

Requires Xcode Command Line Tools and Homebrew (`cmake`, `ninja`) on macOS arm64. All build outputs stay inside `work/`.

```sh
# macOS arm64: fetch pinned upstreams, build static binary + metallib, bundle app, import data, launch
cd games/quake3
zsh scripts/q3-native.zsh fetch
zsh scripts/q3-native.zsh build
zsh scripts/q3-native.zsh bundle
zsh scripts/q3-native.zsh use depot   # or: use steam | use folder <dir>
zsh scripts/q3-native.zsh launch
```

```sh
# Linux & macOS: source, bundle, and renderermtl drift checks
cd games/quake3
zsh scripts/test-q3-native-source.zsh
zsh scripts/test-q3-native-bundle.zsh
zsh scripts/check-q3mtl-drift.zsh

# Linux & macOS: fetch pinned upstreams, dedicated server, fixture, shim/shader checks, and QVM JIT parity
zsh scripts/q3-native.zsh fetch
zsh scripts/q3-native.zsh build-ded
zsh scripts/q3-native.zsh fixture
zsh scripts/check-q3mtl-shim.zsh
zsh scripts/check-q3mtl-shaders.zsh
zsh scripts/q3-native.zsh jit-test

# macOS arm64: 75/75 shader PSO check, SwiftUI launcher handover tests, and release build
make -C q3mtl/tools check OUT_DIR="$PWD/work/q3-native/tools" METALLIB="$PWD/work/q3-native/build/release-darwin-aarch64/q3mtl.metallib"
zsh app/build.zsh && zsh app/test-handover.zsh
../shared/scripts/release-native.zsh quake3-native build
```

## Layout

```text
games/quake3/
  app/               Unified SwiftUI launcher (FirstStart), artwork, build & handover tests
  docs/              Technical architecture notes (q3-native.md) and Steam design assets
  patches/quake3e/   5 numbered patches on pinned Quake3e (MAP_JIT, q3mtl, SDL3, macOS, defaults)
  q3mtl/             Direct Metal 3 renderer, 75-variant MSL shaders, shaders.mk, mtlshadercheck
  release/           Release README, release notes, Liquid Glass AppIcon.icon, screenshots
  scripts/           Fetch/build/bundle/fixture/data/mod tooling, test suites, release config
  tests/q3vm/        Zero-retail QVM JIT parity & speedup test harness (vmtest.c)
```

## License & Credits

- Port code in `games/quake3/`: GNU GPL v2 or later ([`LICENSE`](LICENSE)).
- Shared bundle launcher (`../shared/applauncher/`): GNU LGPL v2.1 or later ([`../shared/applauncher/LICENSE`](../shared/applauncher/LICENSE)).
- Shared SwiftUI launcher kit (`../shared/kit/`): MIT License ([`../shared/kit/LICENSE`](../shared/kit/LICENSE)).
- Artwork provenance: [`ART.md`](ART.md). Full monorepo licensing: [`../../LICENSING.md`](../../LICENSING.md). Bundled third-party notices ship in `Contents/Resources/Licenses`.
- Credits: [Quake3e](https://github.com/ec-/Quake3e), [ioq3](https://github.com/ioquake/ioq3) (zero-retail test fixture toolchain only), id Software ([Quake III Arena](https://github.com/id-Software/Quake-III-Arena)), [SDL3](https://www.libsdl.org), and [Sparkle](https://sparkle-project.org).
