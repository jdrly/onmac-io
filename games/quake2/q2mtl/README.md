# q2mtl

Native Apple Silicon Metal 3 renderer overlay (`USE_METAL=1`) for [Q2PRO](https://github.com/q2pro/q2pro) (pinned `r3834`, commit `601a8df8433b0c50dbbe37c0716c3793fff140a7`), paired with a recording and validating null backend for Linux and macOS CI.

## Architecture

- **Renderer seam (`src/refresh/gl.h` -> `metal/q2m_gl.h`)**: preserves Q2PRO's `GL_*` state and tesselator contract in plain C (`GLfloat`/`GLuint`/`GLint`/`GLsizei`/`GLenum`, `uint32_t` handles) with zero OpenGL headers, zero `qgl*` functions, and zero `GL_<ENUM>` constants.
- **File reuse tiers**:
  - **Tier A (upstream `src/refresh/` untouched)**: `images.c`, `hq2x.c`, `world.c`, `images.h`, `jsmn.h`.
  - **Tier B (upstream + `patches/q2pro-metal/0003-refresh-metal-hooks.patch`)**: `sky.c`, `draw.c`, `surf.c`, `models.c` (16 `USE_METAL` guards).
  - **Tier C (forked in `q2mtl/`, synced into `$Q2M_SRC/src/refresh/metal/`)**: `q2m_state.c`, `q2m_tess.c`, `q2m_texture.c`, `q2m_main.c`, `q2m_mesh.c`. Provenance headers pin upstream path, commit, and SHA-256 (`scripts/check-q2m-forks.zsh`).
  - **Tier D (dropped)**: `qgl.c`, `shader.c`, `legacy.c`, `arbfp.h`, `qgl.h`, `debug.c`.
- **Record, then encode (`q2m_cmdlist.c`)**: draws, state changes, and per-segment hoisted dynamic texture uploads record into a growing per-frame ring buffer (4 MB -> 32 MB, 4-byte vertex/index alignment, 256-byte uniform alignment) with 64-byte `q2m_cmd_t` records, allowing one `MTLRenderCommandEncoder` per pass segment and `MTLStorageModeMemoryless` depth/stencil on Apple Silicon.
- **Zero OpenGL / `glmt` / Vulkan / MoltenVK**: static SDL2 `2.32.10` built with `-DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF`; `vid_ref` is locked (`CVAR_ROM`) to `"metal"`, `gl_shaders` to `"1"`, and `gl_texturebits` to `32`.

## Files

- `q2m_gl.h`: plain-C frontend contract replacing `src/refresh/gl.h` under `USE_METAL=1`, with `_Static_assert` checks on `glUniformBlock_t` (384 bytes) and member offsets.
- `q2m_backend.h`: C ABI between frontend/recorder and the null or Metal backend.
- `q2m_variants.h` / `q2m_variants.c`: 8-byte `q2m_pso_key_t`, 21-bit `q2m_fc_from_gls()` function-constant map, entry-point name helpers, and 3-tier (`core`, `fog`, `bloom`) PSO enumerator.
- `shaders/q2m_common.h`, `shaders/q2m_world.metal`, `shaders/q2m_util.metal`, `shaders/meson.build`: prebuilt MSL 3.1 shader library (`q2pro.metallib`, 8 entry points, 21 boolean function constants, zero runtime compilation).
- `tools/q2mshadercheck.m`, `tools/q2m_smoke.m`, `tools/q2m_validator.c`, `tools/q2m_texture_test.c`, `tools/meson.build`: offline verification tools (`q2mshadercheck` checks all 8 entry points, 3-tier PSOs at 1x/4x MSAA, and 384-byte `buffer(4)` reflection; `q2m_smoke` runs 29 Metal ABI scenes; `q2m_validator` exercises command-list validation; `q2m_texture_test` covers mip levels and post texture reuse).
- `q2m_local.h`: Darwin Objective-C Metal runtime state (`Q2mRuntime`, ARC, `-Wall -Wextra -Werror`).
- `q2m_device.m`: process-wide `MTLDevice`, uncapped `[dev newCommandQueue]`, `q2pro.metallib` loader, `CAMetalLayer` setup (`BGRA8Unorm`, `maximumDrawableCount = 3`), triple-buffered `frameColor[3]`, memoryless `Depth32Float_Stencil8`, 3-slot semaphore, and `vid_restart` shutdown sequence.
- `q2m_pso_desc.h`: PSO descriptor and function-constant setup shared by `q2m_pipeline.m` and `q2mshadercheck.m`.
- `q2m_pipeline.m`: open-addressing PSO/function/sampler caches, DSS cache, core-tier pre-creation, async fog/post pre-creation, `MTLBinaryArchive` disk cache, and `pso_after_frame1` tracking.
- `q2m_encode.m`: segment encoder with hoisted per-segment `MTLBlitCommandEncoder` uploads, single `MTLRenderCommandEncoder`, lazy state/offset binding, mid-segment clear triangles, and top-left scissor.
- `q2m_present.m`: async DMA-blit presenter thread (`QOS_CLASS_USER_INTERACTIVE`), `Q2M_PRESENT=async|tear|mailbox|wait`, `one_on_its_way` pacing, `CVDisplayLink`, `Q2M_STATS`, and `Q2M_FLIP_TRACE`.
- `q2m_resources.m`: static untracked textures with CPU mips (`Shared`), dynamic tracked textures (`Private`, hoisted blits), static buffers, per-slot frame ring, `frameSerial + 1` deferred release, and bottom-up BGRA->RGB(A) `q2m_read_pixels`.
- `q2m_cmd.h` / `q2m_cmdlist.c`: per-frame ring allocator, 64-byte command records, pass segments (`FRAME`, `SCENE`, `SCENE_BLOOM`, `QUARTER_0`, `QUARTER_1`), hoisted upload queue, and frame validation.
- `q2m_state.c`, `q2m_tess.c`, `q2m_texture.c`, `q2m_main.c`, `q2m_mesh.c`: Tier C forks of Q2PRO refresh modules (`q2m_state.c` folds in uniform/matrix logic from `shader.c`).
- `q2m_null.c`: recording and validating null backend (`Q2M_STATS`, `Q2M_KEYLOG`, `upload_after_use`, init/shutdown telemetry).
