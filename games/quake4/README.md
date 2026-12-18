# Quake 4 Native

![Quake 4](docs/design-assets/q4-steam-library-hero.jpg)

Play [Quake 4](https://store.steampowered.com/app/2210/) natively on an Apple silicon Mac running
macOS 26.5 or later. Pinned [openQ4](https://github.com/themuffinator/openQ4) runs as a native
arm64 app with [q4mtl](q4mtl/README.md), a direct Metal 3 renderer with all shader variants
precompiled into `q4mtl.metallib` at build time. It runs without OpenGL, `glmt`, Vulkan or
MoltenVK, ANGLE, Wine, or Rosetta.

This is an unofficial fan project. Neither id Software nor Bethesda makes, endorses, or supports
it. Quake 4 is a trademark of id Software LLC, Steam of Valve Corporation, and Mac of Apple Inc.
The app contains no retail game data.

## Install and play

Look for `Quake-4-Native-1.0.0.dmg` on the
[releases page](https://github.com/jdrly/onmac-io/releases). Drag **Quake 4 Native** to
Applications and open it. The setup window imports your retail `q4base` files without Wine:

- **macOS Steam:** detects a macOS Steam Library copy or guides you through
  `download_depot 2210 2211` and `download_depot 2210 2213` in Steam's console, watching until
  `pak001.pk4` through `pak022.pk4` and the language archive complete and cloning them into the
  app's store.
- **Existing install or folder:** detects existing CrossOver or Wine bottles read-only, or accepts
  any Quake 4 folder, `q4base` folder, or `pak001.pk4`.

Click **Play**. The compiled C launcher (`Contents/MacOS/launch`) enables macOS Game Mode
automatically and caches compiled Metal pipelines in `MTLBinaryArchive` under
`~/Library/Caches/cz.jandrly.quake4native/`. Hold Option while opening the app to reopen the
launcher when skip-on-startup is enabled.

## Files and diagnostics

The app keeps game data, settings, and backups under
`~/Library/Application Support/Quakes on Mac/games/quake4/`.
From **Settings > Config**, you can open the config folder, apply **Starter Config** (backing up
your existing config files first while keeping your binds, sensitivity, name, clan, and passwords),
or import a `.cfg` file or folder.
Logs go to `~/Library/Logs/Quakes on Mac/`.

**Collect Logs** writes a local diagnostic ZIP to your Desktop with redacted paths, usernames,
hostnames, Steam IDs, and network addresses. Nothing is uploaded automatically.

## Build from source

Install Xcode with the Metal toolchain, Git, Python 3, Meson, Ninja, CMake, and pkg-config.
From `games/quake4/`:

```sh
zsh scripts/q4-metal.zsh fetch
zsh scripts/check-q4m-patches.zsh
zsh scripts/check-q4m-shaders.zsh
zsh scripts/q4-metal.zsh deps
zsh scripts/q4-metal.zsh build
zsh scripts/q4-metal.zsh audit
Q4M_BUNDLE=app zsh scripts/q4-metal.zsh bundle
```

Open `work/q4m/dist/Quake 4 Native.app`. Local builds use an ad hoc signature and have no
[Sparkle](https://sparkle-project.org/) update feed by default.

### Real-Mac Metal 3 verification

For major renderer or engine changes on bare-metal Apple Silicon hardware, run the full opt-in
Metal 3 verification gate (shadercheck, fixture, live Metal 3 smoke, 40-shot visual verification,
protocol unit tests, and release bundle check):

```sh
zsh games/quake4/scripts/q4-metal.zsh verify-mac
```

`verify-mac` fails closed outside bare-metal Apple Silicon Metal 3 hardware and refuses to run
while a game, launcher, or Media Creation capture (`ffmpeg`, `screencapture`, `OBS`, `media/scripts/`,
or capture lock) is active. Optional flags: `--skip-build`, `--with-soak`, `--with-launcher`, `--dry-run`.

## Licence

The renderer (`q4mtl/`), patches, and build scripts here use the GNU General Public License,
version 3 or later ([LICENSE](LICENSE)), matching upstream `openQ4` (GPLv3 with DOOM 3 Additional
Terms, with the game module under the Quake 4 SDK EULA).
The standalone launcher and flip trace reader in `../shared/applauncher/` use the GNU Lesser
General Public License, version 2.1 or later
([applauncher LICENSE](https://github.com/jdrly/onmac-io/blob/main/games/shared/applauncher/LICENSE)).
The shared SwiftUI launcher kit in `../shared/kit/` uses the MIT License
([kit LICENSE](https://github.com/jdrly/onmac-io/blob/main/games/shared/kit/LICENSE)).
Artwork is excluded from the code licences; see [ART.md](ART.md) for artwork credits,
`Contents/Resources/Licenses` in the app for bundled components, and
[LICENSING.md](https://github.com/jdrly/onmac-io/blob/main/LICENSING.md) for full monorepo
licensing details.
