# Quake 1 on Native Metal (`q1mtl`)

Native Apple Silicon Metal renderer (`q1mtl/`, `RENDERER_OPTION_METAL`) inside pinned [`QW-Group/ezquake-source`](https://github.com/QW-Group/ezquake-source) 3.6.9 (`b2d448f2c5ac4be4ec40c03dcc9a018c1f837deb`, submodules `src/qwprot` `dd5165c1b702efeaee391b94f491cd1220018691` and `vcpkg` `65e691fcff8fbffe91a3cb7277074bd187b54779`) on branch `quake/q1-metal`.

## Isolation Rules

The following existing tracks are never modified by `q1-metal`:
- `glmt/`, `patches/ezquake/`, `scripts/q1.zsh`, `docs/games/q1.md`, `work/q1/` (Quake 1 on `glmt`, retained as the A/B reference)
- `renderermtl/`, `scripts/ql-*`, `patches/ioquakezero*` (Quake Live tracks)
- All Quake 2 files

`scripts/q1-metal.zsh fetch` applies `patches/ezquake/0003-vcpkg-without-speex.patch`, `0004-osx-raw-mouse.patch`, and `0005-zoom-cvars.patch` read-only by reference (never `0001` or `0002`), followed by `patches/ezquake-metal/0010–0015`, and syncs `q1mtl/` into `work/q1-metal/src/ezquake/src/q1mtl/`.

## Architecture

1. **Fourth renderer (`RENDERER_OPTION_METAL`):** mirrors ezQuake's modern renderer (`glm_*` data model: texture arrays, static VBO/IBO, UBO/storage buffers — not legacy `glBegin` immediate mode) behind ezQuake's own `renderer_api_t` (77 methods), `api_buffers_t` (19 functions), `hud_api_t` (7 functions), and `R_*` state functions.
2. **Zero OpenGL, zero `glmt`, zero Vulkan, zero MoltenVK, zero Rosetta:**
   - CMake `option(RENDERER_METAL "Native Metal renderer (q1mtl)" OFF)` forces `RENDERER_MODERN_OPENGL=OFF` and `RENDERER_CLASSIC_OPENGL=OFF`, omits `common_opengl`, `modern_opengl`, `classic_opengl`, and GLSL shader targets, skips `find_package(OpenGL)` and `OpenGL::GL`, drops `GL_SILENCE_DEPRECATION`, defines `RENDERER_OPTION_METAL`, and includes `src/q1mtl/CMakeLists.q1mtl.cmake`.
   - SDL2 `2.32.10` (pinned tarball sha256 `5f5993c530f084535c65a6879e9b26ad441169b3e25d789d83287040a9ca5165`) is built statically with `-DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON`.
   - `src/gl_local.h` routes `#ifdef RENDERER_OPTION_METAL` to `q1mtl/q1mtl_gltypes.h` (plain-C scalar typedefs and constants with zero system GL headers).
   - `R_UseMetal()` and `R_UseModernPipeline()` (`R_UseModernOpenGL() || R_UseMetal()`) in `src/r_local.h` wire the shared modern data-model sites and `RENDERER_OPTION_VULKAN`-style hook points.
3. **Seam patches (`patches/ezquake-metal/`):**
   - `0010-cmake-renderer-option-metal.patch`: CMake `RENDERER_METAL` option and `src/r_local.h` predicates.
   - `0011-gl-local-type-shim.patch`: `src/gl_local.h` `#ifdef RENDERER_OPTION_METAL` type shim.
   - `0012-shared-modern-pipeline-seams.patch`: `R_UseModernPipeline()` data-model sites, `#ifdef RENDERER_OPTION_METAL` `MTL_*` sibling hooks, `gl_mtexable` guards, and removal of GL-prefixed helper symbols in Metal builds.
   - `0013-vid-sdl2-metal-window-present.patch`: `#ifndef RENDERER_OPTION_METAL` around GL headers/attributes/context/swap in `src/vid_sdl2.c`; Metal window flags (`SDL_WINDOW_METAL | SDL_WINDOW_ALLOW_HIGHDPI`, offscreen/dummy safe), `MTL_SDL_*` / `MTL_Present` / `MTL_SetSwapInterval`, and Retina pixels vs. window points mouse and console-scale conversion.
   - `0014-online-and-bot-matches.patch` links the macOS SDK curl, fixes browser UDP requests and starts KTX bots when the local client joins the selected map.
   - `0015-restart-and-archive-paths.patch` makes repeated registration of the same cvar object harmless, caps oversized textures, keeps full PK3 paths and retains the frame between multiview passes.
4. **Prebuilt MSL shader library (`q1mtl/shaders/`, `q1mtl/q1mtl_shared.h`, `q1mtl/mtl_shaders.{h,c}`):**
   - Single C/MSL shared header `q1mtl/q1mtl_shared.h` defines `Q1M_FrameConstants` (std140-safe `packed_float3`+scalar / `float[3]`+scalar layout), `Q1M_WorldDrawInfo`, `Q1M_SamplerMapping`, `Q1M_WorldVert`, `Q1M_AliasModelVert`, `Q1M_AliasModel`, `Q1M_ModelSurface`, `Q1M_SpriteVert`, HUD/post vertex structs, per-draw push uniform structs, binding enums, and 22 `[[function_constant(n)]]` IDs, guarded by `static_assert` on `sizeof` and `offsetof` on both C and MSL sides.
   - 9 `.metal` files (`world.metal`, `alias.metal`, `sprite.metal`, `hud.metal`, `simple.metal`, `outline.metal`, `fxaa.metal`, `post.metal`, `lighting.metal`) + `q1_common.h` define 23 named entry points mapping all 11 upstream modern `r_program_id`s plus the Apple Silicon `[[color(0)]]` in-tile programmable-blending `gamma_inplace_fs` shader and standalone `fxaa_fs`.
   - Compiled exclusively at build time on Darwin via `xcrun -sdk macosx metal -std=metal3.1 -O2 -Werror` -> `.air` -> `xcrun -sdk macosx metallib` -> `q1mtl.metallib` (copied into `Contents/Resources/q1mtl.metallib`), with zero runtime shader compilation (`newLibraryWithSource` forbidden).
   - Checked offline by `scripts/test-q1-metal-shaders.zsh` (Linux and macOS); on Darwin (headless Darwin run or manual `workflow_dispatch` on `nomac`), `xcrun metal`/`metallib` builds `q1mtl.metallib` and standalone `q1mtl/tools/q1mtlshadercheck.m` checks 100% manifest coverage, PSO & compute compilation across `BGRA8Unorm` / `RGBA16Float` / MSAA 1x & 4x / `Depth32Float_Stencil8` / MRT normals / function-constant matrix, and `MTLBufferBinding` reflection offset parity against C `offsetof()` (macOS MSL compilation and `q1mtlshadercheck` are not compiled or run locally on Linux; verified via manual `workflow_dispatch` or headless Darwin run).
5. **Backends (`q1mtl/`):**
   - Linux: `q1mtl/mtl_null.c` (`-Wall -Wextra -Werror`) — recording null backend implementing the complete renderer/buffer/HUD/3D world/alias/sprite3d/texture-array/lightmap/compute/framebuffer/post-processing/state/trace surface, 3-slot ring/offset simulation, `Q1M_RECORD` JSON draw/ring/PSO/3D/framebuffer/encoder invariants (`draws > 0`, `console_draws > 0`, `menu_draws > 0`, `world_draws > 0`, `sky_draws > 0`, `turb_draws > 0`, `alpha_draws > 0`, `bmodel_draws > 0`, `alias_draws > 0`, `alias_outline_draws > 0`, `alias_shell_draws > 0`, `alias_max_calls <= 512`, `sprite_draws > 0`, `lightmap_slices == 4`, `lightmap_dirty_uploads > 0`, `lightmap_compute_dispatches > 0`, `present_inplace` / `present_post` / `enc_per_frame` / `world_outline_draws` / `active_fb_textures`, `ring_violations=0`, `draw_violations=0`, `pso_after_frame1=0`), `Q1M_STATS`, `Q1M_FLIP_TRACE`, clear-color screenshot readback (respecting `vid_framebuffer_sshotmode`), and per-restart active resource baseline tracking.
   - macOS: `q1mtl/mtl_device.m` (forked from `renderermtl/mtl_device.m` at `68ba090`), `q1mtl/mtl_present.m` (forked from `renderermtl/mtl_present.m` at `68ba090`), `q1mtl/mtl_sdl.m`, `q1mtl/mtl_misc.m`, `q1mtl/mtl_buffers.m`, `q1mtl/mtl_texture.m`, `q1mtl/mtl_texture_arrays.m`, `q1mtl/mtl_lightmaps.m`, `q1mtl/mtl_state.m`, `q1mtl/mtl_pipeline.m`, `q1mtl/mtl_world.m`, `q1mtl/mtl_aliasmodel.m`, `q1mtl/mtl_md3.m`, `q1mtl/mtl_sprite3d.m`, `q1mtl/mtl_draw.m`, `q1mtl/mtl_framebuffer.m`, `q1mtl/mtl_post.m`, `q1mtl/mtl_main.m` (`-fobjc-arc -Wall -Wextra -Werror`, linking `Metal`, `QuartzCore`, `CoreVideo`, `CoreGraphics`; `.m` files are not compiled or run locally on Linux and are verified via manual `workflow_dispatch` or headless Darwin run):
     - Device & presentation: uncapped `[dev newCommandQueue]`, prebuilt `q1mtl.metallib` loader cached across `vid_restart` (zero `newLibraryWithSource:`), 3-slot `dispatch_semaphore` + off-screen `BGRA8Unorm` color ring + `MTLStorageModeMemoryless` `Depth32Float_Stencil8` (Private fallback when not `MTLGPUFamilyApple1` or `Q1M_MEMORYLESS_DEPTH=0`), `CAMetalLayer` (`framebufferOnly = NO`, `maximumDrawableCount = 3`), dedicated `QOS_CLASS_USER_INTERACTIVE` DMA blit-only async presenter (`Q1M_PRESENT=async|tear|mailbox|wait`, `Q1M_ONE_ON_ITS_WAY`, `CVDisplayLink` cleanly stopped/released on shutdown, skipped-frame guard so map loads never flash clear color), `Q1M_STATS`, `Q1M_FLIP_TRACE` byte-compatible with `glmt/tools/flipread.py`, GPU blit screenshot readback (BGRA8 -> RGB bottom-up), and leak-free `vid_restart` / `vid_reload` lifecycle.
     - Buffers (`mtl_buffers.m`): all 19 `api_buffers_t` functions; 3-slot shared `MTLHazardTrackingModeUntracked` rings for `once_per_frame`/`reuse_per_frame` buffers (`BufferOffset` returns the active slot's byte offset matching ezQuake's GL semantics) and `MTLStorageModePrivate` + `MTLHazardTrackingModeUntracked` static GPU buffers via staging blit for `reuse_many_frames`/`constant_data`.
     - Textures & samplers (`mtl_texture.m`): opaque `texture_ref` table supporting 2D, 2D-array, and cubemaps; untracked `MTLStorageModePrivate` static textures via staging blit, tracked dynamic/font/atlas textures (`cachepics:atlas`, `pic:charset`, `font:`, lightmaps), `TextureGet` readback for runtime atlas packing, `TextureReplaceSubImageRGBA`, `TextureMipmapGenerate`, `TextureSetFiltering`, `TextureSetAnisotropy`, `TextureLoadCubemapFace`, and cached `MTLSamplerState`.
     - State & PSO/DSS caches (`mtl_state.m`, `mtl_pipeline.m`): all 15 `R_*` state/viewport/scissor/clear/line-width/VAO functions mapping ezQuake's 100 `r_state_id` descriptors to PSO blend/colorMask, DSS, cull/fill/polygon-offset, and GL bottom-up -> Metal top-down viewport/scissor conversion; process-wide `os_unfair_lock`-protected PSO/DSS/sampler caches backed solely by prebuilt `q1mtl.metallib` + `MTLFunctionConstantValues`; eager `MTL_ProgramsPrecreate()` at startup/`vid_restart`/`vid_reload` and between-frame `CvarForceRecompile`; strict `pso_after_frame1=0`.
     - 2D HUD/console/menu/charset/atlas (`mtl_draw.m`): `hud_api_t` (7 functions) + `DrawImage`, `DrawRectangle`, `AdjustImages`, `PreRenderView`, `SetupGL` (including OpenGL `[-1, 1]` -> Metal `[0, 1]` projection Z remap when `!reversed_depth`), `PolyBlend`, and frame constants; uint32 primitive restart `0xFFFFFFFF` for 5-index quad triangle strips (`r_buffer_hud_image_index_data`), CPU quad expansion for wide lines and circle outlines, dual samplers for `MIXED_SAMPLING`, `IMAGEPROG_FLAGS_NEAREST`, and `r_alphatestfont`.
     - 3D world, texture arrays, and lightmaps (`mtl_texture_arrays.m`, `mtl_lightmaps.m`, `mtl_world.m`): GPU blit-built `texture2d_array` material packs (up to 32 bound per batch, private untracked), static private untracked map VBO/surface buffers + 3-slot shared rings for `Q1M_WorldDrawInfo[]` (`MAX_WORLDMODEL_BATCH 64`) and `Q1M_SamplerMapping[]` (256), `MTLPrimitiveTypeTriangleStrip` with `0xFFFFFFFF` restart and `baseInstance`, separate opaque vs. alpha-tested `{fence` PSOs keeping early-Z, luma/fullbright, detail textures, underwater caustics, water/lava/slime/tele turb + `r_fastturb` + translucent `DrawWaterSurfaces`, skybox cubemap / skydome / `r_skywind` / `r_fastsky`, exponential & linear fog, `r_drawflat` / `gl_textureless`, `func_wall` brush submodels, and `BGRA8Unorm` `texture2d_array` lightmaps (`LIGHTMAP_ARRAY_GROWTH 4`) with hazard-free dirty-rect staging blits (`r_dynamic 1`), `r_lightmap 1` inspection mode, and `r_dynamic 2` `lighting_cs` compute lightmaps (matching upstream GLM by lighting world surfaces only; 4x4 threadgroups reading `RGBA32Uint` `sourceBlocklights`, `RGBA32Sint` `sourceLightmapData`, `surfaces`, `lightstyles`, and `surfaces_to_light` SSBOs into `BGRA8Unorm` `destinationLightmap` outside any active render command encoder, matching `r_dynamic 1` within `MAE <= 1/255`).
     - Entities & 3D sprites (`mtl_aliasmodel.m`, `mtl_md3.m`, `mtl_sprite3d.m`): static private untracked `r_buffer_aliasmodel_vertex_data` (with cyclic triangle vertex rotation `(v0,v1,v2)->(v2,v0,v1)` for Metal `[[flat]]` first-vertex provoking parity with OpenGL `GL_LAST_VERTEX_CONVENTION` under `EZQ_ALIASMODEL_FLATSHADING`), per-frame 3-slot `Q1M_AliasModel[]` ring (`<= 512` calls), direct `drawPrimitives:MTLPrimitiveTypeTriangle:... instanceCount:1 baseInstance:` for MDL & MD3 meshes, `r_lerpmodels`/`r_lerpframes`/`AM_VERTEX_NOLERP`, `AMF_WEAPONMODEL` depth range + muzzle hack, underwater caustics, shader-rendered powerup shells, back-face expanded outlines (`gl_outline & 1`, team/enemy/player/spec-xray colors), and postscene additive/alpha/z-prepass passes; batched 3D sprites/classic & QMB particles/coronas/chat icons/light bubbles (`MAX_3DSPRITES_PER_BATCH 16384`) over a dynamically sized 3-slot ring VBO (starts at 64 KB/slot and grows as needed up to `sizeof(verts)`), quad restart IBO (`0xFFFFFFFF`), transient triangle-fan expansion, and `MTL_LoadParticleTextures` / `particletexture_array` integration.
     - Framebuffers, post-processing, in-tile gamma, and screenshots (`mtl_framebuffer.m`, `mtl_post.m`, `mtl_misc.m`): Apple Silicon in-tile programmable blending (`gamma_inplace_fs` reading `[[color(0)]]`) fuses `vid_software_palette 1`, `gl_gamma`, `gl_contrast`, `BrightenScreen`, and fullscreen `PolyBlend` (when `gl_hwblend` or `vid_software_palette` is set, tinting the full frame including HUD as in hardware-gamma mode; split viewports, Team Fortress, and `gl_hwblend 0 && vid_software_palette 0` draw the pre-HUD rectangle) in a single fullscreen triangle at the end of the main render pass (1 render encoder per frame, zero extra 4K render target, zero `glCopyTexSubImage2D`), with automatic fallback to `post_fs` into `presentColor[slot]` when MSAA, HDR, `vid_framebuffer_scale != 1`, FXAA, non-`MTLGPUFamilyApple1`, or `Q1M_INPLACE_GAMMA=0` / `Q1M_FORCE_PRESENT_PASS=1`; full `vid_framebuffer` `0`/`1`/`2` (`USE_FRAMEBUFFER_3DONLY` with native-res `fbHudColor` overlay), `vid_framebuffer_scale` / `_width` / `_height` / `_smooth`, MSAA 4x (`MTLStorageModeMemoryless` MSAA color + `MTLStoreActionMultisampleResolve`), HDR (`RGBA16Float`) + Reinhard `_hdr_tonemap`, `_fxaa` presets (FXAA 3.11), lazily allocated stored `RGBA16Float` world-normals MRT + stored depth for `gl_outline & 2` (keeping memoryless depth untouched when inactive), `vid_framebuffer_sshotmode` across PNG/TGA/JPG readback (supporting both `BGRA8Unorm` and `RGBA16Float`), and `present_inplace` / `present_post` / `enc_per_frame` telemetry in `Q1M_STATS`.
6. **Synthetic 2D + 3D fixture & PNG verifier (`q1mtl/tools/mkq1fixture.c`, `q1mtl/tools/pngcheck.c`):**
   - `mkq1fixture`: zero-network C99 generator emitting `id1/pak0.pak` with synthetic 2D assets (`gfx/palette.lmp`, `gfx/colormap.lmp`, `gfx/conback.lmp`, menu pics, `gfx.wad`) plus 3D test assets: `maps/q1mtl_box.bsp` (BSP29 v29 room with 2 lightstyles incl. animated, `wall_fb` fullbright texels, underwater caustic leaf, `*water`/`*lava`/`*slime`/`*teleport` turb faces, 2-layer `sky1`, `{fence1` alpha-tested lattice, `func_wall` `*1` submodel, floor/wall split), `textures/water_caustic.tga`, `textures/detail.tga`, `env/q1mtlsky{rt,bk,lf,ft,up,dn}.tga`, `progs/q1mtl_cube.mdl` (IDPO v6, 2 poses, outward corner normals), `progs/q1mtl_spr.spr` (IDSP v1), and `demos/q1mtl.mvd` (protocol 28 MVD stream with deterministic camera, rotating `EF_BLUE` MDL, sprite, and periodic `TE_EXPLOSION` bursts).
   - `pngcheck`: C99 PNG decoder/inspector verifying dimensions, exact or mean RGB tolerance, non-blank/mean/min-stddev/max-stddev/unique-color thresholds, 2x2 `conchars` checker oscillation counts, and frame-to-frame / mode-to-mode region visual diffs and `--max-mae` thresholds.

## Third-Party Licenses

- **`q1mtl/shaders/fxaa.metal`**: MSL port of **NVIDIA FXAA 3.11** by Timothy Lottes, derived from upstream ezQuake `src/glsl/shared/fxaa.h.glsl` (`es3-kepler\FXAA/FXAA3_11.h`, SDK v3.00). Copyright (c) 2014-2015, NVIDIA CORPORATION, licensed under the 3-clause BSD license preserved verbatim in the header of `q1mtl/shaders/fxaa.metal`.
- **`q1mtl/mtl_local.h`, `q1mtl/mtl_device.m`, `q1mtl/mtl_present.m`**: forked from `renderermtl/` at commit `68ba090` (`LGPL-2.1-or-later`, combined into `ezQuake` under `GPL-2.0-or-later`).

## Commands

```zsh
# Source, patch, and isolation invariant checks (offline, Linux or macOS)
zsh scripts/test-q1-metal-source.zsh

# Static MSL manifest, function-constant, upstream program coverage, and C11 layout audit
zsh scripts/test-q1-metal-shaders.zsh

# Headless bundle packaging, FirstStart reuse, and data discovery sandbox tests (Linux or macOS)
zsh scripts/test-q1-metal-bundle.zsh

# Headless A/B harness, parity, and pngcheck PSNR/correlation sandbox tests (Linux or macOS)
zsh scripts/test-q1-metal-ab.zsh

# Fetch pinned ezQuake 3.6.9 + submodules, apply patches 0003-0005 & 0010-0015, sync q1mtl/
zsh scripts/q1-metal.zsh fetch

# Full build (pinned static SDL2 2.32.10 + ezQuake RENDERER_METAL=ON + q1mtl.metallib + audits)
zsh scripts/q1-metal.zsh build

# Build Q1Native Swift 6 launcher, render preview PNGs, and run handover/watcher tests (macOS arm64)
Q1N_SWIFT6=1 zsh app/build.zsh --render work/q1-firststart-renders
zsh app/test-handover.zsh

# Stage QuakeNative.app (macOS arm64: Quake Native, cz.jandrly.quakenative, Liquid Glass AppIcon, compiled Game Mode applauncher, Q1Native FirstStart, ezQuake + q1mtl.metallib, Ironwail + iwmtl.metallib + q1-sp, strip, codesign & audits). pack holds only ezQuake
zsh scripts/q1-metal.zsh install
Q1M_BUNDLE=shared zsh scripts/q1-metal.zsh install
Q1M_BUNDLE=pack zsh scripts/q1-metal.zsh install

# Data discovery and source selection (separate player folder work/q1-metal/game; Steam depot 2310/2311 or read-only APFS seed from work/q1/nquake)
zsh scripts/q1-metal.zsh source
zsh scripts/q1-metal.zsh check folder /path/to/quake
zsh scripts/q1-metal.zsh use depot [dir] | use free | use steam | use folder /path/to/quake | use none

# Launcher preferences, competitive defaults, config import, and redacted diagnostics
zsh scripts/q1-metal.zsh pref [get [key] | set key=val ... | <key> [value]]
zsh scripts/q1-metal.zsh pro-defaults
zsh scripts/q1-metal.zsh import-config [dir]
zsh scripts/q1-metal.zsh open-config
zsh scripts/q1-metal.zsh collect-logs [out.zip | dest_dir]

# Audit staged bundle (codesign, lipo, otool, nm, zero build-host paths)
zsh scripts/q1-metal.zsh check [path/to/QuakeNative.app]

# Off-screen 2D console/menu/clear PNG + PSO/ring metrics + Q1M_STATS + flipread.py check
zsh scripts/q1-metal.zsh shot

# Off-screen 3D world/sky/turb/alpha/caustics/fog/drawflat/lightmap check on synthetic BSP29/MVD fixture
Q1M_SYNTHETIC=1 zsh scripts/q1-metal.zsh shot q1mtl

# Off-screen 11-pass framebuffer/post-processing/in-tile gamma/screenshots matrix on synthetic fixture
Q1M_SYNTHETIC=1 zsh scripts/q1-metal.zsh feature-check

# Off-screen uncapped timedemo + flipread.py + cl_maxfps 154/231/308/0 cap & cl_independentPhysics/cl_physfps config checks
Q1M_TIMEDEMO_SIZE=3840x2160 zsh scripts/q1-metal.zsh timedemo
# Real nQuake MVD timedemo (requires nQuake data via `use free`)
Q1M_NQUAKE=1 Q1M_TIMEDEMO_SIZE=3840x2160 zsh scripts/q1-metal.zsh timedemo matchinfo/demos/4on4_fs_vs_la_e1m2.mvd

# Off-screen pixel parity check: QuakeNative.app vs untouched glmt ezQuake.app (MAE, PSNR >= 30 dB, corr >= 0.90)
zsh scripts/q1-metal.zsh parity q1mtl
zsh scripts/q1-metal.zsh parity --compare /path/to/mtl.png /path/to/glmt.png

# Headless 4K (3840x2160) interleaved rotating-order A/B benchmark: q1mtl vs untouched glmt ezQuake.app
# Default --max-inflight 1 drains each CB symmetrically on both arms (0% GPU overlap, drained timedemo clock)
zsh scripts/q1-metal-ab.zsh --size 3840x2160 --runs 5 --max-inflight 1 --out work/logs/q1-metal-ab
# Paced 250 fps real-world comparison (natural unthrottled pipelining at 4.00 ms budget)
zsh scripts/q1-metal-ab.zsh --size 3840x2160 --runs 3 --fps 250 --max-inflight 0 --out work/logs/q1-metal-ab-250

# 20x vid_restart leak check (macOS: <=5% alloc drift & 0 presenter threads; Linux: resource baseline reset)
zsh scripts/q1-metal.zsh restart-test

# Interactive macOS launch (play / debug with Metal HUD + MTL_DEBUG_LAYER)
zsh scripts/q1-metal.zsh play
zsh scripts/q1-metal.zsh debug

# Build status and logs
zsh scripts/q1-metal.zsh status
zsh scripts/q1-metal.zsh logs
```

## Build cache and local verification

`build` shares Git mirrors, downloads, static SDL2 and Darwin vcpkg installs under
`${XDG_CACHE_HOME:-$HOME/.cache}/q1-metal` (override with `Q1M_CACHE_DIR`).
Use a dedicated `Q1M_SRC`. Fetch resets it to the patched tree, preserving unchanged
mtimes and refusing nonempty folders without Git metadata. Clear the host cache only
when idle and start with fresh work directories afterwards. C and Objective-C use a
10G ccache store when available. `Q1M_CCACHE=0` disables both launchers.

```zsh
scripts/q1-metal.zsh verify
scripts/q1-metal.zsh verify --scope auto --dry-run
scripts/q1-metal.zsh verify --scope renderer scripts
Q1M_BUNDLE=shared scripts/q1-metal.zsh install --fast
```

The default is `full`. Auto combines gates for both sides of renames in
`git diff --no-renames --name-only origin/quake/q1-metal...HEAD`.
Uncommitted edits are outside this comparison. Unknown paths select full.

- Every scope runs source invariants and the scope sandbox. This is the entire docs gate.
- Renderer and patch changes add the audited build, shader tests, 2D and 3D shots,
  feature checks, timedemo and restart test.
- Bundle and A/B scripts and icons add the bundle and A/B sandboxes.
  The shader test selects renderer. The main driver selects both renderer and scripts.
- Launcher, kit and design asset changes add Swift 6 previews and handover on macOS.

Renderer checks use a short temporary directory because ezQuake truncates long screenshot paths.
Full also stages and audits the app on macOS. The separate play test needs network access.

With matching settings, inputs and a valid ad hoc signature, `install --fast` copies
the app (APFS clone where available), replaces both engines, their metallibs and VERSION,
signs and audits before replacing the old app. Otherwise it runs the full install.

Every bundle but `pack` has two applauncher profiles. `launcher.conf` holds what they
share and lists `qw` first, so a plain start is QuakeWorld. `launcher-qw.conf` starts
ezQuake, `launcher-sp.conf` starts Ironwail through `q1-sp`
([`tools/README.md`](../tools/README.md)). `pack` has one flat `launcher.conf`.

The launcher keeps the game to start as `game` in `prefs.conf`: `qw` (default) or
`<classic|rerelease>/<campaign or mod>`. Play and the skipped launcher both use it.
The skipped launcher shows the window when that game is not imported.

### Clean build timings

Each pair starts a new ccache namespace with mirrors and dependency installs
already warm. Cold measures compilation from misses. Warm uses the same namespace
in a different empty work directory. Both include source checkout, patches,
configure, compile, link, staging and all build audits. Use a fresh run name.
On Mac check for games and Wine first. Hold the shared build lock for the series
and set a private `Q1M_BUILD_LOCK` in the scratch directory.

```zsh
set -e
mkdir -p work
run=bench3
throttle=(nice -n 19)
[[ $OSTYPE != darwin* ]] || throttle=()
for i in {1..5}; do
  export CCACHE_NAMESPACE="$run-$i"
  for side in cold warm; do
    export QL_WORK="$PWD/work/$run-$i-$side" CCACHE_STATSLOG="$PWD/work/$run-$i-$side.stats"
    /usr/bin/time -p "${throttle[@]}" scripts/q1-metal.zsh build
    "${throttle[@]}" ccache --show-log-stats
  done
done
```

Release builds on 2026-12-12, seconds in run order. Direct hits use all
cacheable calls as denominator. Every cold run missed on every call.

| Host and cache state | Five runs | Median | Range | Direct hits each |
|---|---|---|---|---|
| Linux, cold | 45.25, 45.69, 45.74, 46.02, 45.88 | 45.74 | 45.25–46.02 | 0/233 |
| Linux, warm | 5.39, 5.38, 5.38, 5.40, 5.41 | 5.39 | 5.38–5.41 | 201/233 (86.3%) |
| M5 Max, cold | 7.52, 7.46, 7.59, 7.61, 7.76 | 7.59 | 7.46–7.76 | 0/254 |
| M5 Max, warm | 4.04, 4.04, 4.08, 4.07, 4.20 | 4.07 | 4.04–4.20 | 222/254 (87.4%) |

Linux used GCC 15.2 and ccache 4.12.3 with four jobs at nice 19 on a
Ryzen 5 PRO 3600 (12 threads). Darwin arm64 used Apple clang 21 and ccache
4.14.4 with 18 jobs on macOS 27.2.1. All 20 builds passed the audits.
The Mac exercised 23 shader functions and 68 pipelines per build.
Separate zsh/zprof runs put the largest remaining cost in `build_ezquake`
(CMake and Ninja), 3.93 seconds on Linux and 1.94 seconds on Mac. Mac checkout and audits took another
1.31 and 0.80 seconds. Repeating the build in place left Ninja with no work.

For Mac restaging, after the last warm build, repeat the following pair five
times with the same idle checks and lock. The pause keeps VERSION timestamps
distinct and falls outside the timings.

```zsh
export Q1M_BUNDLE=shared
/usr/bin/time -p scripts/q1-metal.zsh install
sleep 1
/usr/bin/time -p scripts/q1-metal.zsh install --fast
codesign --verify --deep --strict "$QL_WORK/q1-metal/shared/QuakeNative.app"
```

- Full installs took 10.17, 10.13, 10.11, 10.03 and 10.03 seconds, median 10.11 (10.03–10.17).
- Fast installs took 0.89, 0.86, 0.88, 0.87 and 0.89 seconds, median 0.88 (0.86–0.89).

All ten signed bundles passed linkage, path and signature checks inside the
timed command. I also matched the executable UUID and metallib against the
build, checked FirstStart stayed identical and VERSION changed on each fast
install, and verified signatures again. Appending a newline to Q1Theme.swift
in the scratch checkout forced a full rebuild on the next `install --fast`.
Separate profiles attributed 8.04 seconds of full installation to building
FirstStart and 0.51 seconds of fast installation to the bundle audit.

## Audits Run Automatically During `build`

- **Linkage:** `ldd` (Linux: zero `libGL`, `libEGL`, `libGLES`, `libvulkan`, `libglmt`) or `otool -L` (macOS: links `Metal.framework` and `QuartzCore.framework`; zero `OpenGL.framework`, `libGL`, `MoltenVK`, `libvulkan`, `libglmt`).
- **Symbols:** `nm` on all compiled ezQuake + `q1mtl` object files (`*.o`) verifies zero `SDL_GL_*`, `SDL_Vulkan_*`, `gl[A-Z]`, `GL_[A-Z]`, `GLM_`, `GLC_`, `CGL`, `NSOpenGL`, `vk[A-Z]`, `VK_`, `glmt`, or `newLibraryWithSource` symbols (only lowercase `gl_*` cvars and the neutral shared `glConfig` data struct are allowed); `nm -u` and `nm` / `nm -m` on the final binary verify zero undefined or linked OpenGL/Vulkan/`glmt`/`newLibraryWithSource` symbols, and `SDL_config.h` verifies `SDL_VIDEO_OPENGL` and `SDL_VIDEO_VULKAN` are undefined (static `libSDL2.a` retains unconfigured `SDL_dynapi` `SDL_GL_*` ABI stubs that return `SDL_Unsupported()` and are never referenced by any ezQuake/`q1mtl` object).
- **Depfiles and compile commands:** `ninja -t deps` verifies zero `OpenGL.framework`, `/GL/`, `SDL_opengl`, `vulkan`, `MoltenVK`, or `glmt` headers; `ninja -t commands` verifies zero `gl_*.c`, `glc_*.c`, `glm_*.c`, or `vid_common_gl.c` files compiled.
- **Shaders (macOS):** `q1mtl.metallib` is built with `-std=metal3.1 -O2 -Werror`, `q1mtlshadercheck` checks 100% of manifest entry points, PSO/compute compilation across formats and function constants, and buffer reflection offset parity, and `nm -m` confirms zero `newLibraryWithSource` references (verified via manual `workflow_dispatch` or headless Darwin run; not compiled or run locally on Linux).

## Benchmark Methodology & Apple M5 Max Results

All numbers below were measured headless off-screen on an Apple M5 Max (macOS arm64, 18 CPUs, idle host verified via `pgrep -il` before and during each run) at `bcedc2c`, comparing `QuakeMetal.app` (`q1mtl`) against an untouched `glmt` `ezQuake.app` built from `scripts/q1.zsh` in the same isolated `/tmp` verification tree (`work/q1/ezQuake.app` SHA-256 verified unchanged across every run).

### 1. 4K Interleaved Rotating-Order A/B (`scripts/q1-metal-ab.zsh`)

Workload: synthetic `q1mtl` MVD (`597` timedemo frames at 77 Hz demo time; BSP29 room with dynamic lights, alpha-tested grate, rotating `EF_BLUE` MDL, 3D sprite, and periodic explosions) at `3840x2160`, interleaved in rotating order (`q1mtl`/`glmt` on odd rounds, `glmt`/`q1mtl` on even rounds). Both arms were instrumented identically with a read-only `MTLCommandBuffer` completion probe that records every committed command buffer (zero label filtering), computes non-overlapping GPU busy time as the merged union of `[GPUStartTime, GPUEndTime]` intervals (`gpu_union_ms`), verifies `gpu_union_ms <= run_wall_ms`, and computes `GPU busy/f = gpu_union_ms / frames` plus frame-count-indexed `GPU p99` (unbiased by differing startup upload CB counts).

#### A. Drained Uncapped Timedemo (`--max-inflight 1`, 5 runs/arm, 3840x2160)

Both arms wait for each command buffer to complete before returning from `commit`. This eliminates GPU queue overlap (`gpu_union_ms == gpu_sum_ms`), ensures the timedemo clock stops only after the last frame's GPU work finishes, and prevents `glmt`'s unthrottled offscreen path from piling up hundreds of unreturned arenas in flight.

| Metric (5 runs/arm, 3840x2160, `max_inflight=1`) | `q1mtl` (median, range) | `glmt` (median, range) | Comparison (`q1mtl` vs `glmt`) |
|---|---|---|---|
| Serialized timedemo FPS (`597` frames, CPU+GPU+wait) | `2739.9` (`2218.5..2756.8`) | `1641.6` (`1415.1..1883.9`) | `1.67x` serialized throughput |
| Frame p99 | `0.44 ms` (`0.37..0.54`) | `1.08 ms` (`0.91..1.65`) | `2.45x` lower |
| GPU busy/frame (`gpu_union_ms / 597`, all CBs) | `0.22 ms` (`0.21..0.28`) | `0.30 ms` (`0.25..0.40`) | `1.37x` lower median (slight range overlap) |
| GPU p99 (frame-count indexed) | `0.79 ms` (`0.72..1.20`) | `1.07 ms` (`0.78..1.32`) | Ranges overlap (no clear difference) |
| Metal `currentAllocatedSize` (startup peak / steady) | `303.9 / 175.9 MB` | `203.3 / 203.3 MB` | `13%` lower steady (`303.9 MB` startup peak) |
| `pso_after_frame1` / `flipread.py` held % / Errors | `0` / `0.0%` / `0` | n/a / n/a / `0` | `VERDICT: PASS` |

Arithmetic check on run 1 (the harness checks whole-process `gpu_union_ms`, startup uploads included, against total process wall time): `q1mtl` `gpu_union_ms = gpu_sum_ms = 165.35 ms <= 1864.8 ms` process wall (also below the `217.9 ms` timedemo span); `glmt` `gpu_union_ms = gpu_sum_ms = 231.65 ms <= 1220.4 ms` process wall (also below the `363.7 ms` timedemo span). Serialized timedemo FPS reflects `CPU + GPU + per-CB wait` in series rather than live pipelined FPS.

#### B. Paced 250 fps Playdemo (`--fps 250 --max-inflight 0`, 3 runs/arm, 3840x2160)

Both arms run with natural unthrottled pipelining at `cl_maxfps 250` (`4.00 ms` frame budget, `cl_independentPhysics 1`, `cl_physfps 77`, ~2,244 rendered frames over ~10 s). Because GPU utilization is ~19-24%, macOS downclocks the GPU into low-power P-states (so per-frame GPU milliseconds are higher than under full-load timedemo, while both arms see the same P-state regime). In paced mode, `q1mtl` divides `gpu_union_ms` by its shutdown frame count while `glmt` falls back to `cb_total` (which can only overstate `glmt`'s denominator if non-frame CBs occur, never inflating `q1mtl`'s lead). The ranges below do not overlap on either GPU metric, carrying the `GPU avg & p99 <= glmt` acceptance gate.

| Metric (3 runs/arm, 3840x2160, `cl_maxfps 250`) | `q1mtl` (median, range) | `glmt` (median, range) | Ratio (`q1mtl` vs `glmt`) |
|---|---|---|---|
| Steady FPS / Frame p99 | `250.0` / `4.02 ms` (`4.02..4.02`) | `250.0` / `4.04 ms` (`4.04..4.04`) | Parity (`250.0 fps`) |
| GPU busy/frame (`gpu_union_ms / frames`, all CBs) | `0.94 ms` (`0.89..0.95`) | `1.05 ms` (`1.01..1.05`) | `1.11x` lower GPU busy |
| GPU p99 (frame-count indexed) | `5.04 ms` (`4.60..5.17`) | `5.38 ms` (`5.29..5.43`) | `1.07x` lower GPU p99 |
| Metal `currentAllocatedSize` (startup peak / steady) | `303.9 / 175.9 MB` | `299.6 / 299.6 MB` | `41%` lower steady |
| `pso_after_frame1` / `flipread.py` held % / Errors | `0` / `0.0%` / `0` | n/a / n/a / `0` | `VERDICT: PASS` |

Arithmetic check on run 1: `q1mtl` `gpu_union_ms = 1989.1 ms` (`19.3%` of `10314.3 ms` wall, `1.8%` CB overlap); `glmt` `gpu_union_ms = 2356.1 ms` (`24.2%` of `9720.9 ms` wall, `3.2%` CB overlap).

### 2. Hot-Path Fixes Landed in `q1mtl/`

1. `q1m_device_ensure_finished()` previously committed empty `.cont` command buffers whenever untracked texture uploads ran while `activeCB` had no encoded work. Guarding flushes with `m->cbDirty` eliminates empty command-buffer commits during frame execution.
2. Per-draw `q1m_pipeline_get_{pso,dss,sampler}` allocated heap `NSData` keys and hashed into `NSMutableDictionary` on every draw/state call; replaced with flat open-addressed C hash tables (`CFTypeRef` under ARC, zero heap allocations on hit).
3. `MTL_InitialiseAliasModelBatches()` zeroed >512 KB per frame, `q1m_enter_batched_world_region()` zeroed all allocated world drawcall slots, `q1m_device_begin_frame()` formatted an `NSString` command-buffer label every frame, and `q1m_tex_blit_2d_bpp()` opened a separate `MTLBlitCommandEncoder` per lightmap/texture upload; all replaced with minimal counter/slot resets, static labels (`_Static_assert(Q1M_FRAME_SLOTS == 3)`), and a shared frame `activeBlitEncoder`.

### 3. Pixel Parity, High-FPS Caps, and 20x `vid_restart` (`MTL_DEBUG_LAYER=1`)

- **Pixel parity (`scripts/q1-metal.zsh parity q1mtl`, 1280x720):** `MAE = 0.1349 / 255`, `PSNR = 40.96 dB` (gate `>= 30 dB`), `Pearson r = 0.9993` (gate `>= 0.90`), `nonblack = 1.000`, `unique = 1462`, `0` Metal validation errors.
  - Disabled cvars in `parity_cfg` so both Classic GL1 (`glmt`) and Modern (`q1mtl`) render a deterministic static 3D scene: `vid_software_palette 0`, `vid_framebuffer 0`, `vid_hwgammacontrol 0`, `gl_gamma 1`, `gl_contrast 1`, `gl_outline 0`, `gl_powerupshells 0`, `gl_caustics 0`, `r_fastsky 1`, `r_fastturb 1`, `r_dynamic 0`, `r_lightflicker 0`, `r_explosiontype 0`, `r_drawparticles 0`, `r_drawhud 0`, `show_fps 0`, `showpause 0`, `scr_showram 0`, `scr_showturtle 0`, `crosshair 0`, `r_drawviewmodel 0`, `con_notifytime 0`.
  - This parity check therefore validates static BSP29 world geometry, lightmaps, alpha-tested grates (`{fence1`), brush submodels, MDL entities, and 3D sprites against `glmt`; HUD/console, dynamic lights (`r_dynamic 1`/`2`), shells, outlines, caustics, particles, and post-processing are verified separately by `shot`, `shot q1mtl`, and `feature-check`.
- **4K timedemo & `cl_maxfps 250/500/0` cap + `cl_independentPhysics`/`cl_physfps` config checks (`MTL_DEBUG_LAYER=1`, 3840x2160):** uncapped `597 frames 0.1s 5737.7 fps` (unserialized off-screen), `cl_maxfps 250 -> 250.0 fps`, `cl_maxfps 500 -> 500.0 fps`, `cl_maxfps 0 -> 3601.0 fps`, `cl_independentPhysics 1` and `cl_physfps 77` confirmed active in config, `pso_after_frame1 = 0`, `enc_per_frame = 1.00`, `flipread.py` `held = 0.0%`, `0` Metal validation errors.
- **20x `vid_restart` (`MTL_DEBUG_LAYER=1`):** `metallib` cached on all 20 restarts, `0` presenter threads leaked, steady `alloc_bytes` `min = 10,633,216` / `max = 10,633,216` (`drift = 0.00%`, gate `<= 5%`), `0` Metal validation errors.

### 4. Lightning and drawable acquisition (#279)

The 4K 60 Hz session on `b132397` had HUD and debug logging on. In second
485686 the trace has 308 swaps, 297 drawable requests and 281 positive flip
reports. Eleven swaps arrived during acquisition, with five waits over 5 ms
and a maximum of 12.068 ms. In second 485665 all three counts were 308.
Median time from the preceding swap to the request was 5 µs in both seconds.
The N duration ends before trace I/O. There was no C transition in the
retained trace. The old compositing throttle therefore cannot explain these
stalls. A shown frame counts a submitted present. Only F records carry a
positive presented time, and neither count measures physical monitor refresh.

In the 45 full windows at 308.0 fps, median GPU time was 1.03 ms below 30
draws/frame (13 windows) and 1.02 ms above 50 (five windows). The shutdown
`passes` count adds buffer start, screen start and scene callbacks. The actual
encoder count was 47,055 for 47,054 frames. No extra render pass needed removal.
The unified log attributes the 14:19:07 task-policy warning to CoreFoundation.
Neither launcher nor renderer calls `task_policy_set`, and the linked client
has no such import. The framework caller remains unknown.

The async presenter now waits on a render event for its selected frame on a
separate blit queue. Slot reuse waits for that slot's blit outside the mailbox
mutex. Without event support it keeps the ordered render queue. Presentation
callbacks wake the compositing condition before logging. Detection uses the
window's display period (slow above 2.2 periods, fast below 1.4). The layer
lifetime holds a latency-critical activity. These changes cannot force
WindowServer to return a drawable.

`scripts/q1-metal.zsh timedemo` on macOS adds `q1lg` to the synthetic checks.
The MVD sends three TE_LIGHTNING2 beams every 30 ms, gunshot particles and a
flickering blue entity for 25 of each 100 packets. It uses the fixture MDL as
bolt2, default model lightning and `r_dynamic 2`. A separate probe found that
the active radius changes with flicker, so even a stationary view can require
real work. Reuse requires identical visible surfaces, styles, scale, light
positions, radii, colors and cutoffs. The original sprite code already batches
quads and fans. This run exercises model lightning, without custom particle
shaft textures. The real trace lacks per-model IDs.

#### M5 Max, 3840×2160, headless

**Less draw and compute work. GPU time and fullscreen presentation remain
inconclusive.** Five release runs per arm and mode against `b132397`, AB/BA
alternating by round (18 cores, load 3.61). Both builds used the same generated
PAK and temporary test adapter. With dummy SDL video, replace the raw layer
in device init with a retained `[CAMetalLayer layer]` and clear `forceOff` to
exercise the real async thread without a window. Run `timedemo q1lg` at
`cl_maxfps 0` then `playdemo q1lg` at 308 with `cl_independentPhysics 1`,
`cl_physfps 0`, software palette on, gamma 1.5, contrast 1.3, sound off,
`Q1M_FLIP_TRACE` and `Q1M_STATS=100`. Validation ran separately.

Medians (min–max). Timing values in ms are means of complete 100-frame
windows after discarding the first, including means of window p99s.
Work counts use the entire run. Shown/dropped totals can exclude pending
frames at exit. Each uncapped run completed 597 timed frames, 600 swaps.

| Metric | 308 base | 308 change | Uncapped base | Uncapped change |
|---|---:|---:|---:|---:|
| Draws/frame | 60.20 | 25.24 | 57.96 | 23.19 |
| Alias draws/frame | 37.21 | 2.24 | 37.00 | 2.23 |
| Pass callbacks/frame | 3.00 | 3.00 | 3.00 | 3.00 |
| Lighting dispatches/frame | 1.00 | .477 (.475–.479) | .998 | .268 (.252–.365) |
| GPU mean | .770 (.715–.987) | .749 (.695–.776) | .374 (.246–.514) | .226 (.218–.352) |
| GPU p99 | 4.01 (2.84–5.76) | 3.43 (2.84–4.21) | .71 (.33–2.25) | .41 (.30–.65) |
| Submit mean | .151 (.150–.151) | .150 | .040 | .038 (.036–.040) |
| Frame p99 | 3.270 (3.268–3.272) | 3.270 (3.265–3.272) | 1.85 (.48–2.32) | 1.86 (.53–5.21) |
| Game fps | 308 | 308 | 5621 (4101–6193) | 6743 (3628–7240) |
| Shown | 1079 | 1079 | 20 (18–24) | 18 (17–27) |
| Dropped | 1687 | 1686 | 549 (525–573) | 519 (515–539) |
| Drawable wait mean | 7.015 (6.972–7.030) | 7.027 (6.986–7.041) | 7.57 (7.51–7.63) | 7.48 (7.42–7.69) |

For a separate pixel check, both scratch builds used the client's race-mode
beam roll (zero instead of a fresh random angle per segment), no particles
or flicker and a paused view at two seconds. The 4K images matched exactly
(MAE 0, correlation 1). Random roll also changed images between base runs.
The performance runs kept normal roll and effects.

The uncapped draws fell by exactly 20,860 over 600 frames while retaining
22,198 alias instances, 5,388 world and 1,195 sprite draws. All runs had
one encoder/frame, no late PSOs, no command buffer errors and no surviving
presenter threads. Pacing alone reproduces the large GPU timing gap with
the same scene. GPU clocks were not sampled. Command buffer elapsed times
can overlap, so adding them would overstate GPU utilization.

**No direct scanout in this test.** Both paced arms waited over 5 ms on
1,058–1,077 of 1,079 acquisitions and produced zero positive F records.
The detached layer recycled at about 120/s. A separate one-second CPU
sample with trace disabled found 434 samples inside `nextDrawable`, all of
those in `usleep` inside QuartzCore. Neither GPU nor drawable timing
shows a reliable improvement. Uncapped frame p99 was more variable with the separate
queue. For live acceptance, repeat the same fullscreen LG fight at 308 with
HUD and logging on. Compare S, N and positive F records in one-second bins
and check the HUD during sustained fire. A steady swap rate alone is insufficient.
An extra 20-restart probe creating a fresh detached layer per restart retained
drawable-sized allocations on both builds, with zero surviving threads.
Use the normal offscreen restart gate for renderer allocation drift and
repeat the windowed restart check below for actual layer lifetime.

## Slice Status

| Slice | Issue | Status | Notes |
|---|---|---|---|
| #1 Scaffold `RENDERER_OPTION_METAL`, seam patches, `mtl_null`, audits, CI | #47 | Merged | Patches `0010`–`0013`, `q1mtl/` scaffold (`mtl_null.c` + `mtl_main.m`), `scripts/q1-metal.zsh`, `scripts/test-q1-metal-source.zsh`, `.github/workflows/q1-metal.yml` (`linux` + `macos-26`). |
| #2 MSL shader library, `q1mtl.metallib`, `q1mtlshadercheck` | #48 | Merged | Complete `q1mtl_shared.h` with C/MSL `static_assert`s, 9 `.metal` files (23 entry points + `lighting_cs` + `gamma_inplace_fs` + FXAA 3.11), `mtl_shaders.{h,c}` manifest, build-time `q1mtl.metallib`, `q1mtlshadercheck.m`, `scripts/test-q1-metal-shaders.zsh`. |
| #3 Device, SDL Metal view, Retina, attachments, async DMA blit presenter, stats/flip-trace, readback, 20x `vid_restart` | #49 | Merged | `mtl_local.h`, `mtl_device.m`, `mtl_present.m`, `mtl_sdl.m`, `mtl_misc.m`; `q1-metal.zsh play|debug|shot|restart-test`; Linux + `macos-26` CI clear-color PNG, `Q1M_STATS`, `flipread.py`, and 20x `vid_restart` gates. |
| #4 Buffers, textures/samplers, state->PSO/DSS cache, 2D HUD/console/menu/charset/atlas, synthetic 2D fixture & `pngcheck` | #50 | Merged | `mtl_buffers.m`, `mtl_texture.m`, `mtl_state.m`, `mtl_pipeline.m`, `mtl_draw.m`, `tools/mkq1fixture.c`, `tools/pngcheck.c`; Linux `mtl_null` 2D draw/ring invariants + `macos-26` CI console/menu/clear PNG, `pso_after_frame1=0`, `ring_slot_bytes <= 4 MB/slot`, Metal validation (`MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1` with Paravirtual fallback). |
| #5 3D world rendering (brush models, texture arrays, lightmaps, luma/detail/caustics/turb/sky/fog/drawflat/alpha) + BSP29/MVD fixture | #51 | Merged | `mtl_texture_arrays.m`, `mtl_lightmaps.m`, `mtl_world.m`, `world.metal` `lightmap_only` + unindexed drawflat guard, OpenGL->Metal Z remap in `MTL_SetupGL`, 3D PSO precreation (`pso_after_frame1=0` across all fog & drawflat modes), `mkq1fixture` BSP29/MDL/SPR/MVD + skybox/caustic/detail TGAs, `Q1M_SYNTHETIC=1 scripts/q1-metal.zsh shot q1mtl` (Linux `mtl_null` 3D assertions + `macos-26` CI 8-mode isolated PNG region-probe suite). |
| #6 Entities (MDL/MD3 alias models, shells, outlines, viewmodel), 3D sprites/particles/coronas, and `r_dynamic 2` compute HW lighting | #52 | Merged | `mtl_aliasmodel.m`, `mtl_md3.m`, `mtl_sprite3d.m`, `mtl_lightmaps.m` `lighting_cs` compute pass (matches upstream GLM by lighting world surfaces only), `mtl_buffers.m` alias provoking-vertex rotation for `EZQ_ALIASMODEL_FLATSHADING`, `mtl_pipeline.m` alias/sprite/compute precreation (`pso_after_frame1=0`), `mtl_null.c` alias/sprite/compute invariants (`alias_max_calls <= 512`), `mkq1fixture` outward normals + `EF_BLUE` dlight/shell + frequent explosions, `pngcheck --max-mae`, manual `workflow_dispatch` CI workflow, and headless Darwin arm64 entity/outline/shell/sprite/particle/`r_dynamic 2` vs `r_dynamic 1` (`MAE <= 1/255`) probes. |
| #7 Framebuffers, post-processing (scale, 3D-only HUD, MSAA, HDR/tonemap, FXAA, world outlines), in-tile Apple Silicon gamma/contrast/polyblend, and screenshots | #53 | Merged | `mtl_framebuffer.m`, `mtl_post.m`, `mtl_misc.m` `vid_framebuffer_sshotmode` + `RGBA16Float` readback, Apple Silicon `gamma_inplace_fs` (`[[color(0)]]`, 1 render encoder per frame, fallback to `post_fs` via `Q1M_INPLACE_GAMMA=0` / `Q1M_FORCE_PRESENT_PASS=1`), memoryless 4x MSAA + `MTLStoreActionMultisampleResolve`, lazy stored world-normals MRT + stored depth for `gl_outline & 2`, `present_inplace` / `enc_per_frame` in `Q1M_STATS`, `scripts/q1-metal.zsh feature-check` (10-pass matrix + PNG/JPG/TGA decode checks), and `workflow_dispatch` CI integration. |
| #8 `QuakeMetal.app` bundle, compiled Game Mode launcher, FirstStart reuse, shared/pack/app modes, codesign & zero-leakage audits | #54 | Merged | `scripts/q1-metal.zsh` (`install`, `bundle-conf`, `bundle-window`, `source`, `use`, `check`, `stop`; `Q1M_BUNDLE=checkout|shared|pack|app`; distinct bundle ID `cz.jandrly.quakeonmac.ezquake.metal`; compiled read-only `glmt/host/applauncher.c` for Game Mode; `LSSupportsGameMode = true`; FirstStart reuse via `game=quake` with arm64-thinned `Sparkle.framework`; separate `work/q1-metal/game` seeded read-only from `work/q1/nquake`; shared `Application Support/Quakes on Mac/games/quake-metal`; `strip`, `codesign --verify --deep --strict`, `lipo -archs`, `otool -L`, `nm -m`, and zero build-host path audits across all binaries + `Info.plist`/`VERSION`, plus `launcher.conf`/`first-start.conf` in `shared`/`pack`/`app` modes), `scripts/test-q1-metal-bundle.zsh`, and `.github/workflows/q1-metal.yml` integration. |
| #9 4K & high-FPS performance tuning, A/B & pixel parity harness against `glmt`, timedemo CI, and live runbook | #55 | Merged | `scripts/q1-metal.zsh timedemo` & `parity`, `scripts/q1-metal-ab.zsh` (interleaved rotating-order 4K A/B + read-only `MTLCommandBuffer` probe + `flipread.py`), `scripts/test-q1-metal-ab.zsh`, `pngcheck` PSNR/Pearson correlation, `mkq1fixture` `svc_disconnect` end-of-demo packet, `q1mtl/` hot-path optimizations (flat open-addressed PSO/DSS/sampler hash tables, shared frame blit encoder for lightmap/texture uploads, elimination of per-frame 512 KB alias & multi-drawcall world memsets and per-frame `NSString` label formatting), `.github/workflows/q1-metal.yml` `timedemo` + A/B tests, and live play runbook / 30-minute soak plan. |
| #10 Steam depot 2310/2311 pipeline, `Quake Native` bundle/icon, launcher prefs, Pro Defaults/config import, redacted `collect-logs`, and handover wiring | #216 | Merged | `scripts/q1-metal.zsh`: renamed default bundle to `Quake Native` (`QuakeNative.app`, `app` dist `Quake Native.app`, `cz.jandrly.quakenative`, `pack` `cz.jandrly.quakenative.pack`, blocking all `cz.jandrly.quakeonmac*` collisions) and enabled Liquid Glass `release/quake/AppIcon.icon` (`Assets.car` + `AppIcon.icns`) in all Darwin bundle modes; Steam depot `2310/2311` resolution (`Steam.AppBundle` + flat + `Q1M_DEPOT_DIR`), case-insensitive `Id1/`/`rerelease/id1/`/root lookup, strict Quake `PACK` header + `maps/e2m1.bsp` + temp-file validation (`depot_state`, `depot_paks`, `depot_dir`, `depot_message`, `steam_app`), atomic `use depot [dir]` with `need_base`, byte progress, and `gpl_maps.pk3` handling; `prefs.conf` (`fps`, `metal_hud`, `skip_launcher`, `debug_logging`) + `pref`/`prefs`; `pro-defaults` (`qw/quakemetal-pro.cfg` with verified ezQuake 3.6.6 `smackdown` ruleset, physics/netcode, bright green enemy model `r_skincolormode "5"` + `r_enemyskincolor "0 255 0"`, visibility/view/mouse/anisotropy cvars + idempotent `autoexec.cfg` hook preserving personal binds/settings); `ezquake/configs` discovery, `import-config` (preserving original `.bak`), and `open-config`; redacted `collect-logs` zip (`/Users/<user>`, `PLAYER`, QW chat & infosecret/credential/token/IP stripping + leak check); `FirstStart` handover (`window FirstStart`, `env APPLAUNCHER_WINDOW=1`, `args-env Q1M_LAUNCH_ARGS`, `Q1M_FPS_IN_ARGS`, `MTL_HUD_ENABLED`, `Q1M_DEBUG`/`Q1M_STATS`, `daily-check`). Verified headless on Linux (source 25/0, shaders 159/0, bundle 183/0, ab 23/0) and macOS arm64 (source 24/0, shaders 159/0, bundle 187/0 incl. `actool` `AppIcon`, ab 23/0, plus live Darwin `collect-logs`). |
| #11 Quake Native 760pt Swift 6 launcher app (`app/games/q1native/`) with Steam depot `2310/2311` guide and bundle wiring | #217 | Complete | Dedicated 760pt two-column Swift 6 launcher (`Q1Theme.swift`, `Q1NativeUpdates.swift`, `Q1NativeOnboardingModel.swift`, `Q1NativeOnboardingViews.swift`, `Q1NativeMain.swift`, `build.zsh`, `test-handover.zsh`) reusing `app/kit/Sources/*.swift` and `glmt/host/applauncher_handover.h` read-only: 760x176 Q1 Steam hero + wordmark header, guided `download_depot 2310 2311` floating window (`Q1NativeWindowLevel`) + live `DispatchSourceFileSystemObject` & 0.5s `Q1NativeDepotWatcher` over both macOS Steam depot paths with case-insensitive `Id1` lookup, Quake `PACK` header + `maps/e2m1.bsp` + temp-file + 1.0s stability validation, `GAME FILES` (`Steam (macOS)`, conditional `Steam install`, `Existing Quake folder`, `nQuake Free (Shareware)`), `CONFIG` (`Open Folder`, `Pro Defaults`, `Import…`, detected config), `LAUNCH OPTIONS` (`154`/`231`/`308`/`Uncapped` FPS cap with 77 Hz independent physics hint, `Metal Performance HUD`, `Skip launcher on startup` + Option override `Q1NativeFastPath`, `Debug logging` passing `-condebug` in `Q1M_LAUNCH_ARGS` + `Q1M_STATS=1000` + `Q1M_FLIP_TRACE`, `Collect Logs…`), Sparkle footer/menu, `--render`, `--test-handover`, and `scripts/q1-metal.zsh` (`build_firststart`/`firststart_dir`/`put_firststart`) wiring with `game=quake-metal`. |
| #12 Server discovery, local KTX bots, competitive defaults and launcher cap | #259 | Complete | Live browser and bot checks on Linux and Apple Silicon, plus off-screen Metal captures on DM6 and Aerowalk. |
| #13 Release preparation | #260 | Complete | Clean restart logs, fresh Steam depot checks, multiview, launcher retries and a standalone release script. |

## Online and local play

New downloads load the competitive preset on first start. A local nQuake seed gets the preset in its copied `qw/autoexec.cfg`. For an existing installation, quit the game, choose **Pro Defaults** or run `scripts/q1-metal.zsh pro-defaults`, then relaunch. The command replaces `qw/quakemetal-pro.cfg`, backs up an existing autoexec before adding its hook, and preserves personal binds, sensitivity and identity. The hook reapplies the preset after your saved config on every start. Put overrides after the hook in `qw/autoexec.cfg`, or remove the hook to keep future in-game edits. The launcher applies `+cl_maxfps` after the saved config and autoexec. Uncapped sets it to 0 even with nQuake’s 308 fps setting.

- **Online** — Open the server browser or run `sb_sourcesupdate` for a full refresh. The preset marks the Europe and North America HTTPS lists and the three UDP masters. On macOS, oversized IPv4 socket addresses and out-of-range microsecond timeouts caused failed requests. The browser already pings over UDP. It needs no raw socket privileges. On an M5 Max the refreshed cache held 638 servers, with 619 ping replies. Counts vary with connectivity.
- **Local** — In Multiplayer → Create → Bot Match, select a map and skill, then Start Bot Match. The console command `botmatch` uses the same settings. It starts with DM6, Duel and one skill-5 bot. Press F5 with the standard bindings or enter `ready`. Other modes expose up to eight bots subject to server slots and mode limits. On a local KTX server with waypoints, use `removebot`, `botskill 9`, then `addbot` to replace an opponent. `addbot 12` gives the new opponent skill 12.
- **Lighting** — The blue patch near the Aerowalk pickup comes from `lits/aerowalk.lit` in `nquake.pk3`. Switching flashblend and powerup shells independently left it in place. The preset uses `gl_loadlitfiles 0`, which also disables other map color lighting. Set it to 1 and reload the map to restore those colors.
- **Live check** — After `build`, run `scripts/test-q1-metal-play.zsh` with internet access. It uses a temporary home and free nQuake install, checks the uncapped launch and lighting settings, requires a populated cache and UDP replies, and exercises the bot match and replacement commands off screen.

## Live Play Runbook & 30-Minute Soak Plan

Run these interactive checks on macOS before cutting over `QuakeNative.app` as the default Quake 1 path. All commands below leave `work/q1/` (`glmt`) untouched.

### 1. First Launch, Game Mode, and Direct Scanout Verification

1. Ensure game data is ready in `work/q1-metal/game` (`zsh scripts/q1-metal.zsh use free`, or `use steam` / `use folder <dir>` if you own `pak1.pak`).
2. Launch with the Metal Performance HUD enabled via `debug` (`play` leaves `MTL_HUD_ENABLED` off; `debug` forwards `MTL_HUD_ENABLED=1` and sets `MTL_DEBUG_LAYER=${Q1M_DEBUG_LAYER:-1}`, so pass `Q1M_DEBUG_LAYER=0` for unvalidated frame-time checks). Because Launch Services starts `.app` bundles with working directory `/`, pass an absolute path for `Q1M_FLIP_TRACE`:
   ```zsh
   Q1M_DEBUG_LAYER=0 Q1M_FLIP_TRACE="$PWD/work/logs/q1m-live-flip.trace" zsh scripts/q1-metal.zsh debug
   ```
3. Confirm in the macOS menu bar that **Game Mode** turns on for `QuakeNative.app` (requires the compiled `applauncher` executable and `LSSupportsGameMode = true` in `Contents/Info.plist`).
4. Confirm in the **Metal Performance HUD** (top-right overlay):
   - Presentation mode shows **Direct** (direct scanout on the fullscreen `CAMetalLayer`, not Composited).
   - Resolution reads native panel pixels (`3840x2160` on a 4K display, matching `r_mode` / `vid_usedesktopres 1`).
   - Frame time sits near `3.25 ms` at the default `cl_maxfps 308`, with zero shader-compilation hitches.

### 2. Retina Pointer Alignment and Raw Mouse Check

1. Open the menu (`Esc`) and move the cursor to all four corners of the 4K display. Confirm the pointer reaches the edges cleanly and clicks line up with menu entries (verifying Retina pixel-to-point scaling in patch `0013`).
2. Load a map (`map dm4` or `map start`) and test yaw/pitch turning with raw mouse input (`in_raw 1`). Confirm horizontal and vertical directions match normal Quake mouse orientation (no inverted pitch without `m_pitch < 0`) and smooth tracking with no 125 Hz stepping.
3. Open console (`~`) and confirm `vid_conwidth` / `vid_conheight` scale cleanly without tiny or clipped text.

### 3. Launcher FPS caps

Choose 154, 231 or 308 fps (2, 3 or 4 frames per 77 Hz tick) or Uncapped (0). The default is 308. Existing preferences of 125, 250 and 500 map to 154, 231 and 308 respectively on read. The launcher writes the new value when saving preferences.

Run `scripts/q1-metal.zsh pref fps 231` to save a choice, or `Q1M_FPS=154 scripts/q1-metal.zsh play` for one run. Check `cl_maxfps` in the console after startup. Leave independent physics enabled.

### 4. Flip-Trace Pacing Analysis (`flipread.py`)

After quitting a live session started with `Q1M_FLIP_TRACE="$PWD/work/logs/q1m-live-flip.trace"`, run:

```zsh
python3 glmt/tools/flipread.py --window 60 "$PWD/work/logs/q1m-live-flip.trace"
```

Expected healthy behavior:
- `Q1M_STATS` in `work/logs/q1-metal.log` reports `present_inplace > 0`, `present_post = 0` (unless MSAA/HDR/FXAA/scale != 1 is enabled), `enc_per_frame = 1.00`, `pso_after_frame1 = 0`, and steady `alloc` MB.
- `flipread.py` shows stable cadence at the display refresh rate with low `held` percentage and zero `late` bursts once past map load.

### 5. Windowed 20x `vid_restart` Check Before Cutover

Off-screen `scripts/q1-metal.zsh restart-test` exercises `SDL_VIDEODRIVER=dummy` without a live `CAMetalLayer` / `CVDisplayLink`. Before cutover, verify the real windowed/fullscreen `CAMetalLayer` path across 20 restarts:

```zsh
Q1M_STATS=100 zsh scripts/q1-metal.zsh play +set cl_confirmquit 0
```

Or run from the in-game console (`~`) on a loaded map (`map dm4`):
1. Record `alloc_bytes` and `presenter_threads` from `work/logs/q1-metal.log` after startup.
2. Run `vid_restart` 20 times in a row (or bind a temporary alias `alias vr5 "vid_restart; wait; vid_restart; wait; vid_restart; wait; vid_restart; wait; vid_restart"` and invoke it 4 times).
3. Quit and inspect `work/logs/q1-metal.log`:
   - Zero `q1mtl: command buffer error` or Metal validation warnings.
   - `presenter_threads=0` on final shutdown (and `<= 1` during active play).
   - `pso_after_frame1=0` across all 20 restarts (process-wide PSO cache reused, zero mid-frame stalls).
   - Final `alloc_bytes` stays within `+-5%` of the post-warmup steady baseline.

### 6. 30-Minute Live Soak Checklist

Play at least 30 minutes across 4v4 / FFA maps (for example `dm2`, `dm3`, `dm4`, `e1m2`, `aerowalk`) at 4K (`3840x2160`) with `Q1M_STATS=1000` and `Q1M_FLIP_TRACE` enabled, checking:

- [ ] **Frame pacing:** No visible hitches during rocket explosions, quad shells, teleporters, or scoreboard/console toggles; `pso_after_frame1=0` at exit.
- [ ] **Memory stability:** `alloc=` in `work/logs/q1-metal.log` remains flat between minute 5 and minute 30 (drift within `+-5%`).
- [ ] **Rendering parity:** Skybox/skydome, water/lava/slime/teleport warp, dynamic lights (`r_dynamic 1` and `r_dynamic 2`), alpha-tested grates (`{fence`), powerup shells, player outlines (`gl_outline 1`), and HUD/console text match `glmt` `ezQuake.app`.
- [ ] **Post-processing & screenshots:** Toggle `vid_software_palette 1` + `gl_gamma 0.7`, `vid_framebuffer 1` + `vid_framebuffer_multisample 4` + `vid_framebuffer_fxaa 2`, and capture PNG/JPG/TGA screenshots (`screenshot`) without stalls or corrupted output.
- [ ] **Window lifecycle:** Cmd+Tab / Space switch / fullscreen toggle / sleep-wake recovers cleanly without black frames or lost mouse capture.
- [ ] **Clean exit:** `quit` closes immediately with `presenter_threads=0` and zero hung background processes (`scripts/q1-metal.zsh status`).

### 7. Quake Native 1.1.0 release checklist

Sparkle feed architecture: `SUFeedURL` is fixed to `https://quake1.onmac.io/appcast.xml` rather than GitHub's single `releases/latest/download/appcast.xml` endpoint so Quake 1 never collides with Quake II, Quake III Arena, or Quake Live in the `jdrly/onmac-io` monorepo. Enclosures download from the per-game GitHub Release tag prefix `https://github.com/jdrly/onmac-io/releases/download/quake1-v1.1.0/` (`Quake-Native-1.1.0.dmg`). `scripts/release/quake-native.zsh` never pushes tags or creates GitHub Releases.

I refuse every mode except `--dry-run` until all [owner checks](../iwmtl/README.md#verification-and-owner-checks) have passed, and any Sparkle key other than the one in 1.0.0, because installed copies would reject the update.

Run all commands below from `games/quake/` on an idle Apple Silicon Mac (no games or Wine running):

- [ ] **Verify CI and local gates on `main`:** Confirm the `q1 gate` job of `Q1 Metal (q1mtl)` and an uncached [full suite](../../../CONTRIBUTING.md#ci) are green on the target `main` commit. Run `zsh scripts/q1-metal.zsh verify` on Linux and on an idle Apple Silicon Mac (covers source/isolation, shaders + `q1mtlshadercheck`, bundle, A/B harness, shots, feature-check including `cl_multiview 2`, timedemo, 20x `vid_restart`, Swift 6 previews, handover, and signed checkout install). Check the restart console for zero duplicate registrations and zero texture limit warnings.
- [ ] **Verify live Steam depot and play checks:** With Steam depot `2310/2311` downloaded, run `Q1M_DEPOT_DIR="/absolute/path/to/depot_2311" zsh scripts/test-q1-metal-play.zsh` (and without `Q1M_DEPOT_DIR` for nQuake shareware). Verify complete `ktx.pk3/server.cfg` archive paths, live server browser UDP replies, KTX bot match replacement, 1-second depot stability waiting, and the live play/soak checklist above.
- [ ] **Finish the owner checks:** Play what `zsh scripts/iw-metal.zsh owner` lists and record every result until it reports none pending.
- [ ] **Run offline release dry-run:**
  ```zsh
  zsh scripts/release/quake-native.zsh --dry-run
  ```
  Inspect `work/release/quake-native/1.1.0-dry-run/{Quake Native.app,Quake-Native-1.1.0.dmg,appcast.xml}`. This runs with an ad hoc signature and a throwaway Ed25519 key while verifying bundle metadata, empty entitlements, `Art` contents (`q1-background.jpg,q1-logo.png`), all bundled licenses (including `launcher-kit-MIT.txt`), `release/release-notes/1.1.0.md` embedding, zero host-path leakage, and `../shared/scripts/check-appcast.swift`. It mounts the DMG, compares the app in it with the audited one, and prints the size next to 1.0.0. `Q1M_PREBUILT=1` packages the engines, shaders and `app/.build` launcher that are already built, for a dry run only. Never distribute dry-run output.
- [ ] **Check release prerequisites on Mac:** Confirm a clean git working tree on the approved `main` commit (`git status --porcelain` empty), verify your Developer ID Application signing identity (`security find-identity -v -p codesigning`), confirm the Sparkle EdDSA public key is in Keychain (`../shared/.cache/sparkle-2.10.0/bin/generate_keys -p`) and its private key is backed up for future updates, confirm the `notarytool` keychain profile (`NOTARY_PROFILE`), and review `release/release-notes/1.1.0.md`, `README.md`, `ART.md`, and `../../LICENSING.md`.
- [ ] **Optional staged signing checks (separate output directories):**
  ```zsh
  IDENTITY="Developer ID Application: <Name> (<TeamID>)" \
    zsh scripts/release/quake-native.zsh --sign-only
  IDENTITY="Developer ID Application: <Name> (<TeamID>)" \
    zsh scripts/release/quake-native.zsh --no-notarize
  ```
  Outputs go to `work/release/quake-native/1.1.0-sign-only/` and `work/release/quake-native/1.1.0-no-notarize/`. (`Q1M_RELEASE_REPO` defaults to `jdrly/onmac-io`.)
- [ ] **Build, sign, notarize, staple, and verify the release candidate:**
  ```zsh
  IDENTITY="Developer ID Application: <Name> (<TeamID>)" \
    NOTARY_PROFILE="<notarytool-keychain-profile>" \
    zsh scripts/release/quake-native.zsh
  ```
  Confirm the script exits 0 and produces `work/release/quake-native/1.1.0/{Quake Native.app,Quake-Native-1.1.0.dmg,appcast.xml}` with:
  - `CFBundleShortVersionString` and `CFBundleVersion` equal to `1.1.0`, `CFBundleIdentifier` equal to `cz.jandrly.quakenative`, `LSMinimumSystemVersion` equal to `15.0`.
  - `SUFeedURL` equal to `https://quake1.onmac.io/appcast.xml` and `SUPublicEDKey` matching Keychain `generate_keys -p`.
  - Hardened Runtime signatures verified via `codesign --verify --deep --strict`, empty entitlements on `ezquake`, `ironwail`, `q1-sp`, `launch`, `FirstStart`, Sparkle's three executables, and `Quake Native.app`, and no other Mach-O file.
  - Apple notarization accepted, DMG stapled and validated (`xcrun stapler validate`), Gatekeeper checks passing on both DMG and `.app` (`spctl --assess`).
  - Bundled `Art` exact pair (`q1-background.jpg,q1-logo.png`), `Licenses/` complete (`ezQuake-GPL-2.0.txt`, `Ironwail-GPL-2.0.txt` and every Ironwail notice in `../../LICENSING.md`, `applauncher-LGPL-2.1.txt`, `launcher-kit-MIT.txt`, `SDL2-zlib.txt`, `Sparkle-LICENSE.txt`, `BarlowCondensed-OFL.txt`, `README.txt`), and zero host-path leakage (`../shared/scripts/check-bundle.zsh`).
  - `appcast.xml` verified by `../shared/scripts/check-appcast.swift`, pointing to `https://github.com/jdrly/onmac-io/releases/download/quake1-v1.1.0/Quake-Native-1.1.0.dmg` with embedded notes from `release/release-notes/1.1.0.md`.
- [ ] **Check the upgrade and rollback:** On a Mac or user account with 1.0.0 and QuakeWorld data, replace the app with the candidate, check that it starts QuakeWorld with the old settings, then import and play single player. Put 1.0.0 back and check that QuakeWorld still starts with the same settings, and that 1.1.0 finds single player again. CI does the same with generated data:
  ```zsh
  python3 -B tools/test-q1-upgrade.py <1.0.0 app> <1.1.0 app> work/q1-metal/bin/mkq1fixture
  ```
- [ ] **Tag and publish `quake1-v1.1.0` (only after explicit release approval):**
  ```zsh
  SHA=$(git rev-parse HEAD)
  git tag -a quake1-v1.1.0 "$SHA" -m "Quake Native 1.1.0"
  git push origin quake1-v1.1.0
  gh release create quake1-v1.1.0 \
    --repo jdrly/onmac-io \
    --draft \
    --target "$SHA" \
    --title "Quake Native 1.1.0" \
    --notes-file release/release-notes/1.1.0.md \
    work/release/quake-native/1.1.0/Quake-Native-1.1.0.dmg \
    work/release/quake-native/1.1.0/appcast.xml
  ```
  Review the draft release on GitHub and publish it. The site serves the `appcast.xml` of the newest `quake1-v*` release after its rebuild. Verify that `curl -fsSL https://quake1.onmac.io/appcast.xml` offers 1.1.0, compare the downloaded `Quake-Native-1.1.0.dmg` SHA-256 against `shasum -a 256 work/release/quake-native/1.1.0/Quake-Native-1.1.0.dmg`, and test first launch and update checks on a clean Apple Silicon Mac and the update from an installed 1.0.0.
