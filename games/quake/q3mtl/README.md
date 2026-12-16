# q3mtl

Isolated native Apple Silicon Metal 3 renderer for pinned [`ec-/Quake3e`](https://github.com/ec-/Quake3e) (`93a40f91bac25ad3076515148d5b4161863fb068`), targeting static linking into `quake3e.aarch64` on macOS arm64 and `quake3e.x86_64` (recording null backend) on Linux.

Status: Linux done (`check-q3mtl-shim.zsh`, `check-q3mtl-shaders.zsh`, `check-q3mtl-drift.zsh`, and Linux `quake3e.x86_64` null-backend compile, symbol/lib checks, and offscreen smoke run); macOS arm64 not compiled (`mtl_*.m` under `-Werror`, `xcrun metal -Werror`, `q3mtl.metallib`, and `mtlshadercheck` 75/75 are macOS-only, and Darwin client linking waits on Slice #5's static SDL3 port because Quake3e's bundled SDL 2.0.10 headers lack `SDL_metal.h`).

Derived from `renderermtl/` while keeping `renderermtl/` untouched. See [`DELTA.md`](DELTA.md) for every intentional difference from `renderermtl/`.

## Architecture

- **Shared upstream frontend (byte-identical `.c` files):** compiles Quake3e's `code/renderervk/` frontend (`tr_*.c`, `vk_vbo.c`, `vk_flares.c`) into `$(B)/rendm/*.o` with `-DUSE_METAL_API -I$(Q3MTLDIR) -I$(RVDIR)`, without compiling `vk.c` or opening any Vulkan header (`code/renderercommon/vulkan/`). Only `code/renderervk/tr_local.h` carries an `#ifdef USE_METAL_API` include switch.
- **Plain-C contract (`mtl_vk.h`):** defines backend-neutral enums and structs (`Vk_Pipeline_Def`, `vkUniform_t`, `Vk_World`, slim 50-field `Vk_Instance` with `fillModeNonSolid = qtrue`, `vk_tess_t`), plain-C typedefs for Vulkan handle/format/rect tokens used by the frontend, and `#define` renames for all 42 `vk_*` functions plus frontend globals and helpers (`vk`, `vk_world`, `VkInfo_f`, `VK_LightingPass`, `VK_PushUniform`, `VK_SetFogParams`, `VK_SetLightParams`, `vk_ortho`) so `nm` on the linked binary reports zero `vk*` or `_vk*` Vulkan loader symbols. `VKimp_Init` and `VKimp_Shutdown` are not macro-renamed because Quake3e invokes them through `refimport_t` (`ri.VKimp_Init` / `ri.VKimp_Shutdown`).
- **Forwarding header (`vk.h`):** 5-line header inside `q3mtl/` redirecting direct `#include "vk.h"` lines in upstream `tr_bsp.c`, `tr_init.c`, and `vk_vbo.c` to `mtl_vk.h` when `Makefile` stages those three files into `$(B)/rendm/src/`.
- **Single-pass Apple Silicon rendering and hardware blit presentation:** preserves memoryless depth/stencil, untracked static textures and VBO/IBO, single-pass in-place tile gamma (`[[color(0)]]`, `gamma_inplace_frag_spv`) with 4x MSAA, prebuilt `q3mtl.metallib` with zero runtime shader compilation, and the display-period-scaled async hardware blit presenter (`Q3M_PRESENT=async|tear|mailbox|wait`, condvar wakeup, `addPresentedHandler` outside the surface lock, `CVDisplayLink` clock).
- **Zero OpenGL, Vulkan, or MoltenVK:** `USE_OPENGL_API=0`, `USE_VULKAN_API=0`, `cl_renderer` is locked (`CVAR_ROM`) to `"metal"`, and `vk.fboActive` is forced `qtrue` so `r_overBrightBits 1` works when `deviceSupportsGamma == qfalse`.

## Files

- `mtl_vk.h`: plain-C frontend/backend contract for Quake3e's 42 `vk_*` functions and `Vk_Instance` / `vk_tess_t` / `Vk_World` fields.
- `vk.h`: forwarding header to `mtl_vk.h` for `tr_bsp.c`, `tr_init.c`, and `vk_vbo.c`.
- `mtl_null.c`: recording null backend implementing all 42 `mtl_*` entry points for Linux CI builds.
- `mtl_local.h`: internal Objective-C runtime structures, `ri.GLimp_EndFrame` / `q3m_swapInterval` routing, and declarations (macOS only).
- `mtl_device.m`: `MTLDevice`, `MTLCommandQueue`, prebuilt `q3mtl.metallib` loader, `CAMetalLayer` host, `ri.MTLimp_GetLayer` lookup, `r_swapInterval` cvar fetch, and attachment ring (`color[3]`, lazy `presentColor[3]`, memoryless or private depth, MSAA, `screenMap`, `capture`, classic 4-level bloom chain).
- `mtl_present.m`: direct-scanout hardware blit presentation engine (`Q3M_PRESENT`, `Q3M_ONE_ON_ITS_WAY`, `Q3M_PRESENT_LEAD`, `Q3M_STATS`, `Q3M_FLIP_TRACE`).
- `mtl_buffers.m`: 3-slot `dispatch_semaphore` frame synchronization, shared dynamic geometry/storage/dummy-vertex buffers, untracked private static VBO/IBO, triple-buffered visibility-result flare ring, deferred store actions, and single-pass in-place tile gamma dispatch.
- `mtl_image.m`: Metal texture/sampler creation, untracked static uploads, in-frame blit updates, mipmaps, and `vk_read_pixels` RGB GPU readback.
- `mtl_pipeline.m`: process-wide cached world, shadow, and debug PSOs and depth-stencil states from prebuilt `q3mtl.metallib`.
- `mtl_draw.m`: lazy encoder state flush, MVP/UBO/vertex-stream/texture binding, static VBO/IBO draws, hardware visibility-result flare dots, and depth-range / scissor / polygon-offset handling.
- `mtl_post.m`: process-wide cached post-process PSOs for classic 4-level `vk_bloom`, in-place tile gamma (`gamma_inplace_frag_spv`), and `gamma_frag_spv` into `presentColor[slot]` or `capture`.
- `mtl_shaders.h` / `mtl_shaders.c`: 75-row MSL shader variant manifest (74 Quake3e SPIR-V variants plus `gamma_inplace_frag_spv`) and lookup helpers.
- `shaders/`: 6 MSL shader sources (`gen_vert.metal`, `gen_frag.metal`, `light_vert.metal`, `light_frag.metal`, `util.metal`, `q3post.metal`) plus `mtl_common.h`.
- `shaders.mk`: build-time `xcrun metal -Werror` + `xcrun metallib` rules compiling all 75 variants into `q3mtl.metallib`.
- `tools/mtlshadercheck.m` / `tools/Makefile`: standalone macOS tool verifying 75/75 entry points and PSOs across SDR, HDR, and 4x MSAA formats.
