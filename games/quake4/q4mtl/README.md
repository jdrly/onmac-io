# q4mtl — Native Metal 3 Renderer Overlay for openQ4

We sync this GPLv3 overlay into `src/renderer/Metal/` of `themuffinator/openQ4`
(`846507f844ec6df2b13b8b62cc8a5c8091fc2e57`) with `scripts/q4-metal.zsh fetch`.

## Design Rules

- **Zero OpenGL, zero `glmt`, zero Vulkan/MoltenVK, zero ANGLE, zero Wine, zero Rosetta.**
- **Zero runtime shader compilation** (no `newLibraryWithSource`, no `MTLCompileOptions`, no glslang).
- **Uncapped command queue** (`[dev newCommandQueue]` only; never `newCommandQueueWithMaxCommandBufferCount`).
- **License:** GPLv3 (matches openQ4's engine license). Retail Quake 4 data and
  `work/` artifacts are never committed.
- **Tiers:**
  - Tier A: upstream openQ4 shared renderer front end (`src/renderer/*.cpp`), untouched.
  - Tier B: minimal upstream patches under `patches/openq4/`.
  - Tier C: this overlay (`q4mtl/`), rsynced into `src/renderer/Metal/`.

## Environment Variables

- `Q4M_PRESENT=async|tear|mailbox|wait`: presentation mode (default `async`; `r_swapInterval >= 1` forces vsync).
- `Q4M_ONE_ON_ITS_WAY=1|0`: composited frame pacing for the async presenter (default `1`).
- `Q4M_METALLIB=<path>`: explicit path to prebuilt `q4mtl.metallib` (override before `dladdr` / `../Resources/` / `NSBundle` / executable directory lookup).
- `Q4M_OFFSCREEN=1` (or `Q4M_OFFSCREEN=WxH`): headless offscreen Metal mode (no `CAMetalLayer` or presenter thread; `1` uses `1024x768`, `WxH` sets exact `64..8192` pixel dimensions; GPU completion flips and readback).
- `Q4M_STATS=N`: emit a one-line telemetry summary every `N` frames and at shutdown. Silent when unset.
- `Q4M_FLIP_TRACE=<path>`: emit `S`/`W`/`N`/`F`/`L`/`C` lines compatible with `glmt/tools/flipread.py` and start `CVDisplayLink` tracking.
- `Q4M_KEYLOG=<path>`: record deduplicated live PSO keys (`key=0x...`) for `scripts/check-q4m-shaders.zsh --keys` validation.
- `Q4M_DEBUG=1`: enable verbose Metal/null lifecycle logging. Silent when unset.

## CVars

- `r_q4mRingMegs`: per-slot dynamic ring buffer size in MiB (`4..128`, default `16`).
- `r_multiSamples`: MSAA sample count (`0`/`1`, `2`, `4`) backed by Private MSAA colour and depth targets.

## Slice #6 Status

- **Resources & 2D runtime (`q4m_abi.h`, `q4m_image.cpp`, `q4m_texture.mm`, `q4m_buffers.mm`, `q4m_pipeline.mm`, `q4m_cmd.h`, `q4m_cmdlist.cpp`, `q4m_state.{h,cpp}`, `q4m_glcompat.cpp`, `q4m_encode.mm`):**
  - Unified C ABI (`q4m_abi.h`) shared by `q4m_backend.h` and `q4m_metal.h`.
  - All 21 `textureFormat_t` formats mapped to Metal pixel formats and hardware `MTLTextureDescriptor.swizzle`, BCn 4x4 block pitch and padded-tail clamping, RGB565 byte-swap, cubemaps, 2D arrays, 3D volumes, 32-entry sampler cache, Private+Untracked static textures via staging+blit, Private+Tracked dynamic textures, and GPU readback (`ReadPixelsRGBA8`, `ReadLevelBytes`).
  - Per-slot Shared+Untracked dynamic ring with cached CPU pointers (`dynPtr`/`stagePtr`), per-slot upload CB tracking (`slotUploadCB`), staging ring with upload-batch synchronization, and Private+Untracked static GPU geometry buffers (`Q4M_Backend_AllocStaticBuffer`/`FreeStaticBuffer`) promoted after two frames of reuse.
  - Process-wide `os_unfair_lock`-protected `q4mtl.metallib` + PSO + DSS caches warmed at startup (`pso_after_frame1 == 0`), including all 3D depth/stencil/shadow DSS states.
  - Fixed 64-byte `q4m_cmd_t` recorder, segment splits with hoisted dynamic uploads (`MTLFence`), BGRA8-matched `CopyRender` with GL bottom-left `(x, y)` conversion, format-mismatch skip logging, and synchronous `ReadPixels`.
- **3D classic path (`q4m_cmdlist.cpp`, `q4m_interaction.cpp`, `q4m_encode.mm`, `q4m_null.cpp`, `q4m_testscene.cpp`):**
  - Full `Q4M_Draw3DView` pipeline in a single render segment: depth/stencil clear (`1.0` / `128`), opaque & perforated alpha-tested depth pre-pass (`Q4M_FillDepthBuffer` with `polygonOffset` and weapon/model depth hacks), per-light classic interaction loop (`Q4M_Interactions_DrawLights`), pre-fog and post-fog ambient stage walk (`Q4M_Draw3DAmbientPass` covering explicit/screen/reflectCube/skybox/wobblesky/diffuseCube, decal polygon offset, and in-world GUIs), and `RB_RenderDebugTools` (`r_showTris`, `r_showShadows`, `r_showLightCount`).
  - Same-segment stencil shadow volumes: per-light scissored stencil clear quad (`128`), single-pass two-sided Z-pass/Z-fail stencil shadow volumes (`colorWriteMask = None`, depth write off, `MTLDepthClipModeClamp` for infinite far-plane `w=0` extrusion), per-light scissor rects, and `r_shadows 0/1`, validated in `q4m_null.cpp`.
- **Verification (`scripts/q4-metal.zsh soak` / `shot`, `q4mfixture.cpp`, `q4m_testscene.cpp`, `pngcheck.c`):** zero-retail `zz_q4mfixture.pk4` (20 entries including light falloff/projection textures, glossy/decal/light materials, BC1/BC3 DDS, and `q4m_test.gui`) and `q4mTestScene 0..3` covering shadow darkening vs lit neighbour, specular highlights, `r_shadows 0` vs `1`, multi-light/projected/decal, skybox/alpha-test/additive, Z-fail inside shadow volume, cropped `(x, y)` `CopyRender`, and 20x `vid_restart` soak.
