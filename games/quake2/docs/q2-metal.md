# Quake II on Native Metal (`q2-metal`)

Native Apple Silicon Metal renderer (`USE_METAL=1`) inside [Q2PRO](https://github.com/q2pro/q2pro) (pinned r3834 commit `601a8df8433b0c50dbbe37c0716c3793fff140a7`) on branch `quake/q2-metal`.

The working `glmt` native Quake II track (`scripts/q2.zsh`, `patches/q2pro/`, `docs/games/q2.md`, `glmt/`, `work/q2/`) and the Quake Live Metal track (`renderermtl/`, `scripts/ql-metal.zsh`) remain completely untouched.

## Approved Architecture & Decisions

1. **Renderer seam (`src/refresh/gl.h` -> `metal/q2m_gl.h`):** Q2PRO's own `GL_*` state and tesselator contract is preserved as plain C (`GLfloat`/`GLuint`/`GLint`/`GLsizei`/`GLenum`, `uint32_t` handles), with a 4-line `#if USE_METAL` include switch in `src/refresh/gl.h`. Zero OpenGL headers, zero `qgl*` functions, and zero `GL_<ENUM>` constants exist in `q2mtl/` or any `USE_METAL=1` code path.
2. **File reuse tiers:**
   - **Tier A (byte-identical upstream `src/refresh/`):** `images.c`, `hq2x.c`, `world.c` (`images.h`, `jsmn.h`).
   - **Tier B (upstream + `patches/q2pro-metal/0003-refresh-metal-hooks.patch`, 22 call sites wrapped in `#if USE_METAL ... #else ... #endif`):** `sky.c`, `draw.c`, `surf.c`, `models.c`.
   - **Tier C (forked into `q2mtl/`, synced into `$Q2M_SRC/src/refresh/metal/` with `rsync --delete` + `.q2m-overlay-stamp`):** `q2m_state.c`, `q2m_tess.c`, `q2m_texture.c`, `q2m_main.c`, `q2m_mesh.c`. Each fork records its upstream file, pinned commit, and SHA-256 (verified by `scripts/check-q2m-forks.zsh`).
   - **Tier D (dropped, never compiled or included):** `qgl.c`, `shader.c`, `legacy.c`, `arbfp.h`, `qgl.h`, `debug.c`.
3. **Record, then encode (`q2m_cmdlist.c`):** Draws (`q2m_cmd_t`, 64 bytes), uniforms (`glUniformBlock_t`, 384 bytes, `_Static_assert`-checked), and per-segment hoisted dynamic texture uploads (`q2m_tex_update`) record into a growing per-frame ring buffer (4 MB -> 32 MB, 4-byte vertex/index align, 256-byte uniform align), enabling one render encoder per pass segment (`FRAME`, `SCENE`, `SCENE_BLOOM`, `QUARTER_0`, `QUARTER_1`) and `MTLStorageModeMemoryless` depth/stencil on Apple Silicon.
4. **Prebuilt MSL library (`q2pro.metallib`, zero runtime compilation):** All Q2PRO GLSL shaders are ported to MSL 3.1 (`q2mtl/shaders/q2m_common.h`, `q2m_world.metal`, `q2m_util.metal`) and compiled at build time via `xcrun -sdk macosx metal -std=metal3.1 -O2 -Werror` + `xcrun -sdk macosx metallib`. `newLibraryWithSource` never appears anywhere in the codebase or binary.
5. **Zero OpenGL / `glmt` / Vulkan / MoltenVK:** SDL2 `2.32.10` is built static with `-DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF` (+ `-DSDL_METAL=ON` on Darwin, `-DSDL_X11=OFF -DSDL_WAYLAND=OFF` on Linux). `vid_ref` is `CVAR_ROM` `"metal"`, `gl_shaders` is `CVAR_ROM` `"1"`, `gl_texturebits` is forced to `32`, and `vid_hwgamma` defaults to `"1"` (routing `gammatable` to Metal tile gamma without calling `SDL_SetWindowGammaRamp`). Note: static `libSDL2.a` retains SDL2's internal `SDL_GL_*` error-returning stub symbols from `SDL_video.c`/`SDL_dynapi.c` even with `-DSDL_OPENGL=OFF`; `audit` verifies zero `qgl`/`gl[A-Z]`/`CGL`/`NSOpenGL`/`glmt`/`vk[A-Z]` symbols across the entire linked binary and zero `SDL_GL_*` references across all undefined imports and compiled `q2pro`/`q2mtl` object files.
6. **Known visual/platform notes:**
   - **Celshading (`gl_celshading`, default `0`):** Metal has no wide lines; `q2m_mesh.c` renders an inverted hull (`GLS_MESH_SHELL`, front-face culling, black blend).
   - **Sprites (`GL_DrawSpriteModel`):** Uses `VA_EFFECT` (carries per-vertex alpha color) so every `!fc_replace` draw supplies a colour attribute without OpenGL constant-attribute state (`glVertexAttrib4f`).
   - **MD2/MD3 normals (`q2m_vs_md2`):** `models.c` packs 2-byte `(lat, lng)` spherical angles into `maliasvert_t.norm[2]` (read as `Short4.w`, covering both MD2 and MD3's full 65,536 normal space), so `q2m_get_normal()` ports Q2PRO `shader.c`'s `get_normal()` directly using `sin`/`cos` without an extra vertex buffer.
   - **Gaussian blur (`q2m_fs_main`):** `GL_UpdateBlur()` matches upstream Q2PRO `shader.c` (`exp(-i^2 / sigma^2)`, radius `min(int(2 * sigma + 0.5), 50)`) and populates symmetric positive-offset bilinear-combined taps (`offsets[0] = 0`, `offsets[1..n-1] > 0`) in `Q2MBlurParams` (`buffer(5)`, 412 bytes); `q2m_blur_gauss()` samples center + symmetric `+/- dir * off[i]` pairs so changing `gl_bloom_sigma` never recompiles shaders.

## MSL Shaders & Variant Manifest

### Entry Points in `q2pro.metallib` (8)

| Entry Point | Source | Stage | Purpose / Inputs |
|---|---|---|---|
| `q2m_vs_generic` | `q2m_world.metal` | Vertex | 2D, 3D world, sky, sprites, effects, null models, occlusion, post-process; `Q2MUniforms` at `buffer(4)` |
| `q2m_vs_md2` | `q2m_world.metal` | Vertex | MD2/MD3 GPU lerp (`Short4` new/old + `get_normal` + `shadedot`); `Q2MUniforms` at `buffer(4)` |
| `q2m_vs_md5` | `q2m_world.metal` | Vertex | MD5 skeletal skinning; `Q2MUniforms` `buffer(4)`, joints `buffer(5)`, weights `buffer(6)`, jointnums `buffer(7)` |
| `q2m_fs_main` | `q2m_world.metal` | Fragment | World, sky, mesh, effects, 2D, blur, bloom MRT (`[[color(1), function_constant(fc_bloom_gen)]]`), fog (`in.position.z * in.clip_w`); `texture(0..2)` 2D + `texture(3)` cube + `sampler(0..3)`, `Q2MUniforms` `buffer(4)`, `Q2MBlurParams` `buffer(5)` |
| `q2m_vs_fullscreen` | `q2m_util.metal` | Vertex | `[[vertex_id]]` fullscreen triangle (`z = 1.0` for depth clear), zero vertex buffers |
| `q2m_fs_tile_gamma` | `q2m_util.metal` | Fragment | Apple Silicon in-place tile gamma (`float4 src [[color(0)]]`, 256-float LUT at `buffer(6)`) |
| `q2m_fs_gamma_fallback` | `q2m_util.metal` | Fragment | Separate-pass gamma fallback for `Q2M_INPLACE_GAMMA=0`, non-Apple1 GPUs, or `gl_multisamples > 1` (`texture(0)`, `sampler(0)`, 256-float LUT at `buffer(6)`) |
| `q2m_fs_clear` | `q2m_util.metal` | Fragment | Mid-pass clear quad (`constant float4 &rgba [[buffer(6)]]`, optional `[[color(1), function_constant(fc_clear_bloom)]]` zero-clear on `SCENE_BLOOM`) |

### Function Constants (`q2m_common.h` / `q2m_variants.h`)

| Index | MSL Constant | `q2m_variants.h` | Q2PRO `GLS_*` Bit |
|---:|---|---|---|
| 0 | `fc_alphatest` | `Q2M_FC_ALPHATEST` | `GLS_ALPHATEST_ENABLE` (bit 6) |
| 1 | `fc_replace` | `Q2M_FC_REPLACE` | `GLS_TEXTURE_REPLACE` (bit 7) |
| 2 | `fc_scroll` | `Q2M_FC_SCROLL` | `GLS_SCROLL_ENABLE` (bit 8) |
| 3 | `fc_lightmap` | `Q2M_FC_LIGHTMAP` | `GLS_LIGHTMAP_ENABLE` (bit 9) |
| 4 | `fc_warp` | `Q2M_FC_WARP` | `GLS_WARP_ENABLE` (bit 10) |
| 5 | `fc_intensity` | `Q2M_FC_INTENSITY` | `GLS_INTENSITY_ENABLE` (bit 11) |
| 6 | `fc_glowmap` | `Q2M_FC_GLOWMAP` | `GLS_GLOWMAP_ENABLE` (bit 12) |
| 7 | `fc_classic_sky` | `Q2M_FC_CLASSIC_SKY` | `GLS_CLASSIC_SKY` (bit 13) |
| 8 | `fc_default_sky` | `Q2M_FC_DEFAULT_SKY` | `GLS_DEFAULT_SKY` (bit 14) |
| 9 | `fc_default_flare` | `Q2M_FC_DEFAULT_FLARE` | `GLS_DEFAULT_FLARE` (bit 15) |
| 10 | `fc_mesh_lerp` | `Q2M_FC_MESH_LERP` | `GLS_MESH_LERP` (bit 18) |
| 11 | `fc_mesh_shell` | `Q2M_FC_MESH_SHELL` | `GLS_MESH_SHELL` (bit 19) |
| 12 | `fc_mesh_shade` | `Q2M_FC_MESH_SHADE` | `GLS_MESH_SHADE` (bit 20) |
| 13 | `fc_fog_global` | `Q2M_FC_FOG_GLOBAL` | `GLS_FOG_GLOBAL` (bit 26) |
| 14 | `fc_fog_height` | `Q2M_FC_FOG_HEIGHT` | `GLS_FOG_HEIGHT` (bit 27) |
| 15 | `fc_fog_sky` | `Q2M_FC_FOG_SKY` | `GLS_FOG_SKY` (bit 28) |
| 16 | `fc_bloom_gen` | `Q2M_FC_BLOOM_GEN` | `GLS_BLOOM_GENERATE` (bit 29) |
| 17 | `fc_bloom_out` | `Q2M_FC_BLOOM_OUT` | `GLS_BLOOM_OUTPUT` (bit 30) |
| 18 | `fc_bloom_shell` | `Q2M_FC_BLOOM_SHELL` | `GLS_BLOOM_SHELL` (bit 31) |
| 19 | `fc_blur_gauss` | `Q2M_FC_BLUR_GAUSS` | `GLS_BLUR_GAUSS` (bit 32) |
| 20 | `fc_blur_box` | `Q2M_FC_BLUR_BOX` | `GLS_BLUR_BOX` (bit 33) |

CPU-only / non-constant bits in `GLS_SHADER_MASK`: `GLS_MESH_MD2` (16, selects `q2m_vs_md2`), `GLS_MESH_MD5` (17, selects `q2m_vs_md5`), `GLS_SHADE_SMOOTH` (21, legacy-only, masked out), and `GLS_SCROLL_X/Y/FLIP/SLOW` (22–25, evaluated on CPU in `GL_ScrollPos`).

### 3-Tier Reachable PSO Counts (`q2m_variants_enumerate`)

- **Core (`fog=0, bloom=0`):** 166 unique PSOs (includes `Q2M_FS_GAMMA_FALLBACK` on `Q2M_TGT_PRESENT`)
- **Core + Fog (`fog=1, bloom=0`):** 592 unique PSOs
- **Core + Bloom/Post (`fog=0, bloom=1`):** 496 unique PSOs
- **All tiers (`fog=1, bloom=1`):** 1,780 unique PSOs per sample count (3,560 checked across `samples ∈ {1, 4}` in `q2mshadercheck`)

## Metal Device, Presenter & Lifecycle (Slice #3)

- **Process-wide Metal core (`q2m_device.m`):** `MTLCreateSystemDefaultDevice()`, uncapped `[dev newCommandQueue]` (never `newCommandQueueWithMaxCommandBufferCount:`), prebuilt `q2pro.metallib` loader (`Q2M_METALLIB`, bundle `Contents/Resources/q2pro.metallib`, next to executable) with `q2m: metallib loaded ms=... cached=0|1` telemetry, and a process-wide PSO cache retained across `vid_restart`.
- **`CAMetalLayer` & off-screen ring:** `layer.framebufferOnly = NO`, `layer.pixelFormat = MTLPixelFormatBGRA8Unorm`, `layer.maximumDrawableCount = 3`, `layer.presentsWithTransaction = NO`. Triple-buffered `frameColor[3]` (`MTLStorageModePrivate`, `RenderTarget | ShaderRead`), `Depth32Float_Stencil8` (`MTLStorageModeMemoryless` on `MTLGPUFamilyApple1`, `Private` fallback, `Q2M_MEMORYLESS_DEPTH=0` override), and 3-slot `dispatch_semaphore` so the game thread never blocks on presentation.
- **Async DMA-blit presenter (`q2m_present.m`):** dedicated `QOS_CLASS_USER_INTERACTIVE` thread (`q2m present`) encoding only `MTLBlitCommandEncoder copyFromTexture:toTexture:drawable.texture` into `CAMetalDrawable` (never holding a drawable across a render pass; skips cleanly on dimension mismatch). Supports `Q2M_PRESENT=async|tear|mailbox|wait` (`gl_swapinterval >= 1` forces vsync), `Q2M_ONE_ON_ITS_WAY` composited pacing (`> 15 ms` x3 -> `C 1`, `< 10 ms` x12 -> `C 0`), `CVDisplayLink`, `Q2M_STATS=N`, and `Q2M_FLIP_TRACE=path` (`L`/`S`/`W`/`N`/`F`/`C` byte-compatible with `glmt/tools/flipread.py`). Matches `renderermtl/mtl_present.m`: `asyncLock` is held across the presenter's blit command buffer commit (sub-millisecond) and never across `nextDrawable`.
- **Resources & readback (`q2m_resources.m`):** texture/buffer handle tables, per-slot shared frame ring (4 MB -> 32 MB), deferred release list keyed by frame serial, and `q2m_read_pixels` (waits last game CB, blits to shared staging buffer, converts BGRA->RGB(A) with 4-byte row alignment and bottom-up row order for `images.c`; `x, y` origin is top-left in Metal texture coordinates).
- **`vid_restart` shutdown order:** (1) `q2m_present_stop()` (`pthread_join`), (2) stop/release `CVDisplayLink`, (3) commit open frame and `waitUntilCompleted` on last game & present CBs, (4) drain deferred-release list, (5) release session attachments/textures/buffers/ring, (6) retain process-wide `MTLDevice`, queue, metallib, and PSO cache, (7) `vid->shutdown()` (`SDL_Metal_DestroyView`, then `SDL_DestroyWindow`). Emits `q2m: shutdown complete threads=0 alloc=<currentAllocatedSize>`.

## Pipelines, Samplers, Hoisted Uploads & 2D Rendering (Slice #4)

- **Pipeline, DSS & Sampler caches (`q2m_pipeline.m`):** process-wide open-addressing hash tables keyed by 8-byte packed `q2m_pso_key_t` (PSOs), specialized `MTLFunction` keys, and packed `q2m_sampler_t` (samplers, `max_aniso 1..16`), plus prebuilt DSS states (`{test, write} x {stencil off, shadow}` = 8 + depth/stencil/depth+stencil clear states). Core tier (165 PSOs) is created synchronously in `R_Init` (`q2m: pso core=165 ms=173.34` cold, `ms=0.01` cached across `vid_restart` on `macos-26` Apple Paravirtual GPU); runtime misses log `q2m: pso miss <key>` and increment `pso_after_frame1`.
- **Segment encoder (`q2m_encode.m`):** validates each recorded frame via `q2m_cmd_validate_frame`, hoists every segment's `q2m_tex_update` blits into a single `MTLBlitCommandEncoder` before the segment's single `MTLRenderCommandEncoder`, lazily binds PSO/DSS/raster/textures/samplers and advances uniform/vertex ring offsets via `setVertexBufferOffset:` / `setFragmentBufferOffset:`, encodes mid-segment clears via `q2m_vs_fullscreen` + `q2m_fs_clear` / clear DSS, and applies top-left scissor (`R_SetClipRect`).
- **Full resource manager (`q2m_resources.m`):** static textures (`MTLStorageModeShared | MTLHazardTrackingModeUntracked`, `ShaderRead`, CPU mipmaps via Q2PRO `IMG_MipMap`, `replaceRegion`), dynamic textures (`MTLStorageModePrivate | MTLHazardTrackingModeTracked`, updated via hoisted blits in-frame or immediate blit CB off-frame: lightmaps, scrap, `TEXNUM_RAW`), static buffers (`Shared | Untracked`), sampler-only swaps (`q2m_tex_set_sampler` never re-uploads textures), and `frameSerial + 1` deferred release so resources freed mid-recording outlive the pending command buffer.

## 3D World Rendering & Fog Tier (Slice #5)

- **World VBO & lightmap telemetry:** `q2m_set_world_info(world_vbo, lightmap_pages)` reports active static world VBO and allocated lightmap pages in both `q2m: stats` and `q2m: shutdown complete` across null and Metal backends; `q2m_tex_mark_lightmap` distinguishes lightmap pages from other dynamic textures (`TEXNUM_SCRAP`, `TEXNUM_RAW`) so `upload_after_use_other` strictly validates hoisted uploads on Metal as well as Linux null.
- **Async fog-tier PSO pre-creation (`q2m_main.c`, `q2m_pipeline.m`):** `R_EndRegistration` dispatches fog-tier PSO pre-creation asynchronously (`newRenderPipelineStateWithDescriptor:completionHandler:`, tracked by `dispatch_group_t`) whenever `gl_fog > 0`. On any runtime PSO cache miss while async compiles are in flight, `q2m_pipeline_get_pso` drains the group (`q2m_pso_wait_async`) and re-checks the table before compiling synchronously, preventing duplicate compiles and false `pso_after_frame1` misses on both real fog maps and `q2m_test_fog`; `q2m_device_shutdown` also drains pending async PSO compiles cleanly.
- **Cubemap sky staging (`q2m_texture.c`):** `GL_UploadSkyboxSide` resets its 6-face staging mask after committing `TEXNUM_CUBEMAP_DEFAULT` so subsequent skyboxes of matching dimensions upload once.
- **3D world smoke & off-screen map checks:** `q2m_smoke` adds 5 `VA_3D` static-VBO scenes (lightmap modulate, 6-face cubemap direction, depth `LEQUAL` + depth write mask, back-face culling + CW/CCW winding, UV scroll = 16 scenes total); `scripts/q2-metal.zsh` adds `shot <map> [WxH]` and `fog-check [map] [WxH]`.

## Entities, Meshes & Effects (Slice #6)

- **MD2/MD3 alias models (`q2m_mesh.c`, `q2m_encode.m`):** Always GPU-lerped from static untracked buffers (`Q2M_LAYOUT_MD2_STATIC` / `Q2M_LAYOUT_MD2_LERP` with frame-offset `Short4` streams). Because Q2PRO's `models.c` already expands MD2 `lightnormalindex` via `gl_static.latlngtab` into 2-byte `(lat, lng)` angles in `maliasvert_t.norm[2]` (covering both MD2 and MD3's full 65,536 normal space), `q2m_vs_md2` decodes them with `sin`/`cos` in `q2m_get_normal()` rather than binding a 256-entry `latlngtab` at vertex `buffer(5)` (which is used for MD5 joints). Supports shells (`RF_SHELL_*`, `POWERSUIT_SCALE`, `WEAPONSHELL_SCALE`), dot shading (`gl_dotshading`), translucent depth pre-fill (`wmask=0`, `fs=NONE`), `RF_DEPTHHACK` viewport depth range `[0, 0.25]`, and `RF_WEAPONMODEL` FOV + left-hand mirroring (`info_hand 1` / `cl_gun 3` -> `MTLWindingCounterClockwise`).
- **Stencil shadows (`gl_shadows`) & telemetry:** Projected shadows use `Q2M_DSS_SHADOW` (`MTLCompareFunctionEqual` ref `0`, `MTLStencilOperationIncrementClamp`), depth bias `-2.0` / slope `-1.0`, and mid-pass stencil clearing in `GL_Setup3D`. `q2m_cmd_validate_frame` counts `shadow_draws` and both null and Metal backends report `shadow_draws=` in `q2m: stats` and `q2m: shutdown complete`.
- **Celshading (`gl_celshading`, default `0`):** Because Metal has no wide wireframe lines, `draw_celshading` renders an inverted hull (`GLS_MESH_SHELL`, `u_shellscale = gl_celshading * celscale * 0.5`, front-face culling, black blend). This produces a smooth silhouette rather than `glLineWidth` edges.
- **Brightskins** reuse the existing shaded mesh pipelines. The 384-byte uniform block
  stores three RGB24 integers and the mode as exact floats in `mesh.pad_0`. Shaded
  vertices pass directional light and local height in the red and green channels of
  `v_color`. The fragment shader selects the zone after interpolation so triangles
  crossing the boundary have a sharp split. The smoke scene samples both modes,
  a separately tinted held weapon and an ordinary skin.
- **MD5 skeletal skinning (synthetic-verified):** `q2m_encode.m` binds per-draw ring-backed joints (`buffer(5)`, validated per-draw against `njoints * 64` bytes in `q2m_cmdlist.c`), static `weights` (`buffer(6)` at `weight_ofs`), and static `jointnums` (`buffer(7)` at `jointnum_ofs`). Because the 1997 Quake II demo and retail `pak0.pak` contain no MD5 models, MD5 skinning is verified synthetically in `q2m_smoke`'s `entity_md5_skinning` scene (2 joints / 128 bytes with rotated joint axis).
- **Effects, hardware flare occlusion & `gl_showtris`:** Sprites (`VA_EFFECT`), null models (`VA_NULLMODEL`), particles (`gl_partstyle`, `gl_partscale`), beams (all 3 styles, `gl_beamstyle`), and flares render through `q2m_tess.c` / `q2m_main.c`. `GL_OccludeFlares` uses a triple-buffered `visibilityResultBuffer` (`MTLVisibilityResultModeBoolean`, `Q2M_MAX_FLARE_QUERIES = 1024` × 8 bytes, attached to `MTLRenderPassDescriptor` only on segments with queries) with relaxed-atomic per-slot readback on command buffer completion (`q2m_query_result`). `GL_DrawOutlines` (`gl_showtris`) renders `MTLTriangleFillModeLines` at depth range `[0, 0]` and restores the prior depth range so `RF_DEPTHHACK` viewmodels are unaffected.
- **Entity verification:** `q2m_smoke` adds 7 core-tier entity scenes (MD2 lerp + dot shading, MD5 2-joint skinning, stencil shadow overlap + `shadow_draws`, `RF_DEPTHHACK` depth range, mid-pass depth+stencil clear triangle, `gl_showtris` wireframe lines, hardware flare occlusion = 23 scenes total); `scripts/q2-metal.zsh` deduplicates its PNG/log verifier and adds `entity-check [map] [WxH]` (single paused-frame comparison of `cl_gun 1` vs `cl_gun 0`, `gl_shadows 1`, and `gl_showtris 1`).

## Post-Processing, Tile Gamma, MSAA & Screenshots (Slice #7)

- **Post-processing targets & bindings (`q2m_texture.c`, `q2m_resources.m`, `q2m_device.m`, `q2m_encode.m`):** `GL_InitFramebuffers` allocates `postSceneColor`, `postBloomColor`, and quarter-res `postQuarter[2]` via `q2m_post_targets` (plus memoryless `postMsaaScene`/`postMsaaBloom` when MSAA > 1 and `postDepthTex` when the 3D viewport differs from the window size) and binds `TEXNUM_PP_SCENE/BLOOM/BLUR_0/BLUR_1` via `q2m_tex_bind_post` so `q2m_encode.m` samples the Metal render targets directly. Both load-action clear (`MTLLoadActionClear` to `(0, 0, 0, 1)`) and mid-segment `q2m_clear_quad` (`fc_clear_bloom` -> `[[color(1)]] = (0, 0, 0, 1)`) clear the bloom attachment on `Q2M_TGT_SCENE_BLOOM`. Drawless leading `FRAME` segments emitted before `SCENE`/`SCENE_BLOOM` are skipped with their clear color carried forward so bloom/warp frames never waste an extra encoder or break memoryless MSAA.
- **Async bloom/waterwarp tier pre-creation (`q2m_main.c`):** Toggling `gl_bloom` or `gl_waterwarp` (and initial `R_Init` when either is enabled) triggers async post-tier PSO pre-creation (`cfg.bloom = true`) so bloom and underwater waterwarp run with `pso_after_frame1=0`.
- **In-place Apple Silicon tile gamma + lazy fallback (`q2m_util.metal`, `q2m_encode.m`, `q2m_device.m`, `q2m_present.m`, `q2m_resources.m`):**
  - Identity LUT (`vid_gamma 1` / `vid_hwgamma 0`): zero overhead, `tile_gamma=0`, `bypass++`, `presentColor` never allocated.
  - Non-identity LUT on `MTLGPUFamilyApple1` with `samples == 1` and `Q2M_INPLACE_GAMMA != 0`: `q2m_encode_inplace_tile_gamma` appends a 3-vertex `q2m_vs_fullscreen` + `q2m_fs_tile_gamma` (`float4 src [[color(0)]]`) draw at the end of the final `Q2M_TGT_FRAME` encoder — zero extra render encoders and zero extra 4K DRAM traffic.
  - Fallback (`Q2M_INPLACE_GAMMA=0`, non-Apple1 GPU, or `gl_multisamples > 1`): `q2m_encode_fallback_gamma` lazily allocates `presentColor[slot]` and runs a single `q2m_fs_gamma_fallback` pass into `presentColor[slot]`; `slotPresentTex[slot]` routes both `q2m_present_frame` and `q2m_read_pixels` to the final gamma-corrected texture.
  - SDL sets `QVF_GAMMARAMP` from `vid_hwgamma` and `R_ModeChanged` calls `GL_UpdateGammaRamp()`, so `+set vid_gamma 0.7` takes effect from frame 1.
- **MSAA (`gl_multisamples`, 2x/4x/8x clamped to device support):** `q2m_device_init` allocates memoryless MSAA color targets (`msaaColor`, `postMsaaScene`, `postMsaaBloom`) on Apple Silicon (controlled by `Q2M_MEMORYLESS_DEPTH=0` alongside depth/stencil) with lazy `msaaColorPrivate` fallback only if multiple active `FRAME` segments occur in one frame; `q2m_main.c` queries `q2m_device_samples()` so recorded PSO keys match hardware-clamped sample counts.
- **Screenshots & feature verification:** `q2m_read_pixels` reads `slotPresentTex[slot]` so `screenshotpng`/`screenshottga`/`screenshot` capture gamma-corrected and MSAA-resolved frames cleanly at up to 4K (`3840x2160`). `q2m_smoke` adds 4 post/gamma/MSAA scenes (27 total), and `scripts/q2-metal.zsh feature-check [map]` verifies all 7 acceptance passes (neutral, tile gamma, fallback gamma `MAE <= 0.5/255`, bloom `2 + 2*k`, underwater waterwarp, MSAA 4x + gamma, 4K byte-identical screenshot readback).

## HTTP server browser and downloads

On macOS, `scripts/q2-metal.zsh build` uses the SDK headers and Apple's `/usr/lib/libcurl.4.dylib` by default (`Q2M_CURL=system`). The **browse q2servers.com** menu fetches the server list over HTTP. Servers that offer HTTP downloads can supply missing maps and models when `allow_download 1` and `cl_http_downloads 1` are set. No Homebrew runtime is required.

Use `Q2M_CURL=disabled` for a Mac build without HTTP. Switching modes recreates the Meson build directory. Linux null builds always disable libcurl.

## App Bundle, Signing & Linkage Audits, `MTLBinaryArchive` & 4K A/B (Slice #8)

- **`Q2PROMetal.app` bundle (`scripts/q2-metal.zsh install`, `bundle-conf`, `home`):**
  - Staged into `work/q2-metal/Q2PROMetal.app` with `CFBundleIdentifier = cz.jandrly.quakeonmac.q2pro.metal`, `LSSupportsGameMode = true`, `LSApplicationCategoryType = public.app-category.action-games`, `NSHighResolutionCapable = true`, `LSMinimumSystemVersion = 26.0`.
  - `Contents/MacOS/launch` is compiled read-only from `glmt/host/applauncher.c` (never modified, never linked into `q2pro`), paired with stripped arm64 `Contents/MacOS/q2pro`, `Contents/MacOS/baseq2/gamearm64.dylib`, prebuilt `Contents/Resources/q2pro.metallib`, `Contents/Resources/q2pro.menu`, and `Contents/Resources/VERSION`.
  - `Contents/Resources/launcher.conf` sets `SDL_VIDEO_MAC_FULLSCREEN_SPACES=1`, `Q2M_PRESENT=async`, `Q2M_ONE_ON_ITS_WAY=1`, `${APPLAUNCHER_FOLDER}`-relative default folders (or `${HOME}/Library/...` under `Q2M_BUNDLE=shared`), and `+set vid_modelist desktop +set vid_fullscreen 1 +set gl_swapinterval 0 +set r_maxfps ${Q2M_FPS:-240} +exec quakeonmac.cfg` with zero build-host paths anywhere in the bundle.
  - Data store `Q2M_STORE=work/q2-metal/data` with read-only fallback to `work/q2/data/current` (never writes into `work/q2/`); `Q2M_HOME=work/q2-metal/home`; logs in `work/logs/q2-metal*.log`.
  - `quakeonmac.cfg` (`scripts/q2-metal.zsh home`) matches `scripts/q2.zsh` (`sensitivity 2.60`, `m_yaw`/`m_pitch 0.022`, `m_accel 0`, `m_filter 0`, `m_autosens 0`, `fov 110`, `+qzoom` alias, `menu_*` aliases; `m_raw 1` defaults in patch `0002`).
  - Ad-hoc codesign by default (`Q2M_SIGN_IDENTITY=-`) and optional Developer ID (`Q2M_SIGN_IDENTITY=...`, optional `Q2M_ENTITLEMENTS`), verified with `codesign --verify --deep --strict`, `lipo -archs` (`arm64` only), `otool -L` (only `/usr/lib/` and `/System/Library/`; zero OpenGL, `glmt`, Vulkan, MoltenVK, SDL2 dylib, or Homebrew deps), `nm -m`/`nm -u`, and `grep -a` zero build-host path leakage across every file in the bundle (built with `-ffile-prefix-map` and stripped).
- **Optional `MTLBinaryArchive` cold-start PSO cache (`q2mtl/q2m_pipeline.m`):**
  - Stored under `~/Library/Caches/cz.jandrly.quakeonmac.q2pro.metal/` (`pso-s<samples>.binarchive` + `pso-s<samples>.meta`), keyed on device name, OS version, prebuilt `q2pro.metallib` SHA-256, `q2pro` executable SHA-256, and sample count.
  - Disabled cleanly with `Q2M_BINARY_ARCHIVE=0` (writes nothing to disk, logs `archive=off`). Invalidates automatically on metallib/executable/device/OS change and recovers gracefully from missing, unreadable, or corrupt archive files without failing init or PSO creation.
- **Launch & 4K A/B (`play`, `debug`, `stop`, `ab`):**
  - `play` and `debug` launch `Q2PROMetal.app` through Launch Services (`open -n -a ... --env ... --args ...`) so macOS Game Mode activates.
  - `ab` runs 5 interleaved 3840x2160 off-screen `timedemo q2demo1` rounds comparing `q2-metal` vs untouched `glmt` `work/q2/Q2PRO.app` (SHA-256 verified before and after) plus `Q2M_MEMORYLESS_DEPTH=0/1` and `Q2M_BINARY_ARCHIVE=0/1` cold/warm PSO probes, writing `summary.json` (also supports `--parse-dir` for offline verification).

## First-start window & Steam depot (Slices #9–#11)

- **Steam App `2320` / Depot `2321` facts:** Quake II ships on Steam as a single cross-platform depot (App `2320`, Depot `2321`, build `20742936`, manifest `197921167251316881`, `3,957,274,288` B download / `5,627,104,463` B on disk) containing the 1997 original (`baseq2/pak0..pak2`, ~197 MB, `pak0.pak = 183,997,730` B), mission packs & CTF (`rogue`, `xatrix`, `ctf`, ~215 MB), and the 2023 remaster (`rerelease/`, ~3.5 GB). The launcher never asks for or touches Steam credentials: it copies `download_depot 2320 2321` to the clipboard, opens `steam://open/console`, watches macOS Steam's AppBundle and flat `steamapps/content/app_2320/depot_2321` paths, and imports as soon as `baseq2/pak0..pak2` pass PACK directory validation and stabilize for 1 s without waiting on or copying `rerelease/`.
- **Source & command contract (`scripts/q2-metal.zsh`, pure zsh runtime):**
  - `source` emits the 52-key `key=value` launcher contract (`ready`, `source`, `data`, `data_kind`, `baseq2_ready`, `baseq2_paks`, `extras`, `in_use_*`, `depot*`, `steam*`, `folder*`, `free*`, `import_*`, `home_*`, `detected_config_*`, `imported_config_from`, `pref_*`, `bundle_*`, `busy`) with zero network, Wine, or interpreter calls (`pak_complete` reads `"PACK"` headers and directory entries via `zsh/system` `sysread`/`sysseek`).
  - `use depot | steam | free | folder <dir> | none`, `import extras`, `check folder <dir>`, `remove-depot-download`: supports macOS Steam depot (APFS `cp -c` clone + atomic `mv -h` / `mv -T` symlink swap), read-only existing installs (`$STEAM_DIR/steamapps/common/Quake 2`, CrossOver bottles, checkout `work/q2/data/{steam,imported}` with `appmanifest_2320.acf` `StateFlags` validation), mixed-case folder/CD trees (`Install/Data/BASEQ2/PAK0.PAK` lower-cased), and id's pinned 1998 free demo (`Q2DEMO_SHA256`), guarded by a PID-checked `busy` lock. `remove-depot-download` verifies `source=depot`, `$Q2M_DEPOT_COPY`, and a canonical non-symlink `.../steamapps/content/app_2320/depot_2321` path before moving to `~/.Trash/depot_2321 <timestamp>` on Darwin (no-op on Linux).
  - Source changes and expansion imports claim `busy` with noclobber and reclaim dead PIDs under a file lock. After an interrupted swap, the next copy, expansion import or demo fetch restores the missing directory from its `.old` sibling before retrying.
  - `prefs [get [key] | set k=v ...]`, `set-fps`, `set-hud`, `set-skip-launcher`, `set-debug-logging`: atomic preferences (`fps` in `240|125|0` default `240`; `metal_hud`, `skip_launcher`, `debug_logging` in `0|1` default `0`).
  - On an empty home, `source` reports `home_config_present=no`. The first `prepare_home` writes the usual `quakeonmac.cfg`, then seeds `baseq2/config.cfg` with Starter settings only if absent. Later starts preserve existing and imported configs. If `Q2M_ZOOM_KEY` includes a preset key such as Shift, zoom wins and the key appears once in `config.cfg`.
  - `import-config [dir]` imports `config.cfg` and `autoexec.cfg`. Both import and `apply-defaults [default|starter]` back up existing files in `$Q2M_WORK/backups/`. Applying a preset refreshes the generated `quakeonmac.cfg` for the new FOV and zoom sensitivity. A custom file without the script header stays intact.
  - **Default** (`apply-defaults default`) uses FOV 90, a white cross, stock movement bob, normal player skins and 100 ms audio mixahead.
  - **Starter** (`apply-defaults` or `apply-defaults starter`) shows the weapon and a white cross. It keeps dynamic lighting and screen blends. Starter uses FOV 110 (`Q2M_FOV`), 80 ms audio mixahead, bright-green enemies, rail trail type 2 and zero local movement bob, pitch and roll. Q/E/R/T/F/C/G select weapons.
  - Both presets keep name, skin and volume, enable raw input at sensitivity 2.60, HTTP downloads and HUD filtering. Use WASD to move, Shift to walk, Ctrl to crouch, Space to jump, Tab for scores, Mouse1 to fire, Mouse2–5 to zoom, 1–0 for weapons and F12 for screenshots. Switching preserves bindings outside the new preset.
  - FirstStart highlights the last applied preset. Click it again to restore settings after manual edits. `prefs get config_preset` and `source` (`pref_config_preset`) report the choice saved in `prefs.conf`. Seeding records Starter. Importing a replacement `config.cfg` clears the choice. Older configs without a recorded preset have no selection.
  - Existing `fps=250` preferences read as 240. In active async play, patch 0006 schedules render deadlines on the monotonic clock every 4,166,666 ns at 240 fps. Physics retains its 8 ms step at 125 Hz. Uncapped uses Q2PRO’s 1000 Hz ceiling. After `build --no-install` and `demo`, run `scripts/q2-metal.zsh pacing-check` to check the engine’s render and move counters off-screen on demo1.
  - `collect-logs [dest]` & `daily-check <stamp> <prog>`: zips rotated logs, 7-day `DiagnosticReports` (`q2pro|FirstStart|launch`), `VERSION`, `launcher.conf`, `prefs.conf`, `source.conf`, `system.txt`, and graphics cvars into `Quake-II-Native-logs-YYYY-mm-dd-HHMM.zip` with redaction and fail-closed `collect_leak_check` (`left-out.txt`). `daily-check` runs `--check-updates` at `nice -n 19` with a 24 h stamp and 15 s timeout.
  - The final leak check catches bare home paths and checks hostnames before stripping redaction labels, including names containing `IP` or `HOST`.
- **Swift 6 FirstStart window (`app/games/q2native/`):** 760 pt two-column SwiftUI window reusing `app/kit` (`Theme.q2`, `Backend`, `Controls`, `Rows`, `Theme`, `Tokens`, `Window`), compiled unconditionally with `-swift-version 6 -warnings-as-errors` and `-file-prefix-map`/`-debug-prefix-map`. Supports the Steam console guide (floating window + `DispatchSource` watcher), existing installs, folder picker, free demo download, expansion import, Trash-safe depot cleanup, config import, the Default / Starter switcher, FPS cap (`240`/`125`/`Uncapped`), Metal Performance HUD, Skip launcher fast-path (Option overrides), debug logging (`Q2M_STATS=250`, rotated `q2-flip-trace.log`, `+set developer 1`), Collect Logs, and Sparkle update checks (`--check-updates`).
- **Bundle integration, Sparkle, icon, licences, release identity & audits (Slice #11):**
  - `Q2M_BUNDLE=checkout|shared|app`: `checkout` (default) builds `work/q2-metal/Q2PROMetal.app` (`cz.jandrly.quakeonmac.q2pro.metal`); `shared` uses `${HOME}/Library/...` folders with zero host paths; `app` enables release mode (`Q2M_RELEASE=1`) at `$Q2M_WORK/dist/Quake II Native.app` with the release identity (`APP_NAME="Quake II Native"`, `BUNDLE_ID=cz.jandrly.quake2onmac`, `REPO=jdrly/onmac-io`, `TAG_PREFIX=quake2-v`, `FEED_URL=https://quake2.onmac.io/appcast.xml`, `CFBundleShortVersionString=1.0.0`, `LSArchitecturePriority=arm64`). `Q2M_FIRSTSTART=0` keeps the headless/windowless bundle layout intact.
  - `install` builds `FirstStart` (Darwin), embeds `Contents/MacOS/FirstStart`, `Resources/{Fonts,Art/q2-*,scripts/{q2-metal,common,platform}.zsh,first-start.conf,Licenses/*,Assets.car,AppIcon.icns}`, and `Frameworks/Sparkle.framework` (2.10.0, `XPCServices` removed, `@executable_path/../Frameworks` rpath ensured). The icon comes from `release/quake2-native/AppIcon.icon` via `xcrun actool`, with `release/quake2/AppIcon.icon` as a workspace fallback.
  - The plist references only staged icon assets. `VERSION` reads the staged Sparkle framework’s short version, including local overrides, and falls back to the release pin.
  - `launcher.conf` sets `env Q2M_FPS=240`, `window FirstStart` + `env APPLAUNCHER_WINDOW=1` when `FirstStart` is bundled, Sparkle feed directives (`QOM_UPDATE_AVAILABLE`, `window-if`, `daily`, `before ... daily-check`) only when `Q2M_FEED_URL` (https) + `Q2M_ED_PUBLIC_KEY` + window are present, `arg-unless Q2M_FPS_IN_ARGS +set/r_maxfps/${Q2M_FPS}`, `args-env Q2M_LAUNCH_ARGS`, and keeps `+exec quakeonmac.cfg` strictly last.
  - `install` signs `q2pro`, `baseq2/gamearm64.dylib`, `launch`, Sparkle (`Autoupdate`, `Updater.app`, `Sparkle.framework`), `FirstStart`, and the app bundle, then verifies `codesign --verify --deep --strict` and `audit_bundle` (`arm64` only, `FirstStart` `otool -L` allowlist `/usr/lib/`, `/System/Library/`, `@rpath/Sparkle.framework/`, zero GL/Vulkan/glmt symbols, byte-identical bundled scripts, zero `XPCServices`, every `Frameworks/` Mach-O signed, zero build-host paths).
  - `scripts/release/quake2-native.zsh` and `scripts/release/quake2-native.entitlements.plist` (empty `<dict/>`; Q2PRO needs no JIT entitlement) define the release identity and verification hooks for the standalone release.

## Czech and other non-US keyboards on macOS

Q2PRO uses physical keys. The top row selects bindings `1234567890` even when
the layout prints `+ěščřžýáíé`. Shift leaves those bindings alone. In the
console and chat, Q2PRO applies its US Shift table, so Shift+1 types `!`.
On ISO Macs SDL2 swaps virtual codes 10 and 50. The key below Escape reaches
`SDL_SCANCODE_GRAVE` and toggles the console. The extra key by left Shift
remains `K_102ND`.

At r3834, `src/unix/video/sdl.c` reads only the scancode. Controls captures
that key through `Key_WaitKey` in `src/client/ui/menu.c` and displays it with
`Key_KeynumToString`. Gameplay ignores repeated downs in `src/client/keys.c`.
Neither path reads translated SDL text. SDL2 2.32.10 still enables text input
at video startup. Its Cocoa driver sends the scancode first, then calls
`interpretKeyEvents:` if `SDL_TEXTINPUT` is enabled. Its own
`doCommandBySelector:` is empty.

Patch 0004 registers `ApplePressAndHoldEnabled = NO` before video startup
because SDL2's own registration depends on how AppKit starts. This SDL
version has no `SDL_HINT_MAC_PRESS_AND_HOLD`. After each video init,
`SDL_StopTextInput()` removes the Cocoa field editor and disables both text
event types. The game never needs to start it again. After SDL handles a
key, the `NSApplication` hook keeps ordinary downs, repeats and ups out of
AppKit's menu scan while the game window has focus. Command shortcuts,
Shift+F7–F12, modifier changes, dialogs, sheets and menu tracking pass through.

Run `zsh scripts/test-q2-metal-source.zsh` **after** `build` for the compiled
scancode test. On macOS the headless harness restarts Cocoa video and checks
that gameplay keys stay suppressed, Command and Shift+F7–F12 pass through,
and clearing the game window restores dispatch. For a live check, try
both Czech and US input sources. Hold a bound digit in game with the item
available, capture it in Controls and type it in the console. Check for a
single selection, the digit label, normal console repeat and no alert sound
or accent picker. Also try Command+M and the Metal HUD shortcuts.

## Player, Team and Enemy skins

Open **Multiplayer → Player Setup** and choose **My character**, **Team character** or
**Enemy character**. The console shortcuts are `pushmenu skins_player`, `pushmenu skins_team`
and `pushmenu skins_enemy`. Click a portrait to preview it, then drag the model to rotate it.
Use the arrows to move, the wheel or Page Up and Page Down to switch pages, and a letter
to jump to the first model with that initial. Double-click, press Enter or click Select to
apply. Escape cancels the preview.

- **My character** sets `skin` and respects `gender_auto`. Custom models need
  `baseq2/players/<model>/tris.md2` and a skin. PCX and PNG portraits use the `_i` suffix.
  Stock 32×32 portraits use HQ4x at load time, even with `gl_upscale_pcx 0`.
  Each gets a separate 128×128 texture with linear filtering at `gl_bilerp_pics 1`.
  True-color and high-resolution PNG replacements keep their original resolution.
  The 24×24 HUD icons still share the nearest-filtered atlas.
  Without a portrait the tile shows a short skin label.
- **Enemy character** sets `cl_enemyskin`. Try `cl_enemyskin female/athena` with local DM
  bots. The Enemy and Team previews use the same shading as the game.
- **Team character** sets `cl_teamskin`. Classification uses the original server skins before
  local substitutions. Matching skins starting with `ctf_r`, `ctf_b`, `red`, `blue` or `team_`
  count as teammates across models. A nonempty Team setting also treats an exact model
  and skin match as a teammate, even in free-for-all. Everyone else is an enemy.
- Both overrides are local, archived and applied immediately. **Server default** clears an
  override. Missing models or skins fall back to the server appearance. The local player
  is exempt and `cl_noskins` restrictions take precedence.

### Brightskin Colors

Open **Multiplayer → Player Setup → Brightskin Colors...** or use `pushmenu brightskins`.
Use the arrow keys to change the highlighted setting. The rotating preview switches to
the team model on the last row. When a role uses server skins, the preview shows the
first available skin. The settings are archived locally.

- `gl_brightskin 0` keeps map lighting. Starter selects `1` for semi-bright skins.
  This mode samples the original skin and lifts dark details with a square-root
  luminance curve. Mode `2` uses solid colors with subtle directional shading.
- `gl_brightskin_head`, `gl_brightskin_body` and `gl_brightskin_legs` accept six hex
  digits (RRGGBB). Each defaults to `00e000`. Invalid zone colors fall back to green.
- `gl_brightskin_weapon ff50bf` colors enemy held weapons pink. An empty string
  leaves the original texture and lighting. First-person weapons, drops and teammate
  weapons keep their normal appearance.
- `gl_brightskin_team 00c8ff` colors teammates cyan when either mode is on.
  Empty or invalid values restore normal lighting. Team detection uses the same
  server skin rules as Team character. Servers without identifiable team skins
  may require a Team character override. Rogue IR highlights take precedence.

Across the first 40 idle frames, the installed MD2 meshes span −24.2 to 25.8
(male), −24.1 to 25.0 (female) and −24.2 to 25.7 (cyborg). In the 4K preview
a split at 13 colored the shoulders. The head starts above 17 and legs below −2.
These are fixed local heights, so crouches and custom models can move across them.
The installed `crakhor` directory contained weapon models only.

## Start Server and local deathmatch bots

Open **Multiplayer → Start Server** and choose **game mod**. The list starts with
**baseq2** and selects the active mod. Each time you open the menu, Q2PRO checks
subfolders of `homedir`, `libdir` and `basedir` for a native game library. Install
only trusted mods. For example, put the executable `gamearm64.dylib` and its data
in `homedir/3zb2/` on Apple Silicon. Linux x86-64 uses `gamex86_64.so`.
Select **baseq2** and start a map to return to the built-in game.

Select **deathmatch**, pick a map, set **bots** to 0–8 and choose **bot skill**.
Q2PRO saves the difficulty. Select **begin game!** to replace the current server.
The menu raises a low player limit to 8, or 9 for eight bots, to leave a slot for
you. Use `demo1`–`demo3` with the free demo or `q2dm1`–`q2dm8` with the full
game. If the selected map disappears when switching mods, Q2PRO uses the first
available map.

In **3zb2** deathmatch the menu sets `autospawn` to the bot count and turns
off CTF. With `3zbconfig.cfg` installed, easy, medium, hard and nightmare select
the `dm0`, `dm1`, `dm2` and `default` bot lists respectively. Other mods may
have their own bot controls.

### Built-in bots

- `bot_count 4` requests four bots on the next local deathmatch map. The default is 0. For a console start, set `deathmatch 1`, `coop 0` and `maxclients 8` (9 for eight bots) before `map demo1`.
- `addbot`, `addbot 2` and `addbot Ace` add players to the current match as space permits. `removebots` clears the match and resets `bot_count`. Custom names use up to 15 characters. The server forms are `sv addbot [name]` and `sv removebots`. Only the local host can use the player commands. Joining players take priority over bots.
- `bot_skill` changes aim speed and accuracy during play. Use 0 for easy, 1 for medium (default), 2 for hard or 3 for nightmare.
- `gl_brightskin 1` highlights opponents. The demo has male and female models. Q2PRO falls back to the default player if the cyborg model is missing.

The GPLv2-or-later game patch drives normal clients through player movement and weapon code. Bots link nearby visible pickups and spawn points, check drops and obstacles, and explore when they lose a route. They have no map-specific routes for lifts or trick jumps. Single player, coop, dedicated servers and joining a remote server do not run the bots.

Run `zsh scripts/q2-metal.zsh demo` followed by `zsh scripts/q2-metal.zsh bot-check`. The check uses a separate off-screen home and follows a bot with the spectator camera. Linux checks movement and the server commands. Metal also checks the captures for bright-green player pixels.

## 1.0 renderer hardening (Slice #16)

- Metal and the null backend report the current frame’s `bloom_passes`, including zero. Bloom and waterwarp share a post tier. Enabling fog can extend it to include fog variants. Changing blur iterations or warp intensity no longer waits for async compilation.
- SDL sets the gamma flag during video initialization. After `R_Init`, the client calls `vid->set_mode()` and SDL passes its flags to `R_ModeChanged` before the first frame.
- Failed pipeline keys stay cached for the current device and shader library. The binary archive hashes the executable via `_NSGetExecutablePath` and `realpath` so changing directory after a relative launch is safe.
- Maps can use 1,024 flare query slots. Additional flares skip allocation. The validator and encoder use the same uniform block size and check every MD5 mesh’s full weight array and packed joint numbers, rounded up to whole 32-bit words.
- Rogue’s red IR highlight takes precedence over green player skins when both `RF_IR_VISIBLE` and `RDF_IRGOGGLES` are set. The C tests cover the four flag combinations plus malformed queries, joint blocks and array bounds. The Metal smoke test samples all four texels of each 2×2 cube face to catch flips and rotations.
- A windowed or fullscreen Metal session holds a latency-critical, user-initiated activity that allows idle system sleep. Closing the window or exiting ends the activity. Off-screen runs skip it.

## File Map

| Path | Role |
|---|---|
| `q2mtl/q2m_gl.h` | Plain-C frontend contract replacing `src/refresh/gl.h` (`_Static_assert` on 384-byte `glUniformBlock_t`) |
| `q2mtl/q2m_backend.h` | Backend C ABI shared by null and Metal backends |
| `q2mtl/q2m_variants.{h,c}` | 8-byte `q2m_pso_key_t`, 21-bit `q2m_fc_from_gls()`, entry-point names, 3-tier (`core`/`fog`/`bloom`) enumerator |
| `q2mtl/q2m_cmd.h`, `q2m_cmdlist.c` | Per-frame ring allocator, 64-byte commands, pass segments, hoisted uploads, frame validator |
| `q2mtl/q2m_{state,tess,texture,main,mesh}.c` | Tier C forks of Q2PRO's refresh modules |
| `q2mtl/q2m_null.c` | Recording/validating null backend (`Q2M_STATS`, `Q2M_KEYLOG`, `upload_after_use`) |
| `q2mtl/shaders/q2m_common.h` | 21 `bool` function constants, 384-byte `Q2MUniforms` (`static_assert`-checked), `Q2MBlurParams`, `Q2MJoint`, vertex/varying/output structs |
| `q2mtl/shaders/q2m_world.metal` | `q2m_vs_generic`, `q2m_vs_md2`, `q2m_vs_md5`, `q2m_fs_main` |
| `q2mtl/shaders/q2m_util.metal` | `q2m_vs_fullscreen`, `q2m_fs_tile_gamma`, `q2m_fs_gamma_fallback`, `q2m_fs_clear` |
| `q2mtl/shaders/meson.build` | Darwin custom targets compiling `.metal` -> `.air` (`-std=metal3.1 -O2 -Werror`) -> `q2pro.metallib` |
| `q2mtl/q2m_local.h` | Darwin Objective-C runtime struct `Q2mRuntime` (`-fobjc-arc -Wall -Wextra -Werror`) |
| `q2mtl/q2m_device.m` | Process-wide device/queue/metallib loader, `CAMetalLayer`, `frameColor[3]` ring, memoryless depth, 3-slot semaphore, frame submit & `vid_restart` shutdown |
| `q2mtl/q2m_pipeline.m` | Open-addressing PSO/function/sampler caches, 8+clear DSS cache, synchronous core-tier `q2m_pso_precreate`, `pso_after_frame1` tracking, optional `MTLBinaryArchive` disk cache (`Q2M_BINARY_ARCHIVE=0` off) |
| `q2mtl/q2m_encode.m` | Segment encoder: hoisted `MTLBlitCommandEncoder` + single `MTLRenderCommandEncoder`, lazy offset/state binding, MD5 device buffers (`buffer(5..7)`), hardware `visibilityResultBuffer` occlusion, clear triangles, top-left scissor |
| `q2mtl/q2m_present.m` | Async DMA-blit presenter (`q2m present`), `Q2M_PRESENT`, `one_on_its_way`, `CVDisplayLink`, `Q2M_STATS`, `Q2M_FLIP_TRACE` |
| `q2mtl/q2m_resources.m` | Static untracked textures with CPU mips, dynamic `Private` textures, static buffers, per-slot frame ring, `frameSerial + 1` deferred release, bottom-up `q2m_read_pixels` |
| `q2mtl/tools/q2mshadercheck.m`, `q2m_smoke.m`, `meson.build` | macOS offline verifiers: `q2mshadercheck` (8/8 functions, 3-tier PSOs at 1x/4x, 384 B UBO) and `q2m_smoke` (28 scenes: clear, 2D, 3D world, entities including bright-green player model shading vs normal textured mesh, post quad T-flip + waterwarp, bloom MRT + mid-segment clear, tile gamma + bypass + fallback parity, 4x MSAA resolve + bloom + gamma) |
| `patches/q2pro-metal/0001-metal-build-sdl-video.patch` | Meson `metal`/`q2m-null` options, `-Werror` static `q2mtl` target (Darwin `.m` + `Metal`/`QuartzCore`/`CoreVideo`/`Foundation`), Darwin `shaders`/`tools` subdirs, `gl.h` switch, `video.h`, `refresh.c`, `sdl.c` Metal view |
| `patches/q2pro-metal/0002-sdl-raw-mouse-macos.patch` | Rebased `gcmouse.m` + `m_raw` default 1 (byte-identical to `patches/q2pro/0002`) |
| `patches/q2pro-metal/0003-refresh-metal-hooks.patch` | Tier B `#if USE_METAL` hooks in `sky.c`, `draw.c`, `surf.c`, `models.c` |
| `patches/q2pro-metal/0004-macos-keyboard-hygiene.patch` | Physical keyboard input and AppKit shortcut handling |
| `patches/q2pro-metal/0005-local-dm-bots.patch` | Local deathmatch bots and Start Server controls for 0–8 bots |
| `patches/q2pro-metal/0006-r-maxfps-subms-pacing.patch` | Monotonic render deadlines in ASYNC_FULL |
| `patches/q2pro-metal/0007-crosshair-pack-and-menu.patch` | Crosshair Setup and high-resolution reticle sizing |
| `patches/q2pro-metal/0009-custom-hud-layouts.patch` | Client HUD layouts and horizontal speed |
| `patches/q2pro-metal/0010-weapon-ammo-bar.patch` | Weapon and ammo bar with local inventory updates |
| `patches/q2pro-metal/0011-crosshair-menu-preview.patch` | Live crosshair previews and six new shapes |
| `patches/q2pro-metal/0012-ingame-hud-editor-and-fonts.patch` | Live font switching and drag-and-drop HUD editor |
| `patches/q2pro-metal/0013-skin-browser-and-enemy-model.patch` | Player Setup portrait grid, animated previews and client-side team and enemy skins |
| `patches/q2pro-metal/0014-brightskin-zones-and-menu.patch` | Brightskin zones and menu controls |
| `patches/q2pro-metal/0015-macos-preserve-app-icon.patch` | On macOS, skip SDL's bitmap icon so the Dock and Cmd-Tab keep the Liquid Glass bundle icon |
| `patches/q2pro-metal/0016-openal-bundled-hrtf.patch` | Load bundled OpenAL Soft, report HRTF state and expose Sound Setup controls |
| `patches/q2pro-metal/0017-hitmarker-sound-and-game-events.patch` | Local damage events and saved hit marker modes |
| `patches/q2pro-metal/0018-startserver-mod-picker.patch` | Native mod discovery, bot skill and hit marker userinfo |
| `scripts/q2-metal.zsh` | `fetch`, `build`, `install`, `bundle-conf`, `home`, `audit`, `shadercheck`, `smoke`, `demo`, `source`, `use`, `import`, `check folder`, `remove-depot-download`, `prefs`, `set-*`, `import-config`, `apply-defaults`, `collect-logs`, `daily-check`, `play`, `debug`, `stop`, `ab`, `shot`, `fog-check`, `entity-check`, `bot-check`, `feature-check`, `restart-test`, `timedemo`, `soak`, `status`, `logs` |
| `app/games/q2native/Q2Native{Main,OnboardingModel,OnboardingViews,Updates}.swift` | Swift 6 FirstStart window, depot watcher, fast-path skip-launcher, and Sparkle update helper |
| `app/games/q2native/{build,test-handover}.zsh` | Swift 6 FirstStart build + 14-state `@2x` renderer and headless 11-mode handover + e2e test suite |
| `scripts/release/quake2-native.zsh`, `quake2-native.entitlements.plist` | Release identity (`Quake II Native`, `cz.jandrly.quake2onmac`, `jdrly/onmac-io`, tag `quake2-v1.0.0`, feed `https://quake2.onmac.io/appcast.xml`) and empty entitlements plist |
| `scripts/test-q2-metal-source.zsh` | Patch apply, Tier B hygiene, 0002 parity, pin parity, pure-zsh runtime guard, Swift 6 / release-file checks, and isolation tests |
| `scripts/test-q2-metal-bundle.zsh` | Sandboxed `Q2PROMetal.app` & `Quake II Native.app` bundle, `FirstStart`/feed/`applauncher` handover, release-identity validation, `quakeonmac.cfg` parity vs `scripts/q2.zsh`, `pak_complete`, `source`/`use`/`import extras`/`check folder`/`remove-depot-download`, `prefs`, `import-config`, `apply-defaults`, `collect-logs`, `daily-check`, `Q2M_SRC` guard, `ab --parse-dir`, and `work/q2` SHA-256 isolation tests |
| `scripts/check-q2m-forks.zsh` | Tier C upstream SHA-256 verification and `q2m_gl.h` vs upstream `gl.h` alignment |
| `scripts/check-q2m-shaders.zsh` | Static MSL/uniform/FC/GLS audit, 3-tier manifest uniqueness checks, and `--keys` soak log verification |
| `.github/workflows/q2-metal.yml` | `linux` (`ubuntu-latest`) and `macos` (`macos-26` arm64) CI |

## Directional audio on macOS

Starter selects OpenAL Soft (`s_enable 2`), automatic HRTF (`al_hrtf 2`) and
ambient sounds from visible models (`s_ambient 2`). In **Options → Sound Setup**,
choose **on** (`al_hrtf 1`) if your headphones are detected as speakers, or
**off** (`0`) to disable HRTF. Use `s_restart` (also `snd_restart`) to reload
audio. The console reports the renderer and whether HRTF is active.
If the bundled library or device fails to initialize, Q2PRO tries SDL software
sound (`s_enable 1`). Linux builds use SDL without an OpenAL dependency.

Starter also sets `cl_maxpackets 125`, `ui_colorservers 1` and `ui_hide_bots 1`.
The pinned Q2PRO revision does not read `ui_hide_bots`. Existing configs stay
unchanged until you apply Starter.

The macOS build verifies the [OpenAL Soft 1.24.3 source archive](https://openal-soft.org/openal-releases/openal-soft-1.24.3.tar.bz2)
and caches the CoreAudio build under `deps/openal-<hash>` with the same locking
and publication scheme as SDL2. The signed `Contents/Frameworks/libopenal.1.dylib`
embeds the default HRTF dataset. Its licence is in
`Contents/Resources/Licenses/OpenAL-Soft-LGPL.txt`. After `build` and `demo`,
`scripts/test-q2-metal-bundle.zsh` tests the installed executable offscreen with
OpenAL Soft’s null output, simulated headphones, explicit HRTF on and off, a
sound restart and an unavailable backend to exercise SDL fallback.

## Shorter build and verification cycles

Each checkout keeps its sources, Ninja outputs, demo installation and app under
`Q2M_WORK`. The host cache defaults to `${XDG_CACHE_HOME:-$HOME/.cache}/q2-metal`.
Set `Q2M_CACHE_DIR` to move it. Its contents are disposable between builds.

* `mirrors/q2pro.git` supplies the pinned Git objects. A separate index applies
  all patches before one `read-tree --reset -u` updates the working copy.
  The renderer overlay uses checksum comparisons. A second identical build
  should report `ninja: no work to do.` in `work/logs/q2-metal-build-q2pro.log`.
* `downloads/` holds the verified SDL2, OpenAL Soft and demo archives and Meson's pinned
  zlib-ng and libpng archives. The SDL2 prefix under `deps/sdl2-<hash>` depends
  on the SDL pin, toolchain, target and build recipe. Writers stage under
  unique names and publish by rename. A kernel lock serializes directory lock
  recovery even after SIGKILL. INT, TERM and HUP clean up the writer's stage.
* Development builds on macOS cache FirstStart, its resources, Sparkle and
  its licence together under `deps/firststart-<hash>`. The key includes the
  launcher stamp, Swift compiler version and SDK. A plain `install` forces
  a rebuild. Release builds and custom inputs bypass this cache.
* With ccache on PATH, CMake and Meson use `ccache/` with a 10G limit.
  `Q2M_CCACHE=0` selects plain compilers. Removing the host cache while a
  checkout is in use can break Git's reference to the mirror. Run `fetch`
  to recreate it before using the source checkout again.

`scripts/q2-metal.zsh build` still installs the app. Use `build --no-install`
for a release engine build with the zero-GL audit. Then use `install --fast`
(or `bundle --fast`) to restage a signed development app. Checkout, shared
and app modes have distinct stamps. Reuse requires a valid existing signature,
matching launcher configuration and unchanged Swift, launcher, font, artwork,
icon, version and feed inputs. A mismatch, a custom FirstStart or Sparkle
directory, or a Developer ID signing identity takes the full path. The fast
path refreshes the client, game module, metallib, menu, backend script and
VERSION. It signs the code and app and runs the same deep signature and bundle
audits, including the release checks in app mode.

### Selecting checks

```zsh
scripts/q2-metal.zsh verify
scripts/q2-metal.zsh verify --scope auto --dry-run
scripts/q2-metal.zsh verify --scope auto --base HEAD~
scripts/q2-metal.zsh verify --scope source validator
```

The default is `full`. Dry runs print the scopes and commands for this OS.
Auto combines both sides of renames since the merge base with
`origin/quake/q2-metal`, staged and unstaged edits and untracked files.
Unknown paths select full. On the Mac use the idle build lock for every run.

| Scope | Checks |
|---|---|
| docs | Fast source and required-file checks without fetching |
| source | Pinned source, patch, fork and shader checks |
| validator | C draw and renderer state validator |
| renderer | Engine build, audit, demo shots, fog, entities, features and 20 restarts. Metal shader and smoke checks on macOS |
| bots | Engine, demo and local bot scenarios |
| launcher | Swift build, renders and handover on macOS |
| bundle | Sandbox suite and signed installation on macOS |
| release | Workspace release suite including its guarded public export of HEAD |
| full | All of the above plus Linux timedemo, soak and key coverage |

Renderer edits also select bots, source and validator. Other Q2PRO patches
select source and renderer, with bots for patch 0005. Launcher-only changes
stay out of the engine build. The driver selects source and bundle, adding
renderer for build changes and bots for bot-check edits. Release paths also
select bundle. Commit release inputs before verifying the export.

### Build measurements, 2026-12-12

Both warm build medians were below 15 seconds. I timed the complete
`scripts/q2-metal.zsh build` at `1749df8`, including fetch, SDL2, release
compilation, linking, audit and installation. Each series starts with an empty
`Q2M_CACHE_DIR` shared by six separate clean Git worktrees. I timed the script
with zsh's `EPOCHREALTIME` after creating each worktree. A fresh
`CCACHE_STATSLOG` and `ccache --show-log-stats` measured direct hits per
cacheable call. All 12 builds linked q2pro and passed the engine and bundle
audits. I also checked each Mac signature and the Sparkle licence.

| Host | Cold once (s) | Five warm builds in order (s) | Median (range), s | Warm direct hits per run |
|---|---:|---|---|---|
| jd-ai-server, GCC 15.2, ccache 4.12.3 | 70.277 | 5.399, 5.398, 5.374, 5.391, 5.457 | 5.398 (5.374–5.457) | 244/244 |
| M5 Max, Apple clang 21, ccache 4.14.4 | 59.824 | 6.223, 6.067, 6.154, 6.137, 6.136 | 6.137 (6.067–6.223) | 252/252 |

I used four jobs on both hosts. Linux ran at nice 19 and idle I/O priority
(12 logical CPUs, one-minute load 2.02). The M5 Max ran under the build lock
with no game or Wine (18 logical CPUs, one-minute load 1.22). The cold
observations include network time and establish the initial cache state.
They are single samples. The warm series test the absolute targets.
Two Linux compiler probes per warm build were uncacheable. Separate timestamped
shell traces put Meson setup at 4.06 of 5.51 seconds on Linux and 2.39 of 6.07 seconds
on the Mac. Mac installation took another 2.21 seconds including 0.78 for
the icon and 0.60 for the bundle audit. Warm builds reused the static SDL2
prefix and all cacheable Q2PRO compilations. Only the first Mac build
compiled Swift.
A repeated Linux build in place reported no Ninja work. A clean Linux build
with `Q2M_CCACHE=0` passed both audits with no ccache command in build.ninja
and no stats entries.

I also timed `build --no-install` before adding the development Swift cache,
with the same protocol and a separate empty cache per host. Linux took 78.268 s
cold and 5.253, 5.727, 5.436, 5.318, 5.185 s warm (median 5.318 s).
The Mac took 46.721 s cold and 4.051, 4.032, 4.112, 4.106, 4.011 s warm
(median 4.051 s). Direct hits matched the table. An earlier Linux series
hit a temporary-filesystem quota and was discarded in full.

On the M5 Max a full checkout install took 14.810 s once. Five consecutive
`install --fast` calls took 0.783, 0.780, 0.773, 0.798 and 0.799 s
(median **0.783 s**, range 0.773–0.799 s). Each included stripping and
signing the client and module, app signing, deep strict verification and
the bundle audit. A separate trace counted 79 framework file probes in
the audit. I verified the signature again after each run and compared the
bundled script. FirstStart, Assets.car, Fonts, Art and Licenses kept their
inodes and modification times. Editing Q2NativeMain.swift triggered a full
Swift build and the resulting app passed its audit.

## Commands

```zsh
# Source, patch, pin-parity, Tier B hygiene, and isolation checks
zsh scripts/test-q2-metal-source.zsh

zsh scripts/test-q2-metal-validator.zsh

# Sandboxed bundle, applauncher, quakeonmac.cfg parity, Q2M_SRC guard, and work/q2 isolation checks
zsh scripts/test-q2-metal-bundle.zsh

# Fetch pinned Q2PRO, apply patches/q2pro-metal, sync q2mtl/ overlay
zsh scripts/q2-metal.zsh fetch

# Verify Tier C fork SHA-256 pins and q2m_gl.h alignment against upstream gl.h
zsh scripts/check-q2m-forks.zsh

# Verify MSL shaders, function constants, Q2MUniforms layout, GLS bit mapping, and 3-tier manifest
zsh scripts/check-q2m-shaders.zsh

# Build static SDL2 (no GL/Vulkan) + Q2PRO (USE_METAL=1) (+ q2pro.metallib, FirstStart & Q2PROMetal.app bundle) and run audits
Q2M_JOBS=4 zsh scripts/q2-metal.zsh build
zsh scripts/q2-metal.zsh audit
zsh scripts/q2-metal.zsh install
zsh scripts/test-q2-metal-source.zsh

# macOS: build FirstStart (Swift 6, 0 warnings), render 13 states, and run handover tests
zsh app/games/q2native/build.zsh --render work/q2-metal/firststart-renders
zsh app/games/q2native/test-handover.zsh
contents="$PWD/work/q2-metal/Q2PROMetal.app/Contents"
FIRSTSTART_BIN="$contents/MacOS/FirstStart" FIRSTSTART_SCRIPT="$contents/Resources/scripts/q2-metal.zsh" \
  zsh app/games/q2native/test-handover.zsh

# macOS: build shared-mode or release-identity (Quake II Native.app) bundle locally
Q2M_BUNDLE=shared Q2M_APP=/tmp/q2m-shared/Q2PROMetal.app zsh scripts/q2-metal.zsh install
Q2M_BUNDLE=app Q2M_APP="/tmp/q2m-dist/Quake II Native.app" zsh scripts/q2-metal.zsh install

# macOS: launch Q2PROMetal.app via Launch Services (Game Mode, native 4K fullscreen, 240 fps) or stop it
zsh scripts/q2-metal.zsh play
zsh scripts/q2-metal.zsh debug
zsh scripts/q2-metal.zsh stop

# macOS: 4K 3840x2160 off-screen 5-round interleaved A/B vs untouched glmt work/q2/Q2PRO.app
zsh scripts/q2-metal.zsh ab --demo q2demo1 --size 3840x2160 --runs 5

# macOS: verify prebuilt q2pro.metallib (8/8 entry points, 3-tier PSOs at 1x/4x MSAA, 384-byte UBO reflection)
zsh scripts/q2-metal.zsh shadercheck

# macOS: standalone Metal ABI smoke test (28 scenes: clear, 2D, 3D world, entities + brightskin, post, tile gamma, MSAA)
zsh scripts/q2-metal.zsh smoke

# Download pinned 1998 id Quake II demo into work/q2-metal/demo
zsh scripts/q2-metal.zsh demo

# macOS: off-screen 2D menu + console PNG capture + pixel/metallib/PSO/flipread checks
Q2M_OFFSCREEN=1 zsh scripts/q2-metal.zsh shot menu 1280x720
Q2M_OFFSCREEN=1 zsh scripts/q2-metal.zsh shot menu 3840x2160

# macOS: off-screen 3D world PNG capture + world_vbo/lightmap_pages/PSO/fog luminance checks
Q2M_OFFSCREEN=1 zsh scripts/q2-metal.zsh shot demo1 1280x720
Q2M_OFFSCREEN=1 zsh scripts/q2-metal.zsh shot demo1 3840x2160
Q2M_OFFSCREEN=1 zsh scripts/q2-metal.zsh shot demo2 1280x720
Q2M_OFFSCREEN=1 zsh scripts/q2-metal.zsh shot demo2 3840x2160
Q2M_OFFSCREEN=1 zsh scripts/q2-metal.zsh fog-check demo1 1280x720
Q2M_OFFSCREEN=1 zsh scripts/q2-metal.zsh entity-check demo1 1280x720
Q2M_OFFSCREEN=1 zsh scripts/q2-metal.zsh feature-check demo1

# macOS: off-screen 20x vid_restart leak test (threads=0, alloc drift <= 5%)
zsh scripts/q2-metal.zsh restart-test 20

# Headless timedemo (null backend validation + Q2M_KEYLOG strict core coverage)
Q2M_STATS=200 SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy zsh scripts/q2-metal.zsh timedemo q2demo1

# Headless feature soak (showtris, shadows, celshading, bloom, waterwarp, fog, gamma) + 20x vid_restart + full-tier keylog check
zsh scripts/q2-metal.zsh soak
zsh scripts/check-q2m-shaders.zsh --keys work/q2-metal/keys.log
```

## Quake II Native 1.0.0 release rehearsal

Run from a clean workspace commit. The export moves the README, GPL text and artwork
credits to the root. The icon and release notes stay under `release/quake2-native/`.
The public tree includes the C launcher, its handover header, the trace reader and
their LGPL text. It omits the glmt renderer, legacy game scripts and workspace notes.

```zsh
set -euo pipefail
export Q2M_JOBS=4
SCRATCH=$(mktemp -d)
zsh scripts/export-public.zsh "$SCRATCH/pub-q2n" quake2-native
zsh scripts/test-release.zsh quake2-native
```

On an idle Apple silicon Mac under the shared build lock, use a fresh scratch folder,
repeat the export and build from that tree. Use a local commit so VERSION can record
the exact source. No remote, update key, Developer ID or notarization is needed.

```zsh
cd "$SCRATCH/pub-q2n"
git init -q
git add -f .
git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit -qm export
app="$SCRATCH/dist/Quake II Native.app"
Q2M_BUNDLE=app Q2M_APP="$app" Q2M_APP_VERSION=1.0.0 Q2M_SIGN_IDENTITY=- \
  Q2M_BUNDLE_ID=cz.jandrly.quake2onmac Q2M_BUNDLE_NAME="Quake II Native" \
  zsh scripts/q2-metal.zsh build
source scripts/release/quake2-native.zsh
wrong=$(release_check "$app")
[[ -z "$wrong" ]] || { print -u2 -r -- "$wrong"; exit 1; }
release_verify_signed "$app"
BUNDLE_ID="$BUNDLE_ID" QL_WORK="$PWD/work" zsh app/scripts/check-bundle.zsh "$app" release
zsh scripts/q2-metal.zsh audit
zsh scripts/test-q2-metal-validator.zsh
zsh scripts/test-q2-metal-source.zsh
zsh scripts/test-q2-metal-bundle.zsh
zsh scripts/check-q2m-forks.zsh
zsh scripts/check-q2m-shaders.zsh
```

On 2026-12-12 both platforms exported 88 files. Linux passed 99 release checks,
79 source checks and 167 bundle checks, plus the validator, fork and shader audits,
null build, timedemo, soak, off-screen scenes and bot checks. The soak completed 21
initializations and shutdowns with zero invalid commands.

The exported tree built on an M5 Max running macOS 27.2.1. The ad hoc signed app
passed the bundle and release checks, including deep strict signature verification,
zero entitlements, Apple's libcurl, both compiled icon files and all seven licences.
Swift 6 emitted no warnings. The audits found no host paths or forbidden dependencies.
The exported source, bundle, fork and shader suites passed 73, 170, 150 and 73 checks
respectively, and the validator passed. No interactive game, publication or notarization
was part of this test.

## Verification Status

| Check | Status | Environment | Details |
|---|---|---|---|
| `test-q2-metal-source.zsh` | Passed | Linux (`jd-ai-server`) & macOS (`M5 Max`) | `38 checks` on Linux and `39` on macOS after build (patches, Tier B hygiene, 0002 parity, pin parity, pure-zsh runtime guard, Swift 6 & `quake2-native` release identity/entitlements checks, `gl_brightskin` C matcher/flag-exclusion unit test, Q1/Q2/Q3/Q4/QL/app/`release/quake2` isolation) |
| `test-q2-metal-bundle.zsh` | Passed | Linux (`jd-ai-server`) & macOS (`M5 Max`) | `167 checks` on Linux and `173` on macOS (`Q2M_FIRSTSTART=0` exact `launcher.conf`, fake `FirstStart` staging, feed gating, `Q2M_BUNDLE=app` D2 identity, compiled `applauncher` window & handover, `scripts/release/quake2-native.zsh` validation, `pak_complete`, 51-key `source`, depot/`rerelease/` skip/extras/`remove-depot-download`, `folder`/`free`/`steam`, `busy`, `prefs`, `import-config`, `apply-defaults` incl. `gl_brightskin "1"`, redacted `collect-logs`, `daily-check`, Darwin BSD stat + APFS `cp -c` + `mv -h`, `work/q2` SHA-256 untouched) |
| `check-q2m-forks.zsh` | Passed | Linux (`jd-ai-server`) & macOS (`M5 Max`) | `150 checks, 0 failures` (5 Tier C upstream SHA-256 pins, `q2m_gl.h` alignment, zero GL/Vulkan/glmt/`newLibraryWithSource`/capped-queue audit across all `q2mtl/*.[chm]` and `q2mtl/tools/*.m`) |
| `check-q2m-shaders.zsh` | Passed | Linux (`jd-ai-server`) & macOS (`M5 Max`) | `71 checks, 0 failures`; `core=166 fog=592 bloom=496 all=1780 (0 duplicates)` |
| `q2-metal.zsh build && audit` (Linux null) | Passed | Linux (`jd-ai-server`) | Static SDL2 `2.32.10` + Q2PRO `USE_METAL=1` (`-Wall -Wextra -Werror` on `q2mtl`, `-ffile-prefix-map`), staged `Q2PROMetal.app` + 6 licence texts; `audit: 0 GL headers, 0 GL symbols, 0 GL libraries`, 0 `newLibraryWithSource`, 0 build-host paths |
| `timedemo q2demo1` + `soak` + `shot`/`fog`/`entity`/`feature-check` (Linux null) | Passed | Linux (`jd-ai-server`) | `timedemo`: 631 frames (`draws>=34910`, `strict-core 9/9`, `invalid=0`); `soak` (incl. `gl_brightskin` toggle): `inits=21 shutdowns=21 invalid=0`, `all-tiers` 0 unknown keys (`>=37`); `shot` (`demo1`/`demo2`), `fog-check`, `entity-check`, `bot-check`, `feature-check` (`3840x2160_byte_identical=1`) all green |
| Slice #10–#11 FirstStart + full macOS bundle & Metal checks | Passed | Headless macOS (`Apple M5 Max`, `macOS 27.2.1 arm64`, isolated `/tmp/q2m-verify-220`) | `app/games/q2native/build.zsh --render` (Swift 6, 0 warnings, `13/13` PNGs at `1520px`); `test-handover.zsh` (`27/27`); `q2mshadercheck` (`8/8` functions, `3560/3560` PSOs); `q2m_smoke` (`27/27`, `MTL_DEBUG_LAYER=1`); `install` checkout + `shared` + `app` (`Quake II Native.app`) bundles all pass `codesign --verify --deep --strict`, `audit_bundle` (0 host paths, 0 GL/Vulkan/glmt/SDL2, `FirstStart` allowlist, 0 `XPCServices`, all `Frameworks/` Mach-Os signed, `Assets.car` + `AppIcon.icns`, all 8 licences), `release_check` + `release_verify_signed`; `FirstStart --check-updates` exits `2` (`no feed`); bundled `FirstStart` `--drive watch` + `play` with bundled `q2-metal.zsh` green; `Contents/MacOS/launch` -> `q2pro` off-screen demo smoke green (`pso core=166 ms=9.28 archive=hit`, `threads=0 invalid=0`); `shot demo1`, `feature-check demo1` (7/7), `restart-test 20` (`drift=0.00%`), `MTLBinaryArchive` (`off=641.86ms`, `cold=215.23ms`, `warm=18.70ms`, `corrupt`/`stale` recovered) |
| Slice #12 bright-skin + full macOS bundle & Metal checks | Passed | Headless macOS (`Apple M5 Max`, isolated `/tmp/q2m-verify-221`) | `q2mshadercheck` (`8/8` functions, `3560/3560` PSOs); `q2m_smoke` (`28/28` incl. `entity_brightskin`, `MTL_DEBUG_LAYER=1`, `pso_after_frame1=0`, `invalid=0`); `shot demo1` (`1280x720`), `entity-check demo1` (`1280x720`, `shadow_draws=28`), `feature-check demo1` (7/7, `p3_mae=0.0000/255`, `3840x2160_byte_identical=1`), `restart-test 20` (`drift=0.00%`); `app/games/q2native/build.zsh --render` (Swift 6, 0 warnings, `13/13` PNGs at `1520px`); `test-handover.zsh` (`27/27`); `install` + `audit_bundle` + `codesign --verify --deep --strict` valid on disk (0 host paths, 0 GL/Vulkan/glmt/SDL2) |
| GitHub Actions (`ubuntu-latest` + `macos-26`) | Paused (billing limit) | GitHub Actions | Workflow `.github/workflows/q2-metal.yml` updated for Slice #11; repo Actions spending limit is currently full so all Linux and macOS acceptance checks were verified directly on `jd-ai-server` and headless `Apple M5 Max` above |
| Live interactive Mac display test, FirstStart UI & 4K M5 Max A/B | Ready for Jan | Jan's Mac | Opening `Q2PROMetal.app`, Steam console depot guide (`download_depot 2320 2321`), auto-import, Option-open, Skip-launcher, `CAMetalLayer` / `async` presenter / Game Mode / Direct scanout / 4K A/B vs `work/q2/Q2PRO.app` (see runbook below) |

## Live Mac Verification Runbook (Ready for Jan, Live Display)

All headless off-screen and bundle/signing/linkage gates are automated in Linux + `macos-26` CI. The interactive display checks and M5 Max 4K A/B below require Jan's Mac display and are **Ready for Jan**:

### 1. Build a fresh `Q2PROMetal.app` in a scratch clone

Leaves your main checkout and `work/q2/` untouched (each step below is self-contained and clones into `/tmp/qom-q2m-live` if missing after a reboot):

```zsh
[[ -d /tmp/qom-q2m-live/.git ]] || git clone --branch quake/q2-metal "$(git -C ~/Development/personal/ql-on-mac remote get-url origin)" /tmp/qom-q2m-live
cd /tmp/qom-q2m-live && git fetch --quiet origin && git reset --hard origin/quake/q2-metal
QL_WORK=~/Development/personal/ql-on-mac/work scripts/q2-metal.zsh build
```

Verify `work/q2-metal/Q2PROMetal.app` passes `codesign --verify --deep --strict`, `lipo -archs`, `otool -L`, `nm -m`, and zero build-host path checks (printed at the end of `build`).

### 2. First-start window, Steam depot download & handover

```zsh
open ~/Development/personal/ql-on-mac/work/q2-metal/Q2PROMetal.app
```

- Click **Download via macOS Steam**: the window copies `download_depot 2320 2321`, opens Steam's console, and floats on top.
- Click Steam's console, press **⌘V** and **Enter**, and wait for auto-import once `baseq2/pak0..pak2` finish (does not wait on `rerelease/`).
- Click **Play** and confirm handover into Game Mode at 240 fps in native 4K fullscreen.
- Optional: enable **Skip launcher on startup**, quit, re-open `Q2PROMetal.app` (goes straight to the game), then hold **Option** while opening (shows the window again).

### 3. 4K 240 fps 5-minute check + `flipread.py` + Game Mode + `m_raw 1` + tile gamma

```zsh
[[ -d /tmp/qom-q2m-live/.git ]] || git clone --branch quake/q2-metal "$(git -C ~/Development/personal/ql-on-mac remote get-url origin)" /tmp/qom-q2m-live
cd /tmp/qom-q2m-live
QL_WORK=~/Development/personal/ql-on-mac/work Q2M_FPS=240 Q2M_STATS=250 \
  Q2M_FLIP_TRACE=~/Development/personal/ql-on-mac/work/logs/q2m-flip-240.trace \
  MTL_HUD_ENABLED=1 scripts/q2-metal.zsh debug
```

While playing for 5 minutes at native 4K fullscreen (`3840x2160`) in a map or online server:
- Confirm Metal HUD reports **Direct** scanout and **240 fps**, and the macOS menu bar shows **Game Mode** enabled.
- Confirm mouse turning via `m_raw 1` (`sensitivity 2.60`, `m_yaw`/`m_pitch 0.022`, `fov 110`) and held-key zoom (`+qzoom` on mouse buttons) match Quake Live.
- Toggle Cmd-Tab (or trigger Notification Center / volume HUD) and return to fullscreen; confirm `one_on_its_way` recovers cleanly (`C 0` in the trace).
- Change `vid_gamma` (e.g. `vid_gamma 0.7`, then `vid_gamma 1` in console or menu slider) and confirm brightness updates immediately via in-place Apple Silicon tile gamma.
- After quitting, inspect the trace and logs:

```zsh
python3 /tmp/qom-q2m-live/glmt/tools/flipread.py ~/Development/personal/ql-on-mac/work/logs/q2m-flip-240.trace
grep -E 'q2m: (init complete|pso core=|stats |shutdown complete)' ~/Development/personal/ql-on-mac/work/logs/q2-metal.log | tail -25
```

Pass criteria: Metal HUD **Direct** at 240 fps, Game Mode active, `dropped=0`, `frame_p99 <= 4.2 ms`, `pso_after_frame1=0`, Cmd-Tab recovers to `C 0`, live `vid_gamma` works, `threads=0` and `invalid=0` on shutdown.

### 4. 125 fps cap check

```zsh
[[ -d /tmp/qom-q2m-live/.git ]] || git clone --branch quake/q2-metal "$(git -C ~/Development/personal/ql-on-mac remote get-url origin)" /tmp/qom-q2m-live
cd /tmp/qom-q2m-live
QL_WORK=~/Development/personal/ql-on-mac/work Q2M_FPS=125 Q2M_STATS=125 \
  Q2M_FLIP_TRACE=~/Development/personal/ql-on-mac/work/logs/q2m-flip-125.trace \
  scripts/q2-metal.zsh debug
python3 glmt/tools/flipread.py ~/Development/personal/ql-on-mac/work/logs/q2m-flip-125.trace
```

Pass criteria: steady 125 fps, `dropped=0`.

### 5. 30-minute Metal memory soak

```zsh
[[ -d /tmp/qom-q2m-live/.git ]] || git clone --branch quake/q2-metal "$(git -C ~/Development/personal/ql-on-mac remote get-url origin)" /tmp/qom-q2m-live
cd /tmp/qom-q2m-live
QL_WORK=~/Development/personal/ql-on-mac/work Q2M_FPS=240 Q2M_STATS=2500 scripts/q2-metal.zsh debug
grep 'q2m: stats ' ~/Development/personal/ql-on-mac/work/logs/q2-metal.log | awk '{for(i=1;i<=NF;i++) if($i~/^alloc=/) print $i}'
```

Pass criteria: `alloc=` stays flat across the 30-minute session (no monotonic growth).

### 6. Optional: 4K off-screen M5 Max A/B vs untouched `glmt` `work/q2/Q2PRO.app`

Run with no game open (acquires `/tmp/quake-on-mac.build.lock`, hashes `work/q2/Q2PRO.app` before and after):

```zsh
[[ -d /tmp/qom-q2m-live/.git ]] || git clone --branch quake/q2-metal "$(git -C ~/Development/personal/ql-on-mac remote get-url origin)" /tmp/qom-q2m-live
cd /tmp/qom-q2m-live
QL_WORK=~/Development/personal/ql-on-mac/work scripts/q2-metal.zsh ab --demo q2demo1 --size 3840x2160 --runs 5
```

Reports 5-round interleaved medians (`fps`, `frame_p99`, `gpu_avg`, `gpu_p99`, Metal MB), `Q2M_MEMORYLESS_DEPTH=0/1` memory savings, `Q2M_BINARY_ARCHIVE=0/1` cold vs warm PSO startup time, and confirms `work/q2/Q2PRO.app` SHA-256 is unchanged.

## High-resolution HUD

Choose **Options → Screen Setup → HUD Layout Setup → HUD font**. The menu,
console and HUD switch immediately. Q2PRO saves the choice in `config.cfg`.

| HUD font | `scr_hud_font` | Digits and console text |
|---|---|---|
| Modern (default) | 0 | Barlow Condensed Bold digits, Noto Sans Mono Bold text |
| Q4 | 1 | Chakra Petch Bold |
| CPMA | 2 | Russo One |
| Tech | 3 | Rajdhani Bold |
| Classic | 4 | Original Quake II pictures from `pak0.pak` unless overridden by the player |

Each pack has 23 pictures. The 128×192 digits draw at 16×24 HUD units.
The 1024×1024 console and menu sheet uses 64×64 cells with four transparent
pixels on every edge for linear filtering.

The 27 new icons use 128×128 textures and the inventory card uses 512×384.
The base game’s PCX dimensions keep the icons at 24×24 and the card at 256×192
in HUD units.

### Weapon and ammo bar

Choose **Options → Screen Setup → HUD Layout Setup → Weapon Bar**. Starter
sets `scr_weaponbar 1` (left). Default sets `0` (off). Choose `2` for the
right edge or `3` for bottom center. The setting is saved in `config.cfg`.
The teal stripe marks the active weapon. Red digits warn of low or empty
ammo. The blaster needs no ammo. Hand grenades have their own row alongside
the ten weapon silhouettes.

Local single player and bot games send inventory changes automatically.
Online, the active base-game weapon and ammo follow the gun model and player
stats. Other rows depend on the server’s inventory snapshots. On servers that
only send them when you open the inventory, use `inven` to refresh them.
The bar hides while the inventory or scoreboard is open.

### HUD layouts and speed

Choose **Edit HUD layout...** in HUD Layout Setup or run `pushmenu hud_editor`
from the console. Drag the sample blocks over the match or edit from the main
menu. Dragging snaps to an 8-unit grid. Dimmed blocks are hidden in play.

Use **1**, **2** or **3** for Classic, Compact or Pro. **Tab** cycles through
all seven blocks, including overlapping ones. Arrow keys move by 8 units.
**V** toggles visibility and **I** toggles the icon where available.
**Esc** cancels. **Enter** saves and applies the layout immediately.

Saving replaces `$Q2M_HOME/baseq2/hud.layout`. Keep a copy of hand-written
layouts before saving. The editor reads its first-line comment or the former
launcher’s JSON comment. If neither is usable for Custom, it previews Classic
and warns before overwriting. Speed changes alone keep the preset.
Custom blocks use left, center or right and top, center or bottom anchors
to adapt to different aspect ratios.

Open **Screen Setup → HUD Layout Setup** to change the layout, speedometer,
HUD scale and opacity. These settings work on the client without cheats.

| `scr_hud_style` | Layout |
|---|---|
| 0 (default) | Classic keeps the server status bar, including CTF and mod indicators. |
| 1 | Compact Center groups health, armor and ammo with icons below the crosshair. Pickups and the powerup timer sit at the sides. |
| 2 | Pro Minimal moves the three numbers closer to the crosshair and hides their icons. |
| 3 | Custom reads `$Q2M_HOME/baseq2/hud.layout` through Q2PRO’s search path. |

Compact and Pro show frags at top right and spectator and chase information
at top center. Choose Classic for server-specific stats. Scoreboards and
inventory still come from the game.

Turn on `scr_speed 1` (default off) for predicted horizontal speed in units
per second. During demo playback or when prediction is disabled, the meter
uses the latest server velocity. `scr_speed_x 0` centers the text. Increase it to move right.
`scr_speed_y -72` starts 72 HUD pixels above the bottom. Zero and positive
values measure down from the top.

For a custom layout, start with this health counter and optional armor icon.

```text
yb -32 xv 134 hnum
if 4 xv 188 pic 4 endif
```

Select Custom or run `hud_reload` after saving. Each map load also refreshes
the file. Keep it under 4096 bytes. Supported commands are `xl xr xv yt yb yv`,
`hnum anum rnum`, `num width stat` (width 1–5), `pic stat`, `if stat … endif`,
and `string`, `cstring`, `rstring` with optional `stat_` prefix or `2` suffix.
Missing, empty or invalid files fall back to Classic with a console warning.
Invalid image and string references from live stats are skipped.

### Crosshairs and weapon models

In **Options → Screen Setup → Crosshair Setup**, set **Hit markers**
(`cl_hit_markers`) to off (0), visual (1) or visual + sound (2, default).
The game saves this choice and sends it in userinfo to compatible servers.
**Hit marker time** (`scr_hit_marker_time`)
controls only the picture. Choose off, 100, 200 (default) or 300 ms.

Local damage to living opponents and hostile monsters triggers Q2PRO's
`TE_DAMAGE_DEALT` event. Killing hits and damage absorbed by armor count.
Self damage and hits on corpses do not. Online play requires a server that
sends the same event. The tick plays on a separate local sound channel.

Choose none or one of eighteen crosshairs and set the scale to 0.5×, 0.75×,
1×, 1.5× or 2×. The 128×128 pictures use original geometry with white
cores and dark outlines. Q2PRO keeps the stock 8×8 logical size when a PCX
supplies it. Larger crosshairs and markers fit inside 16×16 logical pixels
before `ch_scale` applies, preserving aspect ratio. At `scr_scale 4` and
`ch_scale 1`, the rail cross (`crosshair 9`) occupies a 64×64 box.

Turn on **Per-weapon crosshairs** (`ch_weapon 1`, off by default) and open
**Per-weapon setup** to choose a shape for each weapon. **Inherit** (`-1`)
uses the global crosshair and **none** (`0`) hides it for that weapon.
Both translucent menus show a live preview above the controls, even before a map
loads. Change the shape, scale or RGBA sliders to see the result against light
and dark backgrounds. The preview uses the chosen tint even when health coloring
is on. In per-weapon setup it follows the highlighted row, including inherited
choices, whether or not per-weapon overrides are enabled.

Rail cross (9) keeps its center dot and matches the arm weight of gap cross (8).
The six new shapes are target ring (13), split ring (14), chevron X (15),
claw brackets (16), small dot (17) and halo dot (18).
Use numbers from 19 up for custom pictures, e.g. `ch_rail 38` for `pics/ch38.png`.
Move any custom loose files numbered 13–18 before updating, as setup refreshes
those slots.

| Weapon | Setting | Default |
|---|---|---|
| Blaster | `ch_blaster` | 6 pinpoint |
| Shotgun | `ch_shotgun` | 7 ring |
| Super shotgun | `ch_ssg` | 7 ring |
| Machinegun | `ch_machinegun` | 5 small cross |
| Chaingun | `ch_chaingun` | 8 gap cross |
| Hand grenades | `ch_grenades` | 3 angle |
| Grenade launcher | `ch_gl` | 12 brackets |
| Rocket launcher | `ch_rl` | 4 circle dot |
| HyperBlaster | `ch_hb` | 8 gap cross |
| Railgun | `ch_rail` | 9 rail cross |
| BFG10K | `ch_bfg` | 10 ring cross |

Q2PRO matches the eleven stock model paths when the server sends model names.
Each frame looks up the slot by weapon index. Missing indices and unknown models
use the global setting. With a hidden weapon the client requests the index
without animation frames using Q2PRO's existing `CLS_NOGUN 2` setting.

In **Options → Screen Setup → Weapon Model Setup**, choose off, on or always
(`cl_gun 0/1/2`). Always shows the weapon even with centered handedness
(`hand 2`). Adjust left/right, forward/back and height (`cl_gun_x`, `cl_gun_y`,
`cl_gun_z`), weapon FOV (`cl_gunfov`) and opacity (`cl_gunalpha`) live.
Reset restores on, zero offsets, 90° and full opacity, keeping handedness.
Q2PRO saves these settings and the per-weapon choices in `config.cfg`.

Both install modes stage Modern and shared pictures in `Contents/Resources/hud/pics`
and three other font sets in `Contents/Resources/hud/themes/{q4,cpma,tech}`.
Home setup and launch copy all four packs to
`$Q2M_HOME/baseq2/pics/hudfont/{modern,q4,cpma,tech}`. They remove old loose
font overrides only when their contents match a shipped file of the same name.
Custom loose fonts remain available to Classic. The launcher ignores stale
`hud_font` preferences. Shared icons, crosshairs and inventory art stay in `pics`.

Both install modes include `Contents/Resources/hud/sound/weapons/marker.wav`.
Setup and launch refresh `$Q2M_HOME/baseq2/sound/weapons/marker.wav`.
To override it, put `sound/weapons/marker.wav` in a custom `.pkz` in that baseq2 folder.

The app builds from committed PNGs and a WAV. To regenerate them, install Pillow 13.0.0
in a Python 3 virtual environment, run `scripts/gen-q2-hud.py`, then run
`scripts/gen-q2-hud.py --check` to compare bytes. For a visual check after building
and fetching the demo, run `scripts/q2-metal.zsh shot demo1 3840x2160` and
`scripts/q2-metal.zsh shot menu 3840x2160`. These use the saved theme and checkout pictures in
the separate off-screen home.
