# Quake 1 on Native Metal (`q1mtl`)

Native Apple Silicon Metal renderer (`q1mtl/`, `RENDERER_OPTION_METAL`) inside pinned [`QW-Group/ezquake-source`](https://github.com/QW-Group/ezquake-source) 3.6.9 (`b2d448f2c5ac4be4ec40c03dcc9a018c1f837deb`, submodules `src/qwprot` `dd5165c1b702efeaee391b94f491cd1220018691` and `vcpkg` `65e691fcff8fbffe91a3cb7277074bd187b54779`).

`scripts/q1-metal.zsh fetch` applies `patches/ezquake/0003-vcpkg-without-speex.patch`, `0004-osx-raw-mouse.patch`, and `0005-zoom-cvars.patch`, then `patches/ezquake-metal/0010` to `0015`, and syncs `q1mtl/` into `work/q1-metal/src/ezquake/src/q1mtl/`. The A/B and parity harnesses only read the `glmt` build under `work/q1/`.

## Architecture

1. **Fourth renderer (`RENDERER_OPTION_METAL`):** mirrors ezQuake's modern renderer (`glm_*` data model: texture arrays, static VBO/IBO, UBO/storage buffers, not legacy `glBegin` immediate mode) behind ezQuake's own `renderer_api_t` (77 methods), `api_buffers_t` (19 functions), `hud_api_t` (7 functions), and `R_*` state functions.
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
   - 8 `.metal` files (`world.metal`, `alias.metal`, `sprite.metal`, `hud.metal`, `outline.metal`, `fxaa.metal`, `post.metal`, `lighting.metal`) and `q1_common.h` define the 18 entry points listed in `mtl_shaders.c`. `fxaa.metal` is included by `post.metal` and has no entry point of its own. `gamma_inplace_fs` blends in the tile through `[[color(0)]]`.
   - Compiled exclusively at build time on Darwin via `xcrun -sdk macosx metal -std=metal3.1 -O2 -Werror` -> `.air` -> `xcrun -sdk macosx metallib` -> `q1mtl.metallib` (copied into `Contents/Resources/q1mtl.metallib`), with zero runtime shader compilation (`newLibraryWithSource` forbidden).
   - Checked offline by `scripts/test-q1-metal-shaders.zsh` (Linux and macOS); on Darwin (headless Darwin run or manual `workflow_dispatch` on `nomac`), `xcrun metal`/`metallib` builds `q1mtl.metallib` and standalone `q1mtl/tools/q1mtlshadercheck.m` checks 100% manifest coverage, PSO & compute compilation across `BGRA8Unorm` / `RGBA16Float` / MSAA 1x & 4x / `Depth32Float_Stencil8` / MRT normals / function-constant matrix, and `MTLBufferBinding` reflection offset parity against C `offsetof()` (macOS MSL compilation and `q1mtlshadercheck` are not compiled or run locally on Linux; verified via manual `workflow_dispatch` or headless Darwin run).
5. **Backends (`q1mtl/`):**
   - Linux: `q1mtl/mtl_null.c` (`-Wall -Wextra -Werror`), a recording null backend implementing the complete renderer/buffer/HUD/3D world/alias/sprite3d/texture-array/lightmap/compute/framebuffer/post-processing/state/trace surface, 3-slot ring/offset simulation, `Q1M_RECORD` JSON draw/ring/PSO/3D/framebuffer/encoder invariants (`draws > 0`, `console_draws > 0`, `menu_draws > 0`, `world_draws > 0`, `sky_draws > 0`, `turb_draws > 0`, `alpha_draws > 0`, `bmodel_draws > 0`, `alias_draws > 0`, `alias_outline_draws > 0`, `alias_shell_draws > 0`, `alias_max_calls <= 512`, `sprite_draws > 0`, `lightmap_slices == 4`, `lightmap_dirty_uploads > 0`, `lightmap_compute_dispatches > 0`, `present_inplace` / `present_post` / `enc_per_frame` / `world_outline_draws` / `active_fb_textures`, `ring_violations=0`, `draw_violations=0`, `pso_after_frame1=0`), `Q1M_STATS`, `Q1M_FLIP_TRACE`, clear-color screenshot readback (respecting `vid_framebuffer_sshotmode`), and per-restart active resource baseline tracking.
   - macOS: `q1mtl/mtl_device.m` (forked from Quake Live's `renderermtl/mtl_device.m` at `68ba090`), `q1mtl/mtl_present.m` (forked from `renderermtl/mtl_present.m` at `68ba090`), `q1mtl/mtl_sdl.m`, `q1mtl/mtl_misc.m`, `q1mtl/mtl_buffers.m`, `q1mtl/mtl_texture.m`, `q1mtl/mtl_texture_arrays.m`, `q1mtl/mtl_lightmaps.m`, `q1mtl/mtl_state.m`, `q1mtl/mtl_pipeline.m`, `q1mtl/mtl_world.m`, `q1mtl/mtl_aliasmodel.m`, `q1mtl/mtl_md3.m`, `q1mtl/mtl_sprite3d.m`, `q1mtl/mtl_draw.m`, `q1mtl/mtl_framebuffer.m`, `q1mtl/mtl_post.m`, `q1mtl/mtl_main.m` (`-fobjc-arc -Wall -Wextra -Werror`, linking `Metal`, `QuartzCore`, `CoreVideo`, `CoreGraphics`; `.m` files are not compiled or run locally on Linux and are verified via manual `workflow_dispatch` or headless Darwin run):
     - Device & presentation: uncapped `[dev newCommandQueue]`, prebuilt `q1mtl.metallib` loader cached across `vid_restart` (zero `newLibraryWithSource:`), 3-slot `dispatch_semaphore` + off-screen `BGRA8Unorm` color ring + `MTLStorageModeMemoryless` `Depth32Float_Stencil8` (Private fallback when not `MTLGPUFamilyApple1` or `Q1M_MEMORYLESS_DEPTH=0`), `CAMetalLayer` (`framebufferOnly = NO`, `maximumDrawableCount = 3`), dedicated `QOS_CLASS_USER_INTERACTIVE` DMA blit-only async presenter (`Q1M_PRESENT=async|tear|mailbox|wait`, `Q1M_ONE_ON_ITS_WAY`, `CVDisplayLink` cleanly stopped/released on shutdown, skipped-frame guard so map loads never flash clear color), `Q1M_STATS`, `Q1M_FLIP_TRACE` byte-compatible with `../shared/applauncher/flipread.py`, GPU blit screenshot readback (BGRA8 -> RGB bottom-up), and leak-free `vid_restart` / `vid_reload` lifecycle.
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

# Static MSL manifest, function-constant, and C11 layout audit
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
`git diff --no-renames --name-only origin/main...HEAD -- . ../shared`.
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

## Audits Run Automatically During `build`

- **Linkage:** `ldd` (Linux: zero `libGL`, `libEGL`, `libGLES`, `libvulkan`, `libglmt`) or `otool -L` (macOS: links `Metal.framework` and `QuartzCore.framework`; zero `OpenGL.framework`, `libGL`, `MoltenVK`, `libvulkan`, `libglmt`).
- **Symbols:** `nm` on all compiled ezQuake + `q1mtl` object files (`*.o`) verifies zero `SDL_GL_*`, `SDL_Vulkan_*`, `gl[A-Z]`, `GL_[A-Z]`, `GLM_`, `GLC_`, `CGL`, `NSOpenGL`, `vk[A-Z]`, `VK_`, `glmt`, or `newLibraryWithSource` symbols (only lowercase `gl_*` cvars and the neutral shared `glConfig` data struct are allowed); `nm -u` and `nm` / `nm -m` on the final binary verify zero undefined or linked OpenGL/Vulkan/`glmt`/`newLibraryWithSource` symbols, and `SDL_config.h` verifies `SDL_VIDEO_OPENGL` and `SDL_VIDEO_VULKAN` are undefined (static `libSDL2.a` retains unconfigured `SDL_dynapi` `SDL_GL_*` ABI stubs that return `SDL_Unsupported()` and are never referenced by any ezQuake/`q1mtl` object).
- **Depfiles and compile commands:** `ninja -t deps` verifies zero `OpenGL.framework`, `/GL/`, `SDL_opengl`, `vulkan`, `MoltenVK`, or `glmt` headers; `ninja -t commands` verifies zero `gl_*.c`, `glc_*.c`, `glm_*.c`, or `vid_common_gl.c` files compiled.
- **Shaders (macOS):** `q1mtl.metallib` is built with `-std=metal3.1 -O2 -Werror`, `q1mtlshadercheck` checks 100% of manifest entry points, PSO/compute compilation across formats and function constants, and buffer reflection offset parity, and `nm -m` confirms zero `newLibraryWithSource` references (verified via manual `workflow_dispatch` or headless Darwin run; not compiled or run locally on Linux).

## Benchmark and parity method

- **A/B:** `scripts/q1-metal-ab.zsh` alternates which arm goes first in each round. The same read-only `MTLCommandBuffer` probe runs in both arms. GPU busy time per frame is the merged union of all command buffer intervals divided by the frame count, so overlapping buffers are not counted twice.
- **Drained runs:** `--max-inflight 1` makes both arms wait for each command buffer, so the timedemo clock includes the last frame's GPU work. Read its fps as serialized throughput.
- **Paced runs:** `--fps 250 --max-inflight 0` keeps natural pipelining. The GPU clocks down at this load, so compare the arms with each other and not with drained runs.
- **Parity:** `parity q1mtl` turns off lighting effects, particles, outlines, shells, caustics, post-processing and the HUD on both renderers. It compares static world geometry, lightmaps, alpha-tested surfaces, brush submodels, models and sprites. `shot`, `shot q1mtl` and `feature-check` cover the rest.
- **Lightning:** On macOS `timedemo` adds `q1lg`, which sends three `TE_LIGHTNING2` beams every 30 ms, gunshot particles and a flickering blue entity with `r_dynamic 2`.

The async presenter waits on a render event for its selected frame on a separate blit queue. Slot reuse waits for that slot's blit outside the mailbox mutex. Without event support it keeps the ordered render queue. This cannot force WindowServer to return a drawable.

## Online and local play

New downloads load the competitive preset on first start. A local nQuake seed gets the preset in its copied `qw/autoexec.cfg`. For an existing installation, quit the game, choose **Pro Defaults** or run `scripts/q1-metal.zsh pro-defaults`, then relaunch. The command replaces `qw/quakemetal-pro.cfg`, backs up an existing autoexec before adding its hook, and preserves personal binds, sensitivity and identity. The hook reapplies the preset after your saved config on every start. Put overrides after the hook in `qw/autoexec.cfg`, or remove the hook to keep future in-game edits. The launcher applies `+cl_maxfps` after the saved config and autoexec. Uncapped sets it to 0 even with nQuake's 308 fps setting.

- **Online**: Open the server browser or run `sb_sourcesupdate` for a full refresh. The preset marks the Europe and North America HTTPS lists and the three UDP masters. On macOS, oversized IPv4 socket addresses and out-of-range microsecond timeouts caused failed requests. The browser already pings over UDP. It needs no raw socket privileges. On an M5 Max the refreshed cache held 638 servers, with 619 ping replies. Counts vary with connectivity.
- **Local**: In Multiplayer → Create → Bot Match, select a map and skill, then Start Bot Match. The console command `botmatch` uses the same settings. It starts with DM6, Duel and one skill-5 bot. Press F5 with the standard bindings or enter `ready`. Other modes expose up to eight bots subject to server slots and mode limits. On a local KTX server with waypoints, use `removebot`, `botskill 9`, then `addbot` to replace an opponent. `addbot 12` gives the new opponent skill 12.
- **Lighting**: The blue patch near the Aerowalk pickup comes from `lits/aerowalk.lit` in `nquake.pk3`. Switching flashblend and powerup shells independently left it in place. The preset uses `gl_loadlitfiles 0`, which also disables other map color lighting. Set it to 1 and reload the map to restore those colors.
- **Live check**: After `build`, run `scripts/test-q1-metal-play.zsh` with internet access. It uses a temporary home and free nQuake install, checks the uncapped launch and lighting settings, requires a populated cache and UDP replies, and exercises the bot match and replacement commands off screen.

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
python3 ../shared/applauncher/flipread.py --window 60 "$PWD/work/logs/q1m-live-flip.trace"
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
