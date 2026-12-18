# q3mtl

Direct Apple Silicon Metal 3 renderer for pinned [`ec-/Quake3e`](https://github.com/ec-/Quake3e) (`93a40f91bac25ad3076515148d5b4161863fb068`), statically linked into `quake3e.aarch64` on macOS arm64 and `quake3e.x86_64` (recording null backend) on Linux.

Derived from `../../quake-live/renderermtl/` while keeping it untouched. See [`DELTA.md`](DELTA.md) for every intentional difference and the 10 drift-checked shared files.

## Architecture

- **Shared upstream frontend:** compiles Quake3e's `code/renderervk/` frontend (`tr_*.c`, `vk_vbo.c`, `vk_flares.c`) with `-DUSE_METAL_API -I$(Q3MTLDIR) -I$(RVDIR)`, omitting `vk.c` and all Vulkan headers (`tr_local.h` carries the `#ifdef USE_METAL_API` switch).
- **Plain-C shim (`mtl_vk.h`, `vk.h`):** defines backend-neutral types (`Vk_Pipeline_Def`, `vkUniform_t`, `Vk_World`, 50-field `Vk_Instance` with `fillModeNonSolid = qtrue`, `vk_tess_t`) and macro-renames all 42 `vk_*` functions plus frontend globals/helpers (`vk`, `vk_world`, `VkInfo_f`, `VK_LightingPass`, `VK_PushUniform`, `VK_SetFogParams`, `VK_SetLightParams`, `vk_ortho`) so linked binaries export zero `vk*`/`_vk*` symbols. `VKimp_Init` and `VKimp_Shutdown` stay unrenamed because Quake3e invokes them via `refimport_t`.
- **Apple Silicon pipeline:** memoryless depth/stencil, untracked private static textures and VBO/IBO, single-pass in-tile gamma (`[[color(0)]]`, `gamma_inplace_frag_spv`) with 4x MSAA, precompiled 75-variant `q3mtl.metallib` (zero runtime shader compiles), and an async DMA-blit presenter (`Q3M_PRESENT=async|tear|mailbox|wait`, `CVDisplayLink` clock).
- **Zero OpenGL or Vulkan:** `USE_OPENGL_API=0`, `USE_VULKAN_API=0`, `cl_renderer` locked (`CVAR_ROM`) to `"metal"`, and `vk.fboActive` forced `qtrue` so `r_overBrightBits 1` works without hardware gamma ramps.

## Files

- `mtl_vk.h`, `vk.h`: plain-C frontend/backend contract for Quake3e's 42 `vk_*` functions and forwarding header for `tr_bsp.c`, `tr_init.c`, and `vk_vbo.c`.
- `mtl_null.c`: recording null backend implementing all 42 `mtl_*` entry points for Linux CI.
- `mtl_local.h`: Objective-C backend structs and `ri.GLimp_EndFrame` / `q3m_swapInterval` routing (macOS).
- `mtl_device.m`: `MTLDevice`, `MTLCommandQueue`, `q3mtl.metallib` loader, `CAMetalLayer` host via `ri.MTLimp_GetLayer`, `r_swapInterval` fetch, and attachment ring (`color[3]`, lazy `presentColor[3]`, depth, MSAA, `screenMap`, `capture`, 4-level bloom chain).
- `mtl_present.m`: hardware DMA-blit presenter (`Q3M_PRESENT`, `Q3M_ONE_ON_ITS_WAY`, `Q3M_PRESENT_LEAD`, `Q3M_STATS`, `Q3M_FLIP_TRACE`).
- `mtl_buffers.m`: 3-slot semaphore frame sync, dynamic shared buffers, untracked static VBO/IBO, flare visibility ring, deferred store actions, and in-tile gamma dispatch.
- `mtl_image.m`: Metal texture/sampler management, untracked static uploads, in-frame blit updates, mipmaps, and `vk_read_pixels` RGB readback.
- `mtl_pipeline.m`: process-wide cached world, shadow, and debug PSOs and depth-stencil states.
- `mtl_draw.m`: lazy encoder flush, MVP/UBO/vertex/texture bindings, static VBO/IBO draws, flare visibility dots, depth-range, scissor, and polygon-offset state.
- `mtl_post.m`: cached post-process PSOs for classic 4-level `vk_bloom`, in-tile gamma (`gamma_inplace_frag_spv`), and `gamma_frag_spv`.
- `mtl_shaders.h`, `mtl_shaders.c`: 75-variant MSL manifest (74 Quake3e SPIR-V variants plus `gamma_inplace_frag_spv`) and lookup helpers.
- `shaders/`: 6 MSL sources (`gen_vert.metal`, `gen_frag.metal`, `light_vert.metal`, `light_frag.metal`, `util.metal`, `q3post.metal`) and `mtl_common.h`.
- `shaders.mk`: build-time `xcrun metal -Werror` and `xcrun metallib` rules for `q3mtl.metallib`.
- `tools/mtlshadercheck.m`, `tools/Makefile`: standalone macOS verifier exercising all 75 shader variants across SDR, HDR, and 4x MSAA formats.

## Verification

```sh
cd games/quake3
zsh scripts/check-q3mtl-shim.zsh
zsh scripts/check-q3mtl-shaders.zsh
zsh scripts/check-q3mtl-drift.zsh
make -C q3mtl/tools check OUT_DIR="$PWD/work/q3-native/tools" METALLIB="$PWD/work/q3-native/build/release-darwin-aarch64/q3mtl.metallib"
```
