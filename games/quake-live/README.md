# Quake Live Native

[Quake Live](https://store.steampowered.com/app/282440/) runs natively on Apple silicon Macs
with [ioquakezero](https://github.com/foressssst/ioquakezero) and
[renderermtl](renderermtl/README.md), a Metal 3 renderer.

On an M5 Max it holds the game's cap of 250 fps at 3840x2160 with Game Mode and 4x MSAA.

![Quake Live running natively at 3840x2160 on Apple silicon at 250 fps](release/images/quake-live.jpg)

> Quake Live Native is an unofficial fan project. id Software and Bethesda don't make, endorse,
> or support it. It contains no game data. You bring your own copy of Quake Live from Steam.
> Quake Live is a trademark of id Software LLC, Steam of Valve Corporation, and Mac of Apple Inc.

## Where it stands

It works on my Mac, an M5 Max on macOS 27 with a 4K display at 60 Hz. I have played online on
public `sv_pure 1` servers, Workshop maps, and bot matches on it.

During my 4K gameplay tests (`3840x2160`, 4x MSAA, 250 fps cap), it holds a locked 250 fps
(4.00 ms median frame time) with around 0.9 to 1.4 ms of GPU work, 0.10 ms CPU submit time,
about 525 MB of Metal memory, and zero shader compiles during play because all 81 Metal shader
variants are prebuilt into `renderermtl.metallib` at build time.

Nobody else has run 1.0.0 yet. Read [What doesn't work yet](#what-doesnt-work-yet) before you
count on something.

## What you need

- A Mac with Apple silicon and macOS 15.0 or later. I have only run it on macOS 27.
- [Quake Live](https://store.steampowered.com/app/282440/Quake_Live/) on your Steam account.
- Native macOS [Steam](https://store.steampowered.com/about/) for online play (`sv_pure 1`,
  Workshop maps, and VAC) and for downloading the game depot.
- About 1.5 GB of free space for the app and the copied game files.

## Install and play

Download `Quake-Live-Native-1.0.0.dmg` from the
[Quake Live Native 1.0.0 release](https://github.com/jdrly/onmac-io/releases/tag/quakelive-v1.0.0)
(or browse all releases on [jdrly/onmac-io](https://github.com/jdrly/onmac-io/releases)), open it,
and drag Quake Live Native to Applications. The app is signed with my Developer ID and notarized by
Apple.

The first time you open it, the launcher asks where to get Quake Live's game files.

<img src="release/images/window.png" width="680" alt="Quake Live Native launcher window showing game files ready, Steam status, and Play">

- **Download via Steam.** Copies `download_depot 282440 282441` and opens the Steam
  console (`steam://open/console`). The launcher watches Steam's depot folder, checks that
  `baseq3/pak00.pk3`, `baseq3/bin.pk3`, and `web.pak` are complete, and copies them into
  the app's store once the download finishes.
- **Import from an existing install.** If you already have Quake Live in a local Wine or
  CrossOver Steam bottle, the launcher copies the files and leaves the original install untouched.
- **Choose a folder or file.** Point the launcher at any Quake Live folder, its `baseq3` folder,
  or `pak00.pk3` directly. The app validates the files and copies them without modifying your
  original folder.

Before launching, the launcher checks whether native macOS Steam is running and offers Open Steam
or Continue offline (or Get Steam if Steam is not installed). From Settings in the launcher you can
pick an FPS cap, toggle Performance HUD, enable Skip launcher on startup (hold Option when opening
Quake Live to show the launcher again), import a config or apply Starter Config (both back up your settings
first), or turn on Debug logging and Collect logs under Recovery for bug reports. The launcher also
provides Patch notes, Community links, and Legal info drawers. The game launches fullscreen at your
display's native pixels with macOS Game Mode enabled.

The app checks for updates at `https://quakelive.onmac.io/appcast.xml` with
[Sparkle](https://sparkle-project.org) at most once a day in the background and offers them in the
launcher at the next start, never during a match.

### Where everything is

| Folder | What |
|---|---|
| `~/Library/Application Support/Quakes on Mac/games/quakelive/home` | Your configs (`qzconfig.cfg`, `repconfig.cfg`), screenshots, demos, and downloaded Workshop maps. |
| `~/Library/Application Support/Quakes on Mac/games/quakelive/backups` | Dated copies of your config files and `ui` folder made before an import or Starter Config. |
| `~/Library/Application Support/Quakes on Mac/games/quakelive/data` | The imported `pak00.pk3`, `bin.pk3`, and `web.pak` files. |
| `~/Library/Logs/Quakes on Mac` | Engine and renderer logs. |

To remove the game, delete the app and `~/Library/Application Support/Quakes on Mac/games/quakelive`.

### From the scripts

The scripts build the same arm64 app from a checkout on your Mac. They need Xcode with its
command line tools, [Homebrew](https://brew.sh) with [CMake](https://cmake.org) and
[Ninja](https://ninja-build.org), and about 4 GB of free space for the build tree.

```sh
git clone https://github.com/jdrly/onmac-io
cd onmac-io/games/quake-live
scripts/ql-native.zsh build        # fetches pinned ioquakezero, compiles SDL3, renderermtl, and QuakeLive.app
scripts/ql-native.zsh use depot    # copies pak00.pk3, bin.pk3, and web.pak from native macOS Steam
scripts/ql-native.zsh play         # starts the game fullscreen at 250 fps
```

You can also import files with `scripts/ql-native.zsh use steam` (from an existing bottle) or
`scripts/ql-native.zsh use folder <dir>`. Everything lands in `work/` inside the checkout.
Deleting `work/` removes all build output.

Other commands on `scripts/ql-native.zsh`:

- `debug`: launches with renderer debug logging, periodic stats (`QLM_STATS=250`), and the Metal
  HUD enabled.
- `status`: reports the build state, active game data, and whether the game is running.
- `logs` and `stop`: follow the game logs or stop a running process for this checkout.
- `shot`, `feature-check`, `restart-test`, and `timedemo <demo>`: off-screen verification and
  benchmarking.

### Settings for the scripts

Set these environment variables in front of `scripts/ql-native.zsh play` or `debug`.

| Variable | Default | What it does |
|---|---|---|
| `QLN_FPS` | `250` | Sets `com_maxfps`. `250` is the game's own limit; `125` is the other common value. |
| `QLN_WINDOW` | unset | Starts windowed at `WIDTHxHEIGHT` instead of native fullscreen. |
| `QLM_PRESENT` | `async` | Presentation mode: `async` (dedicated presenter thread with hardware DMA blit), `tear`, `mailbox`, or `wait`. |
| `QLM_ONE_ON_ITS_WAY` | `1` | Keeps at most one composited frame in flight when macOS leaves direct scanout. |
| `QLM_STATS` | unset | Prints frame, GPU, submit, and Metal memory stats every `N` frames. |
| `QLM_FLIP_TRACE` | unset | Writes a flip trace readable by `../shared/applauncher/flipread.py`. |

## How it works

```
ioquakelive.arm64       ioquakezero, native arm64, built with patches/ioquakezero
  libSDL3.0.dylib       shared SDL3 dylib, built with Metal only (OpenGL and Vulkan disabled)
  metalarm64.dylib      renderermtl backend behind upstream renderervk's frontend
  renderermtl.metallib  81 MSL shader variants precompiled at build time
Metal 3
```

- **Direct Metal 3 renderer:** `renderermtl` compiles upstream ioquakezero's `code/renderervk/`
  frontend (`tr_*.c`, `vk_vbo.c`, `vk_flares.c`) against a plain-C contract (`renderermtl/mtl_vk.h`)
  and Objective-C Metal backend (`renderermtl/mtl_*.m`). The renderer links directly to Metal.
- **Hardware DMA blit presenter and in-tile gamma:** On Apple silicon, gamma, greyscale, and
  dither run in-place inside the open main render pass (`[[color(0)]]`), saving a full 4K render
  target and render encoder per frame. Retail Quake Live bloom (`r_enableBloom 1`) fuses into the
  output pass, and the presenter thread hands completed frames to the `CAMetalLayer` drawable
  through a pure `MTLBlitCommandEncoder` copy.
- **Game Mode and native Steam:** The bundle's executable (`Contents/MacOS/launch`) is a small C
  launcher (`../shared/applauncher/applauncher.c`) so macOS recognizes the process as a game and turns Game
  Mode on. Online auth, VAC, and Workshop downloads go straight through Valve's native arm64
  `steamclient.dylib` from the running macOS Steam client.

## What doesn't work yet

- **Unofficial client note:** `ioquakezero` is an open-source replacement client, not the
  unmodified retail Windows executable. It authenticates through native macOS Steam and works on
  `sv_pure 1` public servers when `baseq3/bin.pk3` is imported, with the trade-off that any
  third-party client carries some anti-cheat risk.
- **`baseq3/bin.pk3` is required for `sv_pure 1` public servers:** Offline play and bot matches
  work with `pak00.pk3` alone, and the setup window can import without `bin.pk3`, while public
  `sv_pure 1` servers reject clients missing the retail `bin.pk3` checksum.
- **Other Macs and macOS versions:** Only tested on an M5 Max running macOS 27 at 4K. Other Apple
  silicon Macs, displays, and macOS 15.0 builds have not been verified in real play yet.
- **Background polling apps can drop a frame:** Menu bar utilities that wake on short timers can
  cost a frame during play. Close tools you don't need while playing.

## What is in the repository

| Folder | What |
|---|---|
| `renderermtl/` | Direct Metal 3 renderer, 81-variant MSL shaders, `shaders.mk`, and `mtlshadercheck`. See [`renderermtl/README.md`](renderermtl/README.md). |
| `patches/ioquakezero/` | Six patches on pinned `ioquakezero` for the Metal build, macOS Retina/input handling, updater gating, default config, stencil shadows, and watermark default. |
| `scripts/ql-native.zsh` | Build, data import, bundle assembly, play, debug, and off-screen test commands. |
| `scripts/test-ql-native-*.zsh`, `scripts/check-mtl-*.zsh`, `scripts/ql-ab.zsh` | Source, bundle, shader manifest, shim sync, and 4K A/B verification scripts. |
| `../shared/scripts/release-native.zsh`, `scripts/release/` | Release build, hardened-runtime signing, notarization, DMG packaging, and Sparkle appcast generation. |
| `../shared/kit/`, `app/` | Shared SwiftUI launcher kit and Quake Live setup window (`QLNativeOnboardingModel.swift`, `QLNativeOnboardingViews.swift`). |
| `../shared/applauncher/` | Bundle C launcher (`applauncher.c`), handover header (`applauncher_handover.h`), and flip-trace reader (`flipread.py`). |
| `release/` | Release notes, Liquid Glass macOS app icon (`AppIcon.icon`), and screenshots. |

## Licence

The game port code in `games/quake-live/` is under the GNU General Public License, version 2 or
later ([`LICENSE`](LICENSE)), matching [ioquakezero](https://github.com/foressssst/ioquakezero) and
id Software's [Quake III Arena](https://github.com/id-Software/Quake-III-Arena) source.

`../shared/applauncher/applauncher.c`, `../shared/applauncher/applauncher_handover.h`, and
`../shared/applauncher/flipread.py` are under the GNU Lesser General Public License, version 2.1 or
later ([`games/shared/applauncher/LICENSE`](https://github.com/jdrly/onmac-io/blob/main/games/shared/applauncher/LICENSE)).

The shared SwiftUI launcher kit in `../shared/kit/` is under the MIT License
([`games/shared/kit/LICENSE`](https://github.com/jdrly/onmac-io/blob/main/games/shared/kit/LICENSE)).

Game artwork in this repository is not under these code licences. [`ART.md`](ART.md) documents each
asset and its source. Licences for components bundled inside the app (ioquakezero, SDL3, Sparkle,
Barlow Condensed, applauncher, and the shared launcher kit) are included in
`Contents/Resources/Licenses`.
See [`LICENSING.md`](https://github.com/jdrly/onmac-io/blob/main/LICENSING.md) for full monorepo
licensing details.

## Thanks

To the [ioquakezero](https://github.com/foressssst/ioquakezero) authors for bringing Quake Live
engine support to modern platforms. To id Software for publishing the
[Quake III Arena source](https://github.com/id-Software/Quake-III-Arena). To the
[SDL](https://www.libsdl.org) and [Sparkle](https://sparkle-project.org) developers.
