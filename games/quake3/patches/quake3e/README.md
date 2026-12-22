# Quake3e Patch Series

Numbered patches applied on top of pinned [`ec-/Quake3e`](https://github.com/ec-/Quake3e) at `93a40f91bac25ad3076515148d5b4161863fb068`.

## Patch Series

`scripts/q3-native.zsh fetch` applies `patches/quake3e/*.patch` in `LC_ALL=C` lexical order (`NNNN-slug.patch`, strictly increasing prefixes):

- `0001-vm-aarch64-map-jit.patch`: Apple Silicon `MAP_JIT` allocation, per-thread W^X `pthread_jit_write_protect_np` toggle with unwind cleanup, `sys_icache_invalidate`, and `Q3M_DEBUG` VM logging.
- `0002-q3mtl-build.patch`: `USE_METAL=1` / `RENDERER_DEFAULT=metal` single static client build (`USE_VULKAN_API=0`, `USE_OPENGL=0`, `USE_RENDERER_DLOPEN=0`, system `-lcurl` when `USE_CURL_DLOPEN=0` on Darwin), `q3mtl` + `q3mtl.metallib` build rules (`mtl_null.c` on Linux), `tr_local.h` switch, `MTLimp_GetLayer` in `tr_public.h`, `CVAR_ROM` `cl_renderer "metal"`, and Metal `sdl_glimp.c`.
- `0003-sdl3-platform.patch`: static SDL3 (`USE_SDL3=1`) platform port (`SDL_CreateWindowWithProperties` with `SDL_WINDOW_METAL | SDL_WINDOW_HIGH_PIXEL_DENSITY | SDL_WINDOW_RESIZABLE`, point vs drawable pixel sizes, `SDL_Metal_CreateView`, `Q3M_OFFSCREEN=1` + `dummy` video, raw relative mouse, SDL3 audio streams, no-op `GLimp_*Gamma`).
- `0004-macos-platform.patch`: Darwin `code/unix/macos_platform.m` (`-fobjc-arc -Wall -Wextra -Werror`) for `ApplePressAndHoldEnabled = NO`, persistent AppKit Fullscreen Space restore across `vid_restart`, `NSActivityLatencyCritical` token while windowed, gameplay key-repeat suppression with `Shift+F7..F12` Metal HUD passthrough, `REF_KEEP_WINDOW` across `CL_GameSwitch()` / `vid_restart`, live window resize, discrete mouse wheel, `s_sdlDevSamps` audio frames hint, and aligned `-mmacosx-version-min`.
- `0005-q3mac-defaults.patch`: `r_fbo 1` (`CVAR_ROM`), `r_ext_multisample 4`, `r_textureMode GL_LINEAR_MIPMAP_LINEAR`, `r_ext_max_anisotropy 16`, `com_hunkMegs 256`, `ui_cdkeychecked 1`, Team Arena `FS_GetModList` base-game entry, Hor+ widescreen `r_fovAspectAdjust 1` (160-degree clamp), 4K `UI_DrawPlayer` preview framing fix, and first-run competitive defaults when `q3config.cfg` is absent.
- `0006-sv-master-writable.patch`: `sv_master1..5` all have default addresses (adding `master.ioquake3.org` and `master.quakeservers.net` in slots 4 and 5) and use `CVAR_ARCHIVE_ND` instead of `CVAR_INIT`, so `set`/`seta` from `q3config.cfg`, `autoexec.cfg`, or the console applies and persists.

## Apply & Check Rules

1. Patches apply only to the gitignored tree in `work/q3-native/src/quake3e`; never commit upstream files.
2. Every patch must pass `git apply --check` with zero fuzz and leave no `.rej` or `.orig` files.
3. Generate standard `-p1` unified diffs (`git format-patch --no-signature --zero-commit` without personal `From:`/`Date:` headers, or `git diff`) against the pinned commit plus prior patches.
4. Guard platform changes (`#if defined(__APPLE__) && defined(__aarch64__)`, `USE_METAL_API`, or `USE_Q3MAC`) so Linux dedicated-server and null-backend builds stay clean.
5. Never touch `code/SDL3/`, private paths, or retail game assets in any patch.
6. Keep `scripts/test-q3-native-source.zsh` and `scripts/check-q3-isolation.zsh` green after every patch update.
