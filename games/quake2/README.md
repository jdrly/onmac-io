# Quake II Native for macOS

Native Apple Silicon macOS port of 1997 Quake II combining [Q2PRO](https://github.com/q2pro/q2pro), the [q2mtl](q2mtl/README.md) Metal 3 renderer, and a SwiftUI launcher.

![Quake II](docs/design-assets/q2-steam-library-hero.jpg)

## Requirements

- Apple Silicon (`arm64`) Mac only; runs natively without OpenGL, `glmt`, Vulkan, MoltenVK, Wine, or Rosetta.
- `macOS 15.0` (Sequoia) or later.
- Your own retail Quake II game files (macOS Steam, existing install, or CD copy), or the optional 1998 id Software free demo.
- Zero copyrighted game data or retail assets are bundled in this repository or the `.app`.

## Install & Setup

- Download the signed DMG (`Quake-II-Native-1.1.0.dmg`) from [quake2.onmac.io](https://quake2.onmac.io) or [GitHub Releases](https://github.com/jdrly/onmac-io/releases) and drag **Quake II Native.app** to `/Applications`.
- First run opens the launcher to import game data:
  - **macOS Steam**: copies `download_depot 2320 2321`, opens the Steam console, and watches for completed `baseq2` PAKs (about 4 GB download, about 6 GB on disk; the remaster is skipped).
  - **Folder**: imports any existing installation or CD directory containing `baseq2` (or a detected Steam install).
  - **Free Demo**: downloads and checksum-verifies id Software's 1998 3-map demo.
- Fresh profiles start with the **Starter** preset (4x MSAA, raw mouse input, 110 FOV, bright-green opponents, HTTP downloads); switch between **Default** and **Starter** or use **Import Config** at any time (existing configs are backed up automatically).
- Hold **Option** while launching to reopen the setup window if **Skip launcher** is enabled; updates are delivered automatically via [Sparkle](https://sparkle-project.org/).
- Game data and configs live under `~/Library/Application Support/Quakes on Mac/games/quake2-metal/`; logs go to `~/Library/Logs/Quakes on Mac/` (**Collect Logs** builds a local redacted ZIP).

## Features

- **Native Metal 3 renderer (`q2mtl`)**: built directly into [Q2PRO](https://github.com/q2pro/q2pro) pinned at `r3834` (commit `601a8df8433b0c50dbbe37c0716c3793fff140a7`), with precompiled MSL 3.1 shaders (`q2pro.metallib`) and zero runtime shader compilation.
- **Display & pacing**: native Retina and 4K fullscreen, ProMotion frame caps (`240`, `125`, or `Uncapped`), 4x MSAA, stretched aspect ratios (4:3, 5:4 and others) at native resolution, in-place Apple Silicon tile gamma, bloom, and waterwarp.
- **Competitive HUD & visuals**: brightskin zone tinting (`gl_brightskin`), 27 crosshairs (18 procedural high-res and 9 vector SVG) with per-weapon overrides, custom `baseq2/pics/ch*.svg` crosshairs, hit markers, 4 HUD font themes (`Modern`, `Q4`, `CPMA`, `Tech`), drag-and-drop HUD editor, and weapon/ammo bar.
- **Multiplayer & audio**: local deathmatch with 1-8 built-in bots (**Multiplayer > Start Server**), online server browser (`q2servers.com`) and HTTP downloads via system `libcurl`, and bundled OpenAL Soft `1.24.3` with HRTF.
- **macOS integration**: Game Mode and Direct scanout targeting via standalone `applauncher`, unified SwiftUI launcher (`FirstStart`), and Sparkle `2.10.0` updates.

## Build & Test

Install Xcode with the Metal toolchain (macOS), Git, Python 3, Meson, Ninja, CMake, `pkg-config`, and `zsh`. Run commands from `games/quake2/`.

Build and bundle on macOS (`work/q2-metal/dist/Quake II Native.app`, ad hoc signed):

```zsh
zsh scripts/q2-metal.zsh fetch
Q2M_BUNDLE=app zsh scripts/q2-metal.zsh build
zsh scripts/q2-metal.zsh audit
```

Offline and cross-platform test suites (Linux and macOS):

```zsh
zsh scripts/test-q2-metal-source.zsh
zsh scripts/test-q2-metal-validator.zsh
zsh scripts/test-q2-metal-bundle.zsh
zsh scripts/check-q2m-forks.zsh
zsh scripts/check-q2m-shaders.zsh
```

Native Metal checks (macOS):

```zsh
zsh scripts/q2-metal.zsh shadercheck
zsh scripts/q2-metal.zsh smoke
zsh scripts/q2-metal.zsh demo
zsh scripts/q2-metal.zsh restart-test 20
```

Null-backend checks (Linux):

```zsh
Q2M_JOBS=4 zsh scripts/q2-metal.zsh build
zsh scripts/q2-metal.zsh demo
Q2M_STATS=200 SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy zsh scripts/q2-metal.zsh timedemo q2demo1
zsh scripts/q2-metal.zsh soak
```

## Layout

```text
games/quake2/
  app/         SwiftUI FirstStart launcher, build/handover scripts, bundled launcher art
  assets/      Procedural high-res HUD icons, crosshairs, themes, hitmarker WAV, OFL fonts
  docs/        Technical renderer notes (q2-metal.md) and reference Steam artwork
  patches/     24 Q2PRO patches (patches/q2pro-metal/*.patch)
  q2mtl/       Native Metal 3 renderer, MSL 3.1 shaders, null backend, offline tools
  release/     Release README, AppIcon.icon, LICENSE, ART.md, release notes
  scripts/     Build/audit/test driver (q2-metal.zsh), HUD generator, release config
```

## License & Credits

- Code in `games/quake2/` is licensed under GPL-2.0-or-later ([LICENSE](LICENSE)); `../shared/applauncher/` is LGPL-2.1-or-later; `../shared/kit/` is MIT. See [../../LICENSING.md](../../LICENSING.md) for full monorepo terms.
- Artwork and icons are excluded from open-source code licenses; see [ART.md](ART.md) for asset provenance and checksums.
- Upstream & bundled components: [Q2PRO](https://github.com/q2pro/q2pro) (GPL-2.0-or-later), [SDL2](https://github.com/libsdl-org/SDL) `2.32.10` (zlib), [OpenAL Soft](https://openal-soft.org/) `1.24.3` (LGPL-2.0-or-later), [Sparkle](https://sparkle-project.org/) `2.10.0` (MIT), `zlib-ng`, `libpng`, and SIL OFL 1.1 HUD fonts (`Barlow Condensed`, `Noto Sans Mono`, `Chakra Petch`, `Russo One`, `Rajdhani`).
- Unofficial fan project, not affiliated with or endorsed by id Software LLC or Bethesda Softworks LLC. Quake II is a trademark of id Software LLC, Steam of Valve Corporation, and Mac/macOS/Metal of Apple Inc.
