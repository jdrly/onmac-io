# Quake III Native (`Quake3e` + `q3mtl`)

Native Apple Silicon Quake III Arena (and optional Team Arena) built on pinned [`ec-/Quake3e`](https://github.com/ec-/Quake3e) with an isolated Metal 3 renderer (`q3mtl/`), statically linked SDL3, and zero Wine, Rosetta, OpenGL, Mesa/Zink, Vulkan, or MoltenVK dependencies.

All Quake III Arena port code lives under `games/quake3/` in `jdrly/onmac-io`, consuming shared launcher and release tooling from `games/shared/` while keeping `games/quake-live/renderermtl/` untouched.

## Upstream Choice (`Quake3e` vs `ioq3`)

| Role | Repository | Pinned commit | Date | Why |
|---|---|---|---|---|
| Engine base | [`ec-/Quake3e`](https://github.com/ec-/Quake3e) | `93a40f91bac25ad3076515148d5b4161863fb068` | 2026-11-29 | Mature `code/renderervk/` frontend aligned with `renderermtl`, single static binary on macOS (`USE_RENDERER_DLOPEN=0`), active arm64 QVM JIT (`vm_aarch64.c`), classic bloom, and clean high-fps frame pacing. |
| Fixture toolchain and GPL game code only | [`ioquake/ioq3`](https://github.com/ioquake/ioq3) | `52088b9eae247d8e321c8dc1fb49a879652854f9` | 2026-11-04 | Used solely to compile `q3lcc`/`q3asm` and clean GPL `qagame.qvm`, `cgame.qvm`, and `ui.qvm` for the zero-retail synthetic `baseq3` test fixture. Never linked into the shipping engine. |
| Static platform layer | [`libsdl-org/SDL`](https://github.com/libsdl-org/SDL) | `fa2c02bb6e21974a89ea9824bc53c9932abe5f9c` | Aligned with QL Native | Static `libSDL3.a` built Metal-only on macOS and dummy/no-GL on Linux. |

`Quake3e` was selected over `ioq3` as the engine base because `ioq3` does not carry `code/renderervk/`, whereas `Quake3e`'s `renderervk` frontend shares the same architecture as `ioquakezero`'s `renderervk` and adapts cleanly to a direct Metal 3 backend.

## `q3mtl/` Isolation Strategy

1. `q3mtl/` is a separate Metal 3 renderer derived from `renderermtl/`, with `QLM_` renamed to `Q3M_` and adjusted for `Quake3e` (`fillModeNonSolid` in `Vk_Instance`, `ri.` routing for `MTLimp_GetLayer` and `GLimp_EndFrame`, no `VKimp_Init` macro rename, and 75 MSL shader variants: 74 Quake3e SPIR-V variants plus `gamma_inplace_frag_spv`, dropping QL-only post-process shaders).
2. Quake III changes must not touch `games/quake-live/` or `games/shared/`. `scripts/check-q3-isolation.zsh` checks the branch, the working tree and untracked files against `origin/main`.
3. `scripts/check-q3mtl-shim.zsh`, `scripts/check-q3mtl-shaders.zsh`, and `scripts/check-q3mtl-drift.zsh` guard `q3mtl/` against unintended drift from `renderermtl/`.
4. Everything fetched or built lives under `work/q3-native/` (gitignored). No retail `.pk3` assets or compiled binaries are committed.

## aarch64 QVM `MAP_JIT` Requirement

Upstream `Quake3e` (`code/qcommon/vm_aarch64.c`) maps anonymous JIT memory with `mmap(NULL, size, PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0)` and then calls `mprotect(..., PROT_READ | PROT_EXEC)` and `__clear_cache`. Under macOS Hardened Runtime with only `com.apple.security.cs.allow-jit` (without `allow-unsigned-executable-memory` or `disable-library-validation`), `mprotect` to `PROT_EXEC` on a non-`MAP_JIT` mapping is denied and `VM_Create` falls back to the interpreter.

The JIT patch (`patches/quake3e/0001-vm-aarch64-map-jit.patch`, guarded by `#if defined(__APPLE__) && defined(__aarch64__)`) switches Apple Silicon JIT allocation to:

- `mmap(NULL, size, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0)`
- `pthread_jit_write_protect_np(0)` before emitting code and `pthread_jit_write_protect_np(1)` after emission and on all error unwind paths
- `sys_icache_invalidate` (`<libkern/OSCacheControl.h>`) in place of `__clear_cache`

The release entitlements plist (`scripts/release/quake3-native.entitlements.plist`) grants only `com.apple.security.cs.allow-jit` on the game Mach-O.

## Static SDL3 Metal-Only Platform Port

The SDL3 patch ports `code/sdl/sdl_glimp.c`, `code/sdl/sdl_input.c`, and `code/sdl/sdl_snd.c` to SDL3 (`0003-sdl3-platform.patch`) and compiles out `sdl_gamma.c` because gamma and overbright run in-tile inside `q3mtl`:

- Built statically (`libSDL3.a`, cached under `$Q3N_CACHE/deps/sdl3-<hash>/`) with `-DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON -DSDL_TEST_LIBRARY=OFF` on macOS (and `-DSDL_METAL=OFF` plus dummy video/audio flags on Linux).
- Window creation uses `SDL_WINDOW_METAL | SDL_WINDOW_HIGH_PIXEL_DENSITY | SDL_WINDOW_RESIZABLE` via `SDL_CreateWindowWithProperties`, `SDL_GetWindowSize` for points (`glw_state.window_*`), `SDL_GetWindowSizeInPixels` for drawable pixels (`config->vidWidth`/`vidHeight`), and `SDL_Metal_CreateView`, with `Q3M_OFFSCREEN=1` and `SDL_VIDEODRIVER=dummy` support.
- Raw relative mouse uses SDL3 `SDL_SetWindowRelativeMouseMode` with fractional delta accumulation (no legacy warp hacks), and audio uses SDL3 `SDL_OpenAudioDeviceStream` (zero OpenAL).
- Links into a single static binary (`quake3e.aarch64` on macOS arm64, `quake3e.x86_64` on Linux) alongside prebuilt `q3mtl.metallib`, with `USE_CURL=1 USE_CURL_DLOPEN=0` on macOS arm64 linking Apple's system `/usr/lib/libcurl.4.dylib` (for Protocol 68 / CPMA / OSP / DeFRaG / Team Arena HTTP pk3 auto-downloads under Hardened Runtime) and zero OpenGL, Vulkan, MoltenVK, dynamic SDL, or OpenAL dependencies.

## Team Arena (`missionpack`) and Mod Handling

- Retail Quake III Arena assets come from macOS Steam depot `2200`/`2201` (`Steam.AppBundle` or flat `steamapps/content/app_2200/depot_2201`), `steamapps/common/Quake 3 Arena`, or a user-selected folder. All 9 `baseq3/pak0.pk3` through `pak8.pk3` files are validated with ZIP header + EOCD checks and partial-download temp-file (`.part`/`.tmp`/`.download`/`.downloading`) guards before APFS-cloning (`cp -c` on macOS, `cp --reflink=auto` on Linux) into the app data directory.
- Optional Quake III: Team Arena assets come from Steam depot `2350`/`2351` (`missionpack/pak0.pk3`, plus optional `pak1.pk3` through `pak3.pk3` when present in older CD/GOG installs) or a `missionpack/` folder alongside Quake III Arena, validated with the same ZIP EOCD and temp-file guards without copying retail `missionpack/q3config.cfg`.
- Mod discovery (`mods` and `status`) scans `fs_homepath` (`~/Library/Application Support/Quake3`) and `fs_basepath` for `missionpack` and any installed mod directories containing valid `.pk3` files, mapping well-known mod IDs to friendly display names (`baseq3` -> `Quake III Arena`, `missionpack` -> `Team Arena`, `cpma` -> `CPMA`, `osp` -> `OSP`, `defrag` -> `DeFRaG`, `threewave` -> `Threewave CTF`, `excessiveplus` -> `Excessive Plus`, `freeze` -> `FreezeTag`, plus title-cased generic fallback).
- Launches always pass `+set com_maxfps <125|0>` (because `Quake3e` does not archive `com_maxfps`, migrating any legacy saved `fps=250` cleanly to `125`), pass `+set fs_game <mod>` when a non-`baseq3` mod is selected, set `MTL_HUD_ENABLED=1` when Metal HUD is enabled, and set `Q3M_DEBUG=1` with log rotation and `+set logfile 2` when Debug Logging is enabled.
- Config import (`import-config` for `q3config.cfg` / `autoexec.cfg`) is explicit and opt-in only, strips stale OpenGL renderer cvars, and never copies `q3key`. `apply-defaults` backs up `$Q3N_HOME/baseq3/q3config.cfg` to `.bak` and applies crisp graphics (`r_picmip 0`, `r_vertexLight 0`, `r_fastsky 0`, `r_overBrightBits 1`, `r_ext_multisample 4`, `r_textureMode GL_LINEAR_MIPMAP_LINEAR`, `r_ext_max_anisotropy 16`, `r_fovAspectAdjust 1`), `cg_fov 110`, netcode, and bright-green TankJr enemy defaults for mods (`cg_enemyModel tankjr/pm`, `cg_enemyColors iiiii`, `cg_forceColors 1`, `cg_teamRails 2`) while preserving the player's own `model`/`headmodel`, binds, and sensitivity, and `sync-config` syncs player binds and core gameplay/input/audio/graphics/netcode/enemy-model cvars (including `cg_forceColors` and `cg_teamRails`) from `baseq3/q3config.cfg` to all discovered mod directories (backing up each `.cfg` to `.bak` and preserving mod-specific settings such as `ch_file`, `cf_*`, and `cg_hud*`). When `baseq3/q3config.cfg` has no binds or syncable cvars, `sync-config` reports nothing to sync and leaves every mod config untouched. Both run with zero `perl`/`python` and refuse while `quake3e` is running or a busy lock is held.
- Normal installs copy only `pak0.pk3` through `pak8.pk3` into `baseq3/` (never extra or custom `.pk3` files) so `sv_pure 1` Protocol 68 and 71 servers (VQ3, CPMA, OSP, DeFRaG) always pass pure checks.
- Built-in mod installer (`mod-catalog` and `install-mod <cpma|cpma-mappack|osp|defrag>`) downloads pinned official HTTPS archives (`curl -fSL --proto '=https' --proto-redir '=https' --tlsv1.2`) into a temporary staging directory, validates ZIP integrity and central directory metadata before extraction (rejecting `..`, absolute paths, backslashes, drive prefixes, symlinks, special files, entries escaping the expected mod directory, and any `baseq3/` or `missionpack/` writes), extracts `cpma-mappack` root `map_*.pk3` files into `$Q3N_HOME/cpma/` (never `baseq3/`), atomically moves fresh installs into `$Q3N_HOME/<mod>` on the same filesystem, and merges reinstalls safely without overwriting existing `.cfg` files (`q3config.cfg`, `autoexec.cfg`, `hud/*.cfg`, or mod configs). Installing `cpma` writes a compact 4K widescreen CPMA SuperHUD starter (`$Q3N_HOME/cpma/hud/q3mac4k.cfg`) when absent; both `scripts/q3-native.zsh launch` and `FirstStart` handover pass `+set ch_file q3mac4k` when `cpma/hud/q3mac4k.cfg` exists and `cpma/q3config.cfg` does not yet exist so existing `baseq3/q3config.cfg` settings and first-run defaults are preserved. Both `mod-catalog` and `install-mod` run with zero `perl`/`python`.

## Bundle Layout and Data Pipeline

- `scripts/q3-native.zsh bundle` (and `bundle-conf` / `bundle-window`) assembles `Quake3Native.app` (or `Quake III Native.app` in standalone `app` release mode) with `applauncher` (compiled from `../shared/applauncher/applauncher.c`) as `CFBundleExecutable` for `LSSupportsGameMode`, the single static `quake3e.aarch64` Mach-O, `q3mtl.metallib`, `Info.plist`, `PkgInfo`, `launcher.conf`, optional `FirstStart` + `first-start.conf` + Sparkle hooks, and bundled licenses.
- On macOS arm64, `bundle` signs `quake3e.aarch64` with `scripts/release/quake3-native.entitlements.plist` (`com.apple.security.cs.allow-jit` only), signs `launch` (`applauncher`), `FirstStart`, and the outer `.app` bundle with zero entitlements, and runs `codesign --verify --deep --strict`.
- `collect-logs [dest_dir]` builds a redacted `Quake-III-Native-logs-*.zip` archive (zero `perl`/`python`), stripping home paths, usernames, hostnames, player names, chat, Steam IDs, IPv4/IPv6, emails, passwords, tokens, and `q3key`/`cl_cdkey`/`cl_guid` CD keys, and runs an automated fail-closed leak check on every file before archiving.

## Unified SwiftUI Launcher (`app/`, `../shared/kit/`)

- `app/` provides the Quake III Arena `FirstStart` launcher (`Q3Theme.swift`, `Q3NativeOnboardingModel.swift`, `Q3NativeOnboardingViews.swift`, `Q3NativeUpdates.swift`, `Q3NativeMain.swift`, `build.zsh`, and `test-handover.zsh`), sharing the unified SwiftUI launcher shell in `../shared/kit/` (`launcher-sources.list`, `Sources/`, `BarlowCondensed-Bold.ttf`, and MIT `LICENSE`). `build.zsh` compiles with `-strict-concurrency=complete`, fails on any warning in `app/*.swift`, and supports `Q3N_SWIFT6=1` (`-swift-version 6 -warnings-as-errors`, enforced in macOS CI).
- Watches Steam depots `2200`/`2201` (Quake III Arena `baseq3/pak0.pk3..pak8.pk3`) and optional `2350`/`2351` (Team Arena `missionpack/pak0.pk3`, plus optional `pak1.pk3..pak3.pk3` if present), auto-copies the `download_depot` command, floats above Steam during depot download, and brings the launcher forward (`NSApp.activate` + `makeKeyAndOrderFront`) once auto-import completes.
- Shows transparent source paths, renders the bundled Quake III Arena launcher artwork (`app/Resources/Art/q3-background.jpg` and `app/Resources/Art/q3-logo.png`), keeps config import explicit (**Import config**) alongside **Starter Config** and **Sync to Mods**, provides a built-in **Install mod** picker (`CPMA 1.53`, `CPMA Mappack`, `OSP 1.03a`, `DeFRaG 1.91.27`, with installed badges, busy progress state, duplicate-download refusal, and inline errors) right beside **Open Mods Folder**, displays a **Game / Mod** selector when Team Arena or any installed mod (`cpma`, `osp`, `defrag`, `threewave`, `excessiveplus`, `freeze`, or custom mod folders with valid `.pk3`s) is detected, offers **FPS cap** (`125 (classic)` or `Uncapped`), **Performance HUD**, **Skip launcher on startup**, **Debug logging**, **Collect logs...**, **Updates** (`https://quake3.onmac.io/appcast.xml`), and the **Legal** info drawer (all six bundled license notices), and hands over directly to `applauncher` in place to preserve macOS Game Mode and honor every saved setting on Finder launches.
- `scripts/q3-native.zsh bundle` compiles and embeds `app/.build/FirstStart` automatically on macOS (unless `Q3N_FIRSTSTART=0` or an explicit `Q3N_FIRSTSTART` path is given).

## macOS Platform Behaviour and Authentic Defaults

- `patches/quake3e/0004-macos-platform.patch` adds `code/unix/macos_platform.m` (Darwin client only, `-fobjc-arc -Wall -Wextra -Werror`) with persistent AppKit Fullscreen Space restoration across `vid_restart` (1.0 s exit settle + `{0.5, 1.0, 2.0, 4.0}` s backoff), holds an `NSProcessInfo` `NSActivityUserInitiatedAllowingIdleSystemSleep | NSActivityLatencyCritical` activity token while the Metal client window exists (released when `nswindow == NULL` and via `atexit`) to prevent App Nap and timer coalescing stutters, keeps the Metal SDL3 window alive across `CL_GameSwitch()` and `vid_restart` (tearing down and rebuilding `q3mtl` cleanly via `REF_KEEP_WINDOW` and only recreating the window in `MTLimp_PrepareWindowForInit()` if `r_fullscreen`, `r_device`, or windowed dimensions/border actually changed), gameplay `-[NSApplication sendEvent:]` key-repeat suppression with `Shift+F7..F12` (`Shift+F9`/`Shift+F10` Metal HUD) passthrough, `ApplePressAndHoldEnabled = NO` plus `SDL_HINT_MAC_PRESS_AND_HOLD=0`, dynamic text-input gating, Retina point-center cursor warp, `com_maxfpsUnfocused 0`, live resize via `SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED` + debounced `vid_restart keep_window`, discrete `e.wheel.integer_y` scrolling, `s_sdlDevSamps` wired to `SDL_HINT_AUDIO_DEVICE_SAMPLE_FRAMES`, and aligned Darwin `-mmacosx-version-min` / `CMAKE_OSX_DEPLOYMENT_TARGET`.
- `patches/quake3e/0005-q3mac-defaults.patch` locks `r_fbo 1` (`CVAR_ROM`) and defaults `r_ext_multisample 4`, `r_textureMode GL_LINEAR_MIPMAP_LINEAR`, `r_ext_max_anisotropy 16`, client `com_hunkMegs 256`, `ui_cdkeychecked 1` (`CVAR_ARCHIVE`, skipping the 1999 CD Key prompt while respecting any `q3key` file), prepends `baseq3` / `"Quake III Arena"` in `FS_GetModList` only for `missionpack` or mods providing `ui/menus.txt` in their own loaded paks or loose files (avoiding duplicate `"Quake III Arena"` entries in `q3_ui` mods like OSP while keeping Return to Base Game in Team Arena), enables `r_fovAspectAdjust 1` (`CVAR_ARCHIVE`, range `0..1`, engine-side Hor+ widescreen FOV projection in `RE_RenderScene` with a 160-degree horizontal clamp while leaving 4:3 viewports and normal `RDF_NOWORLDMODEL` HUD/menu scenes untouched), and corrects legacy unscaled `UI_DrawPlayer` `RDF_NOWORLDMODEL` scenes (such as 1999 retail `pak8.pk3` and 2002 OSP `ui.qvm` overflowing `fov_x` to 202 deg at 4K) by recomputing scaled `fov_x`/`fov_y` and shifting camera `vieworg[0]` (and `parms.or.origin`/`parms.pvsOrigin`) so the player model preview frames cleanly without touching `.pk3` files under `USE_METAL_API`, complementing Quake3e's `r_picmip 0`, `r_vertexLight 0`, `r_fastsky 0`, `r_overBrightBits 1`, `r_swapInterval 0`, `in_mouse 1`, `com_maxfps 125`, `cl_renderer metal` (`CVAR_ROM`), `protocol 68` with Protocol 71 auto-compat, `rate 25000`, `snaps 40`, `cl_maxpackets 125`, and `cl_allowDownload 1`. When no `q3config.cfg` exists on disk, `Com_ApplyQ3MacFirstRunDefaults()` also seeds competitive first-run defaults (`cg_fov 110`, which expands via `r_fovAspectAdjust 1` to `124.59` deg on 16:9 and `119.47` deg on 16:10, `cg_trueLightning 1`, `cg_enemyModel tankjr/pm`, `cg_enemyColors iiiii`, `cg_forceColors 1`, `cg_teamRails 2`, `rate 25000`, `snaps 40`, `cl_maxpackets 125`, `cl_timeNudge 0`, `cg_smoothClients 0`, `cg_predictItems 0`, `cl_allowDownload 1`, zero view bob/run, `cg_drawTimer 1`, `cg_crosshairHealth 0`, `cg_crosshairSize 20`) while leaving `model`/`headmodel` untouched (stock `sarge`) and never setting `cg_forceModel 1`, across all launch paths (Finder, FirstStart, Skip Launcher, CLI, and fresh mods) without ever overwriting an existing or imported `q3config.cfg` or adding any `.pk3` to `baseq3/`.
- `patches/quake3e/0006-sv-master-writable.patch` registers `sv_master1..5` with `CVAR_ARCHIVE_ND` instead of `CVAR_INIT`. The defaults (`master.quake3arena.com`, `directory.ioquake3.org`, `master.maverickservers.com`, `master.ioquake3.org`, `master.quakeservers.net`) stay active and unsaved until a player changes them with `set`/`seta` in `q3config.cfg` (including mod configs such as `cpma/q3config.cfg`), `autoexec.cfg`, or the console. Custom values, explicit ports such as `:27950`, and an empty `""` that disables a master are saved to the active mod's `q3config.cfg` and survive relaunch.
- `q3mtl/mtl_device.m` and `q3mtl/mtl_null.c` gate verbose init/shutdown telemetry behind `Q3M_DEBUG` or `Q3M_STATS` (otherwise `PRINT_DEVELOPER`), keeping default startup console output clean (80 lines on headless Linux, 0 `Q3M_` debug lines).

## Release Assets, Signing, and CI

- `release/` holds the public release files: `AppIcon.icon/` (3-layer vector Liquid Glass icon with `spikes.svg`, `crescent.svg`, and `medallion.svg` in `icon.json`, compiled by `xcrun actool` into `Assets.car` + `AppIcon.icns`), `images/` (`quake3.jpg` and `window.png`), and `release-notes/`.
- `scripts/release/quake3-native.zsh` wires Quake III Native (`REPO=jdrly/onmac-io`, `TAG_PREFIX=quake3-v`, `APP_NAME="Quake III Native"`, `BUNDLE_ID=cz.jandrly.quake3onmac`, `APP_VERSION=1.0.1`, `FEED_URL=https://quake3.onmac.io/appcast.xml`, six `LICENSES` including `launcher-kit-MIT.txt`) into `../shared/scripts/release-native.zsh` and `../shared/scripts/sparkle.zsh` (`build`, `--sign-only`, `--no-notarize`, full notarization + stapling, Sparkle `appcast.xml` generation, and `--draft`) with `ENTITLEMENTS_APP=0` so `Contents/MacOS/quake3e.aarch64` is signed with `--options runtime --entitlements scripts/release/quake3-native.entitlements.plist` (`com.apple.security.cs.allow-jit` only) while `applauncher` (`Contents/MacOS/launch`), `FirstStart`, and the outer `.app` bundle are signed with `--options runtime` and zero entitlements, verified by `release_verify_signed`.
- `../../.github/workflows/q3-native.yml` runs zero-secret CI across `ubuntu-latest` (`q3-metal Linux x86_64`), `ubuntu-24.04-arm` (`q3-metal Linux aarch64`), and `nomac` (`q3-metal macOS arm64`: Metal build, `mtlshadercheck` 75/75, Hardened Runtime `MAP_JIT`, offscreen `shot`/`feature-check`/`restart-test`/`defaults-check`, Swift 6 `FirstStart` + handover suite, `actool` + signed bundle audit, and `allow-jit`-only entitlement checks).

## Shared build cache

Each checkout keeps its patched sources, objects, binaries and fixtures under
`work/q3-native`. Set `Q3N_CACHE` to move the shared cache from
`${XDG_CACHE_HOME:-$HOME/.cache}/q3-metal`. Keep it outside the checkout.
`fetch` uses shallow bare mirrors in `mirrors/`. Git can decline a shallow
reference and still clone locally from the mirror. Reapplying patches and
syncing q3mtl preserve unchanged source timestamps. Fetch resets local edits
in the generated source trees. Make edits in the patches or q3mtl instead.

`deps/` holds static SDL3 and the ioq3 fixture tools by pin, platform and
architecture. SDL3 also keys on CMake flags including the Mac deployment
target. Each entry has its own directory lock. Builds publish from staging
after validation. If installed, ccache gets a 10G budget in `ccache/`.
Use `Q3N_CCACHE=0` to bypass it while retaining mirrors and dependencies.

### Verification in the workspace

```zsh
scripts/q3-native.zsh verify
scripts/q3-native.zsh verify --scope auto --base origin/main --dry-run
scripts/q3-native.zsh verify --scope engine renderer
```

The default is `full`. Auto combines the committed diff with local changes,
including untracked files. The base defaults to `origin/main`, then `main`,
then `HEAD~1`. Shared tooling, the Q3 workflow and unknown Quake III paths
select the full gate. Other games are ignored.

| Scope | Checks |
| --- | --- |
| source | Isolation, source tests, shim, shaders and drift. Fetches missing upstream sources. |
| engine | Fetch, dedicated and client builds, fixture, JIT and defaults |
| renderer | Shim, shaders and drift. On Mac also mtlshadercheck, shot, feature and restart tests |
| bundle | Bundle tests and, on Mac, staging the app |
| ui | On Mac, Swift build and handover tests |
| release | Bundle tests |

Auto always includes source. UI changes add ui and bundle, q3mtl changes
add engine and renderer, and release files add release. On a fresh Mac
checkout run engine once before using scopes that need an existing client
or fixture.

### Fast Mac restage

```zsh
scripts/q3-native.zsh build
Q3N_BUNDLE=shared scripts/q3-native.zsh bundle --fast
```

Use the same mode (`shared` or `app`) and app path each time. The first
invocation builds the full app. Subsequent runs check the existing signature
and template stamp, including Swift, launcher, plist, configuration and art.
A match reuses FirstStart, Sparkle and the launcher, replaces the client,
metallib, backend scripts and VERSION, signs the game with allow-jit and
signs the enclosing app. Deep strict verification and `release_check` must
pass. A mismatch falls back to a full build. Use plain `bundle` to force one.

### Linux build measurements

On 2026-12-12, five alternating cold and warm pairs ran in ten fresh
worktrees on Linux x86_64 (GCC 15.2, ccache 4.12.3, nice 19, four jobs,
12 logical CPUs, initial load 3.45). Each pair started with an empty
`Q3N_CACHE`. A monotonic timer summed `fetch`, `build-ded` and `build-client`,
excluding worktree setup and the subsequent `--version` checks.

| Cache | Seconds in run order | Median |
| --- | --- | --- |
| Cold | 54.871, 57.371, 55.683, 60.784, 56.318 | 56.318 s |
| Warm | 3.944, 3.850, 3.855, 3.997, 4.448 | 3.944 s |

All ten builds and both executable checks per build passed. Each warm
`CCACHE_STATSLOG` recorded 254 direct hits in 258 cacheable calls (98.45%),
two preprocessed hits and two misses. The two links were uncacheable.
Local Git checkout and patching dominated warm runs. Median fetch was
2.227 s, 56% of the warm total. A separate `strace -f -c` of fetch counted
29,109 writes and 18,407 opens while repacking and materializing the three
trees. Apple Silicon build and restage timings are pending.

## Commands

Run from `games/quake3/`. `scripts/q3-native.zsh` without arguments lists every subcommand.

```zsh
scripts/q3-native.zsh fetch
scripts/q3-native.zsh build-ded
scripts/q3-native.zsh build
scripts/q3-native.zsh fixture

SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy scripts/q3-native.zsh shot
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy scripts/q3-native.zsh feature-check
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy scripts/q3-native.zsh restart-test
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy scripts/q3-native.zsh defaults-check
scripts/q3-native.zsh jit-test

scripts/test-q3-native-source.zsh
scripts/test-q3-native-bundle.zsh
```

Linux builds use the `mtl_null.c` recording backend, so the offscreen checks verify counters. On macOS they run Metal with API and shader validation and compare captured frames.

Without retail `pak0.pk3` through `pak8.pk3` installed, unpatched `Quake3e` runs `FS_CheckIdPaks()` whenever `fs_basegame` is `baseq3` or `demoq3` and fails fatally when `fs_game` is empty, `baseq3`, or `missionpack`. The synthetic fixture is packaged under `work/q3-native/fixture/q3m_fixture/z_q3m.pk3` (and `work/q3-native/fixture/vmtest/z_vmtest.pk3` for `vmtest.qvm`) and run with `+set fs_basegame q3m_fixture` so retail `baseq3` and `missionpack` checks stay untouched.

Upstream `ioq3` `qagame.qvm` logs a benign `VM_MAGIC_VER2` jump-table warning (`jump target 0 set on instruction 11020 (OP_ARG) with bad opStack 4`), after which `Quake3e` (`vm.c`) discards the embedded jump table and discovers jump targets automatically. `vmtest.qvm` validates all 16 jump table targets cleanly; pass `+set vmtest_loops 200000` (or higher) when measuring interpreter (`vm_game 1`) vs JIT (`vm_game 2`) speedup.

## Verified performance

Apple Silicon verification on M5 Max covered retail `baseq3`, single-pak Steam Team Arena,
the 4K Player Model preview and online OSP, CPMA and DeFRaG with `sv_pure 1` and HTTP downloads.
At 3840x2160 with 4x MSAA and in-tile gamma, gameplay held 125 fps (8.00 ms median, about
2 to 3 ms GPU, zero runtime shader compiles). Uncapped `timedemo four` reached 921.7 fps.

## 1.0.1 Mac Release Checklist (Signing, Notarization, DMG Verification, and Tagging)

Never tag or publish a release without explicit approval. Run every command below on an Apple Silicon Mac (macOS 15.0+) from `games/quake3/` on a clean `origin/main` checkout with no game process running.

### 1. Prerequisites

- Confirm `../shared/scripts/release-native.zsh` includes `TAG_PREFIX` and subdomain `FEED_URL` support on `origin/main`, and that all three `Q3 Native (q3-metal)` CI jobs (`Linux x86_64`, `Linux aarch64`, and `macOS arm64`) are green on the commit being released.
- Verify a clean `origin/main` tree, Developer ID Application signing identity, `notarytool` keychain profile, and Sparkle EdDSA keychain key:

```zsh
cd "$(git rev-parse --show-toplevel)/games/quake3"
git fetch origin main
git status --short --branch
security find-identity -v -p codesigning
export IDENTITY="Developer ID Application: <name> (<team-id>)"
export NOTARY_PROFILE="<notarytool-keychain-profile>"
```

### 2. Build the release candidate app bundle

```zsh
../shared/scripts/release-native.zsh quake3-native build
```

This fetches pinned Quake3e/ioq3/SDL3, builds static `libSDL3.a`, `quake3e.aarch64`, `q3mtl.metallib`, and `FirstStart`, and stages `work/release/quake3-native/dist/Quake III Native.app` with `APP_VERSION=1.0.1`, `BUNDLE_ID=cz.jandrly.quake3onmac`, `SUFeedURL=https://quake3.onmac.io/appcast.xml`, `SUPublicEDKey` from the Sparkle keychain key, compiled `release/AppIcon.icon`, all six license files under `Contents/Resources/Licenses/`, and `Sparkle.framework`.

### 3. Sign, notarize, staple, package DMG, and generate appcast (local only)

For a local signing rehearsal before notarization, pass `--sign-only` or `--no-notarize`. For the full notarized local build (without touching GitHub):

```zsh
../shared/scripts/release-native.zsh quake3-native
```

This runs `../shared/scripts/check-bundle.zsh` (zero host paths, stripped Mach-O binaries, `cz.jandrly.quake3onmac`), `release_check` (required binaries/resources, exact `q3-background.jpg,q3-logo.png` art pair, `launcher.conf` / `first-start.conf` invariants, zero `glmt`/`opengl`/`vulkan`/`MoltenVK`/dynamic-SDL binaries), verifies all six `LICENSES` and `release_macho` binaries, signs `Contents/MacOS/quake3e.aarch64` with `scripts/release/quake3-native.entitlements.plist` (`com.apple.security.cs.allow-jit` only) and `Contents/MacOS/launch`, `Contents/MacOS/FirstStart`, `Sparkle.framework`, and the outer `.app` bundle with zero entitlements (`ENTITLEMENTS_APP=0`), runs `release_verify_signed`, builds and notarizes `Quake-III-Native-1.0.1.dmg`, staples the ticket, checks `spctl`, and generates and verifies `appcast.xml` via `generate_appcast`, `xmllint`, and `../shared/scripts/check-appcast.swift`.

### 4. Verify the signed bundle, DMG, and appcast

```zsh
OUT="work/release/quake3-native/1.0.1"
APP="$OUT/Quake III Native.app"
DMG="$OUT/Quake-III-Native-1.0.1.dmg"

codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --entitlements - --xml "$APP/Contents/MacOS/quake3e.aarch64"
codesign -d --entitlements - --xml "$APP/Contents/MacOS/launch"
codesign -d --entitlements - --xml "$APP/Contents/MacOS/FirstStart"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
spctl --assess --type execute --verbose=2 "$APP"
plutil -p "$APP/Contents/Info.plist" | grep -E 'CFBundleName|CFBundleDisplayName|CFBundleShortVersionString|CFBundleVersion|CFBundleIdentifier|SUFeedURL|SUPublicEDKey'
ls -la "$APP/Contents/Resources/Licenses"
cat "$OUT/appcast.xml"
```

Confirm `quake3e.aarch64` reports only `com.apple.security.cs.allow-jit` while `launch` and `FirstStart` have no entitlements. Mount `$DMG`, copy `Quake III Native.app` to `/Applications` (or a scratch folder), launch it, check the Legal info drawer (all six license notices), and smoke-test launching Quake III Arena (and Team Arena / a mod if installed).

### 5. Create draft release and tag `quake3-v1.0.1` (only after explicit approval)

Do not run this step until explicitly approved to cut the release. Always use the shared release script's `--draft` mode so all release guards (clean `origin/main` commit, no duplicate `quake3-v1.0.1` tag or release, verified notarized DMG, and EdDSA-signed `appcast.xml`) run before anything is uploaded:

```zsh
QUAKE_ON_MAC_PUBLISH=1 ../shared/scripts/release-native.zsh quake3-native --draft
```

Inspect the draft release on `jdrly/onmac-io` (`quake3-v1.0.1`, `Quake-III-Native-1.0.1.dmg`, `appcast.xml`, and `release/release-notes/1.0.1.md`) before publishing. Publishing `quake3-v1.0.1` triggers the site rebuild for `quake3`, `quake`, and `hub`.

### 6. Web feed verification (`https://quake3.onmac.io/appcast.xml`)

`SUFeedURL` is baked into `1.0.1` as `https://quake3.onmac.io/appcast.xml`, while step 5 uploads `appcast.xml` to the `quake3-v1.0.1` GitHub release. `sites/quake3/` serves `/appcast.xml` directly from `quake3-v*` GitHub Releases; confirm `https://quake3.onmac.io/appcast.xml` returns the signed feed after publishing `1.0.1`.
