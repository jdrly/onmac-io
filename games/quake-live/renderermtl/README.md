# renderermtl

Direct Apple Silicon Metal 3 renderer (`metalarm64.dylib` on macOS arm64; `metalx86_64.so` recording null backend on Linux CI) for pinned [ioquakezero](https://github.com/foressssst/ioquakezero) (`f38a5be1`).

## Architecture

- **Shared upstream frontend:** compiles unmodified `code/renderervk/` (`tr_*.c`, `vk_vbo.c`, `vk_flares.c`) with `-DUSE_METAL_API -DUSE_QLMAC -I$(RMTLDIR) -I$(RVKDIR) -MD`, without `vk.c` or Vulkan headers. Only `code/renderervk/tr_local.h` adds an `#ifdef USE_METAL_API` include switch.
- **Plain-C contract (`mtl_vk.h`):** declares backend-neutral structs (`Vk_Pipeline_Def`, `vkUniform_t`, `Vk_World`, 53-field `Vk_Instance`, `vk_tess_t`), plain-C typedefs for frontend tokens, and `#define` renames (`vk_*` -> `mtl_*`, `VKimp_*` -> `MTLimp_*`, plus frontend globals/helpers) so `nm` reports zero `_vk*` or `vk*` symbols.
- **Forwarding header (`vk.h`):** 5-line header redirecting `#include "vk.h"` in staged `tr_bsp.c`, `tr_init.c`, and `vk_vbo.c` to `mtl_vk.h`.
- **Overlay layout:** `scripts/ql-native.zsh fetch` mirrors `renderermtl/` into `$QLN_SRC/code/renderermtl` (`rsync --delete`) alongside the six patches in `patches/ioquakezero/`.
- **Metal-only stack:** SDL3 builds with `-DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON`, `-framework OpenGL` is dropped on Darwin, and `cl_renderer` is locked (`CVAR_ROM`) to `"metal"`.

## Files

| File | Role |
|---|---|
| `mtl_vk.h`, `vk.h` | Plain-C frontend/backend contract, symbol-renaming shim, and forwarding header. |
| `mtl_null.c` | Recording null backend implementing all 53 `mtl_*` entry points for Linux CI. |
| `mtl_local.h` | Internal Objective-C runtime types and declarations (Darwin-only). |
| `mtl_device.m` | `MTLDevice`, `MTLCommandQueue`, prebuilt `renderermtl.metallib` loader (zero runtime MSL compilation), `CAMetalLayer` host (`framebufferOnly = NO`), and render-target/bloom rings. |
| `mtl_present.m` | Hardware DMA blit presenter (`QLM_PRESENT=async\|tear\|mailbox\|wait`), `CVDisplayLink` vsync clock, `QLM_ONE_ON_ITS_WAY` composited pacing, `QLM_STATS`, and `QLM_FLIP_TRACE` (`flipread.py`). |
| `mtl_buffers.m` | 3-slot semaphore frame pacing, dynamic geometry/storage rings, untracked private static VBO/IBO, triple-buffered visibility-result flare ring, deferred store actions, screenmap, and capture passes. |
| `mtl_image.m` | Metal textures/samplers, untracked static uploads, batched blits, in-frame font/video updates, mipmaps, and `vk_read_pixels` RGB readback. |
| `mtl_pipeline.m` | Process-wide cached world, shadow, and debug PSOs and depth-stencil states from `renderermtl.metallib` (zero mid-frame PSO creation). |
| `mtl_draw.m` | Lazy encoder state flush, MVP/UBO/vertex/texture binding, static VBO/IBO draws, hardware flare visibility dots, depth range, scissor, and polygon offset. |
| `mtl_post.m` | Cached post-process PSOs, retail QL bloom (`vk_ql_bloom`, fused `qlbloomgamma`, `qlcombine`/`qlcopy`), classic 4-level bloom (`vk_bloom`), Apple Silicon in-place tile gamma (`gamma_inplace_frag_spv` via `[[color(0)]]`), and neutral bypass. |
| `mtl_shaders.h`, `mtl_shaders.c` | 81-row MSL shader variant manifest (80 upstream variants + `gamma_inplace_frag_spv`) and lookup helpers. |
| `shaders/` | 6 MSL sources (`gen_vert.metal`, `gen_frag.metal`, `light_vert.metal`, `light_frag.metal`, `util.metal`, `qlpost.metal`) and `mtl_common.h`. |
| `shaders.mk` | Build-time `xcrun metal -Werror` and `xcrun metallib` rules compiling all 81 variants into `renderermtl.metallib`. |
| `tools/mtlshadercheck.m`, `tools/Makefile` | macOS tool verifying all 81 entry points in `renderermtl.metallib` and compiling PSOs across specialization-constant and SDR/HDR/MSAA formats. |

## Verification

```zsh
# From games/quake-live/
zsh scripts/check-mtl-shim.zsh
zsh scripts/check-mtl-shaders.zsh
make -C renderermtl/tools check OUT_DIR="$PWD/work/ql-native/tools" METALLIB="$PWD/work/ql-native/QuakeLive.app/Contents/Resources/renderermtl.metallib"

# Shared renderer lockstep check with games/quake3/q3mtl/
zsh ../quake3/scripts/check-q3mtl-drift.zsh
```
