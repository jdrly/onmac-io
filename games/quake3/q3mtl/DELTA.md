# q3mtl Delta vs renderermtl

Every intentional difference between `q3mtl/` (for pinned `ec-/Quake3e @ 93a40f9`) and `renderermtl/` (for `ioquakezero` / Quake Live).

## Shared Drift-Checked Files (10 files)

Enforced by `scripts/check-q3mtl-drift.zsh` after token normalization (`QLM_` -> `Q3M_`, `qlm.` -> `q3m.`, `"qlm present"` -> `"q3m present"`, `renderermtl` -> `q3mtl`):

| File | Delta vs `renderermtl/` |
|---|---|
| `shaders/mtl_common.h` | Byte-identical. |
| `shaders/gen_vert.metal` | Byte-identical. |
| `shaders/gen_frag.metal` | Byte-identical. |
| `shaders/light_vert.metal` | Byte-identical. |
| `shaders/light_frag.metal` | Byte-identical. |
| `shaders/util.metal` | Byte-identical. |
| `mtl_draw.m` | Byte-identical. |
| `mtl_pipeline.m` | Token normalization only (`renderermtl` -> `q3mtl`, `qlm.` -> `q3m.`). |
| `mtl_present.m` | Token normalization only (`QLM_*` -> `Q3M_*`, `qlm.` -> `q3m.`, `"qlm present"` -> `"q3m present"`, `renderermtl` -> `q3mtl`). `GLimp_EndFrame()` and `r_swapInterval` are routed in `mtl_local.h` so `mtl_present.m` stays identical. |
| `tools/mtlshadercheck.m` | Usage string updated to `q3mtl.metallib`, 6 QL-only post-process shader `test_pso` lines removed (`qlbloomgamma`, `qlblur`, `qlbright`, `qlbloom`, `qlcombine`, `qlcopy`), and classic `blend_frag_spv` added for `Post-SDR-4x` so all 75 Q3 variants and all 4 post format descriptors are exercised with zero unused warnings. |

## Adapted Quake3e Files

