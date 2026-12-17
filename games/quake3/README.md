# Quake III Native

[Quake III Arena](https://store.steampowered.com/app/2200/Quake_III_Arena/) (and optional
[Quake III: Team Arena](https://store.steampowered.com/app/2350/Quake_III_Team_Arena/)) running
natively on Apple silicon macOS. The engine is pinned
[Quake3e](https://github.com/ec-/Quake3e) compiled as a single static arm64 binary with
[**q3mtl**](q3mtl/README.md), a direct Metal 3 renderer built over Quake3e's frontend, statically
linked [SDL3](https://github.com/libsdl-org/SDL) (Metal only), and native arm64 QVM JIT compiled
for macOS Hardened Runtime (`MAP_JIT` with only `com.apple.security.cs.allow-jit`). There is no
OpenGL, no Vulkan or MoltenVK, no Wine, and no Rosetta.

![Quake III Arena on q3dm17 at 3840x2160 with 4x MSAA on Apple silicon](release/images/quake3.jpg)

> Quake III Native is an unofficial fan project. id Software and Bethesda don't make,
> endorse, or support it. It contains no game data. You bring your own copy of Quake III Arena
> (and optional Team Arena) from Steam or an existing install. Quake III Arena is a trademark of
> id Software LLC, Steam of Valve Corporation, and Mac of Apple Inc.

## Where it stands

On my M5 Max, the game held a locked 125 fps at 3840x2160 with 4x MSAA and single-pass
in-tile gamma. Median frame time was 8.00 ms, with about 2 to 3 ms of GPU work per frame.
All 75 Metal shader variants ship in `q3mtl.metallib`, so there were zero shader compiles
during play. With the cap off, `timedemo four` averaged 921.7 fps at 4K.

I tested retail `baseq3` maps and Steam's single-pak Team Arena install
(`missionpack/pak0.pk3`). I also joined OSP, CPMA, and DeFRaG servers with `sv_pure 1` and
verified automatic HTTP downloads through Apple's system `libcurl`. The legacy Player Model
preview now shows the full model at 4K.

## What you need

- A Mac with Apple silicon and macOS 26.5 or later.
- A legal copy of [Quake III Arena](https://store.steampowered.com/app/2200/Quake_III_Arena/)
  (`baseq3/pak0.pk3` through `pak8.pk3`), either on Steam or from an existing install.
- Optional [Quake III: Team Arena](https://store.steampowered.com/app/2350/Quake_III_Team_Arena/)
  (`missionpack/pak0.pk3`, plus optional `pak1.pk3` through `pak3.pk3` if present in older CD/GOG
  installs).
- Native macOS [Steam](https://store.steampowered.com/about/) if you want to download the game
  depots directly from Steam without Wine. You can play without Steam once the files are in place.
- About 1 GB of free space for the app and the copied game files.

## Install and play

Download `Quake-III-Native-1.0.0.dmg` from the
[Quake III Native 1.0.0 release](https://github.com/jdrly/onmac-io/releases/tag/quake3-v1.0.0)
(or browse all releases on [jdrly/onmac-io](https://github.com/jdrly/onmac-io/releases)), open it,
and drag Quake III Native to Applications. The release app is signed with my Developer ID and
notarized by Apple.

The first time you open it, the unified SwiftUI launcher asks where to get Quake III Arena's game
files.

<img src="release/images/window.png" width="760" alt="Quake III Native launcher window with Quake III Arena and Team Arena ready, mod controls, and the 125 fps cap enabled">

- **Download via macOS Steam.** Copies `download_depot 2200 2201` (and optionally
  `download_depot 2350 2351` for Team Arena) and opens the Steam console (`steam://open/console`).
  The window floats above Steam while watching the depot folder, validates every `.pk3` ZIP header
  and end-of-central-directory record, waits for partial download temp files to clear, and
  APFS-clones only the retail `pak0.pk3` through `pak8.pk3` (plus `missionpack/pak0.pk3` and any
  optional `pak1.pk3` through `pak3.pk3` if present) into the app's store.
- **Import from an existing Steam install.** Detects a local `Quake 3 Arena` Steam install
  read-only and clones the validated `.pk3` files without modifying the original folder.
- **Choose a folder or file.** Point the window at any Quake III Arena folder, its `baseq3`
  folder, or `pak0.pk3` directly.

From the launcher and its Settings drawer you can:

- **Install and pick Game / Mod.** Download popular mods (`CPMA 1.53` with a compact 4K starter
  SuperHUD, `CPMA Mappack`, `OSP 1.03a`, `DeFRaG 1.91.27`) directly into your Mods folder with one
  click, or click **Open Mods Folder** to drop in custom mods. When Team Arena or any installed mod
  (`cpma`, `osp`, `defrag`, `threewave`, `excessiveplus`, `freeze`, or custom mod folders with
  valid `.pk3` files) is found, pick it from the **Game / Mod** menu.
- **Import config, Starter Config, and Sync to Mods.** Never silently copies configs from old
  installs. Click **Import config** to import `q3config.cfg` and `autoexec.cfg` (stale OpenGL
  renderer cvars are stripped automatically and `q3key` is never copied), **Starter Config** to apply
  competitive online defaults while preserving your binds and sensitivity, or **Sync to Mods** to
  copy your binds and core settings from `baseq3` into installed mods while preserving mod-specific
  HUD settings.
- **Configure launch options.** Pick an FPS cap (`125 (classic)` or `Uncapped`), toggle the
  Performance HUD (`Shift+F9` / `Shift+F10`), enable Skip launcher on startup (hold Option while
  opening to show the launcher again), toggle Debug logging, or run **Collect logs** to create a
  redacted diagnostic zip.

Normal installs copy only `pak0.pk3` through `pak8.pk3` into `baseq3/`, keeping `sv_pure 1`
Protocol 68 and Protocol 71 servers (VQ3, CPMA, OSP, DeFRaG, Team Arena) clean. Apple's system
`/usr/lib/libcurl.4.dylib` is linked for HTTP `.pk3` auto-downloads (`cl_allowDownload 1`).

The app checks for updates with [Sparkle](https://sparkle-project.org) against
`https://quake3.onmac.io/appcast.xml` at most once a day in the background and offers them in the
launcher at the next start, never during a match.

### Where everything is

| Folder | What |
|---|---|
| `~/Library/Application Support/Quake3` | Your configs (`baseq3/q3config.cfg`, `autoexec.cfg`), mods (`cpma/`, `osp/`, `defrag/`, `missionpack/`), demos, and screenshots. |
| `~/Library/Application Support/Quakes on Mac/games/quake3/data` | The imported retail `baseq3/pak0.pk3` through `pak8.pk3` and optional `missionpack/pak0.pk3` (plus optional `pak1.pk3` through `pak3.pk3` if present). |
| `~/Library/Logs/Quakes on Mac` | Engine and renderer logs. |

To remove the app, delete `Quake III Native.app` from Applications and
`~/Library/Application Support/Quakes on Mac/games/quake3`. Your configs and mods in
`~/Library/Application Support/Quake3` stay unless you delete that folder too.

### From the scripts

The scripts build the same arm64 app from a checkout on your Mac. They need Xcode with its
command line tools, [Homebrew](https://brew.sh) with [CMake](https://cmake.org) and
[Ninja](https://ninja-build.org), and about 3 GB of free space for the build tree.

```sh
git clone https://github.com/jdrly/onmac-io
cd onmac-io/games/quake3
scripts/q3-native.zsh fetch        # fetches pinned Quake3e, ioq3, and SDL3, applies patches/quake3e
scripts/q3-native.zsh build        # compiles static SDL3, quake3e.aarch64, and q3mtl.metallib
scripts/q3-native.zsh bundle       # builds FirstStart, compiles AppIcon.icon, signs Quake3Native.app
scripts/q3-native.zsh use depot    # APFS-clones baseq3/pak0..pak8 (and missionpack if present)
scripts/q3-native.zsh launch       # starts the game fullscreen at 125 fps
```

You can also import files with `scripts/q3-native.zsh use steam`,
`scripts/q3-native.zsh use folder <dir>`, or `scripts/q3-native.zsh import missionpack`. Everything
lands in `work/` inside the checkout. Deleting `work/` removes all build output.

Other commands on `scripts/q3-native.zsh`:

- `fixture` and `jit-test`: builds a zero-retail synthetic `q3m_fixture` from pinned
  [ioq3](https://github.com/ioquake/ioq3) and verifies arm64 QVM JIT vs interpreter parity,
  speedup, and Hardened Runtime `MAP_JIT` behaviour.
- `shot`, `feature-check`, `restart-test`, and `defaults-check`: off-screen Metal verification,
  20x `vid_restart` leak check, and authentic Protocol 68 / Quake 3 default cvar checks.
- `mods`, `mod-catalog`, `install-mod`, `prefs`, `import-config`, `apply-defaults`, `sync-config`,
  `collect-logs`, and `status`: inspect installed mods, download supported mods (`cpma`,
  `cpma-mappack`, `osp`, `defrag`), update persisted launcher preferences, manage configs, collect
  redacted logs, or report status.

### Settings for the scripts

Set these environment variables in front of `scripts/q3-native.zsh launch`:

| Variable | Default | What it does |
|---|---|---|
| `Q3N_FPS` | `125` | Sets `com_maxfps` (`125` or `0` for uncapped). |
| `Q3N_MOD` | `baseq3` | Sets `fs_game` (`baseq3`, `missionpack`, `cpma`, `osp`, `defrag`, or another installed mod). |
| `Q3N_WINDOW` | unset | Starts windowed at `WIDTHxHEIGHT` instead of native fullscreen. |
| `Q3M_PRESENT` | `async` | Presentation mode: `async` (dedicated presenter thread with hardware DMA blit), `tear`, `mailbox`, or `wait`. |
| `Q3M_ONE_ON_ITS_WAY` | `1` | Keeps at most one composited frame in flight when macOS leaves direct scanout. |
| `Q3M_STATS` | unset | Prints frame, GPU, submit, and Metal memory stats every `N` frames. |
| `Q3M_DEBUG` | unset | Enables verbose renderer and QVM JIT logging. |
| `Q3M_FLIP_TRACE` | unset | Writes a flip trace readable by `../shared/applauncher/flipread.py`. |

## How it works

```
quake3e.aarch64         pinned Quake3e, native arm64 single static binary
  libSDL3.a             statically linked SDL3 (Metal only; OpenGL and Vulkan disabled)
  q3mtl                 direct Metal 3 backend behind upstream renderervk's frontend
  /usr/lib/libcurl      Apple system libcurl for HTTP pk3 auto-downloads
  q3mtl.metallib        75 MSL shader variants precompiled at build time
Metal 3
```

- **Direct Metal 3 renderer:** `q3mtl` compiles Quake3e's `code/renderervk/` frontend (`tr_*.c`,
  `vk_vbo.c`, `vk_flares.c`) against a plain-C contract (`q3mtl/mtl_vk.h`) and Objective-C Metal
  backend (`q3mtl/mtl_*.m`). No Vulkan headers, MoltenVK, or OpenGL libraries are linked.
- **Native arm64 QVM JIT under Hardened Runtime:** `patches/quake3e/0001-vm-aarch64-map-jit.patch`
  allocates QVM JIT code pages with `MAP_JIT`, toggles `pthread_jit_write_protect_np`, and flushes
  instruction cache via `sys_icache_invalidate`. Only `Contents/MacOS/quake3e.aarch64` carries
  `com.apple.security.cs.allow-jit` (no `allow-unsigned-executable-memory`, no
  `disable-library-validation`); `Contents/MacOS/launch` and `Contents/MacOS/FirstStart` carry
  zero entitlements.
- **Single-pass in-tile gamma and DMA blit presenter:** On Apple silicon, gamma, overbright,
  greyscale, and dither run in-place inside the open main render pass (`[[color(0)]]`), saving a
  full 4K render target and render encoder per frame. Classic bloom (`r_bloom 1`) remains
  supported, and the presenter thread hands completed frames to `CAMetalLayer` through an
  `MTLBlitCommandEncoder` copy.
- **Game Mode and macOS platform polish:** The bundle's executable (`Contents/MacOS/launch`) is a
  small C launcher (`../shared/applauncher/applauncher.c`) so macOS enables Game Mode automatically.
  Persistent Fullscreen Space restore across `vid_restart`, gameplay key-repeat suppression with
  `Shift+F7..F12` Metal HUD passthrough, and `ApplePressAndHoldEnabled = NO` are built in.
- **Widescreen Hor+ FOV:** `r_fovAspectAdjust 1` (default on) expands horizontal FOV on 16:9 and
  16:10 displays in the engine instead of cropping vertical view (`cg_fov 110` renders at 124.59
  degrees horizontally on 16:9 and 119.47 degrees on 16:10 while keeping 3D HUD icons and 4:3
  viewports untouched). It works across vanilla `baseq3`, Team Arena, CPMA, OSP, DeFRaG, and
  imported configs without touching `.pk3` files (`sv_pure 1` safe). Set `r_fovAspectAdjust 0` in
  console for classic 4:3 Vert- framing.

## Troubleshooting

- **Background polling apps can drop a frame:** Menu bar utilities that wake on short timers can
  cost a frame during play. Close tools you don't need while playing.

## What is in the repository

| Folder | What |
|---|---|
| `q3mtl/` | Direct Metal 3 renderer, 75-variant MSL shaders, `shaders.mk`, and `mtlshadercheck`. See [`q3mtl/README.md`](q3mtl/README.md). |
| `patches/quake3e/` | Five patches on pinned `Quake3e` for arm64 `MAP_JIT`, `q3mtl` build wiring, static SDL3 platform port, macOS platform polish, and authentic Metal/Protocol 68 defaults. See [`patches/quake3e/README.md`](patches/quake3e/README.md). |
| `scripts/q3-native.zsh`, `scripts/q3-native-fixture.py` | Fetch, build, bundle, synthetic fixture generator, data/mod pipeline, launch, collect-logs, and off-screen test commands. |
| `scripts/test-q3-native-*.zsh`, `scripts/test-q3-vm.zsh`, `scripts/check-q3mtl-*.zsh` | Source, bundle, QVM JIT, shader manifest, and shim sync verification scripts. |
| `../shared/scripts/release-native.zsh`, `scripts/release/` | Release build, Hardened Runtime signing (`allow-jit` only on `quake3e.aarch64`), notarization, DMG packaging, and Sparkle appcast generation. |
| `../shared/kit/`, `app/` | Shared SwiftUI launcher kit and Quake III Arena launcher (`Q3NativeOnboardingModel.swift`, `Q3NativeOnboardingViews.swift`) with handover tests. |
| `../shared/applauncher/` | Bundle C launcher (`applauncher.c`), handover header (`applauncher_handover.h`), and flip-trace reader (`flipread.py`). |
| `release/` | Release notes, screenshots, and Liquid Glass macOS app icon (`AppIcon.icon`). |

## Licence

The game port code in `games/quake3/` is under the GNU General Public License, version 2 or later
([`LICENSE`](LICENSE)), matching [Quake3e](https://github.com/ec-/Quake3e) and id Software's
[Quake III Arena](https://github.com/id-Software/Quake-III-Arena) source.

`../shared/applauncher/applauncher.c`, `../shared/applauncher/applauncher_handover.h`, and
`../shared/applauncher/flipread.py` are under the GNU Lesser General Public License, version 2.1 or
later ([`games/shared/applauncher/LICENSE`](https://github.com/jdrly/onmac-io/blob/main/games/shared/applauncher/LICENSE)).

The shared SwiftUI launcher kit in `../shared/kit/` is under the MIT License
([`games/shared/kit/LICENSE`](https://github.com/jdrly/onmac-io/blob/main/games/shared/kit/LICENSE)).

Artwork in this repository is not under these code licences. [`ART.md`](ART.md) documents each
asset and its provenance. Licences for components bundled inside the app (Quake3e, SDL3, Sparkle,
Barlow Condensed, applauncher, and the shared launcher kit) are included in
`Contents/Resources/Licenses`.
See [`LICENSING.md`](https://github.com/jdrly/onmac-io/blob/main/LICENSING.md) for full monorepo
licensing details.

## Thanks

To the [Quake3e](https://github.com/ec-/Quake3e) and [ioq3](https://github.com/ioquake/ioq3)
maintainers. To id Software for publishing the
[Quake III Arena source](https://github.com/id-Software/Quake-III-Arena). To the
[SDL](https://www.libsdl.org) and [Sparkle](https://sparkle-project.org) developers.
