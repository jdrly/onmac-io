# q4mtl

Native Apple Silicon Metal 3 renderer overlay (`renderer-mtl_<arch>`) for pinned [openQ4](https://github.com/themuffinator/openQ4) (`846507f844ec6df2b13b8b62cc8a5c8091fc2e57`), synced into `src/renderer/Metal/` by `scripts/q4-metal.zsh fetch` and paired with a recording and validating null backend for Linux and macOS CI.

## Architecture

- **Zero translation layers:** no OpenGL, `glmt`, Vulkan, MoltenVK, ANGLE, Wine, or Rosetta. `OPENQ4_NO_GL_HEADERS` routes `src/renderer/qgl.h` to `compat/q4m_gltypes.h` (ABI-verified types and Khronos/GLEW-checked constants with `gl* -> q4m_gl*` renames).
- **Zero runtime shader compilation:** no `newLibraryWithSource` or `MTLCompileOptions`. All 11 `.metal` files (56 shader functions, 9 function constants `Q4M_FC_0..8`) compile offline with `-std=metal3.1 -fpreserve-invariance -O2 -Werror` into `q4mtl.metallib` and warm into `MTLBinaryArchive` (`pso_after_frame1 == 0`).
- **Uncapped command queue:** uses `[dev newCommandQueue]` only (never `newCommandQueueWithMaxCommandBufferCount`).
- **Reuse tiers:**
  - **Tier A (upstream untouched):** shared `openQ4` renderer front end under `src/renderer/`.
  - **Tier B (minimal patches):** `patches/openq4/0001..0006` (`RenderModuleAPI.h` v43, `RendererBackendHooks.h`, Metal SDL3 surface, GL-free Meson build).
  - **Tier C (this overlay):** `q4mtl/` synced into `work/q4m/src/src/renderer/Metal/`.
- **Record, schedule, then encode:** draws, state transitions, copies, and hoisted uploads record into 64-byte `q4m_cmd_t` records (`q4m_cmdlist.cpp`), pass through dependency-preserving off-screen pass hoisting and attachment liveness planning (`q4m_sched.h`, `q4m_encode.mm`), and execute with per-slot dynamic/upload rings, Private static GPU buffers, in-place Apple Silicon tile gamma, 2x/4x MSAA, and MetalFX spatial upscaling (`q4m_post.mm`).
- **License:** GPL-3.0-or-later (matches upstream `openQ4`).

## Files

- `q4m_abi.h`, `q4m_backend.{h,cpp}`, `q4m_metal.h`: C ABI and backend dispatch shared between the null and Metal backends.
- `q4m_module.cpp`, `q4m_hooks.cpp`, `q4m_frontend_glue.cpp`, `q4m_glimp.cpp`, `q4m_glcompat.cpp`, `compat/q4m_gltypes.h`: `RenderModuleAPI` v43 entry points, backend hooks, window/surface lifecycle, and GL-free compatibility shims.
- `q4m_cmd.h`, `q4m_cmdlist.cpp`, `q4m_state.{h,cpp}`, `q4m_image.cpp`, `q4m_interaction.cpp`, `q4m_sched.h`: 64-byte command recorder, 3D depth/shadow/interaction/ambient/fog/blend/mirror/GUI pass builder, image manager, and pass hazard scheduler.
- `q4m_variants.{h,cpp}`, `q4m_programs.{h,cpp}`: 64-bit PSO key encoding, 3-tier (`core`, `material`, `post`) 56-function manifest, and canonical/SHA-256 ARB + GLSL material program dispatch.
- `q4m_device.mm`, `q4m_buffers.mm`, `q4m_texture.mm`, `q4m_pipeline.mm`, `q4m_rendertarget.mm`, `q4m_post.mm`, `q4m_encode.mm`, `q4m_present.mm`: Apple Silicon Metal 3 runtime (`MTLDevice`, `MTLBinaryArchive`, dynamic/upload/static buffers, textures, render targets, MetalFX + tile gamma, encoder, async DMA-blit presenter).
- `q4m_null.cpp`, `q4m_testscene.cpp`: validating Linux/macOS null backend and zero-retail procedural `q4mTestScene 0..10` verification scenes.
- `shaders/`: `q4m_common.h`, `meson.build`, and 11 MSL 3.1 shaders (`q4m_{gui,ambient,interaction,shadow,fog,blendlight,softparticle,material,post,debug,playervis}.metal`).
- `tools/`: `q4mshadercheck.m` (offline PSO/reflection checker), `q4mfixture.cpp` (synthetic `zz_q4mfixture.pk4` generator), `pngcheck.c` (pixel verification), and `q4m_arbscan.py` (hash-only ARB/GLSL coverage scanner).

## Environment Variables & CVars

- `Q4M_PRESENT=async|tear|mailbox|wait`: presentation mode (default `async`; `r_swapInterval >= 1` forces vsync).
- `Q4M_ONE_ON_ITS_WAY=1|0`: composited frame pacing for the async presenter (default `1`).
- `Q4M_METALLIB=<path>`: explicit path override for prebuilt `q4mtl.metallib`.
- `Q4M_OFFSCREEN=1|WxH`: headless off-screen Metal mode (`1` uses `1024x768`; `WxH` sets exact `64..8192` pixel dimensions).
- `Q4M_INPLACE_GAMMA=1|0`: Apple Silicon in-place tile gamma (`[[color(0)]]`, default `1`; `0` forces fallback pass).
- `Q4M_BINARY_ARCHIVE=1|0`: `MTLBinaryArchive` PSO disk cache (default `1`; bypassed automatically under `MTL_SHADER_VALIDATION`).
- `Q4M_STATS=N`: emit a one-line telemetry summary every `N` frames and at shutdown (silent when unset).
- `Q4M_FLIP_TRACE=<path>`: emit `S`/`W`/`N`/`F`/`L`/`C` flip trace lines compatible with `../shared/applauncher/flipread.py`.
- `Q4M_KEYLOG=<path>`: record deduplicated live PSO keys (`key=0x...`) for `scripts/check-q4m-shaders.zsh --keys`.
- `Q4M_PROFILE=1` / `Q4M_DEBUG=1`: emit frame-profiling records or verbose renderer lifecycle logging (silent when unset).
- `r_q4mRingMegs` (`4..128`, default `16`, `64` at `>= 4K`): per-slot dynamic ring buffer size in MiB.
- `r_multiSamples` (`0`/`1`, `2`, `4`): MSAA sample count backed by Private MSAA color and depth targets.