| File | Intentional Delta vs `renderermtl/` |
|---|---|
| `mtl_vk.h` | Matches Quake3e `code/renderervk/vk.h` (`93a40f9`): 42 `vk_*` functions (drops 11 ioquakezero-only entry points: `vk_flush_upload_batch`, `vk_set_upload_batch`, `vk_can_upload_in_frame`, `vk_upload_alpha_in_frame`, `vk_upload_video_in_frame`, `vk_window_resized`, `vk_swapchain_ready`, `vk_ql_bloom`, `vk_bloom_wanted`, `vk_low_latency_input`, `vk_low_latency_flash`). Adds `qboolean fillModeNonSolid;` to `Vk_Instance`, drops `bloomRects` / `bloomRectCount` / `bloomRectsReady` / `VK_BLOOM_RECTS`, and drops `qboolean ui;` from `Vk_Sampler_Def`. Does not macro-rename `VKimp_Init` / `VKimp_Shutdown` because Quake3e calls `ri.VKimp_Init` / `ri.VKimp_Shutdown` through `refimport_t`. Drops global `MTLimp_GetLayer` prototype because it is routed through `ri.MTLimp_GetLayer`. |
| `mtl_local.h` | Declares `extern cvar_t *q3m_swapInterval;`, maps `r_swapInterval` to `q3m_swapInterval`, and maps `GLimp_EndFrame()` to `ri.GLimp_EndFrame()`. Removes QL-only post-process fields (`contrast`, `identityLight`, QL bloom cvars/PSOs/textures, neutral UI PSOs, `copyPipeline`, `mtl_ui_neutral`, `mtl_post_encode_bloom_gamma`, alpha/video upload counters). Adds `presentColorAllocs` and `renderEncoders` counters for single-pass frame-budget verification. |
| `mtl_device.m` | Renames `QLM_*` env vars to `Q3M_*` and `renderermtl.metallib` to `q3mtl.metallib`. Fetches `q3m_swapInterval = ri.Cvar_Get("r_swapInterval", "0", CVAR_ARCHIVE | CVAR_LATCH)`. Routes layer lookup through `ri.MTLimp_GetLayer`. Forces `vk.fboActive = qtrue` unconditionally so `tr_image.c` preserves `r_overBrightBits 1` when `deviceSupportsGamma == qfalse`. Sets `vk.fillModeNonSolid = qtrue`. Logs `present_color_allocs` and `render_encoders` on shutdown. Gates `init complete` and `shutdown complete` behind `Q3M_DEBUG` or `Q3M_STATS` (otherwise `PRINT_DEVELOPER`) even in offscreen mode so default console output stays quiet. Removes `mtl_ui_neutral`, `web_browserActive`, `r_colorCorrectActive`, `backEnd.frameHasWorld`, `r_gl_vendor`/`r_gl_renderer`, and ioquakezero-only `vk_window_resized`/`vk_swapchain_ready`/`vk_low_latency_*`. |
| `mtl_buffers.m` | Removes QL-only `r_fastSkyColor`, `r_bloomActive`, `RB_Font_RecordUpload`, `RB_Font_UploadSubmitted`, `mtl_ui_neutral`, fused QL bloom (`qlBloomGammaPipeline`/`qlBloomCapturePipeline`), and `copyPipeline`. Preserves single-pass in-place tile gamma (`gammaInplacePipeline`), classic `vk_bloom()`, capture pass, and neutral present bypass. Increments `renderEncoders` on each main/screenmap `MTLRenderCommandEncoder` creation. |
| `mtl_image.m` | Removes ioquakezero-only `vk_flush_upload_batch`, `vk_set_upload_batch`, `vk_can_upload_in_frame`, `vk_upload_alpha_in_frame`, `vk_upload_video_in_frame`, and `IMGFLAG_UI` / `Vk_Sampler_Def::ui` branch. Guards `image->imgName` pointer (pointer in Quake3e vs fixed array in ioquakezero). |
| `mtl_post.m` | Removes all QL-only post-process/bloom/contrast/color-correction code (`vk_ql_bloom`, `vk_bloom_wanted`, QL bloom PSOs, `r_contrast`, `r_colorCorrectActive`, `r_enablePostProcess`, `r_enableBloom`, `r_bloomBrightThreshold`, `r_bloomIntensity`, `r_bloomSaturation`, `r_bloomSceneSaturation`, `r_bloomSceneIntensity`, `r_bloomPasses`, `r_ignorehwgamma`, `web_browserActive`, `backEnd.frameHasWorld`). Keeps classic 4-level `vk_bloom()`, `gamma_frag_spv`, and Apple Silicon in-place tile gamma `gamma_inplace_frag_spv` with function constants 0..10 matching Quake3e `gamma.frag`, `bloom.frag`, `blur.frag`, and `blend.frag`. Increments `renderEncoders` in `mtl_encode_post_quad`. |
| `mtl_null.c` | Implements Quake3e's 42 `vk_*` functions, sets `vk.fboActive = qtrue` and `vk.fillModeNonSolid = qtrue`, routes `ri.MTLimp_GetLayer` and `ri.GLimp_EndFrame`, removes QL-only `vk_ql_bloom`/`vk_bloom_wanted`/`vk_upload_*_in_frame`, zeroes 3 bytes/pixel in `vk_read_pixels` to match Quake3e RGB capture buffers, populates all special pipeline handles in `vk_create_pipelines`, records per-feature draw/pass/upload/stencil/flare/wireframe/screenmap/readback/present/encoder counters, gates `q3mtl-null shutdown:` summary behind `Q3M_DEBUG` or `Q3M_STATS` (otherwise `PRINT_DEVELOPER`), and tracks live resource allocations across `vid_restart` cycles (`leaks=0`). |
| `mtl_shaders.h` / `mtl_shaders.c` | 75 variants (74 Quake3e SPIR-V variants plus `gamma_inplace_frag_spv`), dropping the 6 QL-only post-process shaders and pointing post shaders to `q3post.metal`. |
| `shaders/q3post.metal` | Replaces `qlpost.metal`. Keeps `gamma_vert_spv`, `gamma_frag_spv`, `gamma_inplace_frag_spv`, `bloom_frag_spv`, `blur_frag_spv`, and `blend_frag_spv`. Drops `contrast` function constant 11 from gamma (matching Quake3e `gamma.frag`) and drops the 6 QL-only post-process shaders. |
| `shaders.mk` / `tools/Makefile` | Uses `Q3MTL_*` Make variables, 75 `Q3MTL_ADD_SHADER` rules, and builds `q3mtl.metallib`. |
