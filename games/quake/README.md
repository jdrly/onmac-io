# Quake Native

![Quake](docs/design-assets/q1-steam-library-hero.jpg)

Play classic 1996 [Quake](https://store.steampowered.com/app/2310/) and QuakeWorld on an Apple silicon Mac running macOS 26.5 or later. [ezQuake](https://github.com/QW-Group/ezquake-source) 3.6.9 runs as a native arm64 app with [`q1mtl`](q1mtl/README.md), a direct Metal 3 renderer built into the engine, paired with a native SwiftUI launcher (`app/`). No OpenGL, `glmt`, Vulkan, MoltenVK, Wine, FEX, or Rosetta.

This is an unofficial fan project. It is not made, endorsed, or supported by id Software LLC, ZeniMax Media Inc., or Bethesda Softworks LLC. Quake is a trademark of id Software LLC, Steam of Valve Corporation, and Mac of Apple Inc. This repository and app contain no retail game data.

## Install and play

Look for `Quake-Native-1.0.0.dmg` on the [releases page](https://github.com/jdrly/onmac-io/releases) under tag `quake1-v1.0.0`. Drag **Quake Native** to Applications and open it. Choose how to get the game files:

- **Steam (macOS)** requires Quake (app 2310) in your Steam library. The launcher copies `download_depot 2310 2311`, opens the [Steam](https://store.steampowered.com/about/) console, watches for `pak0.pak` and `pak1.pak`, verifies both archives, and imports them automatically. Existing detected Steam installs can also be imported directly.
- **Folder** imports from an existing Quake installation, `id1` folder, or `pak1.pak` file without modifying your originals.
- **nQuake Shareware (Free)** downloads Episode One and online QuakeWorld files so you can play without buying the full game first.

Click **Play**. Fullscreen uses the display's native resolution, including 4K, requests macOS Game Mode via `applauncher`, and targets Direct scanout. Choose a frame cap of `154`, `231`, `308` FPS (default, aligned to QuakeWorld's 77 Hz independent physics), or `Uncapped`. Enable **Performance HUD** to inspect frame times and presentation mode, or enable **Skip launcher on startup** (hold Option while opening the app to bring the launcher back).

## Online play, bots, and config

- **Online QuakeWorld**: open the server browser or run `sb_sourcesupdate` to refresh the Europe and North America HTTPS lists and UDP master servers.
- **Local KTX bots**: open **Multiplayer > Create > Bot Match** (or run `botmatch` in the console) to launch a local KTX match. Default settings start DM6 Duel with a skill-5 bot; adjust bots with `addbot`, `removebot`, and `botskill`.
- **Pro Defaults and config**: fresh installs load `qw/quakemetal-pro.cfg` (smackdown ruleset, independent physics, FOV 110, bright-green enemy model, raw mouse input, and hardware compute lighting `r_dynamic 2`). Applying **Pro Defaults** again backs up `qw/autoexec.cfg` while preserving your personal binds and sensitivity. Use **Settings > Config** to import existing configs or open `ezquake/configs`.

## Files and diagnostics

Game data, configs, and preferences live under `~/Library/Application Support/Quakes on Mac/games/quake-metal/`. Logs are written to `~/Library/Logs/Quakes on Mac/`.

**Collect Logs** creates a local redacted diagnostic ZIP containing logs, build version, preferences, and system details. It strips home paths, usernames, player names, hostnames, credentials, tokens, IP addresses, Steam IDs, emails, and chat lines so you can review the archive before sharing. Nothing is uploaded automatically.

## Build from source

Install Xcode with the Metal toolchain, Git, CMake, Ninja, pkg-config, Python 3, rsync, and curl on an Apple silicon Mac. From `games/quake/`:

```zsh
zsh scripts/test-q1-metal-source.zsh
zsh scripts/test-q1-metal-shaders.zsh
zsh scripts/test-q1-metal-bundle.zsh
zsh scripts/test-q1-metal-ab.zsh
zsh scripts/q1-metal.zsh build
Q1M_BUNDLE=app zsh scripts/q1-metal.zsh install
```

This fetches pinned ezQuake 3.6.9 and static Metal-only [SDL2](https://github.com/libsdl-org/SDL) 2.32.10, compiles `q1mtl.metallib`, builds the SwiftUI launcher, and stages `work/q1-metal/dist/Quake Native.app` with an ad hoc signature and no Sparkle update feed. Full architecture notes, verification scopes, and the signed release checklist live in [`docs/q1-metal.md`](docs/q1-metal.md).

## Licensing

The game port code in `games/quake/` (`q1mtl/`, engine patches, scripts, and per-game launcher integration) is licensed under the GNU General Public License, version 2 or later ([`LICENSE`](LICENSE)).

- Shared app launcher (`../shared/applauncher/`): GNU Lesser General Public License, version 2.1 or later ([`../shared/applauncher/LICENSE`](../shared/applauncher/LICENSE)).
- Shared SwiftUI launcher kit (`../shared/kit/`): MIT License ([`../shared/kit/LICENSE`](../shared/kit/LICENSE)).
- Artwork, app icons, and reference Steam assets are excluded from the code licenses; see [`ART.md`](ART.md).
- Licenses for bundled components (ezQuake, NVIDIA FXAA 3.11, SDL2, Sparkle, shared SwiftUI launcher kit, Barlow Condensed, applauncher, and static vcpkg dependencies) are staged in `Contents/Resources/Licenses/` inside the built app.

See [`../../LICENSING.md`](../../LICENSING.md) for full monorepo licensing and trademark disclaimers.
