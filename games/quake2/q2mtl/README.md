# q2mtl

Native Apple Silicon Metal renderer overlay (`USE_METAL=1`) for [Q2PRO](https://github.com/q2pro/q2pro) (pinned r3834 commit `601a8df8433b0c50dbbe37c0716c3793fff140a7`), with a recording/validating null backend for Linux and macOS scaffold CI.

## Architecture

- **Renderer seam (`src/refresh/gl.h` -> `metal/q2m_gl.h`):** Q2PRO's `GL_*` state and tesselator contract is preserved as plain C (`GLfloat`/`GLuint`/`GLint`/`GLsizei`/`GLenum`, `uint32_t` resource handles), with zero OpenGL headers, zero `qgl*` functions, and zero `GL_<ENUM>` constants.
- **File reuse tiers:**
  - **Tier A (byte-identical upstream `src/refresh/`):** `images.c`, `hq2x.c`, `world.c` (`images.h`, `jsmn.h`).
  - **Tier B (upstream + `patches/q2pro-metal/0003-refresh-metal-hooks.patch`):** `sky.c`, `draw.c`, `surf.c`, `models.c` (22 `#if USE_METAL` call sites).
  - **Tier C (forked into `q2mtl/`, synced into `$Q2M_SRC/src/refresh/metal/`):** `q2m_state.c`, `q2m_tess.c`, `q2m_texture.c`, `q2m_main.c`, `q2m_mesh.c`. Each fork header pins the upstream path, commit, and SHA-256 (verified by `scripts/check-q2m-forks.zsh`).
  - **Tier D (dropped, never compiled or included):** `qgl.c`, `shader.c`, `legacy.c`, `arbfp.h`, `qgl.h`, `debug.c`.
- **Record, then encode (`q2m_cmdlist.c`):** draws, state changes, and per-segment hoisted dynamic texture uploads record into a growing per-frame ring buffer (4 MB -> 32 MB, 4-byte vertex/index align, 256-byte uniform align) with 64-byte `q2m_cmd_t` records, enabling a single Metal render encoder per pass segment and `MTLStorageModeMemoryless` depth/stencil on Apple Silicon.
- **Zero OpenGL / `glmt` / Vulkan / MoltenVK:** SDL2 `2.32.10` is built static with `-DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF` (+ `-DSDL_METAL=ON` on Darwin, `-DSDL_X11=OFF -DSDL_WAYLAND=OFF` on Linux). `vid_ref` is locked (`CVAR_ROM`) to `"metal"`, `gl_shaders` is locked (`CVAR_ROM`) to `"1"`, and `gl_texturebits` is forced to `32`.

## Files

- `q2m_gl.h` — plain-C frontend contract replacing `src/refresh/gl.h` under `USE_METAL=1`, with `_Static_assert` verification of `glUniformBlock_t` (384 bytes) and member offsets.
- `q2m_backend.h` — C ABI between the frontend/recorder and the null or Metal backend.
- `q2m_variants.h` / `q2m_variants.c` — 8-byte `q2m_pso_key_t`, 21-bit `q2m_fc_from_gls()` function-constant mapping, entry-point name helpers, and 3-tier (`core`, `fog`, `bloom`) PSO variant enumerator.
- `shaders/q2m_common.h`, `shaders/q2m_world.metal`, `shaders/q2m_util.metal`, `shaders/meson.build` — prebuilt MSL 3.1 shader library (`q2pro.metallib`, 7 entry points, 21 boolean function constants, zero runtime compilation).
- `tools/q2mshadercheck.m`, `tools/q2m_smoke.m`, `tools/meson.build` — macOS offline verification tools: `q2mshadercheck` checks all 7 `q2pro.metallib` entry points, 3-tier PSOs at 1x/4x MSAA, and 384-byte `buffer(4)` reflection; `q2m_smoke` exercises the Metal ABI directly (clear colour, orientation, bottom-up readback, resize/row-alignment, restart, and 2D ortho/blend/alpha-test/scissor/texture-orientation/hoisted-upload scenes).
- `q2m_local.h` — Darwin Objective-C Metal runtime state (`Q2mRuntime`, ARC, `-Wall -Wextra -Werror`).
- `q2m_device.m` — process-wide `MTLDevice`, uncapped `[dev newCommandQueue]`, `q2pro.metallib` loader/cache, `CAMetalLayer` setup (`framebufferOnly = NO`, `BGRA8Unorm`, `maximumDrawableCount = 3`), triple-buffered `frameColor[3]` ring, memoryless `Depth32Float_Stencil8`, 3-slot semaphore, and exact `vid_restart` shutdown order.
- `q2m_pipeline.m` — process-wide open-addressing PSO cache (`q2m_pso_key_t`), DSS cache (`{test, write} x {stencil off, shadow}` + clear), sampler cache, core-tier synchronous pre-creation (`q2m: pso core=N ms=...`), and `pso_after_frame1` tracking.
- `q2m_encode.m` — recorded segment encoder: one `MTLBlitCommandEncoder` per segment for hoisted dynamic uploads followed by one `MTLRenderCommandEncoder`, lazy state/offset binding, mid-segment clear triangles, and top-left scissor.
- `q2m_present.m` — async DMA-blit presenter thread (`QOS_CLASS_USER_INTERACTIVE`, `q2m present`), `Q2M_PRESENT=async|tear|mailbox|wait`, `one_on_its_way` composited pacing, `CVDisplayLink`, `Q2M_STATS`, and `Q2M_FLIP_TRACE` (`flipread.py` format).
- `q2m_resources.m` — static untracked textures with CPU mips (`Shared`), dynamic private tracked textures (`Private`, hoisted blits), static buffers (`Shared | Untracked`), per-slot frame ring, frame-serial (`frameSerial + 1`) deferred release list, and bottom-up BGRA->RGB(A) `q2m_read_pixels`.
- `q2m_cmd.h` / `q2m_cmdlist.c` — per-frame ring allocator, 64-byte command records, pass segments (`FRAME`, `SCENE`, `SCENE_BLOOM`, `QUARTER_0`, `QUARTER_1`), hoisted upload queue, and command/layout/texture/index/ring validation.
- `q2m_state.c` — Tier C fork of `src/refresh/state.c` + uniform/matrix logic from `shader.c`.
- `q2m_tess.c` — Tier C fork of `src/refresh/tess.c`.
- `q2m_texture.c` — Tier C fork of `src/refresh/texture.c`.
- `q2m_main.c` — Tier C fork of `src/refresh/main.c`.
- `q2m_mesh.c` — Tier C fork of `src/refresh/mesh.c`.
- `q2m_null.c` — recording and validating null backend (`Q2M_STATS`, `Q2M_KEYLOG`, `upload_after_use`, init/shutdown telemetry).
