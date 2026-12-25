# Quake Live Native (`ioquakezero` + `renderermtl`)

I build native Apple Silicon Quake Live with the direct Metal renderer (`metalarm64.dylib`) inside [`foressssst/ioquakezero`](https://github.com/foressssst/ioquakezero) (pinned commit `f38a5be12db770c7eac12105a776bd6c37aa4b08`). Zero Wine, FEX, Rosetta, OpenGL, Mesa/Zink, Vulkan, MoltenVK, or Quake Club launcher / `QZ_BUILD_KEY`.

**Historical `glmt` track:** The earlier `glmt`-based `ql-native` build (`renderergl1` + `libglmt.dylib`) is preserved in git at tag `ql-native-glmt-working` (`84ba430`). `glmt/` itself remains completely untouched as a separate project (`jdrly/glmt`) shared with Quake, Quake II, Quake 4, Wine Quake Live, `applauncher.c`, and `flipread.py`.

I keep the native executable name and `baseq3` layout so an upgrade leaves imported retail data and saved configs in place. I package and sign upstream’s `qzbin.pk3` and disable the Quake Zero launcher handoff and join polling. I reuse compatible SDL windows on `vid_restart` and apply upstream’s `r_colorBlind` matrix in the Metal gamma shaders before dithering. With zero strength, I keep the neutral direct blit.

## Approved Architecture & Decisions

1. **Shared upstream `renderervk` frontend (byte-identical):** compiles upstream `code/renderervk/` frontend (`tr_*.c`, `vk_vbo.c`, `vk_flares.c`, with zero `vkXxx()` API calls) into `$(B)/renderermtl/*.o` with `-DUSE_METAL_API -DUSE_QLMAC -I$(RMTLDIR) -I$(RVKDIR) -MD`, without compiling `vk.c` or opening any Vulkan header (`code/renderercommon/vulkan/`). Only `code/renderervk/tr_local.h` carries an `#ifdef USE_METAL_API` include switch (+4 lines). The three upstream `.c` files that carry a direct `#include "vk.h"` (`tr_bsp.c`, `tr_init.c`, `vk_vbo.c`) are staged unmodified into `$(B)/renderermtl/src/` at build time so `renderermtl/vk.h` shadows `code/renderervk/vk.h` cleanly on both GCC and Apple Clang.
2. **Plain-C contract (`renderermtl/mtl_vk.h`):** defines backend-neutral enums/structs (`Vk_Pipeline_Def`, `vkUniform_t`, `Vk_World`, slim 53-field `Vk_Instance`, 7-field `vk_tess_t`), plain-C typedefs for the Vulkan tokens referenced by the frontend, and `#define` renames for all 53 `vk_*` entry points (`vk_*` -> `mtl_*`), `VKimp_*` -> `MTLimp_*`, and frontend globals/helpers (`vk`, `vk_world`, `VkInfo_f`, `VK_LightingPass`, `VK_PushUniform`, `VK_SetFogParams`, `VK_SetLightParams`, `vk_ortho`) so `nm` on `metalarm64.dylib` and `metalx86_64.so` contains zero `_vk*` / `vk*` symbols.
3. **Overlay + small glue patches:** `renderermtl/` is synced into `$QLN_SRC/code/renderermtl` by `scripts/ql-native.zsh fetch` (`rsync --delete` + `.qln-overlay-stamp`), paired with six patches in `patches/ioquakezero/`:
   - `0001-renderermtl-build.patch`: `Makefile` (`USE_METAL=1`, including `mtl_post.m`), `code/renderervk/tr_local.h`, `code/client/cl_main.c` (`cl_renderer` locked `CVAR_ROM` to `"metal"`), `code/sdl/sdl_glimp.c` (`SDL_WINDOW_METAL | SDL_WINDOW_HIGH_PIXEL_DENSITY | SDL_WINDOW_RESIZABLE`, `MTLimp_*`, offscreen `QLM_OFFSCREEN=1` / `dummy` driver support).
   - `0002-macos-platform.patch`: Retina pixel sizing (`SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED`), pointer coordinate scaling (`IN_PointerToRender`), window-center warp (`IN_DeactivateMouse`), dynamic text-input gating, `ApplePressAndHoldEnabled = NO`, `Sys_SetMacGameplayKeys` `-[NSApplication sendEvent:]` hook suppressing non-Command gameplay key repeats from triggering AppKit `sendAction:` scans while passing `Shift+F7..F12` through for Metal Performance HUD shortcuts, and `com_maxfpsUnfocused = 0` (`com_qlmacConfigVersion`), guarded under `USE_QLMAC`.
   - `0003-disable-upstream-updater.patch`: locks `cl_checkUpdates` to `"0"` (`CVAR_ROM`) and disables upstream GitHub/Quake Club update checks and exit-time binary replacement under `USE_QLMAC`.
   - `0004-smooth-default-cfg.patch`: keeps upstream `content/pak01/quakezero_default.cfg` `seta r_enableBloom "0"` and sets `r_ext_multisample "4"` and `com_maxfps "250"` for smooth 4K 250 fps play on Apple Silicon (`r_enableBloom 1` remains toggleable anytime).
   - `0005-allow-cg-shadows-stencil.patch`: raises `cg_shadows` max range in `code/cgame/cg_main.c` from `"1"` to `"3"` (default remains `"1"`) so `cg_shadows 2` stencil shadow volumes work in-game.
   - `0006-gate-version-watermark.patch`: changes `cg_drawVersion` default in `code/cgame/cg_main.c` from `"1"` to `"0"` and bumps `COM_QLMAC_CONFIG_VERSION` to `2` in `code/qcommon/common.c` to migrate existing configs once from `"1"` to `"0"`. Keeps `qz` and `CONSOLE_PRODUCT_VERSION` untouched; `cg_drawVersion 1` restores the watermark.
4. **Zero OpenGL, Mesa/Zink, Vulkan, or MoltenVK:** SDL3 is built with `-DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON`, `-framework OpenGL` is dropped on Darwin, and automated build audits verify `ldd`/`otool -L`, `nm`, and `-MD` dep files. No Quake Club launcher or `QZ_BUILD_KEY` is ever included.
5. **QL post-processing / bloom:** `content/pak01/quakezero_default.cfg` (`0004-smooth-default-cfg.patch`) keeps `r_enableBloom "0"` by default so 4K GPU p99 stays well below the 4.00 ms 250 fps budget with `r_ext_multisample "4"` keeping Apple Silicon GPU clocks steady above the DVFS floor (`r_enableBloom 1` remains toggleable anytime, and `feature-check` explicitly enables `+set r_enablePostProcess 1 +set r_enableBloom 1`).
6. **Prebuilt `.metallib` at build time:** all 81 MSL shader variants (80 upstream SPIR-V variants + `gamma_inplace_frag_spv` for Apple Silicon tile blending) live in 6 MSL files under `renderermtl/shaders/` (`gen_vert.metal`, `gen_frag.metal`, `light_vert.metal`, `light_frag.metal`, `util.metal`, `qlpost.metal` + `mtl_common.h`) with unique entry-point names per variant, compiled at build time on Darwin via `xcrun metal -Werror` + `xcrun metallib` (`renderermtl/shaders.mk`) into a single prebuilt `renderermtl.metallib` staged in `QuakeLive.app/Contents/Resources/renderermtl.metallib` (zero runtime shader compilation). Verified by `scripts/check-mtl-shaders.zsh` (Linux & macOS) and `renderermtl/tools/mtlshadercheck.m` on macOS.
7. **macOS arm64 GitHub Actions:** `.github/workflows/ql-native.yml` runs `linux` (`ubuntu-latest`), `mac-engine` and `mac-launcher` (`nomac` arm64) verification jobs behind `ql gate` on PRs targeting the active `ql-native` integration branch or `main`.
8. **Standalone signed `.app` bundle & zero-Wine `FirstStart` onboarding:**
   - Work/build: `work/ql-native/` (`QLN_WORK`)
   - Data store: `work/ql-native/data` (`QLN_STORE`)
   - Home/config: `work/ql-native/home` (`QLN_HOME`)
   - Logs: `work/logs/ql-native*.log`
   - Renderer runtime env vars (`renderermtl/*.m`): `QLM_PRESENT=async|tear|mailbox|wait`, `QLM_ONE_ON_ITS_WAY=1|0`, `QLM_STATS`, `QLM_FLIP_TRACE`, `QLM_OFFSCREEN`, `QLM_INPLACE_GAMMA`, `QLM_MEMORYLESS_DEPTH`, `QLM_FORCE_PRESENT_PASS`, `QLM_METALLIB`, `QLM_DEBUG`.
   - macOS bundle: `work/ql-native/QuakeLive.app` (`CFBundleDisplayName` = `Quake Live Native`, `cz.jandrly.quakeonmac.quakelive`) with `applauncher` (`Contents/MacOS/launch`), `LSSupportsGameMode`, `launcher.conf` (`QLM_PRESENT=async`, `QLM_ONE_ON_ITS_WAY=1`, `args-env QLN_LAUNCH_ARGS`, `+set cl_renderer metal +set r_swapInterval 0 +set r_fullscreen 2 +set r_mode -2`), staged `metalarm64.dylib` + prebuilt `renderermtl.metallib` + `libSDL3.0.dylib`, `@rpath`/`@loader_path` fixups, strip, zero-OpenGL/zero-Vulkan/zero-MoltenVK/zero-`glmt`/zero-`_vk` audits, and ad-hoc (`-`) or Developer ID (`QLN_SIGN_IDENTITY` with `scripts/release/quakelive-native.entitlements.plist` `com.apple.security.cs.disable-library-validation` + re-signed `qzbin.pk3` gamecode dylibs) `codesign --verify --deep --strict`.
   - Bundle modes (`QLN_BUNDLE=checkout|shared|pack|app`): `checkout` uses this checkout's folders, `shared` expands `${HOME}/Library/Application Support/Quakes on Mac/games/quakelive` with zero build-host paths, `pack` omits `FirstStart`/Sparkle under `cz.jandrly.quakeonmac.quakelive.pack`, and `app` produces a standalone release bundle under `work/ql-native/dist/Quake Live Native.app` (`cz.jandrly.quakeliveonmac`) with optional Sparkle feed (`QLN_FEED_URL` + `QLN_ED_PUBLIC_KEY`).
   - Zero-Wine `FirstStart` onboarding (`app/QLNativeOnboardingModel.swift`, `app/QLNativeOnboardingViews.swift`, `../shared/kit/`, `scripts/ql-native.zsh source|use|check`): unified SwiftUI launcher that auto-detects native macOS Steam depot (`~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_282440/depot_282441/` and legacy `~/Library/Application Support/Steam/steamapps/content/app_282440/depot_282441/`), existing Wine/CrossOver bottles (read-only), and manual folder/file selection; provides a guided "Download via Steam" flow that copies `download_depot 282440 282441` and opens `steam://open/console`, live-watches the depot directory with partial-write safety (`PK\x03\x04` + ZIP EOCD `PK\x05\x06` in the final 64 KB + exact 962,052,238-byte size for `baseq3/pak00.pk3`, ZIP header + EOCD + non-zero size for `baseq3/bin.pk3` required by `ioquakezero`'s `FS_ModulePakPureChecksum()` for `sv_pure 1` public servers, non-zero `web.pak` header, no `.part`/`.tmp`/`.download` files, and 1.0 s elapsed-time stability) and automatically APFS-clones (`cp -c` with fallback) all three files into `QLN_STORE` (`use depot [--no-webpak] [--no-binpk3]` lets offline workflows bypass missing optional/online files with a clear `sv_pure 1` warning). Checks native macOS Steam running state with an "Open Steam" / "Continue offline" prompt on Play; opens by default via `window FirstStart` + `env APPLAUNCHER_WINDOW=1` (no `gate` line), supports `Skip launcher on startup` (hold Option while opening to show the launcher again), exposes Settings (Graphics, Config, Game, Updates, Recovery), Patch notes, Community, and Legal info drawers, and hands over to `ioquakelive.arm64` via `APPLAUNCHER_PLAY=1` (preserving Game Mode and Sparkle `daily`). All SwiftUI transitions respect `@Environment(\.accessibilityReduceMotion)`.

## Steam Integration & Trade-offs

- **Direct macOS Steam (`code/qcommon/steam.c`):** `STEAM_DIRECT` loads Valve's universal arm64 `steamclient.dylib` directly from the running native macOS Steam client (no Wine process), authenticates via `GetAuthSessionTicket`, and supports `/steamstatus`, VAC, and Workshop PK3s on `sv_pure 1` public servers when retail `baseq3/bin.pk3` is imported.
- **Unofficial-client VAC note:** `ioquakezero` is an open-source replacement client rather than the unmodified retail `quakelive_steam.exe`. Players who want only the unmodified retail executable can use the Wine+`glmt` track (`scripts/ql.zsh`).
- **No Quake Club launcher or `QZ_BUILD_KEY`:** `code/qcommon/official_key.h` keeps `QZ_BUILD_KEY` `""`, and `0003-disable-upstream-updater.patch` stubs `cl_update.c` so upstream releases never overwrite the signed bundle or make unrequested outbound calls.

## Commands

```zsh
# Source, patch, and bundle packaging sandbox tests (offline, Linux or macOS, zero Wine/perl/python)
scripts/test-ql-native-source.zsh
scripts/test-ql-native-bundle.zsh

# Fetch pinned ioquakezero + submodules, apply patches, sync renderermtl/ overlay
scripts/ql-native.zsh fetch

# Verify renderermtl/mtl_vk.h sync against upstream code/renderervk/vk.h
scripts/check-mtl-shim.zsh

# Verify 81-row MSL shader manifest, shaders.mk, and GLSL/MSL bindings
scripts/check-mtl-shaders.zsh

# Full build (SDL3 + ioquakezero USE_METAL=1 + FirstStart + signed QuakeLive.app + audits)
scripts/ql-native.zsh build

# Re-stage/re-sign bundle only, write launcher.conf/Info.plist/applauncher, or stage FirstStart
scripts/ql-native.zsh install
QLN_BUNDLE=shared scripts/ql-native.zsh install
scripts/ql-native.zsh bundle-conf
QLN_FIRSTSTART=app/.build scripts/ql-native.zsh bundle-window work/ql-native/QuakeLive.app

# Build & render FirstStart SwiftUI onboarding states on macOS
app/build.zsh --render work/firststart-renders
app/test-handover.zsh

# Launch on macOS (fullscreen at native pixels by default, QLM_* renderer env passthrough)
scripts/ql-native.zsh play
scripts/ql-native.zsh debug

# Headless/off-screen verification (Linux null audit; macOS 2D UI/font/console PNG + zero PSO after frame 1 + <= 4 MB ring + QLM_STATS + flipread.py)
scripts/ql-native.zsh shot
QLN_SYNTHETIC=1 scripts/ql-native.zsh shot

# Headless/off-screen 3D world verification (static VBO/IBO, lightmaps, depth ranges, sky, fog, dlights; optional MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1)
scripts/ql-native.zsh shot campgrounds ffa +set r_enablePostProcess 0
QLN_SYNTHETIC=1 scripts/ql-native.zsh shot qlm_box ffa
MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1 scripts/ql-native.zsh shot campgrounds ffa +set r_enablePostProcess 0

# Headless/off-screen timedemo benchmark, 4K A/B vs a glmt reference bundle (from tag ql-native-glmt-working), and 5-map + menu parity
scripts/ql-native.zsh timedemo <demo-name> [+set r_enablePostProcess 0]
scripts/ql-ab.zsh --size 3840x2160 --runs 5 --glmt-app <path-to-glmt-QuakeLive.app> [--demo <path.dm_91>]
scripts/ql-native.zsh parity <path-to-glmt-QuakeLive.app>

# Headless/off-screen feature verification (QL bloom fused & unfused 2-pass, classic r_bloom 1, flares, MSAA 4x, r_gamma 1.3, r_greyscale 1, r_showtris 1, r_renderScale 2, in-place tile gamma, TGA/JPG/PNG/levelshot/video capture)
QLN_SYNTHETIC=1 scripts/ql-native.zsh feature-check qlm_box ffa
MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1 scripts/ql-native.zsh feature-check campgrounds ffa

# 20x vid_restart off-screen leak check (Metal currentAllocatedSize +-5%; windowed presenter-thread teardown is verified on a Mac display)
scripts/ql-native.zsh restart-test

# Status / logs / stop / zero-Wine data source management (native Steam depot, bottles, manual folder)
scripts/ql-native.zsh status
scripts/ql-native.zsh logs
scripts/ql-native.zsh stop
scripts/ql-native.zsh source
scripts/ql-native.zsh use depot | steam | folder <dir> | none
scripts/ql-native.zsh check folder <dir>
```

## Shorter build and verification cycles

Each checkout keeps its own source, object files and staged app. The host cache
defaults to `${XDG_CACHE_HOME:-$HOME/.cache}/ql-on-mac`. Set `QLN_CACHE_DIR` to
isolate a run. It holds a bare mirror per upstream pin, SDL installations in
`deps/<digest>` and a 10 GB `ccache/` when ccache is on PATH. Sparkle is in
`games/shared/.cache`, which every game uses. Set `QLN_CCACHE=0` to use the compiler directly.
The upstream Make build uses no precompiled headers.

A writer takes a per-entry directory lock, builds in a unique sibling directory
and publishes by rename. Interrupts and errors release its own lock. After a
hard kill check for an active writer before removing a leftover lock. Keep the
mirrors while using their checkouts. Git can decline a shallow
`--reference-if-able`, so the script also registers the object directory
explicitly. Patches are applied in a temporary Git index and checked out as a
single tree. A second fetch leaves unchanged source timestamps alone.

```zsh
scripts/ql-native.zsh verify
scripts/ql-native.zsh verify --scope auto --dry-run
scripts/ql-native.zsh verify --scope auto --base origin/quake/ql-metal
scripts/ql-native.zsh verify --scope source,bundle release
```

The default is `full`. Auto uses committed changes from the merge base to HEAD.
`source`, `bundle` and `release` run the corresponding sandbox suites. `docs`
checks whitespace. `firststart` builds Swift on macOS. `renderer` runs the shim,
2D, synthetic 3D, feature and restart checks. `shaders` checks the manifest and,
on macOS, the built Metal library. The last two share one build using a separate
`Verify.app` on macOS. UI and documentation changes skip the renderer matrices.

### Linux build measurements

Warm builds were faster. The final implementation built five fresh worktrees in
5.48 seconds at the median (5.30–5.53), with 378/378 direct hits every time.
The 15-second target covers `scripts/ql-native.zsh build` through staging and
audits. Worktree creation and a separate headless `shot` are outside the timer.

I used Ubuntu 26.04 x86_64, GCC 15.2, ccache 4.12.3, the release flags and
four jobs at nice 19. The 12-thread host also ran other builds. I alternated
cold and warm on the first implementation, with a new worktree and
`CCACHE_STATSLOG` per build. All runs used local mirrors and
`GIT_ALLOW_PROTOCOL=file`. Cold started with empty SDL and compiler caches.
One cold attempt exhausted the host temporary directory quota during SDL
compilation. Its lock and staging directory were gone after failure. I repeated
that pair with a disk-backed temporary directory.

| Cache state | Wall seconds, in order | Median | Range |
| --- | --- | --- | --- |
| Cold | 85.87, 87.15, 108.38, 97.73, 87.29 | 87.29 | 85.87–108.38 |
| Warm | 6.58, 11.36, 6.65, 7.98, 6.32 | 6.65 | 6.32–11.36 |
| Warm after explicit Git alternates | 5.48, 5.53, 5.30, 5.48, 5.46 | 5.48 | 5.30–5.53 |

The last row is a separate confirmation after switching from local pack copies
to shared Git objects. All ten warm logs had 378 direct hits, zero misses and
five uncacheable calls. The game and renderer matched byte for byte within
each pair. All successful builds passed the 41-file dependency audit, symbol
and linkage checks, `unzip -t` on both PK3s and a headless render. A separate
`QLN_CCACHE=0` build used `cc`, wrote no cache stats and passed the same checks.

Median CPU time fell from 265.28 to 9.48 seconds in the paired runs. Even
fully occupying four workers, the cold CPU work alone takes over 66 seconds.
The warm build still starts processes, checks header dependencies, links and
packages. A separate warm `strace -f -c` run counted 1,282 execve calls,
178,237 newfstatat calls and 77,674 openat calls. Waiting for children dominated
the trace. Traced timings are excluded above.

### Mac measurements still needed

Use a scratch checkout with no game or Wine session running. Install ccache
before measuring. Run five pairs with a fresh `bench` directory per pair.
The first fetch populates the mirrors outside the timer. Record any Sparkle
download separately or supply its pinned tarball via `SPARKLE_ARCHIVE`.

```zsh
set -e
bench=$(mktemp -d)
export QLN_CACHE_DIR="$bench/cache" QLN_BUNDLE=shared
for side in cold warm; do
  git worktree add --detach "$bench/$side" HEAD
  q="$bench/$side/scripts/ql-native.zsh"
  if [[ $side == cold ]]; then "$q" fetch; mv "$bench/cold/work" "$bench/seed"; fi
  export CCACHE_STATSLOG="$bench/$side.stats"
  /usr/bin/time -p "$q" build
  ccache --show-log-stats
done
```

`bundle` stages a shared app from existing build outputs. `bundle --fast`
requires a valid signature and matching stamp for the signed resources,
launcher configuration, Swift, art, fonts, icon, scripts, SDL and signing
inputs. It falls back to full staging on a mismatch or a custom Sparkle path.
It compares the raw game, renderer, metallib and two archives with their
last staged hashes, replaces only changed outputs, updates VERSION, signs,
verifies and runs `release_check`. To measure a real swap in the warm scratch
tree, change the ZIP comment each time and check the staged archive.

```zsh
work="$bench/warm/work/ql-native"
app="$work/QuakeLive.app"
pak="$work/build/ioquakezero/release-darwin-arm64/baseq3/pak01.pk3"
for i in {1..5}; do
  print "restage $i" | zip -qz "$pak"
  /usr/bin/time -p "$q" bundle --fast
  cmp "$pak" "$app/Contents/Resources/baseq3/pak01.pk3"
  codesign --verify --deep --strict "$app"
done
QLN_BUNDLE=checkout "$q" install
"$q" bundle --fast
```

Require five `fast shared restage` messages and record the median and range
against the one-second target. The last checkout-to-shared transition must
rebuild FirstStart. Linux exercises these decisions with stub Apple tools.
Actual signing, Metal compilation and Mac timings remain unverified.

## Slice Status

| Slice | Issue | Status | Notes |
|---|---|---|---|
| #1 Scaffold, shim, null backend, glue patches, CI | #21 | Done | Plain-C `mtl_vk.h`, recording `mtl_null.c`, 3 glue patches, build/audit scripts, `linux` + `macos-26` arm64 CI. |
| #2 MSL shader library (80 variants, prebuilt `.metallib`) + `mtlshadercheck` | #22 | Done | 6 MSL files (`renderermtl/shaders/`), `mtl_shaders.c` manifest, build-time `xcrun metal -Werror` + `metallib` (`shaders.mk`), `renderermtl/tools/mtlshadercheck.m`, `scripts/check-mtl-shaders.zsh`. |
| #3 Metal device, `CAMetalLayer`, off-screen target, async presenter, readback | #23 | Done | `renderermtl/mtl_local.h`, `mtl_device.m`, `mtl_present.m`, `mtl_buffers.m`, `mtl_image.m` wired on Darwin (`-fobjc-arc -Wall -Wextra -Werror`), Linux null backend, triple-buffered color ring, `QLM_PRESENT`, `QLM_ONE_ON_ITS_WAY`, `CVDisplayLink`, `QLM_STATS`, `QLM_FLIP_TRACE` (`flipread.py`), `vk_read_pixels` RGB readback. |
| #4 Pipelines, samplers, textures, dynamic ring -> 2D UI, fonts, console, cinematics | #24 | Done | `renderermtl/mtl_pipeline.m`, `mtl_image.m`, `mtl_buffers.m`, `mtl_draw.m`; eager PSO pre-creation, UMA static uploads + triple-buffered font/video staging ring, 4 MB->32 MB dynamic ring, pending-clear folding. |
| #5 3D world: static VBO/IBO, lightmaps, entities, depth ranges, sky, fog, dlights | #25 | Done | Static private untracked VBO/IBO (`vk_alloc_vbo`, `vk_draw_indexed`), fog/dlight/skybox/fog-collapse PSOs, reversed depth ranges, synthetic IBSP v47 `qlm_box` fixture. Verified on Apple M5 Max (`MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1` 0 errors, `pso_after_frame1=0`, 0.59% MAE vs `glmt`). |
| #6 Portals/mirrors, stencil shadows, visibility-result flares, QL bloom/post, MSAA, screenshots | #26 | Done | `renderermtl/mtl_post.m`, hardware `MTLVisibilityResultModeBoolean` flare ring, `MTLStoreActionUnknown` deferred store actions, `0004-smooth-default-cfg.patch` (originally `0004-enable-ql-bloom-default.patch`), `0005-allow-cg-shadows-stencil.patch`, 6-pass `feature-check`. Verified on Apple M5 Max with `MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1` 0 errors. |
| #7 Signed bundle, zero-Wine FirstStart onboarding, linkage/codesign audits, 5-map parity vs `glmt` | #27 | Verified (ad-hoc + off-screen); Developer ID & live FirstStart walkthrough pending | `QLN_BUNDLE=checkout\|shared\|pack\|app`, zero-Wine `source`/`use depot\|steam\|folder\|none`/`check folder`, ZIP EOCD + temp-file depot guards, `applauncher` + `LSSupportsGameMode` + Sparkle hooks, `sign_qzbin_pk3` + `scripts/release/quakelive-native.entitlements.plist`, `FirstStart` SwiftUI onboarding, 5-map + menu parity vs `glmt` PASS. |
| #8 4K 250 fps tuning, 4K A/B benchmark vs `glmt`, and live Mac runbook | #28 | Off-screen 4K A/B & validation Done; live display gates ready | `MTLStorageModeMemoryless` depth-stencil (-41.7 MB at 4K), untracked static textures/buffers, zero-pass-split video swap, `.metallib` load timer (`0.17-0.20 ms` cold / `0.04-0.07 ms` cached), `scripts/ql-ab.zsh` 4K interleaved A/B harness. |
| #9 Hardware blit presenter, neutral bypass, menu GPU diagnosis | #37 | Headless validation & sandbox tests Done; live display re-test pending | `layer.framebufferOnly = NO`, `[dev newCommandQueue]`, non-neutral gamma/bloom/scale into lazy `presentColor[3]` in game CB with zero-pass neutral bypass, pure DMA `MTLBlitCommandEncoder` presenter. |
| #10 In-place Apple Silicon tile gamma (`[[color(0)]]`) | #39 | Headless validation, 4K A/B, parity, and sandbox tests Done | 81st shader variant `gamma_inplace_frag_spv` on `MTLGPUFamilyApple1+` (`QLM_INPLACE_GAMMA=0` override): `-97.12 MB` Metal RAM, `-1.000` render encoder/frame, `gpu_avg` `0.72 -> 0.23 ms` at 4K `aerowalk` `r_gamma 1.5`, bit-exact parity (`MAE=0.000000/255`). |
| #11 Retail `baseq3/bin.pk3` import & live depot watch for `sv_pure 1` public servers | #41 | Verified live on public `sv_pure 1` server & CI | APFS-clone + ZIP EOCD validation for `baseq3/bin.pk3` alongside `pak00.pk3` and `web.pak`, `--no-binpk3` escape hatch, live `FirstStart` watcher support. |
| #12 Gate bottom-left `ioquakezero` watermark behind `cg_drawVersion` (default `0`) | #42 | Done | `patches/ioquakezero/0006-gate-version-watermark.patch` (`cg_drawVersion` default `"0"`, `COM_QLMAC_CONFIG_VERSION` bumped to `2`). |
| #13 Promote `renderermtl` to sole `ql-native` (`Quake Live Native`), remove duplicates, keep `glmt/` untouched | #45 | Done | Consolidated `scripts/ql-native.zsh`, `patches/ioquakezero/`, `scripts/release/quakelive-native.entitlements.plist`, `scripts/test-ql-native-{source,bundle}.zsh`, `docs/games/ql-native.md`, `.github/workflows/ql-native.yml`, `app/games/firststart/QLNativeOnboarding*.swift`, `scripts/ql-ab.zsh`, `scripts/check-mtl-{shim,shaders}.zsh`, `renderermtl/README.md`; `glmt/` zero diff. |
| #14 FirstStart onboarding UI polish | #71 | Done | Polished `QLNativeOnboardingModel.swift` and `QLNativeOnboardingViews.swift` (#74). |
| #15 macOS 26/27 Liquid Glass app icon | #70 | Done | Added vector `release/quakelive-native/AppIcon.icon` and `actool` staging (`Assets.car` + `AppIcon.icns`) (#75). |
| #16 Repo tidy, comment stripping, GPL v2 root `LICENSE`, `README.md` rewrite | #72 | Done | Stripped code comments across `renderermtl/` and `ql-native` scripts (verified `QLNativeOnboarding*.swift` comment-free); switched root `LICENSE` to GNU GPL v2 (`glmt/LICENSE` untouched); rewrote `README.md`, `renderermtl/README.md`, `ART.md`, and `docs/games/ql-native.md`. |

## 4K Off-Screen A/B Results (`renderermtl` vs `glmt`)

Measured on Apple M5 Max (macOS 27, 18 CPUs, idle host load ~1.9-2.2) via `scripts/ql-ab.zsh --size 3840x2160 --runs 5` against the `glmt` reference bundle (preserved at tag `ql-native-glmt-working`). All runs used identical `3840x2160` off-screen targets, `r_texturebits 32`, fresh config per run, rotating arm order across 5 interleaved rounds, and a read-only Metal `MTLCommandBuffer` telemetry probe (verified 0.00 ms frame-time / 0.00-0.01 ms submit overhead vs `--no-probe`).

**Verdict (`r_enablePostProcess 0`):** Both renderers saturate ioquakezero's `minMsec=1` (~1,000 fps) timedemo tick clamp on both duel demos (`999.0` vs `999.0` fps on `bloodrun`; `999.0` vs `999.1` fps on `aerowalk`). On the unconstrained GPU metric, `renderermtl` runs **1.81x to 2.90x faster at GPU p99** (**3.08x to 4.19x faster in steady state after frame 500**), **1.56x to 1.65x faster at GPU avg**, and uses **4.0x to 11.9x less Metal memory**, with 0 errors and `pso_after_frame1=0` on every run.

### `bloodrun` Duel Demo (`14,684` frames, `3840x2160`, 5 interleaved runs/arm)

| Arm | Avg FPS (med, range) | Frame p99 | CPU submit | GPU p50 | GPU avg (range) | GPU p99 all (range) | GPU p99 >500f (range) | Metal MB (peak/end) | Errors |
|---|---|---|---|---|---|---|---|---|---|
| `mtl_nopost` | 999.0 (998.2..999.3) | 1.04 ms (1.04..1.04) | 0.07 / 0.10 ms | 0.14 ms | 0.20 ms (0.18..0.29) | 1.24 ms (0.98..1.55) | 0.70 ms (0.58..0.81) | 296.4 / 294.6 MB | 0 |
| `glmt_nopost` | 999.0 (998.9..999.1) | 1.05 ms (1.05..1.05) | worst 0.10 ms | 0.17 ms | 0.33 ms (0.21..0.36) | 3.59 ms (1.28..4.44) | 2.93 ms (0.48..4.10) | 3525.1 / 3525.1 MB | 0 |
| `mtl_bloom` | 993.6 (993.4..993.9) | 1.05 ms (1.05..1.07) | 0.09 / 0.13 ms | 0.73 ms | 0.78 ms (0.77..0.78) | 3.92 ms (3.85..3.98) | 3.90 ms (3.85..3.94) | 381.6 / 379.9 MB | 0 |

### `aerowalk` Duel Demo (`12,284` frames, `3840x2160`, 5 interleaved runs/arm)

| Arm | Avg FPS (med, range) | Frame p99 | CPU submit | GPU p50 | GPU avg (range) | GPU p99 all (range) | GPU p99 >500f (range) | Metal MB (peak/end) | Errors |
|---|---|---|---|---|---|---|---|---|---|
| `mtl_nopost` | 999.0 (998.9..999.3) | 1.05 ms (1.04..1.05) | 0.08 / 0.13 ms | 0.14 ms | 0.18 ms (0.17..0.21) | 1.09 ms (0.72..1.48) | 0.39 ms (0.33..0.74) | 277.2 / 275.4 MB | 0 |
| `glmt_nopost` | 999.1 (999.0..999.3) | 1.06 ms (1.05..1.06) | worst 0.10 ms | 0.18 ms | 0.28 ms (0.21..0.37) | 1.97 ms (1.04..3.93) | 1.20 ms (0.40..2.94) | 1107.5 / 1107.5 MB | 0 |
| `mtl_bloom` | 995.1 (994.6..995.4) | 1.06 ms (1.06..1.06) | 0.10 / 0.16 ms | 0.73 ms | 0.78 ms (0.77..0.80) | 3.86 ms (3.65..3.94) | 3.84 ms (3.52..3.93) | 362.4 / 360.7 MB | 0 |

Notes from the benchmark audit:
- **Limiter:** `timedemo 1` hits ioquakezero's `minMsec = 1` engine tick clamp (`code/qcommon/common.c:2884`), capping wall-clock timedemo fps near 1,000 fps on both renderers. Inside each frame, GPU execution time (`GPUEndTime - GPUStartTime`) and CPU encoding time (`submit_avg = 0.07-0.08 ms` at 4K) are unconstrained and well inside the 4.00 ms frame budget at 250 fps.
- **Memoryless depth savings:** toggling `QLM_MEMORYLESS_DEPTH=0` vs `1` on 4K `aerowalk` (`mtl_bloom`) confirmed `depth_storage=memoryless` reduces steady Metal allocation by 41.7 MB (`402.1 MB` private down to `360.4 MB` memoryless).
- **Prebuilt `.metallib` load time:** `0.17-0.20 ms` cold on first `vk_initialize` (`metallib_cached=0`), `0.04-0.07 ms` across `vid_restart` (`metallib_cached=1`), zero runtime MSL compilation (`newLibraryWithSource:` absent), and `pso_after_frame1=0` across all runs.

## Async Presenter Drawable Starvation & In-Place Tile Gamma (#37 / #39)

1. **Hardware blit presenter (#37):** Set `m->layer.framebufferOnly = NO` and `[dev newCommandQueue]`. Moved non-neutral `gamma` / `qlbloomgamma` / `r_renderScale` / HDR passes to the end of the game CB into a lazily allocated `BGRA8Unorm` `presentColor[slot]`, skipping it completely (`present_bypass`) when `color[slot]` is already 1:1 `BGRA8Unorm` with neutral gamma/overbright/greyscale/contrast/dither and no fused bloom. Both `mtl_async_presenter_main` and `mtl_present_direct` encode only a hardware DMA `MTLBlitCommandEncoder copyFromTexture:` into `drawable.texture`.
2. **In-place Apple Silicon tile gamma (#39):** Added prebuilt 81st shader `gamma_inplace_frag_spv` reading `[[color(0)]]` directly inside the open main render pass on `MTLGPUFamilyApple1+` (`QLM_INPLACE_GAMMA=0` override), cutting 4K `r_gamma 1.5` Metal RAM by 97.12 MB and removing 1 full render encoder/frame with bit-exact parity (`MAE=0.000000/255`).

## `r_smp` Evaluation

`r_smp 1` is a **safe no-op** in `renderermtl` on macOS (`GLimp_SpawnRenderThread()` returns `qfalse` on `__APPLE__` / `USE_METAL_API` in `code/sdl/sdl_glimp.c`), and `r_smp 0` stays the default. `renderermtl` already encodes 4K frames in `0.07-0.10 ms` CPU time, triple-buffers 3 frames in flight, and presents on a dedicated `QOS_CLASS_USER_INTERACTIVE` async presenter thread (`qlm present`).

## Live Mac Verification Runbook (Live Display)

All headless off-screen gates above are complete. The interactive display checks below require a live Mac display and Steam session:

### 1. Build fresh bundle on the Mac

If upgrading a checkout that previously ran the earlier `glmt` `ql-native` track:
- To keep a `glmt` reference bundle for `parity` or `scripts/ql-ab.zsh`, move `work/ql-native/QuakeLive.app` aside (or build tag `ql-native-glmt-working` into a separate `QL_WORK`) before running `scripts/ql-native.zsh build`, which replaces `work/ql-native/QuakeLive.app` and removes legacy `libglmt.*` / `opengl1*` binaries from it.
- Run `scripts/ql-native.zsh use depot` once so `work/ql-native/data/current/baseq3/bin.pk3` is present for `sv_pure 1` public servers.

In a scratch clone from `origin` (leaves the main checkout untouched; run steps 2 to 5 in this same terminal from `/tmp/onmac-qln-live/games/quake-live`, or point `QL_WORK` at your main checkout's `games/quake-live/work` to reuse an existing data store):

```zsh
rm -rf /tmp/onmac-qln-live
git clone https://github.com/jdrly/onmac-io /tmp/onmac-qln-live
cd /tmp/onmac-qln-live/games/quake-live
scripts/ql-native.zsh build
scripts/ql-native.zsh use depot
```

### 2. 4K 250 fps 5-minute check + `flipread.py` + Game Mode + Retina + input hygiene

```zsh
QLN_FPS=250 QLM_STATS=250 QLM_FLIP_TRACE="${QL_WORK:-work}/logs/qln-flip-250.trace" \
  MTL_HUD_ENABLED=1 scripts/ql-native.zsh debug
```

While in-game at native 4K fullscreen (`3840x2160`, 5 minutes in a live match or local bot match):
- Confirm Metal HUD reports **Direct** scanout and **250 fps**, and macOS menu bar shows **Game Mode** enabled.
- Confirm Retina mouse pointer aligns with menu/HUD click targets (no quarter-screen offset).
- Hold movement/action keys and inspect console/log for zero `sendAction:` or `NSEventModifierFlagFunction` repeat spam.
- Toggle Cmd-Tab or a brief overlay (Notification Center / volume HUD) to exercise composited fallback, then return to fullscreen and confirm `one_on_its_way` recovers cleanly (`<= 1` refresh).
- Run `/steamstatus` in console and join a live public `sv_pure 1` server.
- After exiting, inspect the trace and stats:

```zsh
python3 ../shared/applauncher/flipread.py "${QL_WORK:-work}/logs/qln-flip-250.trace"
grep -E 'renderermtl: (init complete|stats |shutdown complete)' "${QL_WORK:-work}/logs/ql-native.log" | tail -20
grep -iE 'sendAction:|NSEventModifierFlagFunction' "${QL_WORK:-work}/logs/ql-native.log" || echo "0 AppKit repeat spam lines"
```

Pass criteria: locked 250 fps Direct, `dropped=0`, `frame_p99 <= 4.2 ms`, `pso_after_frame1=0`, 0 AppKit spam lines, `/steamstatus` + server join OK.

### 3. 125 fps cap check

```zsh
QLN_FPS=125 QLM_STATS=125 QLM_FLIP_TRACE="${QL_WORK:-work}/logs/qln-flip-125.trace" \
  scripts/ql-native.zsh play
python3 ../shared/applauncher/flipread.py "${QL_WORK:-work}/logs/qln-flip-125.trace"
```

Pass criteria: steady 125 fps, `dropped=0`.

### 4. 30-minute Metal memory soak

```zsh
QLN_FPS=250 QLM_STATS=2500 scripts/ql-native.zsh play
grep 'renderermtl: stats ' "${QL_WORK:-work}/logs/ql-native.log" | awk '{for(i=1;i<=NF;i++) if($i~/^alloc=/) print $i}'
```

Pass criteria: `alloc=` stays flat across the 30-minute session (no monotonic growth).

### 5. Zero-Wine `FirstStart` window walkthrough

```zsh
APPLAUNCHER_WINDOW=1 open "${QL_WORK:-work}/ql-native/QuakeLive.app"
```

Verify the native Steam depot detection / `Open Steam Console` / live watcher / `Open Steam` vs `Continue offline` prompt, Settings drawers (`Performance HUD`, `FPS cap`, `Skip launcher on startup`, `Import config`, `Debug logging`, `Collect logs...`), Legal info notices, and handover into `ioquakelive.arm64`.

## 1.0.1 Mac Release Checklist (Signing, Notarization, DMG Verification, and Tagging)

Never tag or publish a release without explicit approval. Run every command below on an Apple Silicon Mac (macOS 15.0+) from `games/quake-live/` on a clean `origin/main` checkout with no game or Wine process running.

### 1. Prerequisites

- Confirm `../shared/scripts/release-native.zsh` includes `TAG_PREFIX` and custom `FEED_URL` support (`#11`) on `origin/main`, and that `QL Native (renderermtl)` CI is green on the commit being released.
- Verify a clean `origin/main` tree, Developer ID Application signing identity, `notarytool` keychain profile, and Sparkle EdDSA keychain key:

```zsh
cd games/quake-live
git fetch origin main
git status --short --branch
scripts/ql-native.zsh stop
security find-identity -v -p codesigning
export IDENTITY="Developer ID Application: <name> (<team-id>)"
export NOTARY_PROFILE="<notarytool-keychain-profile>"
```

### 2. Build the release candidate app bundle

```zsh
../shared/scripts/release-native.zsh quakelive-native build
```

This builds `work/release/quakelive-native/dist/Quake Live Native.app` with `APP_VERSION=1.0.1`, `BUNDLE_ID=cz.jandrly.quakeliveonmac`, `SUFeedURL=https://quakelive.onmac.io/appcast.xml`, `SUPublicEDKey` from the Sparkle keychain key, compiled `release/AppIcon.icon`, all six license files under `Contents/Resources/Licenses/`, and `Sparkle.framework`.

### 3. Sign, notarize, staple, package DMG, and generate appcast (local only)

For a local signing check before notarization, pass `--sign-only` or `--no-notarize`. For the full notarized local build (without touching GitHub):

```zsh
../shared/scripts/release-native.zsh quakelive-native
```

This runs `../shared/scripts/check-bundle.zsh` (zero host paths, stripped Mach-O, `cz.jandrly.quakeliveonmac`), `release_check` (all required files, exact `ql-background.jpg,ql-logo.png` art pair, `launcher.conf` / `first-start.conf` invariants, zero `glmt`/`opengl`/`vulkan`/`MoltenVK`), verifies all six `LICENSES` and `release_macho` binaries, signs `ioquakelive.arm64` and the bundle with `scripts/release/quakelive-native.entitlements.plist` (`com.apple.security.cs.disable-library-validation`), re-signs gamecode dylibs inside `Contents/Resources/baseq3/qzbin.pk3` via `release_sign_extra`, builds and notarizes `Quake-Live-Native-1.0.1.dmg`, staples the ticket, checks `spctl`, and generates and verifies `appcast.xml` via `generate_appcast`, `xmllint`, and `../shared/scripts/check-appcast.swift`.

### 4. Verify the signed bundle, DMG, and appcast

```zsh
OUT="work/release/quakelive-native/1.0.1"
APP="$OUT/Quake Live Native.app"
DMG="$OUT/Quake-Live-Native-1.0.1.dmg"

codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --entitlements - --xml "$APP/Contents/MacOS/ioquakelive.arm64"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
spctl --assess --type execute --verbose=2 "$APP"
plutil -p "$APP/Contents/Info.plist" | grep -E 'CFBundleShortVersionString|CFBundleVersion|CFBundleIdentifier|SUFeedURL|SUPublicEDKey'
ls -la "$APP/Contents/Resources/Licenses"
cat "$OUT/appcast.xml"
```

Mount `$DMG`, copy `Quake Live Native.app` to `/Applications` (or a scratch folder), launch it, check the Legal info drawer (all six license notices), and smoke-test launching a match.

### 5. Create draft release and tag `quakelive-v1.0.1` (only after explicit approval)

Do not run this step until explicitly approved to cut the release. Always use the shared release script's `--draft` mode so all release guards (clean `origin/main` commit, no duplicate tag or release, verified notarized DMG, and EdDSA-signed `appcast.xml`) run before anything is uploaded:

```zsh
QUAKE_ON_MAC_PUBLISH=1 ../shared/scripts/release-native.zsh quakelive-native --draft
```

Inspect the draft release on GitHub (`quakelive-v1.0.1`, `Quake-Live-Native-1.0.1.dmg`, `appcast.xml`, and `release/release-notes/1.0.1.md`) before publishing. Publishing `quakelive-v1.0.1` triggers the site rebuild for `quakelive`, `quake`, and `hub`.

### 6. Web feed follow-up (`https://quakelive.onmac.io/appcast.xml`)

`SUFeedURL` is baked into `1.0.0` as `https://quakelive.onmac.io/appcast.xml`, while step 5 uploads `appcast.xml` to the GitHub release. Publishing `appcast.xml` at `https://quakelive.onmac.io/appcast.xml` (and enabling `quakelive` in `sites/quake/` / `.github/workflows/deploy.yml` on Cloudflare Pages) is owned by the web lane (`area:web-app`) and must be live before `1.0.1` so Sparkle update checks resolve to the signed feed.
