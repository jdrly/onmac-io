# q1mtl - Native Metal Renderer for ezQuake 3.6.9

`q1mtl` is the native Apple Silicon Metal renderer (`RENDERER_OPTION_METAL`) for pinned `ezQuake 3.6.9`. It mirrors ezQuake's modern renderer (`glm_*` data model: texture arrays, static VBO/IBO, UBO/storage buffers) behind ezQuake's own `renderer_api_t`, `api_buffers_t`, `hud_api_t`, and `R_*` state seams, with zero OpenGL, zero `glmt`, zero Vulkan, zero MoltenVK, and zero Rosetta.

## License

- Files derived from ezQuake (`mtl_null.c`, `mtl_main.m`, `q1mtl_gltypes.h`, `q1mtl_shared.h`, `mtl_shaders.{h,c}`, `CMakeLists.q1mtl.cmake`, `tools/q1mtlshadercheck.m`, and `shaders/*.metal` except `fxaa.metal`): **GNU General Public License, version 2 or later (`GPL-2.0-or-later`)**.
- `shaders/fxaa.metal`: MSL port of **NVIDIA FXAA 3.11** (Copyright (c) 2014-2015, NVIDIA CORPORATION, **BSD-3-Clause**, license preserved in file header).
- Files forked from `renderermtl/` (`mtl_local.h`, `mtl_device.m`, `mtl_present.m` at commit `68ba090`): **GNU Lesser General Public License, version 2.1 or later (`LGPL-2.1-or-later`)**, with source file and commit provenance noted in the file header; combined into the `ezQuake` binary under `GPL-2.0-or-later`.

## Layout

- `CMakeLists.q1mtl.cmake` — included by patched `CMakeLists.txt` when `-DRENDERER_METAL=ON`; compiles `mtl_main.m`, `mtl_device.m`, `mtl_present.m`, `mtl_sdl.m`, `mtl_misc.m`, and `mtl_shaders.c` on Darwin (`-fobjc-arc -Wall -Wextra -Werror`, linking `Metal`, `QuartzCore`, `CoreVideo`, `CoreGraphics`), builds `q1mtl.metallib` at build time (`xcrun -sdk macosx metal -std=metal3.1 -O2 -Werror` + `metallib`), builds `q1mtlshadercheck`, and compiles `mtl_null.c` + `mtl_shaders.c` on Linux (`-Wall -Wextra -Werror`).
- `q1mtl_gltypes.h` — plain-C scalar typedefs and constants included by `src/gl_local.h` under `RENDERER_OPTION_METAL` so shared headers compile with zero system OpenGL headers.
- `q1mtl_shared.h` — single C/MSL shared header defining `Q1M_FrameConstants` (`packed_float3`+scalar std140-safe layout), `Q1M_WorldDrawInfo`, `Q1M_SamplerMapping`, `Q1M_WorldVert`, `Q1M_AliasModelVert`, `Q1M_AliasModel`, `Q1M_ModelSurface`, sprite/HUD/post vertex structs, per-draw uniform structs, binding enums, and 22 function-constant IDs with `static_assert`s on both C and MSL sides.
- `mtl_shaders.h` / `mtl_shaders.c` — manifest of all 23 prebuilt MSL entry points, 22 function-constant descriptors, and 1:1 mapping of all 11 upstream modern `r_program_id`s plus Metal-only programs.
- `shaders/` — `q1_common.h`, `world.metal`, `alias.metal`, `sprite.metal`, `hud.metal`, `simple.metal`, `outline.metal`, `fxaa.metal`, `post.metal` (including Apple Silicon `[[color(0)]]` `gamma_inplace_fs`), and `lighting.metal` (`lighting_cs` 4×4 compute kernel).
- `tools/q1mtlshadercheck.m` — standalone macOS verification tool checking `q1mtl.metallib` manifest parity, PSO & compute compilation matrix, and Metal reflection offsets against C `offsetof()`.
- `mtl_local.h` — internal Darwin Objective-C runtime header (`Q1MRuntime`, lock hierarchy, and internal prototypes).
- `mtl_device.m` — `MTLDevice`, uncapped `[dev newCommandQueue]`, cached prebuilt `q1mtl.metallib` loader, 3-slot `dispatch_semaphore` and off-screen color ring, `MTLStorageModeMemoryless` `Depth32Float_Stencil8` (with `Private` fallback), and `vid_restart` / `vid_reload` lifecycle.
- `mtl_present.m` — `CAMetalLayer` (`framebufferOnly = NO`, `maximumDrawableCount = 3`), dedicated `QOS_CLASS_USER_INTERACTIVE` DMA blit-only async presenter (`Q1M_PRESENT=async|tear|mailbox|wait`, `Q1M_ONE_ON_ITS_WAY`), `CVDisplayLink` clock, `Q1M_STATS`, and `Q1M_FLIP_TRACE` (`glmt/tools/flipread.py` format).
- `mtl_sdl.m` — `SDL_Metal_CreateView` / `GetLayer` / `DestroyView`, Retina backing-scale sync, and resize on `SDL_WINDOWEVENT_SIZE_CHANGED`.
- `mtl_misc.m` — GPU blit `MTL_Screenshot` readback (BGRA8 -> RGB bottom-up), `MTL_PrintGfxInfo`, globals, and `WITH_RENDERING_TRACE` stubs.
- `mtl_null.c` — Linux recording null backend implementing the complete `renderer_api_t`, `api_buffers_t`, `hud_api_t`, `R_*`, `MTL_*`, `Q1M_STATS`, `Q1M_FLIP_TRACE`, clear-color readback, and per-restart resource baseline tracking.
- `mtl_main.m` — Darwin renderer API table and entry-point wiring to `mtl_device.m`, `mtl_present.m`, `mtl_sdl.m`, and `mtl_misc.m`.
