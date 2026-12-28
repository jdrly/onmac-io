# q1mtl - Native Metal 3 Renderer for ezQuake 3.6.9

Native Apple Silicon (`arm64`, `macOS 15.0+`) Metal 3 renderer (`RENDERER_OPTION_METAL`) for pinned `ezQuake 3.6.9`. Implements ezQuake's modern renderer seams (`renderer_api_t`, `api_buffers_t`, `hud_api_t`, `R_*`) with precompiled `-std=metal3.1` shaders and zero OpenGL, `glmt`, Vulkan, MoltenVK, or Rosetta.

## Architecture & Build

- `CMakeLists.q1mtl.cmake`: included when `-DRENDERER_METAL=ON`; builds Objective-C ARC sources (`-std=gnu11 -fobjc-arc -Wall -Wextra -Werror`, linking `Metal`, `QuartzCore`, `CoreVideo`, `CoreGraphics`), precompiles `q1mtl.metallib` (`xcrun -sdk macosx metal -std=metal3.1 -O2 -Werror` + `metallib`), and builds `q1mtlshadercheck` on Darwin; compiles `mtl_null.c` on Linux and `mtl_common.c` on both (`-std=gnu11 -Wall -Wextra -Werror`), plus C99 tools `mkq1fixture` and `pngcheck`.
- `q1mtl_gltypes.h`: plain-C scalar typedefs for `src/gl_local.h` under `RENDERER_OPTION_METAL` without system OpenGL headers.
- `q1mtl_shared.h`: shared C/MSL uniform, vertex, binding, and function-constant definitions (`22` function constants) checked with `static_assert` on both sides.
- `mtl_shaders.h` / `mtl_shaders.c`: names of the `18` prebuilt MSL entry points for `q1mtlshadercheck`.
- `mtl_vertex.h`: Metal vertex attribute tables shared by the pipeline cache and `q1mtlshadercheck`.
- `mtl_common.h` / `mtl_common.c`: plain C helpers shared by the Metal and null backends.
- `shaders/`: `q1_common.h`, `world.metal`, `alias.metal`, `sprite.metal`, `hud.metal`, `outline.metal`, `fxaa.metal` (included by `post.metal`), `post.metal` (with in-tile `[[color(0)]]` `gamma_inplace_fs`), and `lighting.metal` (`lighting_cs` 4x4 compute kernel).

## Runtime Modules & Tools

- `mtl_main.m` / `mtl_local.h`: Darwin renderer API table, entry-point wiring, and internal `Q1MRuntime` state.
- `mtl_device.m`: `MTLDevice`, uncapped `[dev newCommandQueue]`, cached `q1mtl.metallib` loader, 3-slot `dispatch_semaphore` color ring, `MTLStorageModeMemoryless` `Depth32Float_Stencil8` (with `Private` fallback), and `vid_restart` / `vid_reload` lifecycle.
- `mtl_present.m`: `CAMetalLayer` (`framebufferOnly = NO`, `maximumDrawableCount = 3`), `QOS_CLASS_USER_INTERACTIVE` DMA blit-only async presenter (`Q1M_PRESENT=async|tear|mailbox|wait`, `Q1M_ONE_ON_ITS_WAY`), `CVDisplayLink` clock, `Q1M_STATS`, and `Q1M_FLIP_TRACE`.
- `mtl_sdl.m`: `SDL_Metal_CreateView` / `GetLayer` / `DestroyView`, Retina backing-scale sync, and resize handling.
- `mtl_buffers.m`, `mtl_texture.m`, `mtl_texture_arrays.m`, `mtl_lightmaps.m`: 3-slot untracked ring/static buffers, 2D/array/cubemap texture table, texture-array builder, and BGRA8 lightmaps with `r_dynamic 2` compute updates.
- `mtl_state.m`, `mtl_pipeline.m`: `R_*` state tracking and process-wide PSO / depth-stencil / sampler caches from `q1mtl.metallib` (zero runtime `newLibraryWithSource`).
- `mtl_world.m`, `mtl_aliasmodel.m`, `mtl_md3.m`, `mtl_sprite3d.m`, `mtl_draw.m`, `mtl_framebuffer.m`, `mtl_post.m`, `mtl_misc.m`: world/brush, MDL/MD3, sprite/particle, 2D HUD, offscreen/MSAA/HDR/MRT framebuffers, in-tile gamma and post-processing, GPU screenshot readback, and `MTL_PrintGfxInfo`.
- `mtl_null.c`: Linux recording null backend implementing the full renderer/buffer/HUD APIs, stats, flip trace, readback, and restart leak tracking.
- `tools/`: `q1mtlshadercheck.m` (Darwin metallib parity, PSO matrix, and reflection offset check), `mkq1fixture.c` (synthetic 2D/3D `pak0.pak` generator), and `pngcheck.c` (PNG verifier and PSNR/correlation tool).

## License

- ezQuake-derived sources, headers, CMake rules, tools, and MSL shaders (except `fxaa.metal`): `GPL-2.0-or-later`.
- `shaders/fxaa.metal`: MSL port of NVIDIA FXAA 3.11 (`BSD-3-Clause`, copyright header preserved).
- `mtl_local.h`, `mtl_device.m`, `mtl_present.m` (forked from `renderermtl/` at `68ba090`): `LGPL-2.1-or-later`, combined into `ezquake` under `GPL-2.0-or-later`.
