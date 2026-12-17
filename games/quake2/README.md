# Quake II Native

![Quake II](docs/design-assets/q2-steam-library-hero.jpg)

Play the original 1997 [Quake II](https://store.steampowered.com/app/2320/) on an Apple silicon
Mac running macOS 26.5 or later. [Q2PRO](https://github.com/q2pro/q2pro) runs as a native arm64
app with [q2mtl](q2mtl/README.md), a Metal 3 renderer built directly into the engine.
It runs without OpenGL, glmt translation, Vulkan, Wine or Rosetta.

This is an unofficial fan project. Neither id Software nor Bethesda makes, endorses or supports
it. Quake II is a trademark of id Software LLC, Steam of Valve Corporation and Mac of Apple Inc.
The app contains no game data.

## Install and play

Download `Quake-II-Native-1.0.0.dmg` from [quake2.onmac.io](https://quake2.onmac.io) or the
[releases page](https://github.com/jdrly/onmac-io/releases). Drag **Quake II Native**
to Applications and open it. Choose how to get the game files.

- **macOS Steam** requires a copy of Quake II in your library. The launcher copies
  `download_depot 2320 2321` and opens the [Steam](https://store.steampowered.com/about/)
  console. Paste with Command-V and press Return. Allow about 6 GB for the download.
  The launcher watches for the original game files and imports them once complete.
  Steam also downloads the remaster, which the launcher skips.
- **Folder** imports an existing installation or CD copy. Select the folder containing
  `baseq2` or the `baseq2` folder itself. You can also import from a detected Steam install.
- **Free Demo** downloads id Software's 1998 demo and verifies its checksum. Try the three
  demo maps without buying the full game.

Click **Play**. Fullscreen uses the display's native resolution, including 4K. The app requests
macOS Game Mode and targets Direct scanout. Check the Metal Performance HUD for the actual
presentation mode. The display, window coverage and macOS determine whether Direct is active.
Choose a frame cap of 240 (default), 125 or Uncapped. Hold Option while opening the app to
bring back the launcher if you skipped it.

## Multiplayer

For a local match, open **Multiplayer > Start Server**, choose deathmatch, select a map
and set **bots** to 1 through 8. Try `demo1` with the demo or `q2dm1` with the full game.
Use `addbot` and `removebots` in the console during a match. Bots run only in local deathmatch.

In the **Server Browser**, choose **browse q2servers.com**. The browser and HTTP downloads
use Apple's system libcurl. Servers that offer downloads can supply missing maps and models.

A fresh profile starts with the **Starter** preset, including bright-green opponent models,
4x MSAA, raw mouse input, 110 FOV and HTTP downloads. Use `gl_brightskin 0` for standard
skins. Applying the preset again backs up your config and replaces movement, zoom and
weapon binds. Use **Import Config** to bring over your own settings.

## Files and diagnostics

The app keeps game data, settings and backups under
`~/Library/Application Support/Quakes on Mac/games/quake2-metal/`.
Logs go to `~/Library/Logs/Quakes on Mac/`.

**Collect Logs** creates a local ZIP with logs, recent related crash reports, system details
and graphics settings. It redacts home paths, user and player names, hostnames, Steam IDs,
network addresses and passwords. Files that fail the final privacy check are listed in
`left-out.txt`. Review the archive before sharing it. The launcher uploads nothing.

## Build from source

Install Xcode with the Metal toolchain, Git, Python 3, Meson, Ninja, CMake and pkg-config.
From a checkout of this version, run the following commands.

```sh
zsh scripts/q2-metal.zsh fetch
zsh scripts/test-q2-metal-source.zsh
zsh scripts/test-q2-metal-validator.zsh
zsh scripts/test-q2-metal-bundle.zsh
Q2M_BUNDLE=app zsh scripts/q2-metal.zsh build
zsh scripts/q2-metal.zsh audit
```

The build fetches pinned sources, compiles static [SDL2](https://github.com/libsdl-org/SDL)
and Q2PRO, precompiles the Metal shaders and builds the Swift setup window. Open
`work/q2-metal/dist/Quake II Native.app`. Local builds use an ad hoc signature and have
no [Sparkle](https://sparkle-project.org/) update feed by default.

## Licence

The project uses the GNU General Public License, version 2 or later ([LICENSE](LICENSE)).
The standalone launcher and flip trace reader in `../shared/applauncher/` use the GNU Lesser
General Public License, version 2.1 or later
([applauncher LICENSE](https://github.com/jdrly/onmac-io/blob/main/games/shared/applauncher/LICENSE)).
The shared SwiftUI launcher kit in `../shared/kit/` uses the MIT License
([kit LICENSE](https://github.com/jdrly/onmac-io/blob/main/games/shared/kit/LICENSE)).
Artwork is excluded from the code licences; see [ART.md](ART.md) for artwork credits,
`Contents/Resources/Licenses` in the app for bundled components, and
[LICENSING.md](https://github.com/jdrly/onmac-io/blob/main/LICENSING.md) for full monorepo
licensing details.
