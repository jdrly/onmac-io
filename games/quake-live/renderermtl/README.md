# renderermtl

Native Apple Silicon Metal 3 renderer (`metalarm64.dylib`, and `metalx86_64.so` with the recording null backend on Linux/CI) for [ioquakezero](https://github.com/foressssst/ioquakezero) (Quake Live).

## Architecture

- **Shared upstream frontend (byte-identical):** compiles ioquakezero's `code/renderervk/` frontend (`tr_*.c`, `vk_vbo.c`, `vk_flares.c`) directly into `$(B)/renderermtl/*.o` with `-DUSE_METAL_API -DUSE_QLMAC -I$(RMTLDIR) -I$(RVKDIR) -MD`, without compiling `vk.c` or opening any Vulkan header (`code/renderercommon/vulkan/`). Only `code/renderervk/tr_local.h` carries an `#ifdef USE_METAL_API` include switch.
- **Plain-C contract (`mtl_vk.h`):** defines backend-neutral enums and structs (`Vk_Pipeline_Def`, `vkUniform_t`, `Vk_World`, slim 53-field `Vk_Instance`, `vk_tess_t`), plain-C typedefs for the Vulkan handle/format/rect tokens used by the frontend, and `#define` renames (`vk_*` -> `mtl_*`, `VKimp_*` -> `MTLimp_*`, plus frontend globals and helpers `vk`, `vk_world`, `VkInfo_f`, `VK_LightingPass`, `VK_PushUniform`, `VK_SetFogParams`, `VK_SetLightParams`, `vk_ortho`) so `nm` on `metalarm64.dylib` / `metalx86_64.so` contains zero `_vk*` or `vk*` symbols.
- **Forwarding header (`vk.h`):** 5-line header inside `renderermtl/` that redirects direct `#include "vk.h"` lines in upstream `tr_bsp.c`, `tr_init.c`, and `vk_vbo.c` to `mtl_vk.h` when `Makefile` stages those three files into `$(B)/renderermtl/src/`, keeping all `.c` files in `code/renderervk/` unmodified.
- **Overlay layout:** `scripts/ql-native.zsh fetch` mirrors `renderermtl/` into `$QLN_SRC/code/renderermtl` (`rsync --delete`) and applies the glue patches in `patches/ioquakezero/`.
- **Zero OpenGL, Vulkan, or MoltenVK:** SDL3 is built with `-DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON`, `-framework OpenGL` is dropped on Darwin, and `cl_renderer` is locked (`CVAR_ROM`) to `"metal"`.

## Files

- `mtl_vk.h`: plain-C frontend/backend contract and symbol-renaming shim.
- `vk.h`: forwarding shim to `mtl_vk.h` for `tr_bsp.c`, `tr_init.c`, and `vk_vbo.c`.
- `mtl_null.c`: recording null backend implementing all 53 `mtl_*` entry points for Linux headless CI.
- `mtl_local.h`: internal Objective-C runtime structures and declarations (Darwin-only).
- `mtl_device.m`: `MTLDevice`, `MTLCommandQueue`, prebuilt `renderermtl.metallib` loader (zero runtime compilation), `CAMetalLayer` host (`framebufferOnly = NO`), and off-screen/attachment ring (`color[3]`, lazy `presentColor[3]`, memoryless or private depth, MSAA, `screenMap`, `capture`, bloom chain, fused bloom ring).
- `mtl_present.m`: direct-scanout hardware DMA blit presentation engine (`QLM_PRESENT=async|tear|mailbox|wait`, `r_swapInterval >= 1` vsync, user-interactive `async` presenter thread copying the completed slot into `drawable.texture` via `MTLBlitCommandEncoder`, `QLM_ONE_ON_ITS_WAY` composited pacing, `CVDisplayLink` vsync clock, `QLM_STATS`, `QLM_FLIP_TRACE` readable by `../shared/applauncher/flipread.py`).
- `mtl_buffers.m`: 3-slot `dispatch_semaphore` frame synchronization, shared dynamic geometry/storage/dummy-vertex buffers, untracked private static VBO/IBO allocations, triple-buffered hardware visibility-result flare ring (`MTLVisibilityResultModeBoolean`), deferred depth/stencil/MSAA store actions (`MTLStoreActionDontCare` / `MTLStoreActionMultisampleResolve`), render pass/clear management, screenmap pass, and capture pass.
- `mtl_image.m`: Metal texture/sampler creation, untracked static texture uploads, batched blit uploads, in-frame font/video updates, mipmaps, and `vk_read_pixels` RGB GPU readback (bottom-to-top, BGRA8Unorm + RGBA16Float).
- `mtl_pipeline.m`: process-wide cached world/shadow/debug PSOs and depth-stencil states built from prebuilt `renderermtl.metallib` (zero mid-frame PSO creation during gameplay).
- `mtl_draw.m`: lazy encoder state flush, MVP/UBO/vertex-stream/texture binding, static GPU VBO/IBO draws, hardware visibility-result flare dots (`vk_draw_dot`), and depth-range / scissor / polygon-offset handling.
- `mtl_post.m`: process-wide cached post-process PSOs, retail QL bloom (`vk_ql_bloom` with tile-rect fused `qlbloomgamma` and `qlcombine`/`qlcopy`), classic 4-level bloom (`vk_bloom`), Apple Silicon in-place tile gamma (`gamma_inplace_frag_spv` reading `[[color(0)]]`), `gamma.frag` into `presentColor[slot]` with neutral bypass, and fullscreen quad encoding.
- `mtl_shaders.h` / `mtl_shaders.c`: 81-row MSL shader variant manifest and lookup helpers (80 upstream variants mirroring `shader_data.c` and `compile.bat` 1:1 plus `gamma_inplace_frag_spv`).
- `shaders/`: 6 MSL shader sources (`gen_vert.metal`, `gen_frag.metal`, `light_vert.metal`, `light_frag.metal`, `util.metal`, `qlpost.metal`) + `mtl_common.h`.
- `shaders.mk`: build-time `xcrun metal -Werror` + `xcrun metallib` rules compiling all 81 uniquely named variants into one prebuilt `renderermtl.metallib` (zero runtime compilation).
- `tools/mtlshadercheck.m` / `tools/Makefile`: standalone macOS verification tool that loads `renderermtl.metallib`, verifies 81/81 entry points, and compiles PSOs across specialization-constant and SDR/HDR/MSAA format combinations.
